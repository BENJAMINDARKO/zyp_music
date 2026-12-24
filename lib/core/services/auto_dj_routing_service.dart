import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../domain/entities/auto_dj_mode.dart';
import '../../domain/entities/video.dart';
import '../utils/app_logger.dart';
import '../utils/normalise.dart';
import 'country_bonus_service.dart';
import 'dj_history_ledger.dart';
import 'dj_rules.dart';
import 'genre_enrichment_service.dart';
import 'genre_normalization_service.dart';
import 'genre_proximity_graph.dart';
import 'genre_similarity_engine.dart';
import 'local_crate_miner.dart';
import 'content_moderation_service.dart';
import 'track_feedback_service.dart';
import 'track_harvest_service.dart';

/// Network-connectivity signal used by the routing service. The
/// QueueManager's existing `NetworkState` enum (online / offline /
/// unknown) maps to this via a one-line adapter.
enum NetworkAvailability { online, offline, unknown }

/// Function signature for the optional online Similar-Songs fetcher.
/// Production code injects a closure that delegates to
/// `AudioRepository.getUpNexts`; tests inject a fake that returns a
/// fixed list (or `null` to simulate the endpoint being down).
typedef OnlineSimilarFetcher = Future<List<Track>?> Function(Track current);

/// Function signature for the connectivity probe. Mirrors the
/// QueueManager's `connectivity.state` getter.
typedef ConnectivityProbe = NetworkAvailability Function();

/// Serializable payload for the Smart-DJ scoring isolate.
///
/// The `compute()` boundary forbids live object references, so
/// the routing service serialises the entire scoring context
/// into this primitive-only structure before crossing into the
/// background isolate. Reconstruction of the lightweight
/// `Map<String, dynamic>` shapes happens inside
/// [smartDjIsolateScore], and the engine's core
/// [AutoDjRoutingService] (which holds the database references)
/// is never reachable from the isolate thread.
@visibleForTesting
class SmartDjScoreInput {
  final List<Map<String, dynamic>> candidates;
  final List<Map<String, dynamic>> stateEntries;
  final List<Map<String, dynamic>> fullHistory;
  final List<String> topLikedArtists;
  final List<String> topLikedGenres;
  final double beta;

  /// Spec 2C: precomputed per-candidate genre similarity, looked
  /// up on the main isolate where the [GenreSimilarityEngine]
  /// lives (the matrix cannot cross the `compute()` boundary).
  /// Keyed by `candidate['id']`. Missing keys fall through to
  /// 0.0 — same as the `_similarityEngine` null-degradation path.
  final Map<String, double> precomputedGenreSimilarity;

  /// Spec 2C: lowercased artist names from the QueueManager
  /// session history (the `history` parameter of [resolveNext]).
  /// Used by the new `artist_diversity` term — a candidate whose
  /// artist appears in this set gets 0.3 (recent), the seed
  /// artist gets 0.0, and anything else gets 1.0.
  final List<String> recentArtists;

  /// Spec 2C: cold-start indicator. When the ledger has < 3
  /// rows of history, the temporal term is dropped entirely and
  /// the formula degrades to `0.5·diversity + 0.5·genre_similarity`.
  final bool useColdStart;

  const SmartDjScoreInput({
    required this.candidates,
    required this.stateEntries,
    required this.fullHistory,
    required this.topLikedArtists,
    required this.topLikedGenres,
    required this.beta,
    required this.precomputedGenreSimilarity,
    required this.recentArtists,
    required this.useColdStart,
  });
}

/// Top-level entry point for the Smart-DJ scoring
/// `compute()` isolate. Reconstructs the lightweight scoring
/// context from the serialised payload, runs the corrected
/// three-term formula per candidate, and returns a flat
/// `List<Map<String, dynamic>>` of `{trackId, score}` so the
/// caller can pair it back with the in-memory candidate pool
/// without exposing any model objects across the boundary.
///
/// Spec 2C formula:
///
///   score = 0.40·artist_diversity
///         + 0.40·genre_similarity (precomputed on main isolate)
///         + 0.20·temporal_pattern   (Laplace-smoothed transition
///                                    frequency over the seed artist)
///
/// Cold-start (history < 3 rows): drops the temporal term,
///   score = 0.50·diversity + 0.50·genre_similarity
///
/// All artist comparisons are lowercased on both sides to
/// prevent the "Black Sherif" vs "black sherif" case-sensitivity
/// trap flagged in the spec's "what could still go wrong" notes.
@visibleForTesting
List<Map<String, dynamic>> smartDjIsolateScore(
    SmartDjScoreInput input) {
  final topLikedArtistsLower =
      input.topLikedArtists.map((a) => a.toLowerCase()).toSet();
  final topLikedGenresLower = input.topLikedGenres.toSet();

  // Reconstruct the state + fullHistory as `Map<String, dynamic>`
  // lookups compatible with the seed/temporal logic (the engine
  // reads `state[i].trackId`, `state[i].artistName`).
  final state = input.stateEntries;
  final fullHistory = input.fullHistory;
  final recentArtistSet = input.recentArtists.toSet();

  // Seed = most recent history row. Lowercased once for
  // case-insensitive comparison with the candidate artist
  // (which is also lowercased in `_smartDj` before serialisation).
  final seedArtistLower = state.isNotEmpty
      ? (state.first['artistName'] as String?)?.toLowerCase()
      : null;

  // Precompute temporal denominator once across all candidates.
  // The formula counts how often in `fullHistory` the seed artist
  // was followed by some other artist, then Laplace-smoothed by
  // the number of distinct successor artists. This is an
  // empirical transition frequency, not a state-context lookup —
  // i.e. "across the last 50 rows, how often has the seed
  // artist's slot transitioned into artist X?"
  final Map<String, int> transitionFreq = <String, int>{};
  int totalTransitionsFromSeed = 0;
  if (!input.useColdStart && seedArtistLower != null) {
    for (int i = 0; i < fullHistory.length - 1; i++) {
      final current =
          (fullHistory[i]['artistName'] as String?)?.toLowerCase();
      final next =
          (fullHistory[i + 1]['artistName'] as String?)?.toLowerCase();
      if (current == seedArtistLower && next != null && next != seedArtistLower) {
        transitionFreq[next] = (transitionFreq[next] ?? 0) + 1;
        totalTransitionsFromSeed++;
      }
    }
  }
  // Laplace smoothing: denominator = (count + distinct_successors)
  // so an unseen artist gets 1 / (N + |S|), not 0. Falls back to
  // 1 if there are zero observed transitions.
  final distinctSuccessors = transitionFreq.length;
  final temporalDenominator = totalTransitionsFromSeed +
      (distinctSuccessors > 0 ? distinctSuccessors : 1);

  final results = <Map<String, dynamic>>[];
  for (final c in input.candidates) {
    final candidateId = c['id'] as String;
    final candidateArtistLower = (c['author'] as String?)?.toLowerCase();

    // Term 1: artist diversity
    //   0.0 if candidate == seed artist (avoid immediate repeats)
    //   0.3 if candidate is in the recent session history
    //   1.0 otherwise
    //   0.5 for unknown/empty artist — neutral, neither
    //   penalised nor rewarded.
    double diversity;
    if (candidateArtistLower == null || candidateArtistLower.isEmpty) {
      diversity = 0.5;
    } else if (seedArtistLower != null &&
        candidateArtistLower == seedArtistLower) {
      diversity = 0.0;
    } else if (recentArtistSet.contains(candidateArtistLower)) {
      diversity = 0.3;
    } else {
      diversity = 1.0;
    }

    // Term 2: genre similarity (precomputed on the main isolate).
    // Missing key = 0.0 (graceful degradation when
    // `_similarityEngine` is null).
    final genreSim = input.precomputedGenreSimilarity[candidateId] ?? 0.0;

    // Term 3: temporal pattern (skipped in cold-start).
    double temporal = 0.0;
    if (!input.useColdStart && candidateArtistLower != null) {
      final freq = transitionFreq[candidateArtistLower] ?? 0;
      temporal = (freq + 1) / temporalDenominator;
    }

    // Apply the formula weights.
    final markov = input.useColdStart
        ? (diversity * 0.50) + (genreSim * 0.50)
        : (diversity * 0.40) +
            (genreSim * 0.40) +
            (temporal * 0.20);

    // Liked-Song affinity with the null-genre reallocation
    // guard. The static helper is exposed as a top-level
    // function so the isolate can call it without holding
    // a back-pointer to the engine.
    final affinity = AutoDjRoutingService.likedAffinityFor(
      c,
      topLikedArtistsLower,
      topLikedGenresLower,
    );

    final blended = (1.0 - input.beta) * markov + input.beta * affinity;
    results.add(<String, dynamic>{
      'trackId': candidateId,
      'score': blended,
    });
  }
  return results;
}

/// The 5-mode AI DJ routing engine. Receives the current track and
/// the user-selected [AutoDJMode], returns the next track to queue,
/// or `null` if no candidate is available.
///
/// All five active modes (Shuffle Library, Similar Songs, Same
/// Genre, Same Artist, Smart DJ) share three infrastructure
/// components:
///
/// * A [LocalCrateMiner] that supplies the on-disk-verified
///   candidate pool (the spec's "Dual-Database Local Crate Miner").
/// * A [GenreProximityGraph] that drives the Same-Genre and
///   Same-Artist fallback traversal.
/// * A [DJHistoryLedger] that supplies the Smart-DJ Markov corpus.
///
/// The [OnlineSimilarFetcher] and [ConnectivityProbe] are injected
/// function references so the unit tests can drive the
/// online/offline branching without spinning up the rest of the
/// app.

class AutoDjRoutingService {
  static const String _logTag = 'AutoDjRoutingService';

  // 🌍 THE SPIDER WEB MATRIX — three-tier artist cooldown
  final Queue<String> _playedArtistsHistory = Queue<String>();
  // --- Loophole-fix: cooldown was 15, reduced to 10. The penalty
  // is now distance-aware (see [_getArtistCooldownPenalty]):
  //   distance 1  → hard 0.0 (no immediate replay)
  //   distance 2-10 → 0.05 (95% penalty)
  //   distance >10 → 1.0  (neutral)
  // The "if other artists can meet the demand, prefer them" rule is
  // enforced by the two-tier sort in [_similarSongs] (TierA =
  // non-cooled, TierB = cooled, TierA takes priority when size ≥ 5).
  static const int _artistCooldownLimit = 10;

  /// Hard global dedup: never replay the exact same track within the last
  /// 200 plays. Separate from the soft artist cooldown penalty — a single
  /// track is blocked outright (hard), an artist is just penalised (soft).
  final Queue<String> _globalPlaybackHistory = Queue<String>();
  static const int _globalHistoryDeduplicationLimit = 200;

  /// Background search harvester that fills candidate pools during playback.
  final TrackHarvestService? _harvestService;

  /// Resolves an album ID to its release year, for songs that come without
  /// one. Each answer takes a second or two, so only [_yearOf] asks.
  final Future<int?> Function(String albumId)? _albumYearResolver;
  final Map<String, Future<int?>> _albumYearCache = <String, Future<int?>>{};

  /// Finds the album of a song that came without one.
  final Future<String?> Function(Track track)? _albumFinder;
  final Map<String, Future<String?>> _foundAlbums = <String, Future<String?>>{};

  // ---- Loophole-fix: session anchor -----------------------------------
  // Auto-queued tracks used to be able to drift the operating genre by
  // updating it on every resolveNext. The session
  // anchor is now the ONLY source of truth for the operating
  // genre/country; it locks when the user *manually* plays a track
  // (or toggles AutoDJ with a current track) and stays pinned until
  // the next manual play or AutoDJ disarm.
  String? _sessionAnchorArtist;
  String? _sessionAnchorGenre;
  String? _sessionAnchorCountry;
  List<String> _sessionAnchorSubGenres = const <String>[];

  // ---- Loophole-fix: rotation cap ------------------------------------
  // Per-session map counting how many times each artist has been
  // picked. Once an artist reaches 2 plays AND fewer than 10 unique
  // artists have played this session, the artist is hard-blocked.
  // This stops the "rotating same 3 artists" pattern.
  final Map<String, int> _sessionArtistPlayCount = <String, int>{};
  final Set<String> _sessionUniqueArtistsPlayed = <String>{};
  static const int _rotationCapPerArtist = 2;
  static const int _rotationCapUniqueThreshold = 10;

  // ---- Enrichment: pre-validated buffer ------------------------------
  // Top-K scored candidates held between resolveNext calls so the
  // hot path (mixer 15-second lookahead) pops a pre-validated head
  // instead of running the full harvest+score pipeline per call.
  // Refills when it drops below K/2. Each entry also carries a
  // generation token so a fresh session anchor invalidates stale
  // buffered picks.
  final Queue<_ScoredTrack> _validatedBuffer = Queue<_ScoredTrack>();

  /// Smart DJ is on: choose among a mode's best songs by how they mix.
  bool _mix = false;
  int _bufferGeneration = 0;
  static const int _validatedBufferSize = 8;
  static const int _validatedBufferRefillThreshold = 4;



  /// Number of consecutive history rows the Smart-DJ Markov state
  /// spans. The spec is explicit: "Evaluate the last 3 tracks
  /// committed to your history rows" — so the state is a 3-token
  /// window and the engine emits a 2-step transition context.
  static const int _markovWindow = 3;

  // ---- Anchored DJ (Similar, Smart DJ, Same artist, Deep cuts) --------
  // Every pick in these modes is measured against the song the listener
  // chose. The DJ's own picks never move the anchor.
  late final AnchoredDj _dj = AnchoredDj(
    proximity: (a, b) =>
        _similarityEngine?.score(a, b) ?? _bestGraphProximity(a, b),
    regionScore: (a, b) => _countryBonusService?.scoreFor(a, b) ?? 1.0,
    random: _random,
  );

  /// Tempo and energy measured for a song, if any.
  final Future<DjFeatures?> Function(String trackId)? _featuresResolver;

  /// Ids the DJ queued, so only songs the listener chose move the anchor.
  final LinkedHashSet<String> _djPicked = LinkedHashSet<String>();

  /// The anchor's own radio: the first source of candidates, and the only
  /// one trusted for artists nobody has filed.
  String? _radioSeedId;
  List<Track> _radioPool = const <Track>[];
  String? _artistSongsSeed;
  List<Track> _artistSongsPool = const <Track>[];
  Set<String>? _familiarArtists;

  /// The people the anchor's artist records with, and their songs. Found
  /// when YouTube's radio has nothing to do with the artist.
  String? _circleSeedId;
  Future<_Circle>? _circleAsked;
  _Circle _circle = _Circle.none;
  DateTime _circleAskedAt = DateTime(0);
  final _partnerSongs = <String, Future<List<Track>?>>{};
  final _circleRadios = <String, Future<List<Track>>>{};

  /// Songs by an artist, from a catalogue that lists more of them than
  /// YouTube's search; set by the app.
  Future<List<({String title, String artist})>> Function(String artist, {String? title})? songsBy;

  /// True when [trackId] was added by the DJ rather than chosen.
  bool isDjPick(String trackId) => _djPicked.contains(trackId);

  /// The listener started these themselves, so they are no longer the DJ's,
  /// even if it had picked them before.
  void chosenByListener(Iterable<Track> tracks) {
    for (final t in tracks) {
      _djPicked.remove(t.id);
    }
  }

  /// The songs the listener put around one, nearest first; set by the player.
  List<Track> Function(Track t)? nearbySongs;

  /// What the listener's songs around [t] have in common, or null.
  DjProfile? nearbyHint(Track t) => _dj.hintFrom([
        for (final s in nearbySongs?.call(t) ?? const <Track>[])
          if (_genreEnrichment?.readMatrixFor(s) case final known?)
            DjProfile(known.allGenres, known.country),
      ]);

  /// The session's anchor, for tests and the player.
  DjAnchor? get djAnchor => _dj.anchor;

  /// Optional RNG injected for stochastic selection paths (the
  /// Same-Genre roulette wheel and the random-zero-sum fallback).
  /// Tests inject a seeded [Random] (e.g. `Random(42)`) for
  /// deterministic assertions.
  final Random _random;

  /// "Suggest Less" feedback service. When non-null, disliked
  /// track ids and locally-blocked artists are excluded from
  /// every AutoDJ candidate pool — the gate lives in
  /// [_enrichCandidate] and [_shuffleLibrary] so it applies to
  /// every mode. Nullable so test rigs can omit it.
  final TrackFeedbackService? _trackFeedback;

  /// Curator-approved global artist blocklists (DJ-mix + AI)
  /// synced from the CDN by [DynamicMetadataSyncService]. When
  /// non-null, every candidate whose artist is on either list
  /// is hard-blocked. Nullable so test rigs can omit it.
  final ContentModerationService? _contentModeration;

  final LocalCrateMiner _crateMiner;
  final GenreProximityGraph _graph;
  final DJHistoryLedger? _historyLedger;
  final OnlineSimilarFetcher? _onlineFetcher;
  final ConnectivityProbe _connectivityProbe;

  /// Phase 6: MusicBrainz enrichment. Late-bound (and
  /// optional) so legacy call sites that build the engine
  /// without going through `main.dart` keep working. When
  /// null the routing layer runs in pure-Markov mode with
  /// the dominant-genre interceptor as the only genre
  /// fallback.
  final GenreEnrichmentService? _genreEnrichment;

  /// Spec 2B / 2C: the proximity-matrix-backed similarity
  /// engine. The new Smart-DJ scoring formula precomputes
  /// per-candidate genre similarity on the main isolate (where
  /// the matrix lives) and passes a scalar `Map<id, score>` to
  /// the scoring isolate — the matrix itself never crosses the
  /// `compute()` boundary. Optional so test rigs that don't need
  /// it can omit it; when null, every candidate's
  /// `genre_similarity` term collapses to 0.0 (the 0.40 weight
  /// is unused, equivalent to running the old pure-Markov
  /// engine). Graceful degradation, not a crash.
  final GenreSimilarityEngine? _similarityEngine;

  /// Spec 2D: optional normalization service used by the
  /// Shuffle Library genre filter. When a filter is active,
  /// every crate track's raw `genre` is passed through
  /// [GenreNormalizationService.normalize] so the comparison
  /// is matrix-key-to-matrix-key (not raw-MB-tag-to-matrix
  /// key). Optional so legacy call sites that build the
  /// engine without a normalization service can omit it;
  /// when null AND a filter is set, the engine logs and
  /// silently falls back to the unfiltered pool (same as
  /// the `<5 matches` fallback). Graceful degradation, not
  /// a crash.
  final GenreNormalizationService? _genreNormalization;

  /// Spec 2E: country-aware Same-Genre bonus. Reads the
  /// seed and candidate `Track.country` values (populated by
  /// the crate miner from `artist_genres.country_code`) and
  /// multiplies the final candidate score by
  /// `CountryBonusService.scoreFor(...)`. Optional so legacy
  /// rigs that don't need it can omit it; when null, the
  /// bonus is bypassed entirely (treated as 1.0). The
  /// service is purely additive — the rest of the scoring
  /// shape is preserved. Smart DJ deliberately ignores this
  /// bonus to keep the genre-similarity signal unweighted by
  /// geography.
  final CountryBonusService? _countryBonusService;

  /// Smart DJ bootstrap-fusion cache: the number of rows in
  /// `dj_listening_history` at last invalidation. Read directly
  /// by [likedAffinityWeight] (the linear-decay matrix) so
  /// every [resolveNext] call avoids a synchronous database
  /// round-trip. Populated once at boot via
  /// [bootstrapLikedSongs] and bumped by
  /// [notifyHistoryRowCommitted] every time the application
  /// commits a new row to the ledger.
  int _cachedHistoryCount = 0;

  /// Smart DJ bootstrap-fusion cache: the user's Top 5 Most
  /// Liked Artists, computed once at boot by
  /// [bootstrapLikedSongs] from the local `favorite_tracks`
  /// table. The affinity scorer ([_likedAffinityFor]) consults
  /// this list to award the 0.6 artist component of
  /// $L_{affinity}$.
  List<String> _topLikedArtists = const <String>[];

  /// Smart DJ bootstrap-fusion cache: the user's Top 5 Most
  /// Liked Genres, computed once at boot by
  /// [bootstrapLikedSongs] from the local `favorite_tracks`
  /// (joined against `track_metadata`). The affinity scorer
  /// consults this list to award the 0.4 genre component of
  /// $L_{affinity}$ — except when the candidate's genre is
  /// null / empty / `"Unknown"`, in which case the genre
  /// weight is reallocated to the artist component per the
  /// spec's null-defensiveness rule.
  List<String> _topLikedGenres = const <String>[];

  /// Maximum history row count at which the linear-decay
  /// Liked-Song bias reaches zero. The spec defines β as
  /// `max(0.0, 0.6 * (1.0 - H/150))`; at H=150 β collapses
  /// to 0 and the engine runs in pure-Markov mode. Surfaced
  /// as a constant so the formula's behaviour is grep-able
  /// from any caller.
  static const int _likedBiasWindow = 150;

  /// Spec 2D: minimum size of the genre-filtered pool before
  /// the Shuffle Library engine silently falls back to the
  /// unfiltered crate. Below this threshold, the user has
  /// filtered so aggressively that any further restriction
  /// would degrade to a single-track re-pick loop, which
  /// defeats the purpose of a "shuffle". Tunable: bump to
  /// 10+ for users with large libraries who want stricter
  /// matching; lower to 3 for users with small libraries
  /// who still want genre-based narrowing.
  static const int _minFilteredPoolSize = 5;

  /// Spec 2D: active filter for Shuffle Library mode. When
  /// non-null, the engine restricts the crate to tracks
  /// whose normalized genre (matrix key) matches this value.
  /// Set via [setShuffleLibraryGenreFilter]; cleared via
  /// passing null. Thread-local state (no isolate hop
  /// required) — the filter is applied on the main isolate
  /// before the rolling-window block is generated.
  String? _shuffleLibraryGenreFilter;

  /// The peak β at cold start. The spec defines the 60%
  /// Liked / 40% Live ratio at H=0; this is the upper bound
  /// of the linear decay.
  static const double _likedBiasPeak = 0.6;

  AutoDjRoutingService({
    required LocalCrateMiner crateMiner,
    GenreProximityGraph? graph,
    DJHistoryLedger? historyLedger,
    OnlineSimilarFetcher? onlineFetcher,
    ConnectivityProbe? connectivityProbe,
    GenreEnrichmentService? genreEnrichment,
    GenreSimilarityEngine? similarityEngine,
    GenreNormalizationService? genreNormalization,
    CountryBonusService? countryBonusService,
    TrackHarvestService? harvestService,
    TrackFeedbackService? trackFeedback,
    ContentModerationService? contentModeration,
    Random? random,
    Future<int?> Function(String albumId)? albumYearResolver,
    Future<String?> Function(Track track)? albumFinder,
    Future<DjFeatures?> Function(String trackId)? featuresResolver,
    int initialHistoryCount = 0,
    List<String> topLikedArtists = const <String>[],
    List<String> topLikedGenres = const <String>[],
  })  : _crateMiner = crateMiner,
        _graph = graph ?? GenreProximityGraph(),
        _historyLedger = historyLedger,
        _onlineFetcher = onlineFetcher,
        _connectivityProbe = connectivityProbe ?? (() => NetworkAvailability.unknown),
        _genreEnrichment = genreEnrichment,
        _similarityEngine = similarityEngine,
        _genreNormalization = genreNormalization,
        _countryBonusService = countryBonusService,
        _harvestService = harvestService,
        _trackFeedback = trackFeedback,
        _contentModeration = contentModeration,
        _random = random ?? Random(),
        _albumYearResolver = albumYearResolver,
        _albumFinder = albumFinder,
        _featuresResolver = featuresResolver,
        _cachedHistoryCount = initialHistoryCount,
        _topLikedArtists = List<String>.unmodifiable(topLikedArtists),
        _topLikedGenres = List<String>.unmodifiable(topLikedGenres);

  /// Late-binds the bootstrap-fusion cache. Called by
  /// [PlayerProvider] when the local `favorite_tracks` table
  /// has been read once. The provider computes the Top 5
  /// Artists / Genres via the existing
  /// `PlaylistRepository.getFavoriteTracks()` and hands the
  /// primitive [String] lists down to the engine, satisfying
  /// the spec's "no live database references cross the
  /// isolate boundary" rule. The [_cachedHistoryCount] is
  /// re-seeded here so the linear-decay weight is correct on
  /// the very first [resolveNext] call.
  void bootstrapLikedSongs({
    required int initialHistoryCount,
    required List<String> topLikedArtists,
    required List<String> topLikedGenres,
  }) {
    _cachedHistoryCount = initialHistoryCount;
    _topLikedArtists = List<String>.unmodifiable(topLikedArtists);
    _topLikedGenres = List<String>.unmodifiable(topLikedGenres);
    AppLogger.log(
      '[SmartDJFusion] Bootstrapped liked-songs cache: '
      'historyCount=$initialHistoryCount '
      'topArtists=$topLikedArtists '
      'topGenres=$topLikedGenres',
      name: _logTag,
    );
  }

  /// Spec 2G Fix #6: refreshes the Top 5 Liked Artists /
  /// Genres cache. Called by the favorites layer (e.g.,
  /// `PlaylistProvider`) after the user favorites or
  /// unfavorites a track. Upstream debounce (500ms) handles
  /// bulk-favoriting an album efficiently — this method
  /// runs once per debounced batch, not per action.
  ///
  /// The pushed values replace the existing caches
  /// immediately. The caller is responsible for
  /// recomputing the top-N lists from the current
  /// `favorite_tracks` table state; this method does not
  /// query the database.
  void refreshLikedSongsCache({
    required List<String> topLikedArtists,
    required List<String> topLikedGenres,
  }) {
    _topLikedArtists = List<String>.unmodifiable(topLikedArtists);
    _topLikedGenres = List<String>.unmodifiable(topLikedGenres);
    AppLogger.log(
      '[SmartDJFusion] Refreshed liked-songs cache: '
      'topArtists=${_topLikedArtists.length} '
      'topGenres=${_topLikedGenres.length}',
      name: _logTag,
    );
  }

  /// Spec 2D: get the active Shuffle Library genre filter
  /// (a matrix key, e.g. `"Afrobeats"` or `"Hip-Hop"`), or
  /// null if no filter is active. Surfaced as a getter so
  /// the UI can display the current filter in the bottom
  /// sheet.
  String? get shuffleLibraryGenreFilter => _shuffleLibraryGenreFilter;

  /// Spec 2D: set the active Shuffle Library genre filter
  /// (a matrix key) or clear it by passing null. The change
  /// takes effect on the next [resolveNext] call. Calling
  /// this method does NOT re-shuffle the current block —
  /// the rolling-window block continues to consume from
  /// the OLD pool until exhaustion, then regenerates from
  /// the new pool. This matches the spec's "silent
  /// fallback" intent: a mid-block filter change should
  /// never produce a jarring cut to a different artist.
  void setShuffleLibraryGenreFilter(String? matrixKey) {
    _shuffleLibraryGenreFilter = matrixKey;
    AppLogger.log(
      '[ShuffleLibraryFilter] Filter set to: $matrixKey',
      name: _logTag,
    );
  }

  Track _normalizeTrackMetadata(Track track) {
    if (track.genre != null && 
        track.genre!.isNotEmpty && 
        track.genre!.toLowerCase() != 'unknown') {
      final cleanGenre = _genreNormalization?.normalize(track.genre) ?? track.genre;
      return track.copyWith(genre: cleanGenre);
    }
    return track;
  }

  /// Registers a track id in the global 200-track dedup history.
  /// Once registered, the track is hard-blocked from being picked again
  /// until 200 other unique tracks have been played. Separate from
  /// the soft artist-cooldown penalty which only penalises, not blocks.
  void registerTrackPlayed(String trackId) {
    _globalPlaybackHistory.add(trackId);
    if (_globalPlaybackHistory.length > _globalHistoryDeduplicationLimit) {
      _globalPlaybackHistory.removeFirst();
    }
  }

  /// Three-tier distance-aware cooldown penalty.
  ///   distance 1   → 0.0  (hard block — same artist played last track)
  ///   distance 2-10 → 0.05 (95% penalty, soft block — explore first)
  ///   distance >10  → 1.0  (neutral)
  /// Returns 1.0 when [author] is null or not in the history.
  double _getArtistCooldownPenalty(String? author) {
    if (author == null) return 1.0;
    final normAuthor = author.trim().toLowerCase();
    if (normAuthor.isEmpty) return 1.0;

    // Compute distance from the most-recently played artist
    // (front of the queue). Distance 0 means "this IS the current
    // playing artist" (shouldn't normally happen post-scoring but
    // is defensively handled).
    int distance = -1;
    int idx = 0;
    for (final a in _playedArtistsHistory) {
      if (a == normAuthor) {
        distance = idx;
        break;
      }
      idx++;
    }
    if (distance < 0) return 1.0; // not in cooldown history
    if (distance == 0) return 0.0; // hard block: was the immediate last artist
    if (distance <= _artistCooldownLimit) return 0.05; // strong penalty
    return 1.0; // neutral — outside cooldown window
  }

  /// Loophole-fix: rotation cap. Returns true when the candidate
  /// artist should be excluded because they've already played
  /// [_rotationCapPerArtist] times and fewer than
  /// [_rotationCapUniqueThreshold] unique artists have been picked
  /// this session.
  bool _isRotationBlocked(String? author) {
    if (author == null) return false;
    final normAuthor = author.trim().toLowerCase();
    if (normAuthor.isEmpty) return false;
    final plays = _sessionArtistPlayCount[normAuthor] ?? 0;
    if (plays < _rotationCapPerArtist) return false;
    // Already hit the cap; only allow if enough variety has been shown
    return _sessionUniqueArtistsPlayed.length < _rotationCapUniqueThreshold;
  }

  /// Bumps the per-session artist-play counter and the unique
  /// played-artists set. Called once when a candidate is picked
  /// (before [registerTrackPlayed] is called by the caller).
  void _bumpSessionPlayCount(String? author) {
    if (author == null) return;
    final normAuthor = author.trim().toLowerCase();
    if (normAuthor.isEmpty) return;
    _sessionArtistPlayCount[normAuthor] =
        (_sessionArtistPlayCount[normAuthor] ?? 0) + 1;
    _sessionUniqueArtistsPlayed.add(normAuthor);
  }

  /// Clears session-scoped rotation counters. Called by
  /// [clearSessionAnchor] (which fires on AutoDJ disarm).
  void _resetSessionRotations() {
    _sessionArtistPlayCount.clear();
    _sessionUniqueArtistsPlayed.clear();
  }

  /// Returns true when [author] is present in the curated 618
  /// artist matrix. Used by the matrix-weighting scoring rule
  /// (68% weight for matrix artists, 32% for non-matrix).
  bool _isInMatrix(String? author) {
    final key = _authorKey(author);
    if (key == null) return false;
    return _genreEnrichment?.containsArtist(key) ?? false;
  }

  /// Normalises an artist name the same way the enrichment matrix
  /// keys are normalised. Returns null for null/empty input.
  String? _authorKey(String? author) {
    if (author == null) return null;
    final trimmed = author.trim();
    if (trimmed.isEmpty) return null;
    final key = artistKey(trimmed);
    return key.isEmpty ? null : key;
  }

  /// Returns true when [t] is a compilation / mix / non-track content
  /// that should never enter an AutoDJ queue.
  bool _isNoiseTrack(Track t) {
    final title = t.title;
    if (title == null) return false;
    return _looksLikeNonTrack(title, durationSeconds: t.duration?.inSeconds);
  }

  bool _looksLikeNonTrack(String title, {int? durationSeconds}) {
    final lower = title.toLowerCase();

    const bannedPatterns = [
      // Mix/compilation indicators
      'mixtape', 'nonstop', 'non-stop', 'megamix', 'compilation',
      'best of', 'full album', 'full mixtape', 'dj mix', 'party mix',
      'club mix', 'continuous mix', 'medley', 'back to back', ' b2b',
      // Non-track content
      'reaction', 'react to', 'reacting', 'tutorial', 'how to',
      'interview', 'podcast', 'type beat', 'karaoke', 'instrumental',
      'backing track', 'ringtone', 'dj drop',
      'sped up', 'slowed', 'nightcore', 'ai cover', 'ai version',
      'dance video', 'choreography', 'sample pack', 'loop kit',
      'scene from', 'movie scene',
    ];

    final hasBannedPattern = bannedPatterns.any((p) => lower.contains(p)) ||
        AnchoredDj.junkTags(title).isNotEmpty;

    // Under a minute or over 12 minutes is a snippet or a mix, not a song.
    if (durationSeconds != null && durationSeconds > 0) {
      if (durationSeconds < 60) return true;
      if (durationSeconds > 12 * 60) return true;
    }

    return hasBannedPattern;
  }

  /// Filters search results to exclude noise that YouTube Music
  /// commonly returns:
  ///   - Tracks whose title contains "Best of", "Compilation", or "DJ Mix"
  ///   - Artists whose name contains "DJ" (mixes / compilation channels)
  ///   - Artists whose name ends with a 2-letter uppercase country
  ///     code suffix (e.g. "Orphonzy GH") — these are content
  ///     farms, not regional-genre representatives.
  List<Track> _filterSearchResults(List<Track> tracks) {
    return tracks.where((t) {
      if (_isNoiseTrack(t)) return false;
      final author = t.author;
      if (author == null) return false;
      final lower = author.toLowerCase();
      if (lower.contains('dj')) return false;
      final parts = author.trim().split(RegExp(r'\s+'));
      if (parts.length >= 2) {
        final last = parts.last;
        if (last.length == 2 && last == last.toUpperCase()) {
          return false;
        }
      }
return true;
      }).toList();
    }
  
    /// Universal candidate-gathering helper used by every mode
    /// EXCEPT `_shuffleLibrary` (which is library-only by spec).
    ///
    /// When the device is **online** the local crate is NOT
    /// consulted at all — YouTube search gets 100% of the
    /// supply via the [TrackHarvestService] (background pool
    /// drain + inline fetch) plus the legacy online fetcher
    /// (`getUpNexts`). If a returned track happens to live in
    /// the user's library the audio-URL resolver will pick up
    /// the cached file, so library tracks can still play — but
    /// the library itself is never crawled first. This matches
    /// the user requirement: "Library usage should be used
    /// when I am fully offline".
    ///
    /// When the device is **offline** the harvest service and
    /// the online fetcher are skipped and only the local crate
    /// ([LocalCrateMiner.mine]) is consulted — the original
    /// behaviour every mode had before this refactor.
    ///
    /// [queryOverride] lets a caller (e.g. [_sameArtist]) bend
    /// the harvest query away from the genre-keyed default:
    /// pass an artist name to search YouTube by artist rather
    /// than genre.
    ///
    /// Returns a record containing the candidate map (keyed by
    /// track id) and a set of ids that came from YouTube. The
    /// latter is used by some modes to set the
    /// [_ScoredTrack.wasOnline] flag on buffered picks.
    Future<({Map<String, Track> candidates, Set<String> onlineSourcedIds})>
        _gatherOnlineFirstCandidates({
      required Track current,
      required Set<String> exclude,
      required String? operatingGenre,
      String? operatingCountry,
      String? queryOverride,
      bool useLegacyFetcher = true,
      List<Track>? radio,
    }) async {
      final Map<String, Track> candidates = {};
      final Set<String> onlineSourcedIds = {};

      final isOnline = _connectivityProbe() == NetworkAvailability.online;
      if (!isOnline) {
        // ── Offline: local crate only (original behaviour) ──
        final crate = await _crateMiner.mine(excludeIds: exclude);
        for (final t in crate) {
          if (exclude.contains(t.id)) continue;
          candidates.putIfAbsent(t.id, () => t);
        }
        return (candidates: candidates, onlineSourcedIds: onlineSourcedIds);
      }

      // ── Online: YouTube search gets 100% ──
      // 1. Drain the pre-warmed background pool (non-blocking).
      if (operatingGenre != null && _harvestService != null) {
        final harvested = _harvestService!.drain(operatingGenre, count: 8);
        for (final t in _filterSearchResults(harvested)) {
          if (exclude.contains(t.id)) continue;
          if (candidates.putIfAbsent(t.id, () => t) == t) {
            onlineSourcedIds.add(t.id);
          }
        }
        // 2. Pool empty → inline fetch (8s timeout) so the first
        //    resolveNext after a mode switch / fresh install still
        //    gets real YouTube results.
        if (candidates.isEmpty) {
          try {
            final inline = await _harvestService!.inlineFetch(
              operatingGenre,
              queryOverride: queryOverride ??
                  (operatingCountry != null
                      ? '$operatingGenre $operatingCountry'
                      : null),
            );
            for (final t in _filterSearchResults(inline)) {
              if (exclude.contains(t.id)) continue;
              if (candidates.putIfAbsent(t.id, () => t) == t) {
                onlineSourcedIds.add(t.id);
              }
            }
          } catch (e) {
            AppLogger.log('Ignored error at auto_dj_routing_service:840: $e', name: 'Ignored');
          }
        }
      }

      // 3. Legacy online fetcher (getUpNexts). Some modes use this
      //    to gather "related tracks" for the current track. This is
      //    ALSO a YouTube query, so it stays in the online path.
      if (useLegacyFetcher) {
        final fetcher = _onlineFetcher;
        if (fetcher != null) {
          try {
            final online = radio ?? await fetcher(current);
            if (online != null && online.isNotEmpty) {
              for (final t in _filterSearchResults(online)) {
                if (exclude.contains(t.id)) continue;
                if (candidates.putIfAbsent(t.id, () => t) == t) {
                  onlineSourcedIds.add(t.id);
                }
              }
            }
          } catch (e) {
            AppLogger.log(
              'Online fetcher failed: $e',
              name: _logTag,
            );
          }
        }
      }

      // YouTube gave nothing (search blocked, rate-limited or no match):
      // fall back to the user's own library rather than stopping playback.
      if (candidates.isEmpty) {
        AppLogger.log(
          'Online sources returned nothing; falling back to the library.',
          name: _logTag,
        );
        final crate = await _crateMiner.mine(excludeIds: exclude);
        for (final t in crate) {
          if (exclude.contains(t.id)) continue;
          candidates.putIfAbsent(t.id, () => t);
        }
      }

      return (candidates: candidates, onlineSourcedIds: onlineSourcedIds);
    }
  
    /// Matrix-weighting multiplier for the scoring formula.
  /// Artists in the 618 matrix get 68% weight; non-matrix
  /// artists get 32%. Applied as a multiplicative score boost
  /// so that matrix artists dominate top-N selection proportionally.
  double _matrixWeight(String? author) {
    return _isInMatrix(author) ? 2.125 : 1.0; // 68/32 ratio ≈ 2.125
  }

  /// Increments [_cachedHistoryCount] by one. Called by
  /// [PlayerProvider] immediately after
  /// `DJHistoryLedger.logTrack(...)` resolves successfully —
  /// i.e. inside the successful completion closure of the
  /// only production write path to `dj_listening_history`.
  /// Kept as a tiny method (one-liner plus log) so the
  /// call site reads as a single intent statement.
void notifyHistoryRowCommitted() {
      _cachedHistoryCount += 1;
      AppLogger.log(
        '[SmartDJFusion] History row committed; '
        '_cachedHistoryCount=$_cachedHistoryCount',
        name: _logTag,
      );
    }

    /// Public read of the locked session-anchor genre. Exposed so
    /// the [PlayerProvider] can warm the [TrackHarvestService] for
    /// the operating genre right after a manual play (the harvester
    /// is keyed by genre — a null genre makes its `_tick` loop a
    /// no-op, which is the cold-start deadlock we're fixing).
    String? get sessionAnchorGenre => _sessionAnchorGenre;

    /// Public read of the locked session-anchor country.
    String? get sessionAnchorCountry => _sessionAnchorCountry;

    /// Public read of the locked session-anchor sub-genres.
    List<String> get sessionAnchorSubGenres =>
        List<String>.unmodifiable(_sessionAnchorSubGenres);

  /// Loophole-fix: locks the session anchor — the ONLY source of
  /// truth for the operating genre/country during AutoDJ.
  /// Auto-queued tracks can no longer overwrite this; only a fresh
  /// manual play (or AutoDJ arming with an existing track) locks a
  /// new anchor.
  ///
  /// When provided, [genre]/[subGenres]/[country] override whatever
  /// the engine can infer from [track] — this is used by
  /// [PlayerProvider] when the user manually fills the enrichment
  /// modal for a non-matrix artist.
void lockSessionAnchor(
      Track track, {
      String? genre,
      List<String>? subGenres,
      String? country,
    }) {
      _sessionAnchorArtist = _authorKey(track.author);

      String? anchorGenre = genre ?? track.genre;
      String? anchorCountry = country ?? track.country;
      List<String> anchorSubGenres = subGenres ?? const <String>[];

      // Derive genre + subGenres + country from the ARTIST MATRIX
      // when the track itself carries no usable genre. YouTube
      // Music tracks expose the author channel (e.g. "KiDi -
      // Topic") but never a genre tag — the curated matrix is
      // the canonical source of genre/country for these tracks.
      // Without this lookup, `_sessionAnchorGenre` would be null
      // and Smart DJ / Same Genre / Similar Songs would all
      // short-circuit to "Seed has no usable genre →
      // ShuffleLibrary → empty crate → null queue".
      if (_genreEnrichment != null &&
          (subGenres == null || _isUnknownGenre(anchorGenre) || anchorCountry == null)) {
        final enricher = _genreEnrichment!;
        final matrixPick = enricher.readMatrixFor(track);
        if (matrixPick != null) {
          // Authoritative matrix lookup: if no explicit `genre`
          // override was passed, use the matrix's full genre set
          // (primary + subGenres) and country. We also backfill
          // `subGenres` when the caller didn't supply them — even
          // when the track's own genre tag is already known,
          // because a YouTube-Music track's genre field is a
          // single string and doesn't carry the artist's full
          // multi-genre fingerprint.
          if (_isUnknownGenre(anchorGenre)) {
            anchorGenre = matrixPick.genre;
          }
          if (subGenres == null && matrixPick.allGenres.length > 1) {
            anchorSubGenres = matrixPick.allGenres.sublist(1);
          }
          if (anchorCountry == null) {
            anchorCountry = matrixPick.country;
          }
          AppLogger.log(
            '[SessionAnchor] Matrix derived genre="$anchorGenre" '
            'country=$anchorCountry for artist '
            '"${track.author ?? "?"}" '
            '(matrix sub-genres: ${anchorSubGenres.length})',
            name: _logTag,
          );
        } else {
          final key = _authorKey(track.author);
          final isInMatrix = key != null && enricher.containsArtist(key);
          AppLogger.log(
            '[SessionAnchor] Matrix MISS for author="${track.author}" '
            'key=$key isInMatrix=$isInMatrix '
            'matrixSize=${enricher.matrixSize} '
            'subGenres=${matrixPick?.allGenres.length ?? 0}',
            name: _logTag,
          );
        }
      }

      _sessionAnchorGenre = anchorGenre;
      _sessionAnchorCountry = anchorCountry;
      _sessionAnchorSubGenres = anchorSubGenres;

      // Bump the buffer generation token so any stale buffered
      // candidates from the previous anchor are rejected on pop.
      _bufferGeneration++;

      _lockAnchoredDj(track, anchorGenre, anchorSubGenres, anchorCountry);

      AppLogger.log(
        '[SessionAnchor] Locked: artist=${_sessionAnchorArtist ?? "?"} '
        'genre=${_sessionAnchorGenre ?? "?"} '
        'country=${_sessionAnchorCountry ?? "?"} '
        'subGenres=${_sessionAnchorSubGenres.length} '
        '(gen=$_bufferGeneration)',
        name: _logTag,
      );
    }

  /// [artist]'s genre was just learned. When the session is about them and
  /// had no genre, or they were asked about, it gets its genre and country
  /// now. Returns whether it changed.
  bool applyArtistLookup(String artist) {
    final anchor = _dj.anchor;
    if (anchor == null) return false;
    final key = artistKey(artist);
    if (artistKey(anchor.track.author) != key &&
        artistKey(leadArtist(anchor.track.author)) != key) {
      return false;
    }
    final known = _genreEnrichment?.readMatrixFor(anchor.track);
    if (known == null || known.genre == _sessionAnchorGenre) return false;
    lockSessionAnchor(anchor.track);
    return true;
  }

  /// Whether [t] still belongs in the session under [mode]. Songs by artists
  /// nobody has filed are given the benefit of the doubt.
  Future<bool> fitsSession(Track t, AutoDJMode mode) async {
    final anchor = _dj.anchor;
    if (anchor == null || anchor.genres.isEmpty) return true;
    if (_circle.ids.contains(t.id)) return true;
    if (mode == AutoDJMode.shuffleLibrary || mode == AutoDJMode.sameArtist) {
      return true;
    }
    final p = (await _profilesFor([t]))[AnchoredDj.leadArtist(t.author)] ??
        DjProfile.unknown;
    if (mode == AutoDJMode.countryTour) {
      return anchor.country == null || p.country == null || p.country == anchor.country;
    }
    if (!p.isKnown || mode == AutoDJMode.timeTravel) return true;
    return _bestGraphProximity(anchor.genres, p.genres) >=
        AnchoredDj.minGenre(AutoDJMode.similarSongs);
  }

  /// Disarms the session anchor and clears all session-scoped
  /// rotation counters. Called when AutoDJ is toggled off.
  void clearSessionAnchor() {
    _harvestService?.stop();
    _sessionAnchorArtist = null;
    _sessionAnchorGenre = null;
    _sessionAnchorCountry = null;
    _sessionAnchorSubGenres = const <String>[];
    _resetSessionRotations();
    _dj.anchor = null;
    _dj.reset();
    _djPicked.clear();
    _validatedBuffer.clear();
    _bufferGeneration++;
    AppLogger.log('[SessionAnchor] Cleared.', name: _logTag);
  }

  /// Invalidates the pre-validated buffer by bumping the
  /// generation token and clearing any buffered picks. Called
  /// by [QueueManager.setCurrentModes] whenever the user
  /// switches the base / smart mode so previously-scored
  /// candidates (which were tuned to the prior mode's
  /// scoring shape) do not leak into the new mode's first
  /// `resolveNext` call. Cheap, idempotent, and safe to call
  /// even when the buffer is already empty.
  void bumpBufferGeneration() {
    _bufferGeneration++;
    _validatedBuffer.clear();
    AppLogger.log(
      '[Buffer] Generation bumped to $_bufferGeneration; '
      'validated buffer cleared (${_validatedBuffer.length} stale entries dropped).',
      name: _logTag,
    );
  }

  /// Returns true when a session anchor is currently active.
  bool get hasSessionAnchor =>
      _sessionAnchorGenre != null && _sessionAnchorGenre!.isNotEmpty;

  /// The current Liked-Song bias weight β, computed via the
  /// spec's linear decay:
  ///
  ///   β = max(0.0, 0.6 * (1.0 - H / 150))
  ///
  /// At H = 0 the engine runs at 60% Liked / 40% Live. At
  /// H ≥ 150 the bias collapses to 0 and the engine runs
  /// in pure-Markov mode.
  double get likedAffinityWeight {
    final h = _cachedHistoryCount;
    if (h >= _likedBiasWindow) return 0.0;
    final raw = _likedBiasPeak * (1.0 - h / _likedBiasWindow);
    return raw < 0.0 ? 0.0 : raw;
  }

  /// Exposed for tests / telemetry.
  int get cachedHistoryCount => _cachedHistoryCount;
  List<String> get topLikedArtists => _topLikedArtists;
  List<String> get topLikedGenres => _topLikedGenres;

  /// The most-recently re-anchored seed track. Surfaced for telemetry
  /// and the routing post-mortem log; the per-mode strategies still
  /// receive the seed via the `current` parameter on every
  /// [resolveNext] call (the seed is implicit in the playback flow),
  /// so this field is observational only.
  Track? _currentSeed;
  Track? get currentSeed => _currentSeed;

  /// Convenience getter mirroring the spec's
  /// `autoDjService.currentSeedArtist` field. Returns the seed's
  /// `author` (the YouTube Music / YouTube "artist" field on
  /// [Track]) so callers don't have to peel the seed open.
  String? get currentSeedArtist => _currentSeed?.author;

  /// Re-anchors the active seed parameters to [newTrack]. Called by
  /// [QueueManager.updateActiveSeedProfile] when the user manually
  /// loads a new track via a tile tap, context menu, search
  /// selection, or playlist open while Auto DJ is armed.
  ///
  /// The re-anchor:
  ///
  ///   * Records [newTrack] as the new seed for telemetry.
  ///   * Locks the session anchor to it. The queue starts filling before
  ///     the song plays, so waiting for playback to lock it would pick
  ///     those songs for the previous session.
  ///   * Logs the artist / genre fingerprint of the new seed so the
  ///     routing post-mortem makes it clear which manual swap
  ///     triggered the next batch of recommendations.
  ///
  /// The per-mode dedupe state (the Shuffle Library rolling window,
  /// the recent-session id set held on [QueueManager]) is left
  /// untouched on purpose — the user's intent is "keep the same DJ
  /// session running but pivot the seed", not "start a fresh
  /// session". The next 15-second-lookahead trigger will pass the
  /// new seed into [resolveNext] via the `current` parameter, at
  /// which point every active strategy parses the fresh artist /
  /// genre keys (e.g. *Kwesi Arthur* parameters for Same Artist)
  /// and continues uninterrupted music generation.
  void updateActiveSeedProfile(Track newTrack) {
    _currentSeed = newTrack;
    AppLogger.log(
      '[AutoDJAnchor] Re-anchored seed profile: track="${newTrack.title}" '
      'artist=${newTrack.author ?? 'Unknown'} '
      'genre=${newTrack.genre ?? 'Unknown'}',
      name: _logTag,
    );
    lockSessionAnchor(newTrack);
  }

  /// Public entry point. Routes the request through the per-mode
  /// strategy and returns the chosen track (or null).
  ///
  /// [recentIds] is the spec's "runtime session memory array
  /// tracking recently played song IDs" — every mode is required
  /// to consult it and never return a track whose id is in the
  /// set. Pass the union of the currently-playing track id and any
  /// session-recently-played ids.
  ///
  /// [history] is the same-genre artist's "3-track extended memory
  /// artist-penalization matrix" feed: the most-recently-played
  /// [Track] objects in chronological order (index 0 is the
  /// immediate last track). Modes other than Same-Genre ignore
  /// the parameter. Callers MUST pass an immutable list (the
  /// routing service does not mutate it).
  ///
  /// With [mix] (Smart DJ on), the song that mixes best out of [current] is
  /// taken from the few best the mode accepts.
  Future<Track?> resolveNext({
    required Track current,
    required AutoDJMode mode,
    bool mix = false,
    required Set<String> recentIds,
    List<Track> history = const <Track>[],
  }) async {
    _mix = mix;
    final exclude = <String>{...recentIds, current.id};
    AppLogger.log(
      'resolveNext mode=${mode.name} mix=$mix current=${current.id} '
      'exclude.size=${exclude.length} history.size=${history.length}',
      name: _logTag,
    );

// Bugfix: Guard against cold-boot dummy tracking requests.
      // The placeholder seed is unconditionally dropped ONLY when it
      // carries no usable genre/country anchor — i.e. the boot
      // path didn't seed any matrix taste. When the caller has
      // attached a real matrix-derived genre via `lockSessionAnchor`
      // or set `genre` on the seed itself, we let the normal flow
      // proceed so the harvester and crate-miner can actually find
      // candidates.
      if (current.id == '__cold_start_seed__' &&
          _sessionAnchorGenre == null &&
          _isUnknownGenre(current.genre)) {
        AppLogger.log(
          '[AutoDJEngine] Empty dummy seed; no anchor locked. Returning null.',
          name: _logTag,
        );
        return null;
      }

    // 🌍 SPIDER WEB MATRIX: Push played artist to the cooldown queue
    final currentArtist = current.author?.trim().toLowerCase();
    if (currentArtist != null && currentArtist.isNotEmpty) {
      // Newest artist goes first, so position 0 is the one that just played.
      _playedArtistsHistory.remove(currentArtist);
      _playedArtistsHistory.addFirst(currentArtist);
      while (_playedArtistsHistory.length > _artistCooldownLimit) {
        _playedArtistsHistory.removeLast();
      }
    }

    // 🌍 SPIDER WEB MATRIX: Roll a 20% mutation chance to bypass country locks
    final double mutationRoll = _random.nextDouble();
    final bool bypassCountryLock = mutationRoll < 0.20; // 20% mutation rate

    if (bypassCountryLock) {
      AppLogger.log('[SpiderWeb] Mutation triggered! Bypassing regional locks for global exploration.', name: _logTag);
    }

    try {
      AppLogger.log('[AutoDJEngine] resolveNext current track: "${current.title}" year: ${current.year ?? "null"}', name: _logTag);
      switch (mode) {
        case AutoDJMode.off:
          return null;

        case AutoDJMode.shuffleLibrary:
          return _markPick(await _inEra((x) => _shuffleLibrary(current, x), exclude));

        case AutoDJMode.similarSongs:
          return _markPick(await _anchoredPick(AutoDJMode.similarSongs, current, exclude));

        case AutoDJMode.sameGenre:
          return _markPick(await _inEra(
              (x) => _sameGenre(current, x, history, bypassCountryLock), exclude));

        case AutoDJMode.sameArtist:
          return _markPick(await _anchoredPick(AutoDJMode.sameArtist, current, exclude));

        case AutoDJMode.timeTravel:
          return _markPick(await _timeTravel(current, exclude, history, bypassCountryLock));

        case AutoDJMode.countryTour:
          return _markPick(await _inEra(
              (x) => _countryTour(current, x, history, bypassCountryLock), exclude));

        case AutoDJMode.deepCuts:
          return _markPick(await _anchoredPick(AutoDJMode.deepCuts, current, exclude));
        }
    } catch (e, st) {
      AppLogger.log('[AutoDJEngine] Strategy error: $e', name: _logTag);
      return null;
    }
  }


  // ---------------------------------------------------------------------------
  // Per-mode strategies
  // ---------------------------------------------------------------------------

  /// Shuffle Library: forced offline (the spec says "Regardless of
  /// whether the system reports a valid network handshake, this
  /// mode must entirely bypass web discovery engines"). Pulls the
  /// crate, applies the **20-song rolling window dedup** so a
  /// track is never repeated until at least 20 *unique* library
  /// tracks have been processed, and returns the first surviving
  /// candidate.
  ///
  /// The rolling window is held in the service instance so it
  /// survives across the Auto DJ completion loop. Per the spec:
  ///
  ///   * If the local library has < 20 songs, the dedup window
  ///     is sized to the total library count.
  ///   * If the window is exhausted (every candidate has been
  ///     picked), the window is cleared and a fresh set is
  ///     drawn.
  ///   * The window slides: every new pick evicts the oldest
  ///     entry to keep the dedup horizon rolling.
  final List<String> _previousBlockTrackIds = <String>[];
  final List<String> _currentBlockTrackIds = <String>[];

  void _generateNextBlock(List<String> allIds) {
    final totalLibraryCount = allIds.length;
    final targetSize = totalLibraryCount < 20 ? totalLibraryCount : 20;

    final rawCandidates = List<String>.from(allIds);
    rawCandidates.removeWhere((id) => _previousBlockTrackIds.contains(id));

    if (rawCandidates.isEmpty && allIds.isNotEmpty) {
      _previousBlockTrackIds.clear();
      rawCandidates.addAll(allIds);
    }

    rawCandidates.shuffle(_random);

    _previousBlockTrackIds.clear();
    _previousBlockTrackIds.addAll(_currentBlockTrackIds);

    _currentBlockTrackIds.clear();
    _currentBlockTrackIds.addAll(rawCandidates.take(targetSize));
  }

  bool _artistMatches(String? candidateArtist, String seedArtist) {
    if (candidateArtist == null) return false;
    final candidateLower = candidateArtist.toLowerCase();
    final seedLower = seedArtist.toLowerCase();
    if (candidateLower == seedLower) return true;

    final separators = RegExp(r'\b(feat\.?|ft\.?|&|,|and|with)\b', caseSensitive: false);
    final parts = candidateLower.split(separators);
    for (var part in parts) {
      if (part.trim() == seedLower) return true;
    }
    return false;
  }

  Future<Track?> _shuffleLibrary(Track current, Set<String> exclude) async {
    final rawCrate = await _crateMiner.mine();
    if (rawCrate.isEmpty) {
      AppLogger.log('Shuffle Library: crate is empty.', name: _logTag);
      return null;
    }

    // Apply the "Suggest Less" gate here too so disliked tracks
    // and blocked artists don't slip in through Shuffle Library
    // (which, unlike the other modes, doesn't route every
    // candidate through [_enrichCandidate]).
    final crate = _filterSuppressed(rawCrate).toList(growable: false);
    if (crate.isEmpty) {
      AppLogger.log(
        'Shuffle Library: everything suppressed by Suggest-Less gate.',
        name: _logTag,
      );
      return null;
    }

    // Spec 2D: apply the active genre filter (if any) to
    // produce a `pool` that drives the rolling-window block.
    // The unfiltered `crate` stays available as the
    // fallback target when the filter is too narrow. The
    // filter is a matrix key (e.g. "Afrobeats"), not a raw
    // MB tag — we run every candidate's raw `genre` through
    // [GenreNormalizationService.normalize] to get a
    // matrix-key-to-matrix-key comparison.
    final pool = _applyShuffleLibraryGenreFilter(crate);
    final isFiltered =
        _shuffleLibraryGenreFilter != null && pool != crate;
    final List<Track> blockSource;
    if (isFiltered) {
      // Inside the filtered branch, both the filter key
      // and the filtered pool are non-null by construction
      // (see `isFiltered = filter != null && pool != crate`
      // above), so we can read them without further guards.
      final filterKey = _shuffleLibraryGenreFilter;
      final filteredPool = pool;
      AppLogger.log(
        'Shuffle Library: filter "$filterKey" matched '
        '${filteredPool.length}/${crate.length} tracks',
        name: _logTag,
      );
      blockSource = filteredPool;
    } else {
      blockSource = crate;
    }
    final allIds = blockSource.map((t) => t.id).toList();

    if (_currentBlockTrackIds.isEmpty) {
      _generateNextBlock(allIds);
      AppLogger.log('Shuffle Library: Generated new block: ${_currentBlockTrackIds.length} tracks', name: _logTag);
    }

    Future<String?> fromBlock() async {
      final ok = allIds.toSet();
      final ids = _currentBlockTrackIds
          .where((id) => !exclude.contains(id) && ok.contains(id))
          .take(_mix ? 5 : 1)
          .toList();
      if (ids.length < 2) return ids.firstOrNull;
      final songs = [
        for (final id in ids) blockSource.firstWhere((t) => t.id == id)
      ];
      return (await _bestToMix(songs, current))?.id ?? ids.first;
    }

    String? pickedId = await fromBlock();

    if (pickedId == null) {
      _generateNextBlock(allIds);
      AppLogger.log('Shuffle Library: Current block exhausted or excluded, regenerated next block: ${_currentBlockTrackIds.length} tracks', name: _logTag);
      pickedId = await fromBlock();
    }

    if (pickedId == null) {
      final fallbackSource = blockSource;
      final fallback = fallbackSource.where((t) => !exclude.contains(t.id)).toList();
      if (fallback.isEmpty) {
        AppLogger.log('Shuffle Library: No fallback tracks available.', name: _logTag);
        return null;
      }
      fallback.shuffle(_random);
      final track = fallback.first;
      AppLogger.log('Shuffle Library: Block selection failed, fell back to random track: ${track.title} (${track.id})', name: _logTag);
      return track;
    }

    _currentBlockTrackIds.remove(pickedId);
    final track = crate.firstWhere((t) => t.id == pickedId);
    AppLogger.log('Shuffle Library: Picked track: ${track.title} (${track.id}), remaining in block: ${_currentBlockTrackIds.length}', name: _logTag);
    return track;
  }

  /// Spec 2D: applies [_shuffleLibraryGenreFilter] (if set)
  /// to [crate], normalising each track's raw `genre`
  /// through [GenreNormalizationService.normalize] and
  /// keeping only tracks whose normalised genre matches the
  /// filter matrix key. Returns the original [crate]
  /// unchanged when:
  ///   * no filter is set (the common case),
  ///   * the filter is set but [GenreNormalizationService]
  ///     was not injected (graceful degradation),
  ///   * the filtered pool would have fewer than
  ///     [_minFilteredPoolSize] matches (silent fallback to
  ///     avoid degenerate single-track shuffle loops).
  ///
  /// The returned reference is either `crate` (no
  /// filtering happened) or a new `List<Track>` (filter
  /// applied). The caller checks reference identity to
  /// detect the filtered case for logging.
  List<Track> _applyShuffleLibraryGenreFilter(List<Track> crate) {
    final filter = _shuffleLibraryGenreFilter;
    if (filter == null) return crate;
    final normalizer = _genreNormalization;
    if (normalizer == null) {
      AppLogger.warning(
        '[ShuffleLibraryFilter] Filter "$filter" requested but no '
        'GenreNormalizationService injected; falling back to '
        'unfiltered pool.',
        name: _logTag,
      );
      return crate;
    }
    final filtered = <Track>[];
    for (final track in crate) {
      final raw = track.genre;
      if (raw == null || raw.isEmpty) continue;
      final canonical = normalizer.normalize(raw);
      if (canonical == filter) {
        filtered.add(track);
      }
    }
    if (filtered.length < _minFilteredPoolSize) {
      AppLogger.warning(
        '[ShuffleLibraryFilter] Filter "$filter" matched '
        '${filtered.length} tracks (< $_minFilteredPoolSize); '
        'silent fallback to unfiltered pool.',
        name: _logTag,
      );
      return crate;
    }
    return filtered;
  }

  // ---------------------------------------------------------------------------
  // Anchored modes: Similar, Same artist, Deep cuts
  // ---------------------------------------------------------------------------

  /// Runs a mode's own picker, passing over songs from another era than
  /// the session's anchor (older acts after a current one).
  Future<Track?> _inEra(
      Future<Track?> Function(Set<String> exclude) pickWith, Set<String> exclude) async {
    final anchor = _dj.anchor;
    if (anchor == null) return pickWith(exclude);
    final skip = {...exclude};
    for (var i = 0; i < 5; i++) {
      final t = await pickWith(skip);
      if (t == null) return null;
      if (anchor.year != null) {
        // Asked for together now, so the next picks don't wait one by one.
        for (final b in _validatedBuffer) {
          unawaited(_yearOf(b.track));
        }
      }
      final profile =
          (await _profilesFor([t]))[AnchoredDj.leadArtist(t.author)] ?? DjProfile.unknown;
      if (!AnchoredDj.outOfEra(
          anchorGenres: anchor.genres,
          anchorYear: anchor.year,
          genres: profile.genres,
          year: anchor.year == null ? t.year : await _yearOf(t))) {
        return t;
      }
      AppLogger.log('[AnchoredDJ] skipped "${t.title}" by ${t.author}: another era',
          name: _logTag);
      skip.add(t.id);
    }
    return null;
  }

  Track? _markPick(Track? pick) {
    if (pick != null) {
      _djPicked.add(pick.id);
      while (_djPicked.length > 500) {
        _djPicked.remove(_djPicked.first);
      }
    }
    return pick;
  }

  double _bestGraphProximity(List<String> a, List<String> b) {
    var best = 0.0;
    for (final x in a) {
      for (final y in b) {
        best = max(best, _graph.getTransitiveProximity(x, y));
      }
    }
    return best;
  }

  /// Builds the anchored DJ's session around [track]: its artist's genres
  /// and country, its year, and (when measured) its tempo and energy.
  void _lockAnchoredDj(
    Track track,
    String? genre,
    List<String> subGenres,
    String? country,
  ) {
    final genres = <String>[
      if (!_isUnknownGenre(genre)) genre!,
      ...subGenres.where((g) => !_isUnknownGenre(g)),
    ];
    if (genres.isEmpty) {
      final pick = _genreEnrichment?.readMatrixFor(track);
      if (pick != null) genres.addAll(pick.allGenres);
      country ??= pick?.country;
    }
    final changed = _dj.anchor?.track.id != track.id;
    _dj.lockAnchor(DjAnchor(
      track: track,
      genres: genres.toSet().toList(),
      country: country?.toUpperCase(),
      year: track.year,
      nearby: genres.isEmpty || country == null ? nearbyHint(track) : null,
    ));
    if (changed) {
      _radioSeedId = null;
      _radioPool = const <Track>[];
      _circleSeedId = null;
      _circleAsked = null;
      _circle = _Circle.none;
      _circleRadios.clear();
    }
    final resolver = _featuresResolver;
    if (resolver != null) {
      unawaited(resolver(track.id).then((f) {
        final a = _dj.anchor;
        if (f != null && a != null && a.track.id == track.id) {
          _dj.lockAnchor(a.copyWith(features: f));
        }
      }).catchError((Object _) {}));
    }
  }

  /// The genres of [track]'s lead artist, most typical first. Empty when
  /// nobody has filed the artist.
  Future<List<String>> genresOf(Track track) async =>
      (await _profilesFor([track])).values.firstOrNull?.genres ?? const [];

  /// Genres and country of each lead artist in [tracks], from the matrix
  /// first and the enrichment cache after.
  Future<Map<String, DjProfile>> _profilesFor(Iterable<Track> tracks) async {
    final out = <String, DjProfile>{};
    for (final t in tracks) {
      final key = AnchoredDj.leadArtist(t.author);
      if (key.isEmpty || out.containsKey(key)) continue;
      final enricher = _genreEnrichment;
      final matrix = enricher?.readMatrixFor(t);
      if (matrix != null) {
        out[key] = DjProfile(matrix.allGenres, matrix.country?.toUpperCase());
        continue;
      }
      var genres = <String>[];
      String? country = t.country;
      if (enricher != null) {
        genres = List<String>.from(await enricher.readNormalized(t));
        country ??= await enricher.resolveCountry(t);
      }
      if (genres.isEmpty && !_isUnknownGenre(t.genre)) {
        genres = <String>[_genreNormalization?.normalize(t.genre) ?? t.genre!];
      }
      out[key] = DjProfile(genres, country?.toUpperCase());
    }
    return out;
  }

  Future<Map<String, DjFeatures>> _featuresFor(Iterable<Track> tracks) async {
    final resolver = _featuresResolver;
    final out = <String, DjFeatures>{};
    if (resolver == null) return out;
    for (final t in tracks) {
      if (out.containsKey(t.id)) continue;
      try {
        final f = await resolver(t.id);
        if (f != null) out[t.id] = f;
      } catch (_) {
        // Unmeasured songs are scored without tempo and energy.
      }
    }
    return out;
  }

  Future<List<Track>> _radioOf(Track t) async {
    final fetcher = _onlineFetcher;
    if (fetcher == null || t.id.startsWith('__')) return const <Track>[];
    try {
      return (await fetcher(t))?.where((x) => x.id != t.id).toList() ?? const <Track>[];
    } catch (e) {
      AppLogger.log('[AnchoredDJ] Radio for ${t.id} failed: $e', name: _logTag);
      return const <Track>[];
    }
  }

  /// The anchor's radio, fetched once per anchor.
  Future<List<Track>> _anchorRadio(Track anchor) async {
    if (_radioSeedId == anchor.id && _radioPool.isNotEmpty) return _radioPool;
    final r = await _radioOf(anchor);
    if (r.isNotEmpty) {
      _radioPool = r;
      _radioSeedId = anchor.id;
    }
    return r;
  }

  /// Songs found by searching the anchor's lead artist, fetched once per anchor.
  Future<List<Track>> _artistSongs(Track anchor) async {
    final lead = leadArtist(anchor.author);
    if (lead.isEmpty) return const <Track>[];
    if (_artistSongsSeed == lead && _artistSongsPool.isNotEmpty) return _artistSongsPool;
    final harvest = _harvestService;
    if (harvest == null) return const <Track>[];
    final songs = await harvest.inlineFetch(lead, queryOverride: lead);
    if (songs.isNotEmpty) {
      _artistSongsSeed = lead;
      _artistSongsPool = songs;
    }
    return songs;
  }

  /// The circle of [anchor]'s artist, or none when [radio] is good as it is:
  /// for a song it hardly knows, YouTube answers with the hits of the day.
  Future<_Circle> _circleOf(Track anchor, List<Track> radio) async {
    // With searches that failed, it is looked for again after a while. Those
    // that were answered aren't repeated.
    final again = !_circle.complete &&
        DateTime.now().difference(_circleAskedAt) > const Duration(seconds: 30);
    if (_circleSeedId != anchor.id || again) {
      if (_circleSeedId != anchor.id) _partnerSongs.clear();
      _circleSeedId = anchor.id;
      _circleAsked = _findCircle(anchor, radio).catchError((Object e) {
        AppLogger.log('[AnchoredDJ] No circle for ${anchor.author}: $e', name: _logTag);
        return _Circle(const [], DjProfile.unknown, complete: false);
      }).whenComplete(() => _circleAskedAt = DateTime.now());
    }
    final found = await (_circleAsked ?? Future.value(_Circle.none));
    if (_circleSeedId == anchor.id) _circle = found;
    return found;
  }

  /// A search for [name]'s songs, tried twice: on a slow connection many
  /// don't get through the first time. Null when neither did.
  Future<List<Track>?> _searchFor(String name, TrackHarvestService harvest) =>
      _once(_partnerSongs, name, () async {
        Future<List<Track>> ask() async {
          final found =
              await harvest.searchTracksByGenre(name).timeout(const Duration(seconds: 12));
          // The app's search answers nothing when it failed; YouTube itself
          // always finds something for a name.
          if (found.isEmpty) throw Exception('no answer for $name');
          return found;
        }

        try {
          return await ask();
        } catch (_) {
          return ask();
        }
      });

  DjProfile _profileOfName(String name) {
    final known = _genreEnrichment
        ?.readMatrixFor(Track(id: '', title: '', author: name, source: TrackSource.youtube));
    return known == null
        ? DjProfile.unknown
        : DjProfile(known.allGenres, known.country?.toUpperCase());
  }

  Future<_Circle> _findCircle(Track anchor, List<Track> radio) async {
    final harvest = _harvestService;
    final lead = AnchoredDj.leadArtist(anchor.author);
    if (harvest == null || lead.isEmpty) return _Circle.none;
    if (radio.any((t) => AnchoredDj.everyoneOn(t).contains(lead))) return _Circle.none;

    final catalogue = songsBy?.call(lead, title: AnchoredDj.songKey(anchor).split('|').first);
    final (own, listed) = await (
      _searchFor(lead, harvest),
      (catalogue ?? Future.value(const <({String title, String artist})>[]))
          .catchError((Object _) => const <({String title, String artist})>[]),
    ).wait;
    final theirs = [
      for (final t in own ?? const <Track>[])
        if (AnchoredDj.everyoneOn(t).contains(lead)) t,
    ];
    final songs = <String, Set<String>>{}; // of each partner, by title
    for (final t in [
      anchor,
      ...theirs,
      for (final s in listed)
        Track(id: '', title: s.title, author: s.artist, source: TrackSource.youtube),
    ]) {
      for (final name in AnchoredDj.everyoneOn(t)) {
        if (name != lead) (songs[name] ??= {}).add(AnchoredDj.songKey(t));
      }
    }
    if (songs.isEmpty) return _Circle(const [], DjProfile.unknown, complete: own != null);
    final profiles = {for (final n in songs.keys) n: _profileOfName(n)};
    final countries = <String, int>{};
    for (final p in profiles.values) {
      if (p.country case final c?) countries[c] = (countries[c] ?? 0) + 1;
    }
    // Their country is known by the people they record with.
    final country = _dj.anchor?.country ??
        (countries.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
            .firstOrNull
            ?.key;
    int weight(String n) => songs[n]!.length + (profiles[n]!.isKnown ? 2 : 0);
    final partners = songs.keys.toList()..sort((a, b) => weight(b).compareTo(weight(a)));

    var complete = own != null;
    final found = await Future.wait(partners.take(_circleSize).map((name) async {
      final answer = await _searchFor(name, harvest);
      if (answer == null) complete = false;
      final by = [
        for (final t in answer ?? const <Track>[])
          if (AnchoredDj.everyoneOn(t).contains(name) && !AnchoredDj.isJunk(t, anchor)) t,
      ];
      if (profiles[name]!.isKnown) return by;
      // Someone else may have the name. It is them when they also record
      // with another of the circle, or with people of that country.
      final others = {for (final t in by) ...AnchoredDj.everyoneOn(t)}..remove(name);
      final same = others.any((o) =>
          o == lead ||
          songs.containsKey(o) ||
          country != null && _profileOfName(o).country == country);
      return same ? by : const <Track>[];
    }));
    final genres = <String, int>{};
    for (final p in partners.map((n) => profiles[n]!)) {
      if (p.country != country) continue;
      for (final g in p.genres) {
        genres[g] = (genres[g] ?? 0) + 1;
      }
    }
    final common = genres.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final pool = <String, Track>{};
    for (var i = 0; i < _songsPerPartner; i++) {
      for (final by in found) {
        if (i < by.length) pool[by[i].id] ??= by[i];
      }
      if (i < theirs.length) pool[theirs[i].id] ??= theirs[i];
    }
    pool.remove(anchor.id);
    AppLogger.log(
        '[AnchoredDJ] The radio has nothing by ${anchor.author}; '
        '${pool.length} songs by those they record with: ${partners.take(_circleSize).join(", ")}',
        name: _logTag);
    return _Circle(
      pool.values.toList(),
      DjProfile([for (final e in common.take(3)) e.key], country),
      known: [
        for (final (i, name) in partners.take(_circleSize).indexed)
          if (profiles[name]!.isKnown && profiles[name]!.country == country)
            ?found[i].firstOrNull,
      ],
      complete: complete,
    );
  }

  static const int _circleSize = 10;
  static const int _songsPerPartner = 5;

  /// Lead artists from the listening history, read once per session.
  Future<Set<String>> _familiar() async {
    final cached = _familiarArtists;
    if (cached != null) return cached;
    final out = <String>{
      ..._topLikedArtists.map(AnchoredDj.leadArtist),
    };
    try {
      final rows = await _historyLedger?.getRecent(limit: 1000) ?? const <DJHistoryEntry>[];
      for (final r in rows) {
        final a = AnchoredDj.leadArtist(r.artistName);
        if (a.isNotEmpty) out.add(a);
      }
    } catch (_) {
      // No history yet: every artist counts as new.
    }
    _familiarArtists = out;
    return out;
  }

  /// Picks the next song for an anchored mode. Candidates come from the
  /// anchor's radio first; if nothing there passes, the previous song's
  /// radio (still held to the anchor's genre and region), then the
  /// background genre pool, and as a last resort more by the anchor's
  /// artist. Returns null rather than play something off-genre.
  Future<Track?> _anchoredPick(
    AutoDJMode mode,
    Track current,
    Set<String> exclude,
  ) async {
    final mix = _mix;
    _dj.registerPlayed(current);
    if (_dj.anchor == null && !current.id.startsWith('__')) {
      lockSessionAnchor(current);
    }
    final anchor = _dj.anchor;
    if (anchor == null) {
      AppLogger.log('[AnchoredDJ] No anchor; nothing to play.', name: _logTag);
      return null;
    }
    final familiar = mode == AutoDJMode.deepCuts ? await _familiar() : const <String>{};

    Future<Track?> choose(List<Track> pool, List<String> radioIds,
        {AutoDJMode? as, Set<String> circle = const {}}) async {
      final seen = <String>{};
      final candidates = pool
          .where((t) =>
              seen.add(t.id) &&
              !exclude.contains(t.id) &&
              !_globalPlaybackHistory.contains(t.id) &&
              !_isSuppressed(t))
          .toList();
      if (candidates.isEmpty) return null;
      final profiles = await _profilesFor([anchor.track, current, ...candidates]);
      final useMode = as ?? mode;
      final features = mix
          ? await _featuresFor([current, ...candidates])
          : const <String, DjFeatures>{};
      return _dj.pick(
        mode: useMode,
        candidates: candidates,
        previous: current,
        profileOf: (t) => profiles[AnchoredDj.leadArtist(t.author)] ?? DjProfile.unknown,
        featuresOf: (id) => features[id],
        familiarArtists: familiar,
        anchorRadio: radioIds,
        circle: circle,
        mix: mix,
      );
    }

    Track? pick;
    String source = '';
    final online = _connectivityProbe() == NetworkAvailability.online;
    if (!online) {
      final crate = await _crateMiner.mine(excludeIds: exclude);
      pick = await choose(crate, const <String>[]);
      source = 'library';
      if (pick == null && mode != AutoDJMode.sameArtist) {
        pick = await choose(crate, const <String>[], as: AutoDJMode.sameArtist);
        source = 'library, same artist';
      }
    } else {
      final radio = await _anchorRadio(anchor.track);
      var radioIds = radio.map((t) => t.id).toList();
      if (mode == AutoDJMode.sameArtist) {
        pick = await choose([...await _artistSongs(anchor.track), ...radio], radioIds);
        source = 'artist search';
      } else {
        final circle = await _circleOf(anchor.track, radio);
        // Once that circle is known, other songs must be from its country.
        List<Track> nearHome(List<Track> songs) => circle.profile.country == null
            ? songs
            : [
                for (final t in songs)
                  if (_profileOfName(AnchoredDj.leadArtist(t.author)).country ==
                      circle.profile.country)
                    t,
              ];
        if (circle.songs.isNotEmpty) {
          // This radio says nothing about the song: neither its genre nor
          // which unknown artists belong with it.
          radioIds = const <String>[];
          final a = _dj.anchor;
          if (a != null && a.track.id == anchor.track.id) {
            _dj.anchor = a.copyWith(
              genres: a.genres.isEmpty ? circle.profile.genres : null,
              country: a.country ?? circle.profile.country,
            );
          }
          pick = await choose(circle.songs, radioIds, circle: circle.ids);
          source = 'the artist\'s circle';
          // Then what else is heard around them, from the same country.
          for (final t in circle.known.take(3)) {
            if (pick != null) break;
            final around = await (_circleRadios[t.id] ??= _radioOf(t));
            pick = await choose(nearHome(around), radioIds);
            source = 'the radio of ${t.author}';
          }
        }
        if (pick == null) {
          pick = await choose(nearHome(radio), radioIds);
          source = 'anchor radio';
        }
        if (pick == null && current.id != anchor.track.id) {
          pick = await choose(nearHome(await _radioOf(current)), radioIds);
          source = 'previous radio';
        }
        // An unknown artist's session may have got its genres just now.
        final genres = (_dj.anchor ?? anchor).genres;
        if (pick == null && genres.isNotEmpty) {
          if (anchor.genres.isEmpty) {
            await _harvestService?.forceWarmUp(genres.first, country: _dj.anchor?.country);
          }
          final pool = _filterSearchResults(
              _harvestService?.drain(genres.first, count: 12) ?? const <Track>[]);
          pick = await choose(pool, radioIds);
          source = 'genre pool';
        }
        if (pick == null) {
          pick = await choose(await _artistSongs(anchor.track), radioIds, as: AutoDJMode.sameArtist);
          source = 'anchor artist';
        }
      }
    }

    if (pick == null && online) {
      // Nothing online fits (or YouTube gave nothing): try the library,
      // held to the same genre and region limits.
      final crate = await _crateMiner.mine(excludeIds: exclude);
      pick = await choose(crate, const <String>[]);
      source = 'library';
      if (pick == null && mode != AutoDJMode.sameArtist) {
        pick = await choose(crate, const <String>[], as: AutoDJMode.sameArtist);
        source = 'library, same artist';
      }
    }

    if (pick == null) {
      AppLogger.log(
        '[AnchoredDJ] Nothing fits ${mode.name} around "${anchor.track.title}" '
        'by ${anchor.track.author ?? "?"} (genres=${anchor.genres.take(3).join("/")}, '
        'country=${anchor.country ?? "?"}); adding nothing.',
        name: _logTag,
      );
      return null;
    }
    _dj.registerPlayed(pick);
    registerTrackPlayed(pick.id);
    _bumpSessionPlayCount(pick.author);
    AppLogger.log(
      '[AnchoredDJ] ${mode.name} via $source: "${pick.title}" by ${pick.author} '
      '(anchor "${anchor.track.title}")',
      name: _logTag,
    );
    return pick;
  }

  /// [t]'s year, or its album's (asked for once per album).
  Future<int?> _yearOf(Track t) async {
    if (t.year != null) return t.year;
    final album = t.albumId;
    final resolver = _albumYearResolver;
    if (album == null || resolver == null) return null;
    return _once(_albumYearCache, album, () => resolver(album));
  }

  /// The year of the song a session started from. A song saved without its
  /// album has it looked up first.
  Future<int?> _yearOfAnchor(Track t) async {
    if (t.year != null) return t.year;
    var albumId = t.albumId;
    final finder = _albumFinder;
    if (albumId == null && finder != null) {
      albumId = await _once(_foundAlbums, t.id, () => finder(t));
    }
    return albumId == null ? null : _yearOf(t.copyWith(albumId: albumId));
  }

  /// [ask]'s answer for [key], asked for once. A failure isn't kept, so it
  /// can be asked again.
  Future<T?> _once<T>(
      Map<String, Future<T?>> cache, String key, Future<T?> Function() ask) async {
    final answer = cache[key] ??= ask();
    try {
      return await answer;
    } catch (_) {
      if (identical(cache[key], answer)) cache.remove(key);
      return null;
    }
  }

  /// [songs] with their years, asked for [_yearsAtOnce] at a time. Stops once
  /// [enough] of them pass [fits]; the songs not reached are left out.
  Future<List<Track>> _withYears(
    List<Track> songs, {
    required bool Function(int year) fits,
    required int enough,
  }) async {
    final out = <Track>[];
    for (var i = 0; i < songs.length && out.length < enough; i += _yearsAtOnce) {
      final batch = songs.skip(i).take(_yearsAtOnce).toList();
      final years = await Future.wait(batch.map(_yearOf));
      for (var j = 0; j < batch.length; j++) {
        final year = years[j];
        if (year != null && fits(year)) out.add(batch[j].copyWith(year: year));
      }
    }
    return out;
  }

  static const int _yearsAtOnce = 8;

  /// What a mode plays while it doesn't know the session's genre, country or
  /// year, or finds nothing that fits: the song's own YouTube radio, held to
  /// the limits of Similar Songs. Never the whole library at random.
  ///
  /// When everything that suits has been played, a library song that [fits]
  /// the mode plays again, rather than the music stopping.
  Future<Track?> _radioPick(
    Track current,
    Set<String> exclude, {
    bool Function(Track t, DjProfile p)? fits,
  }) async {
    final pick = await _anchoredPick(AutoDJMode.similarSongs, current, exclude);
    if (pick != null || fits == null) return pick;
    final crate = _filterSuppressed(await _crateMiner.mine(excludeIds: exclude)).toList();
    final profiles = await _profilesFor(crate);
    final again = [
      for (final t in crate)
        if (fits(t, profiles[AnchoredDj.leadArtist(t.author)] ?? DjProfile.unknown)) t,
    ];
    if (again.isEmpty) return null;
    final t = again[_random.nextInt(again.length)];
    registerTrackPlayed(t.id);
    AppLogger.log('Nothing new fits; playing "${t.title}" again.', name: _logTag);
    return t;
  }

  /// Only songs scoring at least this share of the best one may play before
  /// it, whether by chance or because they mix better.
  static const double _closeToBest = 0.8;

  /// Which of the best few in [pool] (best first) to play: a random one, or
  /// with Smart DJ on the one that mixes best out of [current].
  Future<int> _pickIndex(List<_ScoredTrack> pool, Track current) async {
    final least = pool.first.score * _closeToBest;
    final best = pool
        .take(6)
        .where((e) => e.score >= least)
        .map((e) => e.track)
        .toList();
    if (_mix) {
      final pick = await _bestToMix(best, current);
      return pick == null ? 0 : best.indexOf(pick);
    }
    return _random.nextInt(best.length);
  }

  Future<Track?> _bestToMix(List<Track> best, Track current) async {
    final features = await _featuresFor([current, ...best]);
    return AnchoredDj.bestToMix(best,
        previous: current, featuresOf: (id) => features[id]);
  }

  /// The next song already scored for this mode and session that can still
  /// play, or null.
  Future<Track?> _popBuffered(
      Track current, Set<String> exclude, String label) async {
    _validatedBuffer.removeWhere((b) =>
        b.generation != _bufferGeneration ||
        exclude.contains(b.track.id) ||
        _globalPlaybackHistory.contains(b.track.id) ||
        _isRotationBlocked(b.track.author) ||
        _getArtistCooldownPenalty(b.track.author) == 0.0);
    if (_validatedBuffer.isEmpty) return null;
    var next = _validatedBuffer.first;
    if (_mix) {
      final least =
          _validatedBuffer.map((b) => b.score).reduce(max) * _closeToBest;
      final ready = _validatedBuffer.where((b) => b.score >= least).toList();
      final pick =
          await _bestToMix([for (final b in ready) b.track], current);
      if (pick != null) next = ready.firstWhere((b) => b.track.id == pick.id);
    }
    _validatedBuffer.remove(next);
    registerTrackPlayed(next.track.id);
    _bumpSessionPlayCount(next.track.author);
    AppLogger.log(
        '[$label] Buffer pop: ${next.track.title} by ${next.track.author} '
        '(Score: ${next.score.toStringAsFixed(3)})',
        name: _logTag);
    return next.track;
  }

  /// Attempts to resolve a [Track]'s genre + country through the
  /// enrichment service. Returns a copy with enriched fields, or
  /// null if neither genre nor country can be resolved.
  Future<Track?> _enrichCandidate(Track t) async {
    // "Suggest Less" gate: hard-block disliked tracks and any artist
    // the user (or the curator-approved CDN blocklist) has flagged.
    // Checked before enrichment so we never waste a MusicBrainz call
    // on a track that's going to be dropped anyway.
    if (_isSuppressed(t)) {
      return null;
    }
    final enricher = _genreEnrichment;
    Track norm = _normalizeTrackMetadata(t);
    // A radio's songs arrive marked with the genre of the song it was made
    // from, so a filed artist's own genre comes first.
    final filed = enricher?.readMatrixFor(t);
    if (filed != null) {
      norm = norm.copyWith(genre: filed.genre);
    } else if (_isUnknownGenre(norm.genre) && enricher != null) {
      final genres = await enricher.readNormalized(t);
      if (genres.isNotEmpty) {
        norm = norm.copyWith(genre: genres.first);
      }
    }
    // Country resolution
    String? country = norm.country;
    if (country == null && enricher != null) {
      country = await enricher.resolveCountry(t);
      if (country != null) {
        norm = norm.copyWith(country: country);
      }
    }
    return _isUnknownGenre(norm.genre) ? null : norm;
  }

  /// Returns true when [t] should be hard-excluded from AutoDJ
  /// pulls because:
  ///   * the user has disliked this specific track id, or
  ///   * the user (or curator-approved CDN blocklist) has blocked
  ///     this artist (DJ-mix / AI report).
  ///
  /// The disliked-id lookup and blocked-artist lookup are both
  /// cached in memory by [TrackFeedbackService] and
  /// [ContentModerationService] respectively, so this gate is O(1)
  /// on the hot path. When neither service is wired (test rigs or
  /// legacy call sites) the gate is a no-op.
  bool _isSuppressed(Track t) {
    final feedback = _trackFeedback;
    final moderation = _contentModeration;
    if (moderation != null && moderation.isBlocked(t.author)) {
      return true;
    }
    if (feedback != null) {
      final disliked = feedback.cachedDislikedIds;
      if (disliked != null && disliked.contains(t.id)) {
        return true;
      }
      final blockedArtists = feedback.cachedBlockedArtists;
      if (blockedArtists != null) {
        final author = (t.author ?? '').trim().toLowerCase();
        if (author.isNotEmpty && blockedArtists.contains(author)) {
          return true;
        }
      }
    }
    return false;
  }

  /// Iterable wrapper around [_isSuppressed] for batch filtering
  /// (used by [_shuffleLibrary] to strip disliked / blocked
  /// candidates from the crate before the rolling-window block
  /// is generated).
  Iterable<Track> _filterSuppressed(Iterable<Track> tracks) {
    final feedback = _trackFeedback;
    final moderation = _contentModeration;
    if (feedback == null && moderation == null) return tracks;
    return tracks.where((t) => !_isSuppressed(t));
  }

  /// 🌍 HARD REGIONAL LOCK: returns true when [candidateCountry]'s
  /// region differs from [seedCountry]'s region and
  /// [bypassCountryLock] is false (the 80% non-mutation path).
  /// Both country params are ISO 3166-1 alpha-2 codes.
  bool _isRegionLocked({
    required String? seedCountry,
    required String? candidateCountry,
    bool bypassCountryLock = false,
  }) {
    if (bypassCountryLock) return false;
    final cb = _countryBonusService;
    if (cb == null) return false;
    if (seedCountry == null || candidateCountry == null) return false;
    final sNorm = seedCountry.trim().toUpperCase();
    final cNorm = candidateCountry.trim().toUpperCase();
    final seedRegion = cb.regionFor(sNorm);
    final candRegion = cb.regionFor(cNorm);
    if (seedRegion == null || candRegion == null) return false;
    return seedRegion != candRegion;
  }


  /// Genre-artist pivot: looks up the seed artist in the 618
  /// enrichment matrix, finds similar artists (≥2 overlapping
  /// genres, same-country bonus), and searches YouTube Music by
  /// artist name. Returns raw tracks (unscored) for the caller
  /// to merge into its candidate pool.
  Future<List<Track>> _findArtistPivotArtists(
    Track current,
    Track? seed,
    String operatingGenre, {
    Set<String> exclude = const {},
  }) async {
    final String? seedKey = _genreEnrichment != null && seed?.author != null
        ? artistKey(leadArtist(seed!.author!))
        : null;
    if (seedKey == null || _genreEnrichment == null || _harvestService == null) {
      return const [];
    }
    final enricher = _genreEnrichment;
    final harvester = _harvestService;
    final List<String> seedGenres = await enricher.readNormalized(current);
    if (seedGenres.isEmpty) return const [];

    final similar = enricher.findSimilarArtists(
      genres: seedGenres,
      country: seed?.country,
      minGenreOverlap: 2,
      limit: 3,
    );

    for (final artistName in similar) {
      if (artistName == seedKey) continue;
      final artistTracks = await harvester.searchNow(artistName);
      if (artistTracks.isEmpty) continue;
      final filtered = <Track>[];
      for (final candidate in artistTracks) {
        if (exclude.contains(candidate.id)) continue;
        if (_globalPlaybackHistory.contains(candidate.id)) continue;
        if (_isNoiseTrack(candidate)) continue;
        if (_artistMatches(candidate.author, artistName)) {
          filtered.add(candidate);
        }
      }
      if (filtered.isNotEmpty) return filtered;
    }
    return const [];
  }

  Future<Track?> _sameGenre(
    Track current,
    Set<String> exclude,
    List<Track> history,
    bool bypassCountryLock,
  ) async {
    // 1. Buffer: pre-validated first-out. Same pattern as
    //    [_similarSongs]: pop a previously-scored candidate, skip
    //    stale (different generation) entries, skip now-ineligible
    //    entries (excluded / global-deduped / rotation-blocked /
    //    hard-cooled).
    final ready = await _popBuffered(current, exclude, 'SameGenre');
    if (ready != null) return ready;

    // 2. Session anchor: pinned operating genre & country. Same
    //    resolution order as [_similarSongs]: anchor wins, then
    //    enriched-seed, then legacy context.
    Track? seed = await _enrichCandidate(current);
    AppLogger.log('[AutoDJEngine] _sameGenre current year: ${current.year ?? "null"}, seed year: ${seed?.year ?? "null"}', name: _logTag);
    // With a session running, only its anchor says what the genre is: an
    // earlier session's genre, or the last pick's, would let it drift.
    final anchor = _dj.anchor;
    final String? operatingGenre = _sessionAnchorGenre ??
        (anchor != null ? anchor.genres.firstOrNull : seed?.genre);
    final String? operatingCountry = _sessionAnchorCountry ??
        (anchor != null ? anchor.country : seed?.country);

    if (operatingGenre == null) {
      AppLogger.log('[SameGenre] Genre not known yet; following the song\'s radio.', name: _logTag);
      return _radioPick(current, exclude);
    }

    // 3. Lock the rotation set: prefer the user's manually-curated
    //    sub-genres from the enrichment modal; else BFS depth-1 from
    //    the operating genre via the proximity graph (the BFS
    //    returns sorted-by-proximity). Take the top 6–8 genres.
    final List<String> rotationSet;
    if (_sessionAnchorSubGenres.isNotEmpty) {
      rotationSet = List<String>.unmodifiable(_sessionAnchorSubGenres);
    } else {
      final bfs = _graph.searchBreadth(operatingGenre).toList();
      final take = bfs.length < 6 ? bfs.length : 8;
      rotationSet = List<String>.unmodifiable(bfs.take(take));
    }
    final Set<String> rotationSetLookup = rotationSet.toSet();

    // Eager warm-up: pre-warm the harvester for the primary anchor
    // genre so subsequent calls drain a warm pool.
    _harvestService?.onTrackStarted(operatingGenre, country: operatingCountry);

// 4. Gather candidates. Online-first via the harvest service &
      //    online fetcher when online; local crate when offline.
      //    Enrichment is preserved so the rotation-set filter below
      //    can match against the matrix-resolved genre.
      final online = _connectivityProbe() == NetworkAvailability.online;
      final gathered = await _gatherOnlineFirstCandidates(
        current: current,
        exclude: exclude,
        operatingGenre: operatingGenre,
        operatingCountry: operatingCountry,
        // The radio of the song the session started from. Following each
        // pick's own radio wanders off.
        radio: online && anchor != null ? await _anchorRadio(anchor.track) : null,
      );
      final seenIds = <String>{...exclude};
      Future<List<Track>> enrichAll(Iterable<Track> songs) async => [
            for (final t in songs)
              if (!_isNoiseTrack(t) && seenIds.add(t.id))
                if (await _enrichCandidate(t) case final Track e) e,
          ];
      final rawCandidates = await enrichAll(gathered.candidates.values);

    if (rawCandidates.isEmpty) {
      AppLogger.log('[SameGenre] No candidates; following the song\'s radio.', name: _logTag);
      return _radioPick(current, exclude);
    }

    // 5. Score: max proximity over the rotation set. TierA =
    //    non-cooled (penalty == 1.0); TierB = cooled (penalty <
    //    1.0). An artist must be as close to the genre as Similar
    //    Songs asks for.
    final double minProximityGate =
        AnchoredDj.minGenre(AutoDJMode.similarSongs);
    final List<_ScoredTrack> tierA = [];
    final List<_ScoredTrack> tierB = [];
    final countryBonus = _countryBonusService;

    Future<void> score(List<Track> songs) async {
      final profiles = await _profilesFor(songs);
      for (final track in songs) {
        // Regional lock: drop cross-region candidates when mutation is inactive.
        if (_isRegionLocked(
          seedCountry: operatingCountry,
          candidateCountry: track.country,
          bypassCountryLock: bypassCountryLock,
        )) {
          continue;
        }

        final normGenre = track.genre;
        if (_isUnknownGenre(normGenre)) continue;

        // Rotation-cap hard block.
        if (_isRotationBlocked(track.author)) continue;

        // Proximity: take the max over the rotation set. Exact-match
        // on any rotation-set genre (or any sub-genre enriched onto
        // the anchor) short-circuits to 1.0.
        double proximity = 0.0;
        if (rotationSetLookup.contains(normGenre)) {
          proximity = 1.0;
        } else {
          for (final g in rotationSet) {
            final p = _graph.getTransitiveProximity(g, normGenre);
            if (p > proximity) proximity = p;
          }
        }
        if (_sessionAnchorSubGenres.isNotEmpty &&
            normGenre != null &&
            _sessionAnchorSubGenres.contains(normGenre)) {
          proximity = 1.0;
        }
        if (proximity < minProximityGate) continue;

        final aPenalty = _artistDecayPenalty(track, history);
        final cBonus = (bypassCountryLock || countryBonus == null || operatingCountry == null)
            ? 1.0
            : countryBonus.scoreFor(operatingCountry, track.country);
        final cooldownPenalty = _getArtistCooldownPenalty(track.author);
        final matrixWeight = _matrixWeight(track.author);
        final double yBonus = _yearDistanceBonus(seed?.year ?? current.year, track.year);

        final double finalScore =
            proximity * aPenalty * cBonus * cooldownPenalty * matrixWeight * yBonus *
                _genreFit(operatingGenre, track, profiles);
        if (finalScore <= 0.0) continue; // hard-cooled (distance-1) artist

        if (cooldownPenalty < 1.0) {
          tierB.add(_ScoredTrack(track, finalScore));
        } else {
          tierA.add(_ScoredTrack(track, finalScore));
        }
      }
    }

    await score(rawCandidates);
    if (tierA.length < 5 &&
        online &&
        anchor != null &&
        current.id != anchor.track.id) {
      // The first song's radio is used up: go on from the last song's, held
      // to the same genre.
      await score(await enrichAll(_filterSearchResults(await _radioOf(current))));
    }

    // 6. Pivot safety net (same as _similarSongs): both tiers empty
    //    → ask the matrix for similar artists and search YouTube
    //    Music by name. OnlyTier=B classification still applies.
    if (tierA.isEmpty && tierB.isEmpty) {
      final pivotTracks = await _findArtistPivotArtists(
        current,
        seed,
        operatingGenre,
        exclude: exclude,
      );
      for (final t in pivotTracks) {
        if (_isRotationBlocked(t.author)) continue;
        final pivotEnriched = await _enrichCandidate(t);
        if (pivotEnriched == null) continue;
        final normGenre = pivotEnriched.genre;
        if (_isUnknownGenre(normGenre)) continue;
        double proximity = 0.0;
        if (rotationSetLookup.contains(normGenre)) {
          proximity = 1.0;
        } else {
          for (final g in rotationSet) {
            final p = _graph.getTransitiveProximity(g, normGenre);
            if (p > proximity) proximity = p;
          }
        }
        if (_sessionAnchorSubGenres.isNotEmpty &&
            normGenre != null &&
            _sessionAnchorSubGenres.contains(normGenre)) {
          proximity = 1.0;
        }
        if (proximity < minProximityGate) continue;
        final double pivotPenalty = _getArtistCooldownPenalty(pivotEnriched.author);
        final double pivotScore = proximity *
            pivotPenalty *
            _matrixWeight(pivotEnriched.author) *
            _genreFit(operatingGenre, pivotEnriched,
                await _profilesFor([pivotEnriched]));
        if (pivotScore > 0.0) {
          if (pivotPenalty < 1.0) {
            tierB.add(_ScoredTrack(pivotEnriched, pivotScore));
          } else {
            tierA.add(_ScoredTrack(pivotEnriched, pivotScore));
          }
        }
      }
    }

    // 7. Two-tier selection: prefer TierA; mix TierB only when
    //    TierA has < 5 survivors. Same rule as [_similarSongs].
    final List<_ScoredTrack> pickPool;
    if (tierA.length >= 5) {
      pickPool = tierA;
    } else if (tierA.isNotEmpty) {
      pickPool = tierA..addAll(tierB);
    } else if (tierB.isNotEmpty) {
      pickPool = tierB;
    } else {
      AppLogger.log('[SameGenre] Nothing in the genre; following the song\'s radio.', name: _logTag);
      return _radioPick(current, exclude,
          fits: (t, p) =>
              p.isKnown &&
              _bestGraphProximity([operatingGenre], p.genres) >=
                  AnchoredDj.minGenre(AutoDJMode.similarSongs) &&
              !_isRegionLocked(
                  seedCountry: operatingCountry, candidateCountry: p.country));
    }

    pickPool.sort((a, b) => b.score.compareTo(a.score));

    final int pickedIndex = await _pickIndex(pickPool, current);
    final Track selected = pickPool[pickedIndex].track;
      final bool wasOnline =
          _connectivityProbe() == NetworkAvailability.online;

    // 8. Buffer: push remaining top-K for next call (skip the one
    //    we picked). Each entry carries the generation token so a
    //    fresh session anchor / mode switch invalidates stale ones.
    final int gen = _bufferGeneration;
    int pushed = 0;
    for (int i = 0; i < pickPool.length && pushed < _validatedBufferSize; i++) {
      if (i == pickedIndex) continue;
      final entry = pickPool[i];
      if (entry.track.id == selected.id) continue;
      _validatedBuffer.add(_ScoredTrack.withGeneration(
          entry.track, entry.score, gen, wasOnline));
      pushed++;
    }

    registerTrackPlayed(selected.id);
    _bumpSessionPlayCount(selected.author);

    AppLogger.log(
      'Same Genre v2: rotationSet=${rotationSet.length}, tierA=${tierA.length}, tierB=${tierB.length}, buffer=${_validatedBuffer.length} '
      '→ ${selected.title} by ${selected.author} '
      '(Score: ${pickPool[pickedIndex].score.toStringAsFixed(3)})',
      name: _logTag,
    );
    return selected;
  }

  /// How much of [genre] an artist plays: 1 when it is their main genre,
  /// less when it is one of several, least when they play only its relatives.
  /// Keeps a trap session from opening with a rapper who isn't a trap artist.
  static double _genreFit(
      String genre, Track t, Map<String, DjProfile> profiles) {
    final genres =
        profiles[AnchoredDj.leadArtist(t.author)]?.genres ?? const <String>[];
    final own = genres.isEmpty ? [if (t.genre != null) t.genre!] : genres;
    if (own.firstOrNull == genre) return 1.0;
    return own.contains(genre) ? 0.75 : 0.6;
  }

  /// Walks the genre proximity graph in BFS order (already capped
  /// at depth 3 by the underlying graph implementation) and
  /// returns **every** candidate whose `genre` matches any
  /// reachable node, in priority order. The previous BFS
  /// implementation terminated on the first hit; this one
  /// completes a full sweep so the roulette wheel has a rich
  /// pool to draw from.
  ///
  /// Defensive: when [seedGenre] is null, empty, or the literal
  /// "Unknown" placeholder, the seed carries no usable signal
  /// and a BFS anchored on it would walk unrelated genres (or
  /// yield nothing at all if the graph has no entry for the
  /// placeholder). In that case we substitute the most-frequent
  /// valid genre in [candidates] as the BFS origin via
  /// [_extractDominantPoolGenre]. If the pool itself has no
  /// valid genres, graph traversal is meaningless and we return
  /// the raw pool verbatim so the caller's random-fallback can
  /// still pick from it.
  List<Track> _harvestBfsCandidates({
    required String? seedGenre,
    required List<Track> candidates,
  }) {
    // Normalize and clean seed genre first
    final cleanSeed = _genreNormalization?.normalize(seedGenre ?? '') ?? seedGenre;
    
    final hasUsableSeed = cleanSeed != null &&
        cleanSeed.isNotEmpty &&
        cleanSeed.toLowerCase() != 'unknown';
        
    if (!hasUsableSeed) {
      final dominant = _extractDominantPoolGenre(candidates);
      if (dominant == null) {
        AppLogger.log(
          'Same Genre: seed genre unusable (${seedGenre ?? "null"}) and '
          'candidate pool has no valid genres; skipping BFS, returning '
          'raw pool of ${candidates.length} candidates.',
          name: _logTag,
        );
        return List<Track>.from(candidates);
      }
      AppLogger.log(
        'Same Genre: seed genre unusable (${seedGenre ?? "null"}); '
        'substituting dominant pool genre "$dominant" as BFS origin.',
        name: _logTag,
      );
      seedGenre = dominant;
    } else {
      seedGenre = cleanSeed;
    }
    
    final harvested = <Track>[];
    final harvestedIds = <String>{};
    
    for (final g in _graph.searchBreadth(seedGenre)) {
      for (final t in candidates) {
        if (harvestedIds.contains(t.id)) continue;
        
        // Normalize candidate genre on-the-fly using your CDN/Supabase dictionary
        final cleanTrackGenre = _genreNormalization?.normalize(t.genre ?? '') ?? t.genre;
        
        // STRICT FILTER: Prevent Null or 'Unknown' wildcards from matching!
        if (cleanTrackGenre == null || cleanTrackGenre.toLowerCase() == 'unknown') continue;
        
        if (cleanTrackGenre == g) {
          harvested.add(t);
          harvestedIds.add(t.id);
        }
      }
    }
    return harvested;
  }

  /// Frequency-maps [pool]'s `genre` field and returns the genre
  /// string with the highest occurrence count. Null, empty, and
  /// the literal "Unknown" placeholder are strictly excluded and
  /// contribute nothing to the count. Ties are broken by the
  /// alphabetically-first genre, giving the result a stable
  /// ordering across runs. Returns `null` when no candidate in
  /// the pool carries a valid genre — the caller should treat
  /// that as a signal to skip graph traversal entirely.
  /// Null/empty/"Unknown" defence used by the Phase 6 seed
  /// enrichment path. Mirrors the predicate inside
  /// [_extractDominantPoolGenre] so the routing layer's
  /// decision to consult the MusicBrainz cache is consistent
  /// with the dominant-genre interceptor's view of an
  /// "unknowable" genre.
  bool _isUnknownGenre(String? g) {
    if (g == null) return true;
    final trimmed = g.trim();
    if (trimmed.isEmpty) return true;
    if (trimmed == 'Unknown') return true;
    return false;
  }

  String? _extractDominantPoolGenre(List<Track> pool) {
    final counts = <String, int>{};
    for (final t in pool) {
      final g = t.genre?.trim();
      if (g == null || g.isEmpty || g == 'Unknown') continue;
      counts.update(g, (v) => v + 1, ifAbsent: () => 1);
    }
    if (counts.isEmpty) return null;
    final entries = counts.entries.toList()
      ..sort((a, b) {
        final byCount = b.value.compareTo(a.value);
        if (byCount != 0) return byCount;
        return a.key.compareTo(b.key);
      });
    return entries.first.key;
  }

  /// W_path lookup. The graph exposes 1-hop weights via
  /// [GenreProximityGraph.neighborsOf] (preserves the const
  /// adjacency map). For the seed itself, weight is 1.0 (exact
  /// match). For multi-hop genres that the BFS has walked
  /// through, we use the graph's documented floor weight of
  /// 0.55 (the lower bound of the `[0.55, 0.95]` band) so the
  /// matrix has a non-zero contribution even for distant
  /// neighbours.
  double _pathProximity(String? seedGenre, String? trackGenre) {
    if (seedGenre == null || trackGenre == null) return 0.55;
    if (seedGenre == trackGenre) return 1.0;
    final neighbors = _graph.neighborsOf(seedGenre);
    final w = neighbors[trackGenre];
    if (w != null) return w;
    return 0.55;
  }

  /// 3-track extended memory artist-penalization matrix. The
  /// spec is:
  ///   * history[0] (immediate last track) — 0.15
  ///   * history[1] (two tracks ago)       — 0.40
  ///   * history[2] (three tracks ago)     — 0.65
  ///   * no match                          — 1.0
  /// The most-recent track gets the heaviest penalty so the
  /// engine immediately breaks the "two-track loop" pattern.
  /// Older history entries decay toward neutral so the matrix
  /// doesn't suppress a track the user heard several songs ago.
  double _artistDecayPenalty(Track track, List<Track> history) {
    if (history.isEmpty) return 1.0;
    if (_artistEquals(track.author, history[0].author)) return 0.15;
    if (history.length > 1 &&
        _artistEquals(track.author, history[1].author)) {
      return 0.40;
    }
    if (history.length > 2 &&
        _artistEquals(track.author, history[2].author)) {
      return 0.65;
    }
    return 1.0;
  }

  bool _artistEquals(String? a, String? b) {
    if (a == null || b == null) return false;
    return a.toLowerCase() == b.toLowerCase();
  }

  /// Spec 2F: same-artist year-distance bonus. Multiplicative
  /// soft scoring — a candidate that is far in years from
  /// [anchorYear] is still selectable, just with a lower
  /// roulette weight. This rewards album-adjacent playback
  /// (e.g. track 1 of 2019 album followed by track 2 of the
  /// same album) without hard-excluding deluxe reissues or
  /// later-period B-sides.
  ///
  /// Mapping (linear interpolation between the spec's four
  /// anchor points):
  ///   distance 0  → 1.0   (same year / deluxe edition)
  ///   distance 1  → 0.7   (closely related — e.g. deluxe vs
  ///                        standard of the same album cycle)
  ///   distance 2  → 0.55  (interpolated)
  ///   distance 3  → 0.4   (moderate — next album)
  ///   distance 4  → 0.3   (interpolated)
  ///   distance 5+ → 0.2   (floor — far catalogue entry)
  ///
  /// Either year null returns 1.0 (neutral — the bonus is
  /// "unknown", not "zero"). The Track.year column is nullable
  /// in the schema; bands and pre-1980 catalogue entries
  /// frequently lack a release year, so we never penalise
  /// missing data.
  double _yearDistanceBonus(int? anchorYear, int? trackYear) {
    if (anchorYear == null || trackYear == null) return 1.0;
    final distance = (trackYear - anchorYear).abs();
    if (distance == 0) return 1.0;
    if (distance == 1) return 0.7;
    if (distance == 2) return 0.55;
    if (distance == 3) return 0.4;
    if (distance == 4) return 0.3;
    return 0.2;
  }



  /// Time Travel: anchors on the seed's release year (±5 years for
  /// a full score, ±10 for a half score), pulling candidates from
  /// **any genre** within that era. Uses [Track.year] populated by
  /// the enrichment pipeline. When the seed has no usable year,
  /// the engine logs and falls back to [ShuffleLibrary] — there's
  /// nothing to anchor an era on without a year.
  ///
  /// Scoring shape mirrors [_similarSongs]: shared gates
  /// (rotation cap, suppression via [_enrichCandidate], 200-track
  /// global dedup), two-tier sort (cooled vs non-cooled artists),
  /// pre-validated buffer fill, and eager harvester warm-up. A
  /// sub-genre match against the session anchor boosts proximity
  /// to 1.0 so a Time Travel session that the user re-anchored on
  /// a specific genre still favours that genre within the era.
  Future<Track?> _timeTravel(
    Track current,
    Set<String> exclude,
    List<Track> history,
    bool bypassCountryLock,
  ) async {
    // 1. Buffer: pre-validated first-out.
    final ready = await _popBuffered(current, exclude, 'TimeTravel');
    if (ready != null) return ready;

    // 2. Anchor year = seed's year. We don't store year on the
    //    session anchor, so we read it from the now-playing track
    //    (the manual play that locked the anchor in the first
    //    place). Null year → no era to anchor on → fallback.
    final int? anchorYear =
        _dj.anchor?.year ?? await _yearOfAnchor(_dj.anchor?.track ?? current);
    if (anchorYear == null) {
      AppLogger.log('[TimeTravel] Year not known; following the song\'s radio.', name: _logTag);
      return _radioPick(current, exclude);
    }

    // 3. Session anchor: used for the sub-genre boost and the
    //    eager harvester warm-up (the harvester is keyed by
    //    genre, not year). Country anchor feeds the regional gate.
    Track? seed = await _enrichCandidate(current);
    final String? operatingGenre = _sessionAnchorGenre ?? seed?.genre;
    final String? operatingCountry = _sessionAnchorCountry ?? seed?.country;

    if (operatingGenre != null) {
      _harvestService?.onTrackStarted(operatingGenre, country: operatingCountry);
    }

// 4. Gather candidates. Online-first via the harvest service &
      //    online fetcher when online; local crate when offline.
      final gathered = await _gatherOnlineFirstCandidates(
        current: current,
        exclude: exclude,
        operatingGenre: operatingGenre,
        operatingCountry: operatingCountry,
      );
      final Map<String, Track> uniqueCandidates = gathered.candidates;
      final Set<String> onlineSourcedIds = gathered.onlineSourcedIds;

    // 5. Two-tier scored pool. Year-distance gate (±5 → 1.0,
    //    ±10 → 0.5, else drop) is the primary signal; after the
    //    gate, the shared gates (rotation cap, suppression,
    //    regional lock, global dedup, cooldown-driven two-tier
    //    split) apply exactly as in [_similarSongs].
    final List<_ScoredTrack> tierA = [];
    final List<_ScoredTrack> tierB = [];

    final playable = <Track>[];
    for (final candidate in uniqueCandidates.values) {
      if (exclude.contains(candidate.id)) continue;
      if (_globalPlaybackHistory.contains(candidate.id)) continue;
      if (_isRotationBlocked(candidate.author)) continue;
      if (_getArtistCooldownPenalty(candidate.author) == 0.0) continue;

      final Track? enriched = await _enrichCandidate(candidate);
      if (enriched == null) continue;

      if (_isRegionLocked(
        seedCountry: operatingCountry,
        candidateCountry: enriched.country,
        bypassCountryLock: bypassCountryLock,
      )) {
        continue;
      }
      playable.add(enriched);
    }

    // Years are slow to look up, so they come last and only for as many songs
    // as the queue needs.
    final dated = await _withYears(playable,
        fits: (y) => (y - anchorYear).abs() <= 10,
        enough: _validatedBufferSize + 1);

    for (final enriched in dated) {
      // Year gate: ±5 → 1.0, ±10 → 0.5, else drop.
      final int yearDelta = (enriched.year! - anchorYear).abs();
      double eraScore;
      if (yearDelta <= 5) {
        eraScore = 1.0;
      } else if (yearDelta <= 10) {
        eraScore = 0.5;
      } else {
        continue; // outside the era window
      }

      // Sub-genre proximity boost: 1.0 when the candidate's
      // genre is one of the user-curated sub-genres from the
      // enrichment modal. Time Travel is genre-agnostic by
      // design, but a re-anchored session still rewards taste
      // alignment.
      double genreBoost = 1.0;
      if (_sessionAnchorSubGenres.isNotEmpty &&
          enriched.genre != null &&
          _sessionAnchorSubGenres.contains(enriched.genre)) {
        genreBoost = 1.0; // already 1.0 — explicit for readability
      }

      final double cooldownPenalty = _getArtistCooldownPenalty(enriched.author);
      final double matrixWeight = _matrixWeight(enriched.author);
      final double finalScore =
          eraScore * genreBoost * cooldownPenalty * matrixWeight;

      if (finalScore <= 0.0) continue; // hard-cooled artist

      if (cooldownPenalty < 1.0) {
        tierB.add(_ScoredTrack(enriched, finalScore));
      } else {
        tierA.add(_ScoredTrack(enriched, finalScore));
      }
    }

    // 6. Two-tier selection (same rule as the rest of the engine).
    final List<_ScoredTrack> pickPool;
    if (tierA.length >= 5) {
      pickPool = tierA;
    } else if (tierA.isNotEmpty) {
      pickPool = tierA..addAll(tierB);
    } else if (tierB.isNotEmpty) {
      pickPool = tierB;
    } else {
      AppLogger.log('[TimeTravel] Nothing from the era; following the song\'s radio.', name: _logTag);
      return _radioPick(current, exclude,
          fits: (t, _) => t.year != null && (t.year! - anchorYear).abs() <= 5);
    }

    pickPool.sort((a, b) => b.score.compareTo(a.score));

    final int pickedIndex = await _pickIndex(pickPool, current);
    final Track selected = pickPool[pickedIndex].track;
    final bool wasOnline = onlineSourcedIds.contains(selected.id);

    // 7. Buffer push: same pattern as [_similarSongs].
    final int gen = _bufferGeneration;
    int pushed = 0;
    for (int i = 0; i < pickPool.length && pushed < _validatedBufferSize; i++) {
      if (i == pickedIndex) continue;
      final entry = pickPool[i];
      if (entry.track.id == selected.id) continue;
      _validatedBuffer.add(_ScoredTrack.withGeneration(
          entry.track, entry.score, gen, wasOnline));
      pushed++;
    }

    registerTrackPlayed(selected.id);
    _bumpSessionPlayCount(selected.author);

    AppLogger.log(
      '[TimeTravel] anchorYear=$anchorYear tierA=${tierA.length} tierB=${tierB.length} buffer=${_validatedBuffer.length} '
      '→ ${selected.title} by ${selected.author} (${selected.year ?? "?"}) '
      '(Score: ${pickPool[pickedIndex].score.toStringAsFixed(3)})',
      name: _logTag,
    );
    return selected;
  }

  /// Country Tour: anchors on the seed's country, pulling
  /// candidates from **any genre** within that country.
  /// Genre-agnostic by design — the discovery angle is
  /// geographic, not stylistic.
  ///
  /// Scoring shape:
  ///   * exact country match → 1.0
  ///   * same-region match (via [_countryBonusService]) and not
  ///     region-locked → 0.6
  ///   * a light +0.20 sub-genre bonus rewards taste alignment
  ///     with the user-curated anchor sub-genres
  ///   * shared gates: rotation cap, suppression, global dedup,
  ///     two-tier (cooled vs non-cooled) sort
  ///   * buffer + eager warm-up same pattern as [_similarSongs]
  Future<Track?> _countryTour(
    Track current,
    Set<String> exclude,
    List<Track> history,
    bool bypassCountryLock,
  ) async {
    // 1. Buffer: pre-validated first-out.
    final ready = await _popBuffered(current, exclude, 'CountryTour');
    if (ready != null) return ready;

    // 2. Operating country: anchor first; else enriched seed
    //    country; else null → no tour to run.
    Track? seed = await _enrichCandidate(current);
    final djAnchor = _dj.anchor;
    final String? operatingCountry = _sessionAnchorCountry ??
        (djAnchor != null
            ? djAnchor.country ?? djAnchor.nearby?.country
            : seed?.country);
    final String? operatingGenre = _sessionAnchorGenre ?? seed?.genre;

    if (operatingCountry == null) {
      AppLogger.log('[CountryTour] Country not known; following the song\'s radio.', name: _logTag);
      return _radioPick(current, exclude);
    }
    final String operatingCountryNorm = operatingCountry.trim().toUpperCase();

    // 3. Eager warm-up: pre-warm the harvester so subsequent
    //    calls drain a warm pool. Even though Country Tour is
    //    genre-agnostic, the harvester is keyed by genre — we
    //    prime it with the anchor's genre if available, joined
    //    with the country for the query override.
    if (operatingGenre != null) {
      _harvestService?.onTrackStarted(operatingGenre,
          country: operatingCountryNorm);
    }

// 4. Gather candidates. Online-first via the harvest service &
      //    online fetcher when online; local crate when offline.
      final gathered = await _gatherOnlineFirstCandidates(
        current: current,
        exclude: exclude,
        operatingGenre: operatingGenre,
        operatingCountry: operatingCountryNorm,
      );
      final Map<String, Track> uniqueCandidates = gathered.candidates;
      final Set<String> onlineSourcedIds = gathered.onlineSourcedIds;

    // 5. Two-tier scored pool. Primary signal is country match;
    //    sub-genre bonus is light (+0.20) and is applied on top
    //    of the country score (capped at 1.0).
    final cb = _countryBonusService;
    final List<_ScoredTrack> tierA = [];
    final List<_ScoredTrack> tierB = [];

    for (final candidate in uniqueCandidates.values) {
      if (exclude.contains(candidate.id)) continue;
      if (_globalPlaybackHistory.contains(candidate.id)) continue;
      if (_isRotationBlocked(candidate.author)) continue;

      final Track? enriched = await _enrichCandidate(candidate);
      if (enriched == null) continue;

      final String? candCountry = enriched.country;
      // Country gate. Exact match → 1.0. Same-region match (and
      // not region-locked per the mutation roll) → 0.6. Else
      // drop: there's no point in a "Country Tour" that flits
      // across continents.
      double countryScore;
      if (candCountry == null) {
        continue; // no country on the candidate — can't tour-match
      }
      final candCountryNorm = candCountry.trim().toUpperCase();
      if (candCountryNorm == operatingCountryNorm) {
        countryScore = 1.0;
      } else if (cb != null &&
          !bypassCountryLock &&
          cb.regionFor(operatingCountryNorm) != null &&
          cb.regionFor(operatingCountryNorm) == cb.regionFor(candCountryNorm)) {
        // Same-region match. Don't award it when the mutation
        // roll bypassed the lock — bypassing means we explicitly
        // want global exploration, not regional reinforcement.
        countryScore = 0.6;
      } else {
        continue; // different region / non-tour candidate
      }

      // Light sub-genre bonus: +0.20 capped at 1.0.
      if (_sessionAnchorSubGenres.isNotEmpty &&
          enriched.genre != null &&
          _sessionAnchorSubGenres.contains(enriched.genre)) {
        countryScore = (countryScore + 0.20).clamp(0.0, 1.0);
      }

      final double cooldownPenalty = _getArtistCooldownPenalty(enriched.author);
      final double matrixWeight = _matrixWeight(enriched.author);
      final double yBonus = _yearDistanceBonus(seed?.year ?? current.year, enriched.year);
      final double finalScore = countryScore * cooldownPenalty * matrixWeight * yBonus;

      if (finalScore <= 0.0) continue;

      if (cooldownPenalty < 1.0) {
        tierB.add(_ScoredTrack(enriched, finalScore));
      } else {
        tierA.add(_ScoredTrack(enriched, finalScore));
      }
    }

    // 6. Two-tier selection.
    final List<_ScoredTrack> pickPool;
    if (tierA.length >= 5) {
      pickPool = tierA;
    } else if (tierA.isNotEmpty) {
      pickPool = tierA..addAll(tierB);
    } else if (tierB.isNotEmpty) {
      pickPool = tierB;
    } else {
      AppLogger.log('[CountryTour] Nothing from the country; following the song\'s radio.', name: _logTag);
      return _radioPick(current, exclude,
          fits: (_, p) => p.country == operatingCountry.toUpperCase());
    }

    pickPool.sort((a, b) => b.score.compareTo(a.score));

    final int pickedIndex = await _pickIndex(pickPool, current);
    final Track selected = pickPool[pickedIndex].track;
    final bool wasOnline = onlineSourcedIds.contains(selected.id);

    // 7. Buffer push.
    final int gen = _bufferGeneration;
    int pushed = 0;
    for (int i = 0; i < pickPool.length && pushed < _validatedBufferSize; i++) {
      if (i == pickedIndex) continue;
      final entry = pickPool[i];
      if (entry.track.id == selected.id) continue;
      _validatedBuffer.add(_ScoredTrack.withGeneration(
          entry.track, entry.score, gen, wasOnline));
      pushed++;
    }

    registerTrackPlayed(selected.id);
    _bumpSessionPlayCount(selected.author);

    AppLogger.log(
      '[CountryTour] country=$operatingCountryNorm tierA=${tierA.length} tierB=${tierB.length} buffer=${_validatedBuffer.length} '
      '→ ${selected.title} by ${selected.author} '
      '(Score: ${pickPool[pickedIndex].score.toStringAsFixed(3)})',
      name: _logTag,
    );
    return selected;
  }


  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  Future<Track?> _attributeIntersection(
      Track current, Set<String> exclude) async {
    final crate = await _crateMiner.mine(excludeIds: exclude);
    if (crate.isEmpty) return null;
    final currentArtist = current.author?.toLowerCase();
    final currentGenre = current.genre;
    Track? best;
    double bestScore = 0;
    for (final t in crate) {
      final artistMatch = currentArtist != null &&
              t.author?.toLowerCase() == currentArtist;
      final genreMatch = currentGenre != null && t.genre == currentGenre;
      final s = (artistMatch ? 0.6 : 0.0) + (genreMatch ? 0.4 : 0.0);
      if (s > bestScore) {
        best = t;
        bestScore = s;
      }
    }
    return best;
  }

  /// Computes the Liked-Song affinity score $L_{affinity}$
  /// for a candidate track. Implements the spec's
  /// "deterministic metadata affinity scoring" with the
  /// null-genre reallocation guard.
  ///
  /// Normal intersection matrix (valid metadata present):
  ///   * Artist match (weight 0.6) — candidate's author is in
  ///     the top-5 liked artists cache.
  ///   * Genre match  (weight 0.4) — candidate's genre is in
  ///     the top-5 liked genres cache.
  ///   * $L_{affinity}$ = artistScore + genreScore (range 0..1).
  ///
  /// Null-genre defensive guard: if the candidate's genre is
  /// `null`, empty, or the literal string `"Unknown"`, the
  /// engine MUST NOT evaluate a static 0.0 genre match.
  /// Instead the missing 0.4 genre weight is reallocated to
  /// the artist component — a matching artist therefore
  /// scores a perfect 1.0, a non-matching artist scores 0.0.
  /// Tracks with partial metadata are never mathematically
  /// penalised.
  static double likedAffinityFor(
    Map<String, dynamic> candidate,
    Set<String> topLikedArtists,
    Set<String> topLikedGenres,
  ) {
    final author = (candidate['author'] as String?)?.toLowerCase();
    final genre = candidate['genre'] as String?;
    final artistInTop = author != null && topLikedArtists.contains(author);
    final genreMissing =
        genre == null || genre.isEmpty || genre == 'Unknown';
    if (genreMissing) {
      // Spec: reallocate the missing genre weight (0.4) onto
      // the artist component. A matching artist therefore
      // scores 1.0; a non-matching artist scores 0.0.
      return artistInTop ? 1.0 : 0.0;
    }
    final genreInTop = topLikedGenres.contains(genre);
    return (artistInTop ? 0.6 : 0.0) + (genreInTop ? 0.4 : 0.0);
  }

  /// Instance-form wrapper for [_likedAffinityFor] that reads
  /// the cache fields. Useful for tests and any in-process
  /// caller; the [_smartDj] isolate path uses the static
  /// helper above with a serialised payload.
  double _likedAffinityFor(Track candidate) {
    return likedAffinityFor(
      <String, dynamic>{
        'id': candidate.id,
        'author': candidate.author,
        'genre': candidate.genre,
      },
      _topLikedArtists.map((a) => a.toLowerCase()).toSet(),
      _topLikedGenres.toSet(),
    );
  }


  /// Pulls the most-recent N history rows (where N = [_markovWindow])
  /// and returns them as the Markov state vector. If fewer than N
  /// rows are available, returns whatever is available. The
  /// isolate function handles shorter states by treating the
  /// available rows as the seed context.
  List<DJHistoryEntry> _extractMarkovState(List<DJHistoryEntry> history) {
    if (history.length <= _markovWindow) return history;
    return history.sublist(0, _markovWindow);
  }

  /// Spec 2G Fix #6: shared helper that recomputes the
  /// Top-N Liked Artists and Genres from the user's
  /// `favorite_tracks` snapshot. Used by:
  ///   * `PlayerProvider._maybeBootstrapSmartDjFusion`
  ///     (the boot-time one-shot)
  ///   * `PlaylistProvider._refreshLikedSongsCache`
  ///     (the post-favorite debounced refresh)
  ///
  /// The aggregation is purely in-memory over the
  /// `getFavoriteTracks()` result so we don't need a new
  /// raw-SQL helper in the database layer. The shapes
  /// mirror the spec's `GROUP BY author ORDER BY COUNT(*)
  /// DESC LIMIT N`: descending by count, alphabetical
  /// tiebreak so the result is deterministic across
  /// refreshes.
  static ({List<String> artists, List<String> genres})
      computeTopLikedArtistsAndGenres(
    List<Track> favorites, {
    int limit = 5,
  }) {
    final artistCounts = <String, int>{};
    final genreCounts = <String, int>{};
    for (final t in favorites) {
      final a = t.author?.trim();
      if (a != null && a.isNotEmpty) {
        artistCounts.update(a, (v) => v + 1, ifAbsent: () => 1);
      }
      final g = t.genre?.trim();
      if (g != null && g.isNotEmpty && g != 'Unknown') {
        genreCounts.update(g, (v) => v + 1, ifAbsent: () => 1);
      }
    }
    final artistEntries = artistCounts.entries.toList()
      ..sort((a, b) {
        final byCount = b.value.compareTo(a.value);
        if (byCount != 0) return byCount;
        return a.key.compareTo(b.key);
      });
    final genreEntries = genreCounts.entries.toList()
      ..sort((a, b) {
        final byCount = b.value.compareTo(a.value);
        if (byCount != 0) return byCount;
        return a.key.compareTo(b.key);
      });
    return (
      artists: artistEntries.take(limit).map((e) => e.key).toList(),
      genres: genreEntries.take(limit).map((e) => e.key).toList(),
    );
  }
}

class _ScoredTrack {
  final Track track;
  final double score;
  /// Buffer generation token. Used by the pre-validated buffer
  /// to invalidate stale entries when the session anchor changes.
  /// Default 0 for backward-compatible constructor.
  final int generation;
  /// Whether the track was sourced from an online search (vs.
  /// local crate). Used by the buffer to preserve the 2-per-10
  /// online cap signal.
  final bool wasOnline;

  const _ScoredTrack(this.track, this.score)
      : generation = 0,
        wasOnline = false;

  const _ScoredTrack.withGeneration(
      this.track, this.score, this.generation, this.wasOnline);
}


/// Sentinel value for `firstWhere`'s `orElse` so we can return
/// `null` from a typed lookup without an `O(n)`-and-`is`-check
/// pattern at every call site.
class _SentinelTrack extends Track {
  const _SentinelTrack()
      : super(id: '__sentinel__', title: '__sentinel__');
}

/// Songs by the people an artist records with, and what those have in common.
class _Circle {
  final List<Track> songs;
  final DjProfile profile;
  final Set<String> ids;

  /// A song by each of those whose genre and country are known.
  final List<Track> known;

  /// False when some searches failed.
  final bool complete;
  _Circle(this.songs, this.profile, {this.known = const [], this.complete = true})
      : ids = {for (final t in songs) t.id};
  static final none = _Circle(const [], DjProfile.unknown);
}

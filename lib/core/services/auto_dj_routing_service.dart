import 'dart:collection';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../domain/entities/auto_dj_mode.dart';
import '../../domain/entities/video.dart';
import '../utils/app_logger.dart';
import '../utils/normalise.dart';
import 'country_bonus_service.dart';
import 'dj_history_ledger.dart';
import 'genre_enrichment_service.dart';
import 'genre_normalization_service.dart';
import 'genre_proximity_graph.dart';
import 'genre_similarity_engine.dart';
import 'local_crate_miner.dart';
import 'mode_scorers.dart';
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

/// User-provided enrichment data returned from the
/// [AutoDjRoutingService.onEnrichmentNeeded] callback. The UI layer
/// shows a modal, collects the artist's main genre, sub-genres, and
/// country, then hands this back so the engine can continue routing.
class UserEnrichment {
  final String genre;
  final List<String> subGenres;
  final String country;
  const UserEnrichment({
    required this.genre,
    required this.subGenres,
    required this.country,
  });
}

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

  /// Resolves an album ID to its release year. Used by [_enrichCandidate]
  /// to populate [Track.year] so year-aware scoring (Same Artist,
  /// Time Travel, etc.) works for online-sourced candidates.
  final Future<int?> Function(String albumId)? _albumYearResolver;
  final Map<String, int> _albumYearCache = <String, int>{};

  /// Last genre that was successfully resolved by a Similar Songs seed.
  /// Used as a fallback when [_sessionAnchorGenre] is null.
  String? _similarGenreContext;

  // ---- Loophole-fix: session anchor -----------------------------------
  // Auto-queued tracks used to be able to drift the operating genre by
  // updating [_similarGenreContext] on every resolveNext. The session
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
  int _bufferGeneration = 0;
  static const int _validatedBufferSize = 8;
  static const int _validatedBufferRefillThreshold = 4;

  /// Rolling window for Similar Songs: tracks whether each of the last
  /// 10 picks was sourced online. Used to enforce the 2-per-10 cap.
  final Queue<_OnlineWindowEntry> _similarSongsWindow = Queue<_OnlineWindowEntry>();
  static const int _similarSongsWindowSize = 10;
  static const int _similarSongsMaxOnline = 2;

  /// Anti-veer gate: minimum genre proximity a candidate must have
  /// to the operating genre before it's admitted to the scored
  /// pool. Candidates whose transitive proximity is below this
  /// threshold are dropped outright — no amount of regional or
  /// matrix-weight bonus can rescue a track that has no genre
  /// relationship to the seed. Tunable: lower to 0.20 to let
  /// distant cousins through, raise to 0.40 for stricter cohesion.
  static const double _minGenreProximity = 0.30;

  /// Number of consecutive history rows the Smart-DJ Markov state
  /// spans. The spec is explicit: "Evaluate the last 3 tracks
  /// committed to your history rows" — so the state is a 3-token
  /// window and the engine emits a 2-step transition context.
  static const int _markovWindow = 3;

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

  /// Callback invoked when the engine encounters a seed artist that
  /// is neither in the curated 618 matrix nor cached in the local
  /// database. The UI layer should show an enrichment modal, collect
  /// the artist's main genre, sub-genres, and country, then return
  /// the result so the engine can continue routing. Set from app.dart
  /// once the widget tree is live.
  Future<UserEnrichment?> Function(Track track)? onEnrichmentNeeded;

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
    Future<UserEnrichment?> Function(Track track)? onEnrichmentNeeded,
    Future<int?> Function(String albumId)? albumYearResolver,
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
        onEnrichmentNeeded = onEnrichmentNeeded,
        _albumYearResolver = albumYearResolver,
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
    return normalise(trimmed);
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

    final hasBannedPattern = bannedPatterns.any((p) => lower.contains(p));

    if (durationSeconds != null) {
      if (durationSeconds < 45) return true;
      if (durationSeconds > 1800) return true;
      if (durationSeconds > 600 && hasBannedPattern) return true;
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
            final online = await fetcher(current);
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

    /// Sets the genre context for Similar Songs mode. Called by
  /// [PlayerProvider] after a user-initiated enrichment completes so
  /// the engine can keep routing even when subsequent auto-queued
  /// tracks aren't in the enrichment matrix.
  void setGenreContext(String genre) {
    _similarGenreContext = genre;
  }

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

      // ----------------------------------------------------------------------
      // BUGFIX: the previous version computed `anchorGenre` into a
      // local and used it to update `_similarGenreContext` — but
      // NEVER assigned it to the `_sessionAnchorGenre` field. The
      // effect was that Smart DJ's `_sessionAnchorGenre ??`
      // fallbacks always saw `null`, even for tracks with real
      // genres. This is the long-standing root cause of the
      // "Seed has no usable genre" log the user has been seeing.
      // ----------------------------------------------------------------------
      _sessionAnchorGenre = anchorGenre;
      _sessionAnchorCountry = anchorCountry;
      _sessionAnchorSubGenres = anchorSubGenres;

      // Also promote to the legacy context so Smart DJ / Same Genre
      // modes that still read [_similarGenreContext] stay in sync.
      if (anchorGenre != null) {
        _similarGenreContext = anchorGenre;
      }

      // Bump the buffer generation token so any stale buffered
      // candidates from the previous anchor are rejected on pop.
      _bufferGeneration++;

      AppLogger.log(
        '[SessionAnchor] Locked: artist=${_sessionAnchorArtist ?? "?"} '
        'genre=${_sessionAnchorGenre ?? "?"} '
        'country=${_sessionAnchorCountry ?? "?"} '
        'subGenres=${_sessionAnchorSubGenres.length} '
        '(gen=$_bufferGeneration)',
        name: _logTag,
      );
    }

  /// Disarms the session anchor and clears all session-scoped
  /// rotation counters. Called when AutoDJ is toggled off.
  void clearSessionAnchor() {
    _sessionAnchorArtist = null;
    _sessionAnchorGenre = null;
    _sessionAnchorCountry = null;
    _sessionAnchorSubGenres = const <String>[];
    _resetSessionRotations();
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
  /// The re-anchor is intentionally lightweight:
  ///
  ///   * Records [newTrack] as the new seed for telemetry.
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
  Future<Track?> resolveNext({
    required Track current,
    AutoDJMode? baseMode,
    AutoDJMode? smartMode,
    AutoDJMode? mode,
    required Set<String> recentIds,
    List<Track> history = const <Track>[],
  }) async {
    final actualBaseMode = baseMode ??
        (mode != null &&
                (mode == AutoDJMode.shuffleLibrary ||
                    mode == AutoDJMode.similarSongs ||
                    mode == AutoDJMode.sameGenre ||
                    mode == AutoDJMode.sameArtist)
            ? mode
            : AutoDJMode.off);
    final actualSmartMode = smartMode ??
        (mode != null && mode == AutoDJMode.smartDj
            ? mode
            : AutoDJMode.off);

    final exclude = <String>{...recentIds, current.id};
    AppLogger.log(
      'resolveNext baseMode=${actualBaseMode.name} smartMode=${actualSmartMode.name} current=${current.id} '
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
      // If smartMode is active, we route to smart logic, but tell it to filter its
      // candidate pool based on the baseMode.
      final activeMode = actualSmartMode != AutoDJMode.off ? actualSmartMode : actualBaseMode;

      switch (activeMode) {
        case AutoDJMode.off:
          return null;

        case AutoDJMode.shuffleLibrary:
          return await _shuffleLibrary(current, exclude);

        case AutoDJMode.similarSongs:
          return await _similarSongs(current, exclude, bypassCountryLock);

        case AutoDJMode.sameGenre:
          return await _sameGenre(current, exclude, history, bypassCountryLock);

        case AutoDJMode.sameArtist:
          return await _sameArtist(current, exclude, history);

case AutoDJMode.smartDj:
          return await _smartDj(current, exclude, history, actualBaseMode, bypassCountryLock: bypassCountryLock);

        case AutoDJMode.timeTravel:
          return await _timeTravel(current, exclude, history, bypassCountryLock);

        case AutoDJMode.countryTour:
          return await _countryTour(current, exclude, history, bypassCountryLock);

        case AutoDJMode.deepCuts:
          return await _deepCuts(current, exclude, history, bypassCountryLock);
        }
    } catch (e, st) {
      AppLogger.log('[AutoDJEngine] Strategy error: $e', name: _logTag);
      return null;
    }
  }

  /// Filters the local crate candidate pool to respect the user's `baseMode`
  /// when a `smartMode` (Smart DJ) is running.
Future<List<Track>> _getPairedCandidatePool(
      AutoDJMode baseMode,
      Track current,
      Set<String> exclude,
      List<Track> history,
    ) async {
      // Source the candidate pool online-first: YouTube search via
      // the harvest service when online, local crate when offline.
      // SameArtist queries YouTube by artist name (queryOverride);
      // every other base mode queries by the operating genre.
      final String? seedAnchorGenre = _sessionAnchorGenre ??
          (await _enrichCandidate(current))?.genre;
      final gathered = await _gatherOnlineFirstCandidates(
        current: current,
        exclude: exclude,
        operatingGenre: seedAnchorGenre,
        operatingCountry: _sessionAnchorCountry,
        queryOverride: baseMode == AutoDJMode.sameArtist
            ? current.author
            : null,
      );
      final crate = gathered.candidates.values.toList();
      if (baseMode == AutoDJMode.off) return crate;
  
      switch (baseMode) {
        case AutoDJMode.sameGenre:
          final seedGenre = _genreNormalization?.normalize(current.genre ?? '') ?? current.genre;
          if (seedGenre == null || seedGenre.isEmpty) return crate;
          final neighborhood = _graph.searchBreadth(seedGenre).toSet();
          return crate.where((t) {
            final tg = _genreNormalization?.normalize(t.genre ?? '') ?? t.genre;
            if (tg == null || tg.isEmpty) return false;
            // Only include tracks in the same genre neighborhood
            return neighborhood.contains(tg);
          }).toList();
  
        case AutoDJMode.sameArtist:
          final artist = current.author;
          if (artist == null || artist.isEmpty) return crate;
          return crate.where((t) => _artistMatches(t.author, artist)).toList();
  
        case AutoDJMode.shuffleLibrary:
          final filtered = _applyShuffleLibraryGenreFilter(crate);
          return filtered;
  
        case AutoDJMode.similarSongs:
          // The helper already merged harvest-pool + online-fetcher
          // results when online; the crate-fallback path is
          // already covered. Just pass the merged pool through.
          return crate;

        case AutoDJMode.timeTravel:
          // Year filtering applied in the mode itself; paired pool
          // just passes the crate through.
          return crate;
  
        case AutoDJMode.countryTour:
          // Country filtering applied in the mode itself.
          return crate;
  
        case AutoDJMode.deepCuts:
          // Genre-neighborhood filtering applied in the mode itself.
          return crate;

        case AutoDJMode.timeTravel:
          // Year filtering applied in the mode itself; paired pool
          // just passes the crate through.
          return crate;

        case AutoDJMode.countryTour:
          // Country filtering applied in the mode itself.
          return crate;

        case AutoDJMode.deepCuts:
          // Genre-neighborhood filtering applied in the mode itself.
          return crate;

        default:
          return crate;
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

    String? pickedId;
    for (final id in _currentBlockTrackIds) {
      if (!exclude.contains(id) && allIds.contains(id)) {
        pickedId = id;
        break;
      }
    }

    if (pickedId == null) {
      _generateNextBlock(allIds);
      AppLogger.log('Shuffle Library: Current block exhausted or excluded, regenerated next block: ${_currentBlockTrackIds.length} tracks', name: _logTag);
      for (final id in _currentBlockTrackIds) {
        if (!exclude.contains(id) && allIds.contains(id)) {
          pickedId = id;
          break;
        }
      }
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
    final unknownGenre = _isUnknownGenre(norm.genre);
    if (unknownGenre && enricher != null) {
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
    // Year resolution: fetch album year when the track has an albumId
    // but no year. Cache the result per albumId to avoid redundant API
    // calls across the candidate pool.
    if (norm.year == null && norm.albumId != null && _albumYearResolver != null) {
      final cached = _albumYearCache[norm.albumId];
      if (cached != null) {
        norm = norm.copyWith(year: cached);
      } else {
        try {
          final year = await _albumYearResolver!(norm.albumId!);
          if (year != null) {
            _albumYearCache[norm.albumId!] = year;
            norm = norm.copyWith(year: year);
            AppLogger.log('[AutoDJEngine] Resolved year=$year for albumId=${norm.albumId} track="${norm.title}"', name: _logTag);
          } else {
            _albumYearCache[norm.albumId!] = -1; // mark as resolved but no year
          }
        } catch (_) {
          // Non-fatal: year remains null, scoring will use 1.0 neutral
        }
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

  Future<Track?> _similarSongs(Track current, Set<String> exclude, bool bypassCountryLock) async {
    AppLogger.log('[AutoDJEngine] _similarSongs current track year: ${current.year ?? "null"}', name: _logTag);
    // ---- Buffer: pre-validated first-out ----
    // Try to pop a previously-scored candidate from the buffer.
    // Stale entries (different generation) are skipped and drained.
    while (_validatedBuffer.isNotEmpty) {
      final buffered = _validatedBuffer.first;
      if (buffered.generation != _bufferGeneration) {
        _validatedBuffer.removeFirst();
        continue; // stale — from a prior anchor
      }
      Track? t = buffered.track;
      if (exclude.contains(t.id) ||
          _globalPlaybackHistory.contains(t.id) ||
          _isRotationBlocked(t.author) ||
          _getArtistCooldownPenalty(t.author) == 0.0) {
        _validatedBuffer.removeFirst();
        continue; // no longer eligible
      }
      _validatedBuffer.removeFirst();
      final bool wasOnlineBuffered = buffered.wasOnline;
      _similarSongsWindow.add(_OnlineWindowEntry(isOnline: wasOnlineBuffered));
      if (_similarSongsWindow.length > _similarSongsWindowSize) {
        _similarSongsWindow.removeFirst();
      }
      registerTrackPlayed(t.id);
      _bumpSessionPlayCount(t.author);
      AppLogger.log('[AutoDJEngine] Buffer pop: ${t.title} by ${t.author} '
          '(Score: ${buffered.score.toStringAsFixed(3)})', name: _logTag);
      return t;
    }

    // ---- Session anchor: pinned operating genre & country ----
    // The session anchor was locked at manual-play / AutoDJ-arme
    // time. Auto-queued tracks can no longer drift it. If anchor
    // is null (cold boot), fall back to enriched seed or context.
    Track? seed = await _enrichCandidate(current);
    AppLogger.log('[AutoDJEngine] _similarSongs seed year: ${seed?.year ?? "null"}', name: _logTag);
    final String? operatingGenre = _sessionAnchorGenre ??
        seed?.genre ??
        _similarGenreContext;
    final String? operatingCountry = _sessionAnchorCountry ??
        seed?.country;

    if (operatingGenre == null) {
      AppLogger.log('[AutoDJEngine] No operating genre (anchor null + seed enrichment failed + no context); SimilarSongs skip → ShuffleLibrary.', name: _logTag);
      return _shuffleLibrary(current, exclude);
    }

    // Kick off the background harvester for this genre so subsequent
    // calls can drain a pre-warmed pool.
    _harvestService?.onTrackStarted(operatingGenre, country: operatingCountry);

    final String? seedAuthor = _sessionAnchorArtist ?? seed?.author;

    // 1. Pull from the already-warm background pool (non-blocking).
    List<Track> harvested = _harvestService?.drain(operatingGenre, count: 8) ?? const <Track>[];

    // 1a. Filter out noise: country-suffix content farms, DJ channels.
    harvested = _filterSearchResults(harvested);

    // 1b. Cold-start: harvest pool is empty — pick a search strategy
    //     probabilistically using the session anchor's country.
    List<Track> inlineHarvest = const [];
    List<Track> artistPivotHarvest = const [];
    if (harvested.isEmpty && _harvestService != null) {
      if (operatingCountry != null) {
        final roll = _random.nextDouble();
        if (roll < 0.60) {
          inlineHarvest = await _harvestService.inlineFetch(
            operatingGenre,
            queryOverride: '$operatingGenre $operatingCountry',
          );
        } else if (roll < 0.70) {
          inlineHarvest = await _harvestService.inlineFetch(operatingGenre);
        } else {
          artistPivotHarvest = await _findArtistPivotArtists(
            current,
            seed,
            operatingGenre,
          );
        }
      } else {
        inlineHarvest = await _harvestService.inlineFetch(operatingGenre);
      }
    }

// 2. Filter all search-originated results, then merge with
      //    offline crate + artist-pivot harvest. The library is
      //    only crawled when the device is offline (per the
      //    user spec: "Library usage should be used when I am
      //    fully offline"). When online, YouTube search results
      //    are the only candidate source — any library track
      //    that also surfaces in the YouTube results is still
      //    playable because the audio-URL resolver prefers
      //    cached files.
      final List<Track> localTracks = _connectivityProbe() ==
              NetworkAvailability.online
          ? const <Track>[]
          : await _crateMiner.mine(excludeIds: exclude);

      final Map<String, Track> uniqueCandidates = {
        for (final t in [
          ...localTracks,
          ..._filterSearchResults(inlineHarvest),
          ..._filterSearchResults(artistPivotHarvest),
          ..._filterSearchResults(harvested),
        ])
          t.id: t,
      };

    // ---- Two-tier scored pool: exploration before repetition ----
    // TierA = non-cooled artists (cooldown penalty == 1.0) + not
    //         rotation-blocked. These are the engine's first choice.
    // TierB = cooled artists (in the 10-track cooldown window) but
    //         not hard-blocked (distance > 1) and not rotation-blocked.
    // TierB is only mixed in when TierA has < 5 survivors.
    final List<_ScoredTrack> tierA = [];
    final List<_ScoredTrack> tierB = [];

    for (final candidate in uniqueCandidates.values) {
      if (exclude.contains(candidate.id)) continue;
      if (_globalPlaybackHistory.contains(candidate.id)) continue;

      if (seedAuthor != null &&
          candidate.author != null &&
          _artistMatches(candidate.author, seedAuthor)) {
        continue;
      }

      // Rotation cap: hard-block artists who've played 2+ times
      // this session when we haven't yet seen 10 unique artists.
      if (_isRotationBlocked(candidate.author)) continue;

      final Track? enriched = await _enrichCandidate(candidate);
      if (enriched == null) {
        continue;
      }
      AppLogger.log('[AutoDJEngine] _similarSongs candidate: "${enriched.title}" year: ${enriched.year ?? "null"}', name: _logTag);

      if (_isRegionLocked(
        seedCountry: operatingCountry,
        candidateCountry: enriched.country,
        bypassCountryLock: bypassCountryLock,
      )) continue;

      // Genre proximity: check against the primary anchor genre.
      // If the candidate matches a sub-genre from the enrichment
      // modal, boost its proximity to 1.0 (exact-match-level).
      double genreSim =
          _graph.getTransitiveProximity(operatingGenre, enriched.genre);
      if (_sessionAnchorSubGenres.isNotEmpty &&
          enriched.genre != null &&
          _sessionAnchorSubGenres.contains(enriched.genre)) {
        genreSim = 1.0;
      }

      // Anti-veer gate: drop candidates below minimum proximity.
      if (genreSim < _minGenreProximity) continue;

      final double regionalCost =
          _countryBonusService?.scoreFor(operatingCountry, enriched.country) ?? 1.0;
      final double cooldownPenalty = _getArtistCooldownPenalty(enriched.author);
      final double matrixWeight = _matrixWeight(enriched.author);
      final double yBonus = _yearDistanceBonus(seed?.year ?? current.year, enriched.year);

      final double finalScore = genreSim * regionalCost * cooldownPenalty * matrixWeight * yBonus;

      if (finalScore <= 0.0) continue; // hard block (distance-1 artist)

      // Two-tier classification: cooled → TierB, non-cooled → TierA
      if (cooldownPenalty < 1.0) {
        tierB.add(_ScoredTrack(enriched, finalScore));
      } else {
        tierA.add(_ScoredTrack(enriched, finalScore));
      }
    }

    // ---- Pivot safety net (applies to both tiers) ----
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
        double pivotGenreSim =
            _graph.getTransitiveProximity(operatingGenre, pivotEnriched.genre);
        if (_sessionAnchorSubGenres.isNotEmpty &&
            pivotEnriched.genre != null &&
            _sessionAnchorSubGenres.contains(pivotEnriched.genre)) {
          pivotGenreSim = 1.0;
        }
        if (pivotGenreSim < _minGenreProximity) continue;
        final double pivotPenalty = _getArtistCooldownPenalty(pivotEnriched.author);
        final double pivotScore =
            pivotGenreSim * pivotPenalty * _matrixWeight(pivotEnriched.author);
        if (pivotScore > 0.0) {
          if (pivotPenalty < 1.0) {
            tierB.add(_ScoredTrack(pivotEnriched, pivotScore));
          } else {
            tierA.add(_ScoredTrack(pivotEnriched, pivotScore));
          }
        }
      }
    }

    // ---- Two-tier selection ----
    // Prefer TierA (non-cooled). Only mix TierB when TierA is
    // insufficient (< 5 survivors). This enforces "explore before
    // repeat" as an explicit selection rule, not a score haircut.
    final List<_ScoredTrack> pickPool;
    if (tierA.length >= 5) {
      pickPool = tierA;
    } else if (tierA.isNotEmpty) {
      pickPool = tierA..addAll(tierB);
    } else if (tierB.isNotEmpty) {
      pickPool = tierB;
    } else {
      AppLogger.log('[AutoDJEngine] Both tiers empty. ShuffleLibrary safety fallback.', name: _logTag);
      return _shuffleLibrary(current, exclude);
    }

    pickPool.sort((a, b) => b.score.compareTo(a.score));

    final int selectionRange = min(6, pickPool.length);
    final int pickedIndex = _random.nextInt(selectionRange);
    final Track selected = pickPool[pickedIndex].track;
    final bool wasOnline = harvested.any((t) => t.id == selected.id);

    // ---- Buffer: push remaining top-K for next call ----
    // Everything in pickPool that wasn't selected is a pre-validated
    // candidate. Push the top-K to the buffer so the next resolveNext
    // can pop without re-running the full pipeline.
    final int gen = _bufferGeneration;
    final bool onlineFlag = wasOnline;
    int pushed = 0;
    for (int i = 0; i < pickPool.length && pushed < _validatedBufferSize; i++) {
      if (i == pickedIndex) continue; // skip the one we picked
      final entry = pickPool[i];
      // Skip entries that would be stale next call
      if (entry.track.id == selected.id) continue;
      _validatedBuffer.add(_ScoredTrack.withGeneration(
        entry.track, entry.score, gen, onlineFlag));
      pushed++;
    }

    _similarSongsWindow.add(_OnlineWindowEntry(isOnline: wasOnline));
    if (_similarSongsWindow.length > _similarSongsWindowSize) {
      _similarSongsWindow.removeFirst();
    }

    registerTrackPlayed(selected.id);
    _bumpSessionPlayCount(selected.author);

    AppLogger.log(
      '[AutoDJEngine] SimilarSongs chosen: ${selected.title} by ${selected.author} '
      '(Score: ${pickPool[pickedIndex].score.toStringAsFixed(3)}, online=$wasOnline, '
      'tierA=${tierA.length}, tierB=${tierB.length}, buffer=${_validatedBuffer.length})',
      name: _logTag,
    );
    return selected;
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
        ? normalise(seed!.author!)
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
    while (_validatedBuffer.isNotEmpty) {
      final buffered = _validatedBuffer.first;
      if (buffered.generation != _bufferGeneration) {
        _validatedBuffer.removeFirst();
        continue; // stale — from a prior anchor / mode
      }
      final Track t = buffered.track;
      if (exclude.contains(t.id) ||
          _globalPlaybackHistory.contains(t.id) ||
          _isRotationBlocked(t.author) ||
          _getArtistCooldownPenalty(t.author) == 0.0) {
        _validatedBuffer.removeFirst();
        continue; // no longer eligible
      }
      _validatedBuffer.removeFirst();
      registerTrackPlayed(t.id);
      _bumpSessionPlayCount(t.author);
      AppLogger.log('[SameGenre] Buffer pop: ${t.title} by ${t.author} '
          '(Score: ${buffered.score.toStringAsFixed(3)})', name: _logTag);
      return t;
    }

    // 2. Session anchor: pinned operating genre & country. Same
    //    resolution order as [_similarSongs]: anchor wins, then
    //    enriched-seed, then legacy context.
    Track? seed = await _enrichCandidate(current);
    AppLogger.log('[AutoDJEngine] _sameGenre current year: ${current.year ?? "null"}, seed year: ${seed?.year ?? "null"}', name: _logTag);
    final String? operatingGenre = _sessionAnchorGenre ??
        seed?.genre ??
        _similarGenreContext;
    final String? operatingCountry = _sessionAnchorCountry ??
        seed?.country;

    if (operatingGenre == null) {
      AppLogger.log('[SameGenre] No operating genre; skipping → ShuffleLibrary.', name: _logTag);
      return _shuffleLibrary(current, exclude);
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
      final gathered = await _gatherOnlineFirstCandidates(
        current: current,
        exclude: exclude,
        operatingGenre: operatingGenre,
        operatingCountry: operatingCountry,
      );
      final seenIds = <String>{};
      final rawCandidates = <Track>[];
      for (final t in gathered.candidates.values) {
        if (_isNoiseTrack(t)) continue;
        final enriched = await _enrichCandidate(t);
        if (enriched != null && seenIds.add(enriched.id)) {
          rawCandidates.add(enriched);
        }
      }

    if (rawCandidates.isEmpty) {
      AppLogger.log('Same Genre v2: No candidates after enrichment.', name: _logTag);
      return null;
    }

    // 5. Score: max proximity over the rotation set. TierA =
    //    non-cooled (penalty == 1.0); TierB = cooled (penalty <
    //    1.0). Dropping below the 0.20 minimum-proximity gate
    //    removes genre-irrelevant noise; the 0.20 floor is broader
    //    than Similar Songs' 0.30 because Same Genre is explicitly
    //    about the genre family, not the seed-artist similarity.
    const double minProximityGate = 0.20;
    final List<_ScoredTrack> tierA = [];
    final List<_ScoredTrack> tierB = [];
    final countryBonus = _countryBonusService;

    for (final track in rawCandidates) {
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
          proximity * aPenalty * cBonus * cooldownPenalty * matrixWeight * yBonus;
      if (finalScore <= 0.0) continue; // hard-cooled (distance-1) artist

      if (cooldownPenalty < 1.0) {
        tierB.add(_ScoredTrack(track, finalScore));
      } else {
        tierA.add(_ScoredTrack(track, finalScore));
      }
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
        final double pivotScore =
            proximity * pivotPenalty * _matrixWeight(pivotEnriched.author);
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
      AppLogger.log('[SameGenre] Both tiers empty. ShuffleLibrary safety fallback.', name: _logTag);
      return _shuffleLibrary(current, exclude);
    }

    pickPool.sort((a, b) => b.score.compareTo(a.score));

    final int selectionRange = min(6, pickPool.length);
    final int pickedIndex = _random.nextInt(selectionRange);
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

  /// Same Artist: strict artist match (the spec's "Every single
  /// appended song must belong to the said artist"). Spec 2F
  /// adds a soft year-distance bonus — the pool is every
  /// same-artist candidate (online + local crate), and the
  /// roulette wheel is biased toward tracks closer in
  /// [Track.year] to the most recent same-artist play in
  /// [history] (falling back to the seed's year). The genre
  /// BFS sweep from the pre-2F implementation is dropped: with
  /// year-distance scoring, "any same-artist track" is the
  /// right shape for the pool — genre adjacency is no longer
  /// the priority signal.
  Future<Track?> _sameArtist(
    Track current,
    Set<String> exclude,
    List<Track> history,
  ) async {
    final artist = current.author;
    if (artist == null || artist.isEmpty) {
      AppLogger.log('Same Artist: Seed artist is null or empty.', name: _logTag);
      return null;
    }

    // Spec 2F: find the anchor year. If the user just played
    // another track by the same artist (history[0] is a
    // same-artist hit), use that track's year so the
    // year-distance is measured from the "current album
    // session" the user is in, not from the track that just
    // ended. If no recent same-artist play exists, fall
    // back to the seed's own year.
    int? anchorYear = current.year;
    for (final h in history) {
      if (_artistMatches(h.author, artist)) {
        anchorYear = h.year ?? anchorYear;
        break;
      }
    }

// Collect every candidate. Online-first via the harvest
      // service (considering the user spec: "Library usage
      // should be used when I am fully offline"). For
      // [_sameArtist] we bend the harvest query to the artist
      // name so YouTube returns tracks BY that artist rather
      // than tracks OF that genre.
      final gathered = await _gatherOnlineFirstCandidates(
        current: current,
        exclude: exclude,
        operatingGenre: current.genre ?? _sessionAnchorGenre,
        operatingCountry: _sessionAnchorCountry,
        queryOverride: artist,
      );
      final uniqueCandidates = <Track>[];
      for (final t in gathered.candidates.values) {
        if (_isNoiseTrack(t)) continue;
        uniqueCandidates.add(t);
      }
      if (uniqueCandidates.isEmpty) {
      AppLogger.log('Same Artist: candidate pool is empty.', name: _logTag);
      return null;
    }

    // Filter to same-artist only — the spec is strict: "Every
    // single appended song must belong to the said artist".
    final sameArtist = uniqueCandidates
        .where((t) => _artistMatches(t.author, artist))
        .toList(growable: false);
    if (sameArtist.isEmpty) {
      AppLogger.log(
        'Same Artist: No matching track found for artist "$artist".',
        name: _logTag,
      );
      return null;
    }

    // Score by year distance from the anchor. Pool order
    // is the dedupe order (online first, then crate), so
    // the cumulative-sum anchor is deterministic. Only
    // candidates with a strictly positive bonus enter the
    // wheel — and since the bonus floor is 0.2, every
    // same-artist candidate qualifies (assuming both
    // years are known).
    final scoredPool = <MapEntry<Track, double>>[];
    double cumulativeScoreSum = 0.0;
    for (final track in sameArtist) {
      final yBonus = _yearDistanceBonus(anchorYear, track.year);
      cumulativeScoreSum += yBonus;
      scoredPool.add(MapEntry<Track, double>(track, cumulativeScoreSum));
    }

    // Random-zero-sum fallback: if the bonus collapsed to
    // 0.0 (impossible with the current 0.2 floor, but
    // future-proofed), pick a random same-artist candidate
    // via the injected RNG to preserve unpredictable
    // variance — never deterministically alphabetise.
    if (cumulativeScoreSum == 0.0) {
      final fallbackIndex = _random.nextInt(sameArtist.length);
      final fallbackTrack = sameArtist[fallbackIndex];
      AppLogger.log(
        'Same Artist: Cumulative score collapsed to 0; random fallback '
        'selected index $fallbackIndex -> ${fallbackTrack.title} (${fallbackTrack.id})',
        name: _logTag,
      );
      return fallbackTrack;
    }

    // Proportional fitness wheel: generate a uniform double
    // in [0, ΣS) and walk the cumulative array until the
    // running sum crosses the pointer. The first
    // same-artist candidate to do so wins. Because `_random`
    // is injected with a seeded instance in tests, the
    // selection is fully reproducible.
    final rouletteTarget = _random.nextDouble() * cumulativeScoreSum;
    for (final entry in scoredPool) {
      if (entry.value >= rouletteTarget) {
        final picked = entry.key;
        AppLogger.log(
          'Same Artist: Roulette wheel landed on '
          '${picked.title} (${picked.id}) at pointer=$rouletteTarget '
          '(cumulative=${entry.value}, anchorYear=${anchorYear ?? "null"}, '
          'trackYear=${picked.year ?? "null"}, yBonus='
          '${_yearDistanceBonus(anchorYear, picked.year).toStringAsFixed(2)}).',
          name: _logTag,
        );
        return picked;
      }
    }
    // Defensive tail-return: floating-point rounding can
    // leave the last cumulative entry just below the
    // pointer; the trailing candidate is the
    // lowest-priority same-artist match and is the safest
    // pick in that edge case.
    return scoredPool.last.key;
  }

  Future<Track?> _smartDj(
    Track current,
    Set<String> exclude,
    List<Track> history,
    AutoDJMode baseMode, {
    bool bypassCountryLock = false,
  }) async {
    // 1. Buffer: pre-validated first-out (same pattern as
    //    [_similarSongs]). Smart DJ's scoring shape is
    //    mode-dependent, but once a candidate is scored and
    //    buffered it admits all the same gates (exclude /
    //    dedup / rotation / cooldown).
    while (_validatedBuffer.isNotEmpty) {
      final buffered = _validatedBuffer.first;
      if (buffered.generation != _bufferGeneration) {
        _validatedBuffer.removeFirst();
        continue; // stale — from a prior anchor / mode
      }
      final Track t = buffered.track;
      if (exclude.contains(t.id) ||
          _globalPlaybackHistory.contains(t.id) ||
          _isRotationBlocked(t.author) ||
          _getArtistCooldownPenalty(t.author) == 0.0) {
        _validatedBuffer.removeFirst();
        continue; // no longer eligible
      }
      _validatedBuffer.removeFirst();
      registerTrackPlayed(t.id);
      _bumpSessionPlayCount(t.author);
      AppLogger.log('[SmartDJ] Buffer pop: ${t.title} by ${t.author} '
          '(Score: ${buffered.score.toStringAsFixed(3)})', name: _logTag);
      return t;
    }

    // 2. Seed genres: prefer the locked session anchor (manual
    //    play / arm-time) so auto-queued tracks can no longer
    //    drift Smart DJ's operating taste. Falls back to the
    //    enrichment read of the now-playing track when the
    //    anchor is not set (cold boot path).
    final List<String> seedNormalizedGenres;
    if (_sessionAnchorGenre != null) {
      seedNormalizedGenres = <String>[
        _sessionAnchorGenre!,
        ..._sessionAnchorSubGenres,
      ];
    } else if (_genreEnrichment != null) {
      seedNormalizedGenres = await _genreEnrichment.readNormalized(current);
    } else {
      seedNormalizedGenres = <String>[];
    }
    final String? seedGenre = _sessionAnchorGenre ??
        (seedNormalizedGenres.isNotEmpty
            ? seedNormalizedGenres.first
            : (_isUnknownGenre(current.genre) ? null : current.genre));

    if (seedGenre == null) {
      AppLogger.log('[SmartDJ] Seed has no usable genre; null-genre hard block → ShuffleLibrary.', name: _logTag);
      return _shuffleLibrary(current, exclude);
    }

    // 3. Seed country: anchor-first; else enriched seed country;
    //    else the enrichment resolver. Same precedence as
    //    [_similarSongs] / [_sameGenre] v2.
    final String? seedCountry = _sessionAnchorCountry ??
        (current.country != null
            ? current.country!.trim().toUpperCase()
            : (_genreEnrichment != null
                ? await _genreEnrichment.resolveCountry(current)
                : null));

    // 4. Gather candidate pool
    final crate = await _getPairedCandidatePool(baseMode, current, exclude, history);
    if (crate.isEmpty) {
      AppLogger.log('[SmartDJ] Crate is empty.', name: _logTag);
      return null;
    }

    // 5. Null-genre hard block: candidates with null/unknown genre are excluded entirely
    final enriched = <Track>[];
    for (final t in crate) {
      if (exclude.contains(t.id)) continue;
      if (_isNoiseTrack(t)) continue;
      final ec = await _enrichCandidate(t);
      if (ec != null) enriched.add(ec);
    }
    AppLogger.log('[SmartDJ] After null-genre hard block: ${enriched.length}/${crate.length} candidates remain.', name: _logTag);

    if (enriched.isEmpty) {
      AppLogger.log('[SmartDJ] All candidates dropped by null-genre hard block.', name: _logTag);
      return null;
    }

    // 6. Meta-controller scoring. Smart DJ no longer runs the
    //    hardcoded 10-tier cascade — instead it delegates to
    //    [smartDjMetaScore] in `mode_scorers.dart`, which calls
    //    each mode's pure scorer (sameGenre / similar / timeTravel
    //    / country / deepCuts) and blends the results with
    //    cross-cutting meta-signals (markov / affinity / diversity)
    //    using context-aware [SessionWeights]. The two-tier
    //    (cooled vs non-cooled) split is the ONLY post-processing
    //    step kept here; the scoring itself lives in the meta-controller.
    final List<_ScoredTrack> tierA = [];
    final List<_ScoredTrack> tierB = [];

    // Annotate each enriched track with its full matrix genre list
    // (primary + subGenres) up front so both the meta-scorer
    // (deepCuts needs allGenres) and the genre-similarity closure
    // can read it without re-hitting the matrix per scorer.
    final annotated = <_AnnotatedCandidate>[];
    for (final t in enriched) {
      if (_isRotationBlocked(t.author)) continue;
      if (_isRegionLocked(
          seedCountry: seedCountry,
          candidateCountry: t.country,
          bypassCountryLock: bypassCountryLock)) {
        continue;
      }
      final List<String> candidateGenres;
      if (_genreEnrichment != null) {
        final pick = _genreEnrichment!.readMatrixFor(t);
        candidateGenres = pick?.allGenres ??
            (t.genre != null && !_isUnknownGenre(t.genre)
                ? <String>[t.genre!]
                : const <String>[]);
      } else {
        candidateGenres = (t.genre != null && !_isUnknownGenre(t.genre))
            ? <String>[t.genre!]
            : const <String>[];
      }
      annotated.add(_AnnotatedCandidate(t, candidateGenres));
    }

    // Anchor year: Smart DJ has no dedicated `_sessionAnchorYear`
    // field — we use the now-playing track's year, same as
    // [_timeTravel] (line 2800). Falls back to the most recent
    // history row's year when the seed track has none.
    int? anchorYear = current.year;
    if (anchorYear == null) {
      for (final h in history) {
        if (h.year != null) {
          anchorYear = h.year;
          break;
        }
      }
    }

    // Anchor's full genre set (primary + subGenres) — used by
    // the deepCuts scorer as the Jaccard denominator.
    final Set<String> anchorGenres = <String>{
      if (seedGenre != null) seedGenre!,
      ..._sessionAnchorSubGenres,
    };

    // Rotation set: the BFS depth-1 expansion + curated subGenres.
    // Same construction as [_sameGenre] (line 1982).
    final Set<String> rotationSet = <String>{};
    if (_sessionAnchorSubGenres.isNotEmpty) {
      rotationSet.addAll(_sessionAnchorSubGenres);
    }
    if (seedGenre != null) {
      rotationSet.add(seedGenre!);
      rotationSet.addAll(_graph.neighborsOf(seedGenre!).keys);
    }

    // Recent session artists (lowercased) — feeds the diversity
    // meta-signal (0.3 for any artist already heard this session).
    final List<String> recentArtistsLower = history
        .map((h) => h.author?.toLowerCase())
        .whereType<String>()
        .toList(growable: false);

    final String? seedArtistLower = current.author?.toLowerCase();

    // Precompute the genre-similarity closure over the anchor's
    // FULL genre set so a candidate whose matrix primary differs
    // from the seed's but whose sub-genres match still scores well.
    final List<String> anchorGenresList =
        anchorGenres.toList(growable: false);
    double genreSimilarityFor(Track candidate) {
      final engine = _similarityEngine;
      if (engine == null) return 0.0;
      final List<String> candGenres;
      if (_genreEnrichment != null) {
        final pick = _genreEnrichment!.readMatrixFor(candidate);
        candGenres = pick?.allGenres ??
            (candidate.genre != null && !_isUnknownGenre(candidate.genre)
                ? <String>[candidate.genre!]
                : const <String>[]);
      } else {
        candGenres =
            (candidate.genre != null && !_isUnknownGenre(candidate.genre))
                ? <String>[candidate.genre!]
                : const <String>[];
      }
      if (candGenres.isEmpty) return 0.0;
      return engine.score(anchorGenresList, candGenres);
    }

    // Markov temporal corpus: empirical transition frequency of
    // the seed artist → every other artist over the full history.
    // Built once per resolveNext so the per-candidate markov term
    // is a single Map lookup.
    final bool isColdStart = history.length < 3;
    final Map<String, int> transitionFreq = <String, int>{};
    int totalTransitionsFromSeed = 0;
    if (!isColdStart && seedArtistLower != null) {
      for (int i = 0; i < history.length - 1; i++) {
        final cur = history[i].author?.toLowerCase();
        final nxt = history[i + 1].author?.toLowerCase();
        if (cur == seedArtistLower &&
            nxt != null &&
            nxt != seedArtistLower) {
          transitionFreq[nxt] = (transitionFreq[nxt] ?? 0) + 1;
          totalTransitionsFromSeed++;
        }
      }
    }
    final int temporalDenominator = totalTransitionsFromSeed +
        (transitionFreq.length > 0 ? transitionFreq.length : 1);

    // Liked-affinity closure — wraps the existing static helper.
    final Set<String> topLikedArtistsLower =
        _topLikedArtists.map((a) => a.toLowerCase()).toSet();
    final Set<String> topLikedGenresLower = _topLikedGenres.toSet();
    double likedAffinityForTrack(Track candidate) {
      return likedAffinityFor(
        <String, dynamic>{
          'id': candidate.id,
          'author': candidate.author,
          'genre': candidate.genre,
        },
        topLikedArtistsLower,
        topLikedGenresLower,
      );
    }

    // ScoringContext: immutable bundle passed to every mode scorer.
    // The closures read live service state (cooldown queue, matrix,
    // rotation counters) so the scorers stay pure.
    final scoringCtx = ScoringContext(
      anchorGenre: seedGenre,
      anchorCountry: seedCountry,
      anchorYear: anchorYear,
      anchorSubGenres: List<String>.unmodifiable(_sessionAnchorSubGenres),
      anchorGenres: anchorGenres,
      rotationSet: rotationSet,
      topLikedArtistsLower: topLikedArtistsLower,
      topLikedGenresLower: topLikedGenresLower,
      sessionArtistPlayCount: _sessionArtistPlayCount,
      recentArtistsLower: recentArtistsLower,
      seedArtistLower: seedArtistLower,
      graph: _graph,
      countryBonusService: _countryBonusService,
      cooldownPenalty: _getArtistCooldownPenalty,
      matrixWeight: _matrixWeight,
      artistDecayPenalty: (Track c) => _artistDecayPenalty(c, history),
      isRotationBlocked: _isRotationBlocked,
      isRegionLocked: _isRegionLocked,
    );

    // SessionContext → SessionWeights. These context-aware shifts
    // (anchor age, genre fatigue, country skew, cold start, depth,
    // sub-genre richness) replace the static 10-tier cascade.
    final sessionCtx = _buildSessionContext(
      anchorYear: anchorYear,
      history: history,
      seedGenre: seedGenre,
    );
    final weights = SessionWeights.computeFrom(sessionCtx);

    AppLogger.log(
      '[SmartDJ] Meta-scorer: ${annotated.length} candidates, '
      'weights(g=${weights.sameGenre.toStringAsFixed(2)}, '
      's=${weights.similar.toStringAsFixed(2)}, '
      't=${weights.timeTravel.toStringAsFixed(2)}, '
      'c=${weights.country.toStringAsFixed(2)}, '
      'd=${weights.deepCuts.toStringAsFixed(2)}, '
      'm=${weights.markov.toStringAsFixed(2)}, '
      'a=${weights.affinity.toStringAsFixed(2)}, '
      'v=${weights.diversity.toStringAsFixed(2)}), '
      'cold=$isColdStart, anchorYear=$anchorYear',
      name: _logTag,
    );

    for (final ac in annotated) {
      final t = ac.track;
      final bundle = smartDjMetaScore(
        scoringCtx,
        t,
        weights: weights,
        genreSimilarity: genreSimilarityFor,
        likedAffinity: likedAffinityForTrack,
        transitionFreq: transitionFreq,
        temporalDenominator: temporalDenominator,
        useColdStart: isColdStart,
        candidateGenres: ac.genres,
        bypassCountryLock: bypassCountryLock,
      );

      final double finalScore = bundle.blend;
      if (finalScore <= 0.0) continue;

      // Two-tier split: non-cooled (penalty == 1.0) → TierA;
      // cooled (penalty < 1.0) → TierB. Same rule as the original
      // cascade and as [_similarSongs] / [_sameGenre] v2.
      final cooldown = _getArtistCooldownPenalty(t.author);
      if (cooldown < 1.0) {
        tierB.add(_ScoredTrack(t, finalScore));
      } else {
        tierA.add(_ScoredTrack(t, finalScore));
      }
    }

    // 7. Two-tier selection. Same rule as [_similarSongs] /
    //    [_sameGenre] v2: when TierA has ≥5 survivors, pick from
    //    TierA only; else mix TierB in.
    final List<_ScoredTrack> scoredPool;
    if (tierA.length >= 5) {
      scoredPool = tierA;
    } else if (tierA.isNotEmpty) {
      scoredPool = tierA..addAll(tierB);
    } else if (tierB.isNotEmpty) {
      scoredPool = tierB;
    } else {
      AppLogger.log('[SmartDJ] Both tiers empty. ShuffleLibrary safety fallback.', name: _logTag);
      return _shuffleLibrary(current, exclude);
    }

    scoredPool.sort((a, b) => b.score.compareTo(a.score));
    final int selectionRange = min(6, scoredPool.length);
    final int pickedIndex = _random.nextInt(selectionRange);
    final Track pick = scoredPool[pickedIndex].track;

    // 8. Buffer: push remaining top-K for next call (skip the
    //    one we picked). Each entry carries the generation
    //    token so a fresh anchor / mode switch invalidates
    //    stale picks.
    final int gen = _bufferGeneration;
    int pushed = 0;
    for (int i = 0; i < scoredPool.length && pushed < _validatedBufferSize; i++) {
      if (i == pickedIndex) continue;
      final entry = scoredPool[i];
      if (entry.track.id == pick.id) continue;
      _validatedBuffer.add(_ScoredTrack.withGeneration(
          entry.track, entry.score, gen, false));
      pushed++;
    }

    registerTrackPlayed(pick.id);
    _bumpSessionPlayCount(pick.author);

    AppLogger.log(
      '[SmartDJ] Chosen: ${pick.title} by ${pick.author} '
      '(Score: ${scoredPool[pickedIndex].score.toStringAsFixed(3)}, '
      'tierA=${tierA.length}, tierB=${tierB.length}, buffer=${_validatedBuffer.length})',
      name: _logTag,
    );
    return pick;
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
    while (_validatedBuffer.isNotEmpty) {
      final buffered = _validatedBuffer.first;
      if (buffered.generation != _bufferGeneration) {
        _validatedBuffer.removeFirst();
        continue; // stale
      }
      final Track t = buffered.track;
      if (exclude.contains(t.id) ||
          _globalPlaybackHistory.contains(t.id) ||
          _isRotationBlocked(t.author) ||
          _getArtistCooldownPenalty(t.author) == 0.0) {
        _validatedBuffer.removeFirst();
        continue;
      }
      _validatedBuffer.removeFirst();
      registerTrackPlayed(t.id);
      _bumpSessionPlayCount(t.author);
      AppLogger.log('[TimeTravel] Buffer pop: ${t.title} by ${t.author} '
          '(Score: ${buffered.score.toStringAsFixed(3)})', name: _logTag);
      return t;
    }

    // 2. Anchor year = seed's year. We don't store year on the
    //    session anchor, so we read it from the now-playing track
    //    (the manual play that locked the anchor in the first
    //    place). Null year → no era to anchor on → fallback.
    final int? anchorYear = current.year;
    if (anchorYear == null) {
      AppLogger.log('[TimeTravel] Seed has no year; falling back to ShuffleLibrary.', name: _logTag);
      return _shuffleLibrary(current, exclude);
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

    for (final candidate in uniqueCandidates.values) {
      if (exclude.contains(candidate.id)) continue;
      if (_globalPlaybackHistory.contains(candidate.id)) continue;
      if (_isRotationBlocked(candidate.author)) continue;

      final Track? enriched = await _enrichCandidate(candidate);
      if (enriched == null) continue;

      if (_isRegionLocked(
        seedCountry: operatingCountry,
        candidateCountry: enriched.country,
        bypassCountryLock: bypassCountryLock,
      )) {
        continue;
      }

      // Year gate: ±5 → 1.0, ±10 → 0.5, else drop.
      final int? candYear = enriched.year;
      if (candYear == null) continue; // no year, can't era-match
      final int yearDelta = (candYear - anchorYear).abs();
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
      AppLogger.log('[TimeTravel] Both tiers empty. ShuffleLibrary safety fallback.', name: _logTag);
      return _shuffleLibrary(current, exclude);
    }

    pickPool.sort((a, b) => b.score.compareTo(a.score));

    final int selectionRange = min(6, pickPool.length);
    final int pickedIndex = _random.nextInt(selectionRange);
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
    while (_validatedBuffer.isNotEmpty) {
      final buffered = _validatedBuffer.first;
      if (buffered.generation != _bufferGeneration) {
        _validatedBuffer.removeFirst();
        continue; // stale
      }
      final Track t = buffered.track;
      if (exclude.contains(t.id) ||
          _globalPlaybackHistory.contains(t.id) ||
          _isRotationBlocked(t.author) ||
          _getArtistCooldownPenalty(t.author) == 0.0) {
        _validatedBuffer.removeFirst();
        continue;
      }
      _validatedBuffer.removeFirst();
      registerTrackPlayed(t.id);
      _bumpSessionPlayCount(t.author);
      AppLogger.log('[CountryTour] Buffer pop: ${t.title} by ${t.author} '
          '(Score: ${buffered.score.toStringAsFixed(3)})', name: _logTag);
      return t;
    }

    // 2. Operating country: anchor first; else enriched seed
    //    country; else null → no tour to run.
    Track? seed = await _enrichCandidate(current);
    final String? operatingCountry =
        _sessionAnchorCountry ?? seed?.country;
    final String? operatingGenre = _sessionAnchorGenre ?? seed?.genre;

    if (operatingCountry == null) {
      AppLogger.log('[CountryTour] No operating country; falling back to ShuffleLibrary.', name: _logTag);
      return _shuffleLibrary(current, exclude);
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
      AppLogger.log('[CountryTour] Both tiers empty. ShuffleLibrary safety fallback.', name: _logTag);
      return _shuffleLibrary(current, exclude);
    }

    pickPool.sort((a, b) => b.score.compareTo(a.score));

    final int selectionRange = min(6, pickPool.length);
    final int pickedIndex = _random.nextInt(selectionRange);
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

  /// Deep Cuts: inverts the liked-affinity bias; surfaces artists
  /// the user hasn't heard much, sharing **≥2 genres** with the
  /// seed. The discovery angle is taste-within-unfamiliarity —
  /// the candidate must overlap with the seed's genres, but its
  /// artist must NOT be one of the user's Top-5 Liked Artists,
  /// and must NOT have been played ≥3 times in the current
  /// session.
  ///
  /// Scoring shape (Jaccard-like):
  ///   overlap_count / max(anchor_genres_count, candidate_genres_count)
  /// Shared gates: rotation cap, suppression, global dedup,
  /// two-tier sort, buffer fill, eager warm-up.
  Future<Track?> _deepCuts(
    Track current,
    Set<String> exclude,
    List<Track> history,
    bool bypassCountryLock,
  ) async {
    // 1. Buffer: pre-validated first-out.
    while (_validatedBuffer.isNotEmpty) {
      final buffered = _validatedBuffer.first;
      if (buffered.generation != _bufferGeneration) {
        _validatedBuffer.removeFirst();
        continue; // stale
      }
      final Track t = buffered.track;
      if (exclude.contains(t.id) ||
          _globalPlaybackHistory.contains(t.id) ||
          _isRotationBlocked(t.author) ||
          _getArtistCooldownPenalty(t.author) == 0.0) {
        _validatedBuffer.removeFirst();
        continue;
      }
      _validatedBuffer.removeFirst();
      registerTrackPlayed(t.id);
      _bumpSessionPlayCount(t.author);
      AppLogger.log('[DeepCuts] Buffer pop: ${t.title} by ${t.author} '
          '(Score: ${buffered.score.toStringAsFixed(3)})', name: _logTag);
      return t;
    }

    // 2. Anchor genres: prefer the user-curated sub-genres from
    //    the enrichment modal; else the anchor's primary genre;
    //    else the seed's single genre (with a one-element list).
    final Set<String> anchorGenres;
    if (_sessionAnchorSubGenres.isNotEmpty) {
      anchorGenres = _sessionAnchorSubGenres.toSet();
    } else if (_sessionAnchorGenre != null) {
      anchorGenres = <String>{_sessionAnchorGenre!};
    } else if (!_isUnknownGenre(current.genre)) {
      anchorGenres = <String>{current.genre!};
    } else {
      anchorGenres = <String>{};
    }

    if (anchorGenres.isEmpty) {
      AppLogger.log('[DeepCuts] No anchor genres to overlap on; falling back to ShuffleLibrary.', name: _logTag);
      return _shuffleLibrary(current, exclude);
    }

    // 3. Session anchor: country feeds the regional gate; genre
    //    feeds the harvester warm-up.
    Track? seed = await _enrichCandidate(current);
    final String? operatingGenre = _sessionAnchorGenre ?? seed?.genre;
    final String? operatingCountry = _sessionAnchorCountry ?? seed?.country;

    if (operatingGenre != null) {
      _harvestService?.onTrackStarted(operatingGenre, country: operatingCountry);
    }

    // Precompute the lowercased Top-Liked-Artists set so we can
    // hard-drop any candidate whose artist is in the user's
    // Top-5 (we want unfamiliar artists, not the usual suspects).
    final Set<String> topLikedArtistsLower =
        _topLikedArtists.map((a) => a.toLowerCase()).toSet();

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

    // 5. Two-tier scored pool. The overlap gate (≥2 genres) is
    //    the primary signal; the unfamiliar-artist gate (not in
    //    Top-5 Liked, not played ≥3 times this session) is the
    //    discovery filter. Score is Jaccard-like.
    final List<_ScoredTrack> tierA = [];
    final List<_ScoredTrack> tierB = [];

    for (final candidate in uniqueCandidates.values) {
      if (exclude.contains(candidate.id)) continue;
      if (_globalPlaybackHistory.contains(candidate.id)) continue;
      if (_isRotationBlocked(candidate.author)) continue;

      final Track? enriched = await _enrichCandidate(candidate);
      if (enriched == null) continue;

      if (_isRegionLocked(
        seedCountry: operatingCountry,
        candidateCountry: enriched.country,
        bypassCountryLock: bypassCountryLock,
      )) {
        continue;
      }

      // Candidate's genres: prefer the enrichment read (which
      // yields the matrix-normalised multi-genre set); fall back
      // to the single normalised genre on the track itself.
      final List<String> candGenres;
      if (_genreEnrichment != null) {
        candGenres = await _genreEnrichment.readNormalized(enriched);
      } else {
        candGenres = _isUnknownGenre(enriched.genre)
            ? const <String>[]
            : <String>[enriched.genre!];
      }
      if (candGenres.isEmpty) continue; // nothing to overlap on

      final Set<String> candGenreSet = candGenres.toSet();
      final int overlap = anchorGenres.intersection(candGenreSet).length;
      if (overlap < 2) continue; // Deep Cuts requires ≥2 genre overlap

      // Unfamiliar-artist gate: drop if the candidate's artist is
      // in the user's Top-5 Liked, or has been played ≥3 times
      // this session (the rotation cap threshold for Deep Cuts
      // is stricter than the engine-wide 2-per-session cap
      // because the whole point is discovery).
      final String? author = enriched.author;
      if (author != null && author.trim().isNotEmpty) {
        final authorLower = author.trim().toLowerCase();
        if (topLikedArtistsLower.contains(authorLower)) continue;
        if ((_sessionArtistPlayCount[authorLower] ?? 0) >= 3) continue;
      }

      // Jaccard-like score.
      final int denom = anchorGenres.length > candGenreSet.length
          ? anchorGenres.length
          : candGenreSet.length;
      final double overlapScore = overlap / denom;

      final double cooldownPenalty = _getArtistCooldownPenalty(enriched.author);
      final double matrixWeight = _matrixWeight(enriched.author);
      final double yBonus = _yearDistanceBonus(seed?.year ?? current.year, enriched.year);
      final double finalScore = overlapScore * cooldownPenalty * matrixWeight * yBonus;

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
      AppLogger.log('[DeepCuts] Both tiers empty. ShuffleLibrary safety fallback.', name: _logTag);
      return _shuffleLibrary(current, exclude);
    }

    pickPool.sort((a, b) => b.score.compareTo(a.score));

    final int selectionRange = min(6, pickPool.length);
    final int pickedIndex = _random.nextInt(selectionRange);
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
      '[DeepCuts] anchorGenres=${anchorGenres.length} tierA=${tierA.length} tierB=${tierB.length} buffer=${_validatedBuffer.length} '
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

  /// Builds the [SessionContext] used by [SessionWeights.computeFrom]
  /// to compute context-aware blend weights for the Smart DJ
  /// meta-controller. Called once per [_smartDj] invocation.
  SessionContext _buildSessionContext({
    int? anchorYear,
    required List<Track> history,
    String? seedGenre,
  }) {
    // Anchor is "old school" if it was released 15+ years ago.
    final currentYear = DateTime.now().year;
    final anchorIsOldSchool =
        anchorYear != null && (currentYear - anchorYear) >= 15;

    // Genre fatigue: last 5 history tracks all share the same
    // primary genre as the seed.
    bool genreFatigue = false;
    if (seedGenre != null && history.length >= 5) {
      final recent = history.take(5);
      genreFatigue = recent.every((t) => t.genre == seedGenre);
    }

    // Country skew: 60%+ of Top-5 Liked artists share one country.
    // Approximated here by checking if ≥3 of the top liked genres
    // map to a single country via _countryBonusService. Since
    // we don't store countries per liked artist directly, we fall
    // back to always-false when the bonus service is absent.
    final countrySkew = false; // conservative default

    // Cold start: fewer than 3 history rows.
    final isColdStart = history.length < 3;

    // Session depth: total unique tracks played.
    final sessionDepth = _sessionArtistPlayCount.values
        .fold<int>(0, (sum, count) => sum + count);

    // Rich sub-genres: anchor has 3+ curated sub-genres.
    final hasRichSubGenres = _sessionAnchorSubGenres.length >= 3;

    return SessionContext(
      anchorIsOldSchool: anchorIsOldSchool,
      genreFatigue: genreFatigue,
      countrySkew: countrySkew,
      isColdStart: isColdStart,
      sessionDepth: sessionDepth,
      hasRichSubGenres: hasRichSubGenres,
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

/// Entry in the Similar Songs rolling window, recording whether the
/// picked track was sourced online (for the 2-per-10 cap).
class _OnlineWindowEntry {
  final bool isOnline;
  const _OnlineWindowEntry({required this.isOnline});
}

/// Sentinel value for `firstWhere`'s `orElse` so we can return
/// `null` from a typed lookup without an `O(n)`-and-`is`-check
/// pattern at every call site.
class _SentinelTrack extends Track {
  const _SentinelTrack()
      : super(id: '__sentinel__', title: '__sentinel__');
}

/// Pairs an enriched [Track] with its fully-resolved genre list
/// (primary + subGenres from the artist matrix) so the Smart DJ
/// meta-scorer can read genres without hitting the matrix a second
/// time per scorer.
class _AnnotatedCandidate {
  final Track track;
  final List<String> genres;
  const _AnnotatedCandidate(this.track, this.genres);
}

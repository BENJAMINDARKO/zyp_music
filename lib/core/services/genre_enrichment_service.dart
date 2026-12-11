import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';

import '../../data/datasources/local/playlist_database.dart';
import '../../data/datasources/remote/musicbrainz_datasource.dart';
import '../../domain/entities/video.dart';
import '../config/metadata_sync_config.dart';
import '../utils/app_logger.dart';
import '../utils/normalise.dart';
import 'artist_learner.dart';
import 'genre_normalization_service.dart';

class GenreEnrichmentService {
  final MusicBrainzDataSource _mb;
  final PlaylistDatabase _db;
  final GenreNormalizationService _normalization;

  /// In-memory cache of the curated artist matrix loaded from
  /// `artists_matrix.json`. Keys are normalised artist names.
  Map<String, Map<String, dynamic>> _artistsMatrix = {};

  final Map<String, Future<void>> _inFlight = HashMap();
  final Queue<String> _fifo = Queue<String>();
  final Set<String> _queued = <String>{};
  Future<void> _worker = Future<void>.value();

  /// Loads the curated artist matrix into memory.
  ///
  /// The bundled `assets/data/artists_matrix.json` is always loaded
  /// first as the foundation. A CDN-override file in the app's
  /// documents directory is then merged ON TOP, so newly added
  /// bundled artists are never shadowed out by a stale CDN file.
  /// Dynamic entries override bundled keys for the same artist.
  Future<void> initialize() async {
    try {
      Map<String, Map<String, dynamic>> bundledMatrix = {};
      try {
        final bundledRaw =
            await rootBundle.loadString('assets/data/artists_matrix.json');
        final bundledDecoded = jsonDecode(bundledRaw) as Map<String, dynamic>;
        bundledMatrix = bundledDecoded.map(
          (key, value) => MapEntry(
            normalise(key),
            Map<String, dynamic>.from(value as Map),
          ),
        );
      } catch (e) {
        AppLogger.log(
          'Bundled artists_matrix.json failed to load: $e',
          name: 'GenreEnrichmentService',
        );
      }

      Map<String, Map<String, dynamic>> dynamicMatrix = {};
      try {
        final docDir = await getApplicationDocumentsDirectory();
        final dynamicFile =
            File('${docDir.path}/${MetadataSyncConfig.artistsFilename}');
        if (await dynamicFile.exists()) {
          final raw = await dynamicFile.readAsString();
          final decoded = jsonDecode(raw) as Map<String, dynamic>;
          dynamicMatrix = decoded.map(
            (key, value) => MapEntry(
              normalise(key),
              Map<String, dynamic>.from(value as Map),
            ),
          );
        }
      } catch (e) {
        AppLogger.log(
          'Dynamic ${MetadataSyncConfig.artistsFilename} failed to load: $e',
          name: 'GenreEnrichmentService',
        );
      }

      // Merge: bundled is the foundation; dynamic entries overlay on top so
      // a stale CDN file can't shadow newly bundled artists. Dynamic wins
      // on key collision (it carries the latest curated corrections).
      _artistsMatrix = {...bundledMatrix, ...dynamicMatrix};
      AppLogger.log(
        'matrix loaded: bundled=${bundledMatrix.length} '
        'dynamic=${dynamicMatrix.length} merged=${_artistsMatrix.length}',
        name: 'GenreEnrichmentService',
      );
    } catch (e) {
      _artistsMatrix = {};
      AppLogger.log(
        'initialize failed (both paths); matrix empty: $e',
        name: 'GenreEnrichmentService',
      );
    }
  }

  GenreEnrichmentService({
    required MusicBrainzDataSource mb,
    required PlaylistDatabase db,
    required GenreNormalizationService normalization,
  })  : _mb = mb,
        _db = db,
        _normalization = normalization;

  /// Synchronous path used by the Auto DJ routing layer when the
  /// seed track has no genre tag on the wire. Returns the cached
  /// genre list for the track's artist if the database already
  /// has one; otherwise returns an empty list so the caller can
  /// fall through to the existing dominant-genre interceptor.
  /// Never blocks on a network round-trip — that's
  /// [enqueueForEnrichment]'s job.
  Future<List<String>> readCached(Track track) async {
    final key = _keyFor(track);
    if (key == null) return const <String>[];

    // Short-circuit via the curated artist matrix
    final matrixEntry = _artistsMatrix[key];
    if (matrixEntry != null) {
      final genres = matrixEntry['genres'] as List<dynamic>?;
      if (genres != null && genres.isNotEmpty) {
        return genres.map((e) => e.toString()).toList();
      }
    }

    final cached = await _db.getCachedArtistGenres(key);
    if (cached == null) return const <String>[];
    return cached.rawGenres;
  }

  /// Resolves the ISO 3166-1 alpha-2 country code for [track]'s
  /// artist from the curated artist matrix or the MusicBrainz cache.
  /// Returns null when the artist is unknown or the data is missing.
  Future<String?> resolveCountry(Track track) async {
    final key = _keyFor(track);
    if (key == null) return null;
    final matrixEntry = _artistsMatrix[key];
    if (matrixEntry != null) {
      final country = matrixEntry['country'] as String?;
      if (country != null && country.isNotEmpty) return country.toUpperCase();
    }
    final cached = await _db.getCachedArtistGenres(key);
    return cached?.countryCode?.toUpperCase();
  }

  /// Synchronous read of the already-normalized matrix keys for
  /// [track]'s artist. Returns an empty list on cache miss or when
  /// the cache row predates Spec 2A (no `normalized_genres_json`
  /// column populated). Used by the AI DJ scoring engine on the
  /// hot path — it does NOT want to block on a dictionary lookup
  /// or a re-normalization pass. Spec 2A §3B.
  Future<List<String>> readNormalized(Track track) async {
    final key = _keyFor(track);
    if (key == null) return const <String>[];

    // Short-circuit via the curated artist matrix
    final matrixEntry = _artistsMatrix[key];
    if (matrixEntry != null) {
      final genres = matrixEntry['genres'] as List<dynamic>?;
      if (genres != null && genres.isNotEmpty) {
        return genres.map((e) => e.toString()).toList();
      }
    }

    final cached = await _db.getCachedArtistGenres(key);
    if (cached == null) return const <String>[];
    return cached.normalizedGenres;
  }

  /// Enriches [track] in place if a cached entry exists. Used by
  /// the Auto DJ routing layer immediately before it consults the
  /// dominant-genre interceptor so a previously-enriched artist
  /// can short-circuit the heuristic.
  Future<List<String>> enrichSync(Track track) async {
    return readCached(track);
  }

  /// Returns true when [normalisedKey] is present in the curated
  /// artist matrix. Used by the routing layer to decide whether to
  /// trigger the user-enrichment modal vs falling back to the
  /// floor score.
  bool containsArtist(String normalisedKey) {
    return _artistsMatrix.containsKey(normalisedKey);
  }

  /// Adds artists learned on this device, only where the matrix has no
  /// entry, so the synced matrix always wins.
  void addLearned(Iterable<LearnedArtist> artists) {
    for (final a in artists) {
      final key = normalise(cleanArtistName(a.name));
      if (key.isEmpty || _artistsMatrix.containsKey(key)) continue;
      _artistsMatrix[key] = {
        'display_name': a.name,
        if (a.country != null) 'country': a.country,
        'genres': a.genres,
      };
    }
  }

  /// Size of the in-memory artists matrix. Used for diagnostics:
  /// if [containsArtist] returns false for a known matrix artist
  /// (e.g. "black sherif"), the caller can log this count to tell
  /// whether the matrix is empty (load failed) vs missing the
  /// specific key (CDN file out of sync).
  int get matrixSize => _artistsMatrix.length;

  /// Every curated artist as (display name, country code, genres).
  Iterable<({String name, String? country, List<String> genres})>
      get curatedArtists sync* {
    for (final e in _artistsMatrix.entries) {
      final genres = (e.value['genres'] as List?)
              ?.map((g) => g.toString())
              .where((g) => g.isNotEmpty)
              .toList() ??
          const <String>[];
      if (genres.isEmpty) continue;
      yield (
        name: (e.value['display_name'] as String?) ?? e.key,
        country: (e.value['country'] as String?)?.toUpperCase(),
        genres: genres,
      );
    }
  }

  /// Synchronous matrix-only lookup. Hits the in-memory
  /// `_artistsMatrix` map only — no DB round-trip, no await,
  /// no future. The canonical use case is the AutoDJ session
  /// anchor lock: YouTube Music tracks carry an author channel
  /// but no genre tag, so when the user manually plays a track
  /// by an artist whose entry is in the curated matrix, the
  /// routing layer reads that artist's `(genre, subGenres,
  /// country)` here WITHOUT making `lockSessionAnchor`
  /// asynchronous.
  ///
  /// Returns `null` when:
  ///   * the track has no author,
  ///   * the matrix has no entry for the normalised author key,
  ///   * the entry has no genres list.
  ({String genre, String? country, String? displayName, List<String> allGenres})?
      readMatrixFor(Track track) {
    final key = _keyFor(track);
    if (key == null) return null;
    final entry = _artistsMatrix[key];
    if (entry == null) return null;
    final genres = entry['genres'] as List<dynamic>?;
    if (genres == null || genres.isEmpty) return null;
    final all =
        genres.map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
    if (all.isEmpty) return null;
    return (
      genre: all.first,
      country: entry['country'] as String?,
      displayName: entry['display_name'] as String?,
      allGenres: all,
    );
  }

  /// Cold-start seed picker. Returns a representative
  /// `(genre, country, displayName)` triple sourced from the
  /// first matrix entry that has a non-empty genre list, or
  /// `null` when the matrix is empty / has no genres.
  ///
  /// The user-facing semantic: when the device boots into
  /// AutoDJ with zero library and zero history, we still need
  /// a "taste anchor" so the [TrackHarvestService] has a real
  /// genre to query YouTube Music with. Without this, the
  /// harvester's `_tick` loop early-returns on a null
  /// `_activeGenre` and the entire auto-queue deadlocks.
  ///
  /// The first-matrix-entry heuristic is intentional: the
  /// matrix JSON is sorted alphabetically by normalised key,
  /// so the result is deterministic across boots (no RNG) and
  /// stable within a session. A user who dislikes the picked
  /// seed can simply lock a different anchor by manually
  /// playing a track.
  ({String genre, String? country, String? displayName, List<String> allGenres})?
      pickColdStartGenreCountry() {
    if (_artistsMatrix.isEmpty) return null;
    for (final entry in _artistsMatrix.entries) {
      final genres = entry.value['genres'] as List<dynamic>?;
      if (genres == null || genres.isEmpty) continue;
      final all = genres.map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
      if (all.isEmpty) continue;
      return (
        genre: all.first,
        country: entry.value['country'] as String?,
        displayName: entry.value['display_name'] as String?,
        allGenres: all,
      );
    }
    return null;
  }

  /// Scans the curated artist matrix for artists whose genre list
  /// overlaps with [genres] by at least [minGenreOverlap] entries.
  /// When the seed artist has a [country], entries sharing that
  /// country get priority (sorted first). Returns up to [limit]
  /// artist names (normalised keys, display-ready).
  List<String> findSimilarArtists({
    required List<String> genres,
    String? country,
    int minGenreOverlap = 2,
    int limit = 3,
  }) {
    if (_artistsMatrix.isEmpty || genres.isEmpty) return const [];

    final seedGenreSet = genres.toSet();
    final seedCountryNorm = country?.trim().toUpperCase();

    final scored = <_MatrixCandidate>[];

    for (final entry in _artistsMatrix.entries) {
      final data = entry.value;
      final matrixGenres = (data['genres'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const <String>[];
      final overlap = seedGenreSet.intersection(matrixGenres.toSet()).length;
      if (overlap < minGenreOverlap) continue;

      final matrixCountry = data['country'] as String?;
      final countryMatch = seedCountryNorm != null &&
          matrixCountry != null &&
          seedCountryNorm == matrixCountry.trim().toUpperCase();

      scored.add(_MatrixCandidate(
        name: entry.key,
        overlap: overlap,
        countryMatch: countryMatch,
      ));
    }

    scored.sort((a, b) {
      final cmp = b.overlap.compareTo(a.overlap);
      if (cmp != 0) return cmp;
      final countryCmp = (b.countryMatch ? 1 : 0).compareTo(a.countryMatch ? 1 : 0);
      if (countryCmp != 0) return countryCmp;
      return a.name.compareTo(b.name);
    });

    return scored.take(limit).map((c) => c.name).toList();
  }

  /// Fire-and-forget background enrichment. Coalesces concurrent
  /// requests for the same artist and walks the MusicBrainz gate
  /// serially via [MusicBrainzDataSource._enqueue]. Persists the
  /// result in the `artist_genres` table so the next call hits the
  /// cache. Returns immediately; the caller MUST NOT await this
  /// for routing decisions.
  void enqueueForEnrichment(Iterable<Track> tracks) {
    for (final t in tracks) {
      final key = _keyFor(t);
      if (key == null) continue;
      // Skip artists already resolved by the curated matrix
      if (_artistsMatrix.containsKey(key)) continue;
      if (_inFlight.containsKey(key)) continue;
      if (_queued.contains(key)) continue;
      _queued.add(key);
      _fifo.add(key);
    }
    if (_fifo.isEmpty) return;
    _worker = _worker.then((_) => _drain());
  }

  /// Awaitable barrier: resolves when the FIFO worker has drained
  /// every enqueued artist. Useful for tests that want to assert
  /// on the post-enrichment cache state without sleeping for the
  /// MusicBrainz 1-req/sec throttle. Safe to call when no work is
  /// in flight — returns immediately.
  Future<void> drain() {
    return _worker;
  }

  Future<void> _drain() async {
    while (_fifo.isNotEmpty) {
      final key = _fifo.removeFirst();
      _queued.remove(key);
      if (_inFlight.containsKey(key)) continue;
      final future = _enrichOne(key);
      _inFlight[key] = future;
      try {
        await future;
      } catch (e) {
        AppLogger.log(
          'Genre enrichment failed for $key: $e',
          name: 'GenreEnrichmentService',
        );
      } finally {
        _inFlight.remove(key);
      }
    }
  }

  Future<void> _enrichOne(String normalizedKey) async {
    final cached = await _db.getCachedArtistGenres(normalizedKey);
    if (cached != null && cached.rawGenres.isNotEmpty) return;
    final display = _displayForKey(normalizedKey);
    if (display == null) return;

    // Try MusicBrainz
    final match = await _mb.searchArtist(display);
    if (match == null) return;
    final entries = await _mb.getArtistGenres(match.mbid);
    if (entries.isEmpty) {
      final confidence = match.score;
      await _db.cacheArtistGenres(
        normalizedArtist: normalizedKey,
        displayName: match.name,
        mbid: match.mbid,
        genres: const [],
        normalizedGenres: const [],
        confidence: confidence,
        countryCode: match.country,
      );
      return;
    }
    entries.sort((a, b) => b.count.compareTo(a.count));
    final names = entries.map((e) => e.name).toList(growable: false);
    final normalizedGenres = _normalization.normalizeAll(names);
    final confidence = match.score;
    await _db.cacheArtistGenres(
      normalizedArtist: normalizedKey,
      displayName: match.name,
      mbid: match.mbid,
      genres: names,
      normalizedGenres: normalizedGenres,
      confidence: confidence,
      countryCode: match.country,
    );
  }

  String? _keyFor(Track t) {
    final author = t.author?.trim();
    if (author == null || author.isEmpty) return null;
    // Strip the YouTube Music "- Topic" suffix before normalisation.
    // Without this, "Kwesi Arthur - Topic" normalises to
    // "kwesi arthur topic" and misses the matrix key "kwesi arthur".
    final cleanedAuthor = cleanArtistName(author);
    return normalise(cleanedAuthor);
  }

  String? _displayForKey(String key) {
    return key;
  }
}

/// Lightweight sort key for the matrix scan in [findSimilarArtists].
class _MatrixCandidate {
  final String name;
  final int overlap;
  final bool countryMatch;
  const _MatrixCandidate({
    required this.name,
    required this.overlap,
    required this.countryMatch,
  });
}

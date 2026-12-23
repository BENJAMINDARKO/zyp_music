import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';

import '../../data/datasources/local/playlist_database.dart';
import '../../domain/entities/video.dart';
import '../config/metadata_sync_config.dart';
import '../utils/app_logger.dart';
import '../utils/normalise.dart';
import 'artist_learner.dart';

class GenreEnrichmentService {
  final PlaylistDatabase _db;

  /// In-memory cache of the curated artist matrix loaded from
  /// `artists_matrix.json`. Keys are normalised artist names.
  Map<String, Map<String, dynamic>> _artistsMatrix = {};

  /// Home countries by artist key, where the matrix has a region
  /// ("FR-EU") or the wrong country. For the stats only: the Auto DJ scores
  /// with the matrix's own codes.
  Map<String, String> _homeCountries = {};

  /// Keys in [_artistsMatrix] that were learned on this device.
  final Set<String> _learnedKeys = <String>{};

  /// Loads the curated artist matrix into memory.
  ///
  /// The bundled `assets/data/artists_matrix.json` is always loaded
  /// first as the foundation. A CDN-override file in the app's
  /// documents directory is then merged ON TOP, so newly added
  /// bundled artists are never shadowed out by a stale CDN file.
  /// Dynamic entries override bundled keys for the same artist.
  Future<void> initialize() async {
    _unspacedKeys = null;
    await _loadHomeCountries();
    try {
      Map<String, Map<String, dynamic>> bundledMatrix = {};
      try {
        final bundledRaw =
            await rootBundle.loadString('assets/data/artists_matrix.json');
        final bundledDecoded = jsonDecode(bundledRaw) as Map<String, dynamic>;
        bundledMatrix = bundledDecoded.map(
          (key, value) => MapEntry(
            artistKey(key),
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
              artistKey(key),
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
      _learnedKeys.clear();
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

  GenreEnrichmentService({required PlaylistDatabase db}) : _db = db;

  Future<void> _loadHomeCountries() async {
    try {
      final raw = await rootBundle
          .loadString('assets/data/artist_home_countries.json');
      _homeCountries = {
        for (final e in (jsonDecode(raw) as Map<String, dynamic>).entries)
          if (e.value is List)
            for (final name in e.value as List) artistKey(name as String): e.key,
      };
    } catch (e) {
      AppLogger.log('artist_home_countries.json failed to load: $e',
          name: 'GenreEnrichmentService');
    }
  }

  /// Countries looked up for the artists in the listening history. The sure
  /// ones belong to the very artist who was heard, so they go first.
  Map<String, String> _sureHomes = const {};
  Map<String, String> _likelyHomes = const {};

  void useHomes(
      {required Map<String, String> sure, required Map<String, String> likely}) {
    _sureHomes = sure;
    _likelyHomes = likely;
  }

  /// The country the artist filed under [key] comes from; null when only a
  /// region, or nothing, is known.
  String? _homeOf(String key, {bool likely = true}) {
    final c = _sureHomes[key] ??
        _homeCountries[key] ??
        (_artistsMatrix[key]?['country'] as String?)?.toUpperCase();
    return c != null && c.length == 2 ? c : (likely ? _likelyHomes[key] : null);
  }

  /// The country [name] is surely from: on the list, or found by their id.
  String? sureHome(String name) => _homeOf(artistKey(name), likely: false);

  /// Artist keys by the same key without spaces, where only one has it.
  Map<String, String> get _unspaced => _unspacedKeys ??= () {
        final out = <String, String>{};
        final twice = <String>{};
        for (final k in {..._artistsMatrix.keys, ..._homeCountries.keys}) {
          final short = k.replaceAll(' ', '');
          if (out.putIfAbsent(short, () => k) != k) twice.add(short);
        }
        return out..removeWhere((k, _) => k.length < 4 || twice.contains(k));
      }();
  Map<String, String>? _unspacedKeys;

  /// Home country and genres of the artist credited as [author], for the
  /// stats. Null when nothing is known.
  ({String? country, List<String> genres})? factsFor(String author) {
    var key = _keyFor(Track(id: '', title: '', author: author));
    if (key == null) return null;
    if (!_artistsMatrix.containsKey(key) && !_homeCountries.containsKey(key)) {
      // "JAY-Z" is filed as "Jay Z".
      key = _unspaced[key.replaceAll(' ', '')] ?? key;
    }
    final country = _homeOf(key);
    final genres = [
      for (final g in (_artistsMatrix[key]?['genres'] as List?) ?? const [])
        if ('$g'.isNotEmpty) '$g',
    ];
    return country == null && genres.isEmpty
        ? null
        : (country: country, genres: genres);
  }

  /// Synchronous path used by the Auto DJ routing layer when the
  /// seed track has no genre tag on the wire. Returns the cached
  /// genre list for the track's artist if the database already
  /// has one; otherwise returns an empty list so the caller can
  /// fall through to the existing dominant-genre interceptor.
  /// Never asks the network; [ArtistLearner] does that.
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

    final cached = await _saved(track);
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
    final cached = await _saved(track);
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

    final cached = await _saved(track);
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

  /// Whether the built-in (or synced) list has genres for this artist.
  bool isCurated(String key) =>
      !_learnedKeys.contains(key) &&
      ((_artistsMatrix[key]?['genres'] as List?)?.isNotEmpty ?? false);

  /// What the built-in list says about the artist called [name].
  ({String? country, List<String> genres})? curated(String name) {
    final key = artistKey(name);
    if (!isCurated(key)) return null;
    final e = _artistsMatrix[key]!;
    return (
      country: (e['country'] as String?)?.toUpperCase(),
      genres: [for (final g in e['genres'] as List) g.toString()],
    );
  }

  /// Adds artists learned on this device. The built-in and synced lists
  /// always win; a newer answer replaces one learned before.
  void addLearned(Iterable<LearnedArtist> artists) {
    _unspacedKeys = null;
    for (final a in artists) {
      final key = artistKey(a.name);
      if (key.isEmpty || isCurated(key)) continue;
      _learnedKeys.add(key);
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

  /// Every curated artist as (display name, home country, genres).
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
        country: _homeOf(e.key),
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

  /// The key [t]'s artist is filed under: the whole credit when it is one
  /// act in the list ("Earth, Wind & Fire"), otherwise the first name.
  String? _keyFor(Track t) {
    final whole = artistKey(t.author);
    if (whole.isEmpty) return null;
    if (_artistsMatrix.containsKey(whole) || _homeCountries.containsKey(whole)) {
      return whole;
    }
    final lead = artistKey(leadArtist(t.author));
    return lead.isEmpty ? whole : lead;
  }

  /// What versions up to 1.5.0 saved for [t]'s artist, under their own key.
  Future<CachedArtistGenres?> _saved(Track t) async =>
      await _db.getCachedArtistGenres(normalise(cleanArtistName(t.author))) ??
      await _db.getCachedArtistGenres(normalise(leadArtist(t.author)));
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

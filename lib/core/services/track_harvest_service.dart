import 'dart:async';
import 'dart:collection';
import 'dart:math';

import '../../domain/entities/video.dart';

/// Keeps a few songs of the genre being played at hand for Auto DJ.
///
/// It searches when a song starts or songs are taken and few are left, and at
/// no other time: YouTube refuses everyone's searches once there are too many.
class TrackHarvestService {
  TrackHarvestService({
    required this.searchTracksByGenre,
    this.minJitterMs = 2000,
    this.maxJitterMs = 4500,
    this.poolRefillThreshold = 4,
    this.cacheTtl = const Duration(minutes: 20),
    this.retryAfter = const Duration(minutes: 2),
    Random? random,
    DateTime Function()? clock,
  })  : _random = random ?? Random(),
        _now = clock ?? DateTime.now;

  final Future<List<Track>> Function(String genre) searchTracksByGenre;
  final int minJitterMs;
  final int maxJitterMs;
  final int poolRefillThreshold;

  /// How long a search that found nothing new isn't repeated.
  final Duration cacheTtl;

  /// How long to leave a genre alone after a search that failed.
  final Duration retryAfter;
  final Random _random;
  final DateTime Function() _now;

  bool _filling = false;
  bool _stopped = false;
  Timer? _fillSoon;

  final Map<String, Queue<Track>> _pools = {};

  /// Until when not to search, by query.
  final Map<String, DateTime> _notBefore = {};
  final Set<String> _seenIdsThisSession = {};

  String? _activeGenre;
  String? _activeCountry;

  void onTrackStarted(String? genre, {String? country}) {
    if (genre == null || genre.isEmpty) return;
    _activeGenre = genre;
    _activeCountry = country;
    _pools.putIfAbsent(genre, () => Queue<Track>());
    _scheduleFill();
  }

  /// Eager warm-up: immediately fetches tracks for the given
  /// genre+country WITHOUT the normal jitter delay, for when the
  /// next pick needs them now.
  Future<void> forceWarmUp(String genre, {String? country}) async {
    if (genre.isEmpty) return;
    _activeGenre = genre;
    _activeCountry = country;
    await _search(genre, country != null ? '$genre $country' : genre);
  }

  List<Track> drain(String genre, {int count = 6}) {
    final pool = _pools[genre];
    if (pool == null || pool.isEmpty) return const [];
    final result = <Track>[];
    while (pool.isNotEmpty && result.length < count) {
      result.add(pool.removeFirst());
    }
    if (genre == _activeGenre) _scheduleFill();
    return result;
  }

  /// Pre-populates the pool for [genre] with the given [tracks].
  void fillNow(String genre, List<Track> tracks) => _add(genre, tracks);

  /// One-shot inline fetch. Used by the routing layer when the
  /// background pool is empty and results are needed immediately
  /// (cold-start / fresh-install path). Fills the pool (keyed by
  /// [genre]) and returns the fetched tracks. When [queryOverride]
  /// is provided, the YouTube search uses that string instead of
  /// [genre] — useful for region-weighted queries like
  /// `"Afrobeats GH"` while still maintaining a pool under the
  /// plain genre key.
  Future<List<Track>> inlineFetch(String genre, {String? queryOverride}) async {
    final results = await searchNow(queryOverride ?? genre);
    fillNow(genre, results);
    return results;
  }

  /// One-shot search without pool interaction. Used for the
  /// genre-artist pivot fallback: when genre-based search returns
  /// empty, the routing layer looks up a related artist from the
  /// enrichment matrix and searches by artist name instead.
  Future<List<Track>> searchNow(String query) async {
    try {
      return await searchTracksByGenre(query)
          .timeout(const Duration(seconds: 8));
    } catch (_) {
      return [];
    }
  }

  /// Auto DJ was turned off: nothing is needed until it is on again.
  void stop() {
    _activeGenre = null;
    _activeCountry = null;
    _fillSoon?.cancel();
  }

  void dispose() {
    _stopped = true;
    stop();
  }

  bool _isLow(String genre) =>
      (_pools[genre]?.length ?? 0) <= poolRefillThreshold;

  bool _maySearch(String query) {
    final until = _notBefore[query];
    return until == null || !_now().isBefore(until);
  }

  void _scheduleFill() {
    final genre = _activeGenre;
    if (_stopped || genre == null || !_isLow(genre)) return;
    _fillSoon?.cancel();
    final range = maxJitterMs - minJitterMs;
    final jitter = range > 0 ? minJitterMs + _random.nextInt(range) : minJitterMs;
    _fillSoon = Timer(Duration(milliseconds: jitter), _fill);
  }

  Future<void> _fill() async {
    final genre = _activeGenre;
    if (_stopped || _filling || genre == null || !_isLow(genre)) return;
    // Songs from their own country first, then the genre at large.
    final country = _activeCountry;
    final query = [if (country != null) '$genre $country', genre]
        .where(_maySearch)
        .firstOrNull;
    if (query == null) return;
    _filling = true;
    try {
      await _search(genre, query);
    } finally {
      _filling = false;
    }
  }

  Future<void> _search(String genre, String query) async {
    if (!_isLow(genre) || !_maySearch(query)) return;
    final results = await searchNow(query);
    // YouTube always finds something for a genre, so nothing means it failed.
    if (results.isEmpty) {
      _notBefore[query] = _now().add(retryAfter);
    } else {
      // It gives the same songs each time.
      _add(genre, results);
      _notBefore[query] = _now().add(cacheTtl);
    }
  }

  void _add(String genre, List<Track> tracks) {
    if (_seenIdsThisSession.length > 2000) _seenIdsThisSession.clear();
    final pool = _pools.putIfAbsent(genre, () => Queue<Track>());
    for (final t in tracks) {
      if (_seenIdsThisSession.add(t.id)) pool.add(t);
    }
  }
}

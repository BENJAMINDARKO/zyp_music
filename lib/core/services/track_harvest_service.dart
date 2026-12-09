import 'dart:async';
import 'dart:collection';
import 'dart:math';

import '../../domain/entities/video.dart';

class TrackHarvestService {
  TrackHarvestService({
    required this.searchTracksByGenre,
    this.maxConcurrentRequests = 2,
    this.minJitterMs = 2000,
    this.maxJitterMs = 4500,
    this.targetPoolSize = 12,
    this.poolRefillThreshold = 4,
    this.cacheTtl = const Duration(minutes: 20),
    Random? random,
  }) : _random = random ?? Random();

  final Future<List<Track>> Function(String genre) searchTracksByGenre;
  final int maxConcurrentRequests;
  final int minJitterMs;
  final int maxJitterMs;
  final int targetPoolSize;
  final int poolRefillThreshold;
  final Duration cacheTtl;
  final Random _random;

  int _inFlight = 0;
  bool _stopped = false;
  Timer? _loopTimer;

  final Map<String, Queue<Track>> _pools = {};
  final Map<String, DateTime> _poolLastFilledAt = {};
  final Set<String> _seenIdsThisSession = {};

  String? _activeGenre;
  String? _activeCountry;

  void onTrackStarted(String? genre, {String? country}) {
    if (genre == null || genre.isEmpty) return;
    _activeGenre = genre;
    _activeCountry = country;
    _pools.putIfAbsent(genre, () => Queue<Track>());
    _scheduleNextTick();
  }

  /// Eager warm-up: immediately fetches tracks for the given
  /// genre+country WITHOUT the normal jitter delay. Used by
  /// the routing service's [AutoDjRoutingService.lockSessionAnchor]
  /// to pre-populate the pool at AutoDJ-arm time so the first
  /// [resolveNext] call has a real candidate pool instead of
  /// falling through to inline search (which historically leaked
  /// junk YouTube results).
  Future<void> forceWarmUp(String genre, {String? country}) async {
    if (genre.isEmpty) return;
    _activeGenre = genre;
    _activeCountry = country;
    _pools.putIfAbsent(genre, () => Queue<Track>());
    // Fire an immediate inline fetch (no jitter) to seed the pool
    try {
      final query = country != null ? '$genre $country' : genre;
      final tracks = await searchNow(query);
      for (final t in tracks) {
        if (!_seenIdsThisSession.contains(t.id)) {
          _pools[genre]!.add(t);
          _seenIdsThisSession.add(t.id);
        }
      }
      _poolLastFilledAt[genre] = DateTime.now();
    } catch (_) {
      // Silent fail — normal tick will retry
    }
    // Also kick the regular tick for ongoing background fills
    _scheduleNextTick();
  }

  List<Track> drain(String genre, {int count = 6}) {
    final pool = _pools[genre];
    if (pool == null || pool.isEmpty) return const [];
    final result = <Track>[];
    while (pool.isNotEmpty && result.length < count) {
      result.add(pool.removeFirst());
    }
    return result;
  }

  /// Pre-populates the pool for [genre] with the given [tracks].
  /// Useful for tests and for seeding the pool synchronously when
  /// the background loop hasn't had time to fire yet.
  void fillNow(String genre, List<Track> tracks) {
    final pool = _pools.putIfAbsent(genre, () => Queue<Track>());
    for (final t in tracks) {
      if (_seenIdsThisSession.contains(t.id)) continue;
      _seenIdsThisSession.add(t.id);
      pool.add(t);
    }
    _poolLastFilledAt[genre] = DateTime.now();
  }

  /// One-shot inline fetch. Used by the routing layer when the
  /// background pool is empty and results are needed immediately
  /// (cold-start / fresh-install path). Fills the pool (keyed by
  /// [genre]) and returns the fetched tracks. When [queryOverride]
  /// is provided, the YouTube search uses that string instead of
  /// [genre] — useful for region-weighted queries like
  /// `"Afrobeats GH"` while still maintaining a pool under the
  /// plain genre key.
  Future<List<Track>> inlineFetch(String genre, {String? queryOverride}) async {
    try {
      final query = queryOverride ?? genre;
      final results = await searchTracksByGenre(query)
          .timeout(const Duration(seconds: 8));
      fillNow(genre, results);
      return results;
    } catch (_) {
      return [];
    }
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

  bool hasFreshPool(String genre) {
    final last = _poolLastFilledAt[genre];
    if (last == null) return false;
    return DateTime.now().difference(last) < cacheTtl;
  }

  void dispose() {
    _stopped = true;
    _loopTimer?.cancel();
  }

  void _scheduleNextTick() {
    if (_stopped) return;
    _loopTimer?.cancel();
    final range = maxJitterMs - minJitterMs;
    final jitter = range > 0 ? minJitterMs + _random.nextInt(range) : minJitterMs;
    _loopTimer = Timer(Duration(milliseconds: jitter), _tick);
  }

  Future<void> _tick() async {
    if (_stopped) return;
    final genre = _activeGenre;
    if (genre == null) return;

    final pool = _pools.putIfAbsent(genre, () => Queue<Track>());

    final needsFill = pool.length < targetPoolSize &&
        (pool.length <= poolRefillThreshold || !hasFreshPool(genre));

    if (needsFill && _inFlight < maxConcurrentRequests) {
      _inFlight++;
      try {
        // Build query: 60% genre+country, 10% genre only, 30% genre only
        // (artist pivot is handled by the routing layer, not the tick).
        final String query;
        if (_activeCountry != null && _random.nextDouble() < 0.60) {
          query = '$genre $_activeCountry';
        } else {
          query = genre;
        }
        final results = await searchTracksByGenre(query)
            .timeout(const Duration(seconds: 8));
        for (final t in results) {
          if (_seenIdsThisSession.contains(t.id)) continue;
          _seenIdsThisSession.add(t.id);
          pool.add(t);
        }
        _poolLastFilledAt[genre] = DateTime.now();
      } catch (_) {
      } finally {
        _inFlight--;
      }
    }

    if (_seenIdsThisSession.length > 2000) {
      _seenIdsThisSession.clear();
    }

    _scheduleNextTick();
  }
}

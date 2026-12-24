import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/app_logger.dart';

/// YouTube is refusing searches for now, or the app is holding its own back
/// because it recently did.
class SearchLimited implements Exception {
  const SearchLimited();

  @override
  String toString() => 'YouTube is limiting searches. Try again shortly.';
}

/// The one way to YouTube Music's search, for the whole app.
///
/// Google blocks a network address that searches too much, and then the
/// listener's own searches fail as well. So the app's searches go a few at a
/// time and at a steady pace, and stop for a while once one is refused. The
/// listener's go straight through.
class SearchGate {
  SearchGate({
    this.limit = 3,
    this.burst = 6,
    this.every = const Duration(seconds: 3),
    this.patience = const Duration(seconds: 60),
    this.answerWithin = const Duration(seconds: 20),
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  static final SearchGate instance = SearchGate();

  /// How many of the app's own searches run at once.
  final int limit;

  /// How many of the app's own may go right after each other. From then on
  /// there is one [every] so often: a hundred within half a minute, a few at a
  /// time, got a home connection blocked.
  final int burst;
  final Duration every;

  /// How long a search of the app's own may wait for its turn. Whoever asked
  /// has given up by then.
  final Duration patience;
  final Duration answerWithin;
  final DateTime Function() _now;

  static const _pauses = [
    Duration(minutes: 5),
    Duration(minutes: 15),
    Duration(minutes: 30),
    Duration(hours: 1),
  ];

  /// After this long without a refusal, pauses start short again.
  static const _forgive = Duration(hours: 3);

  static const _untilKey = 'search_pause_until';
  static const _refusedKey = 'search_refused_at';
  static const _strikesKey = 'search_refusals';
  static const _paceKey = 'search_pace';

  int _running = 0;
  final _waiting = <Completer<void>>[];
  Timer? _nextTurn;

  /// When every search so far would be done, had they gone one [every].
  DateTime? _paidUntil;
  DateTime? _until;
  DateTime? _refusedAt;
  int _strikes = 0;

  /// How long the app's own searches still have to wait.
  Duration get pauseLeft {
    final left = _until?.difference(_now()) ?? Duration.zero;
    return left.isNegative ? Duration.zero : left;
  }

  bool get paused => pauseLeft > Duration.zero;

  static final _byListener = Object();

  /// Runs [ask] with its searches counted as the listener's own.
  static Future<T> asListener<T>(Future<T> Function() ask) =>
      runZoned(ask, zoneValues: {_byListener: true});

  /// Runs [ask] with its searches counted as the app's, whatever is said
  /// further in.
  static Future<T> asApp<T>(Future<T> Function() ask) =>
      runZoned(ask, zoneValues: {_byListener: false});

  /// As [asListener], unless it runs inside [asApp].
  static Future<T> asListenerUnlessApp<T>(Future<T> Function() ask) =>
      Zone.current[_byListener] == false ? ask() : asListener(ask);

  static bool get _isListener => Zone.current[_byListener] == true;

  /// Picks up a pause from before the app was closed: opening it again must
  /// not start another round of refused searches.
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      DateTime? at(String key) {
        final ms = prefs.getInt(key);
        return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
      }

      _refusedAt = at(_refusedKey);
      _strikes = prefs.getInt(_strikesKey) ?? 0;
      final until = at(_untilKey);
      // A clock that was set back must not hold searches for days.
      if (until != null && until.difference(_now()) <= _pauses.last) {
        _until = until;
      }
      final paid = at(_paceKey);
      if (paid != null && paid.difference(_now()) <= every * burst * 2) {
        _paidUntil = paid;
      }
    } catch (e) {
      AppLogger.log('Could not read the search pause: $e', name: 'SearchGate');
    }
  }

  /// Sends one search, when it may go.
  Future<http.StreamedResponse> send(
      Future<http.StreamedResponse> Function() search) async {
    if (_isListener) {
      _count();
      return _checked(await search());
    }
    await _enter();
    try {
      return await _checked(await search().timeout(answerWithin));
    } finally {
      _leave();
    }
  }

  Future<http.StreamedResponse> _checked(http.StreamedResponse answer) async {
    if (!_isRefusal(answer)) return answer;
    refused();
    unawaited(answer.stream.drain<void>().catchError((Object _) {}));
    throw const SearchLimited();
  }

  /// Google's "Sorry..." page. A 403 from YouTube Music itself is JSON and is
  /// about that one request.
  static bool _isRefusal(http.StreamedResponse answer) =>
      answer.statusCode == 429 ||
      answer.statusCode == 403 &&
          !(answer.headers['content-type'] ?? '').contains('json');

  /// Holds the app's searches back: longer each time it happens again.
  void refused() {
    // Those that were on their way together count once.
    if (paused) return;
    final now = _now();
    final last = _refusedAt;
    if (last != null && now.difference(last) > _forgive) _strikes = 0;
    final pause = _pauses[_strikes.clamp(0, _pauses.length - 1)];
    _strikes++;
    _refusedAt = now;
    _until = now.add(pause);
    AppLogger.log(
        'YouTube refused a search; the app\'s own wait ${pause.inMinutes} min',
        name: 'SearchGate');
    for (final turn in _waiting) {
      turn.completeError(const SearchLimited());
    }
    _waiting.clear();
    unawaited(_save());
  }

  Future<void> _enter() async {
    if (paused) throw const SearchLimited();
    final turn = Completer<void>();
    _waiting.add(turn);
    _giveTurns();
    final tooLong = Timer(patience, () {
      if (_waiting.remove(turn)) {
        turn.completeError(TimeoutException('No turn to search', patience));
      }
    });
    try {
      await turn.future;
    } finally {
      tooLong.cancel();
    }
  }

  void _leave() {
    _running--;
    _giveTurns();
  }

  void _giveTurns() {
    while (_waiting.isNotEmpty && _running < limit) {
      final wait = _untilNext();
      if (wait > Duration.zero) {
        _nextTurn ??= Timer(wait, () {
          _nextTurn = null;
          _giveTurns();
        });
        return;
      }
      _running++;
      _count();
      _waiting.removeAt(0).complete();
    }
  }

  Duration _untilNext() {
    final paid = _paidUntil;
    if (paid == null) return Duration.zero;
    return paid.difference(_now()) - every * (burst - 1);
  }

  void _count() {
    final now = _now();
    final paid = _paidUntil;
    _paidUntil = (paid == null || paid.isBefore(now) ? now : paid).add(every);
    // Closing and opening the app must not start a new burst.
    unawaited(SharedPreferences.getInstance()
        .then((p) => p.setInt(_paceKey, _paidUntil!.millisecondsSinceEpoch))
        .then((_) {}, onError: (Object _) {}));
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_untilKey, _until!.millisecondsSinceEpoch);
      await prefs.setInt(_refusedKey, _refusedAt!.millisecondsSinceEpoch);
      await prefs.setInt(_strikesKey, _strikes);
    } catch (e) {
      AppLogger.log('Could not save the search pause: $e', name: 'SearchGate');
    }
  }
}

/// Puts YouTube Music's searches through [gate]. Everything else it is asked,
/// such as an album or a song's radio, goes straight on: those aren't refused.
class SearchGateClient extends http.BaseClient {
  SearchGateClient(this._inner, {SearchGate? gate})
      : _gate = gate ?? SearchGate.instance;

  final http.Client _inner;
  final SearchGate _gate;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      request.url.path.endsWith('/search')
          ? _gate.send(() => _inner.send(request))
          : _inner.send(request);

  @override
  void close() => _inner.close();
}

import 'dart:async';

/// What the watchdog reads from the player on each check.
typedef PlayerReading = ({
  /// The listener wants music: play was pressed and not paused.
  bool playing,

  /// The player has the song's data and is sending it out.
  bool sounding,

  /// The player's own position, which stands still while it waits for data.
  Duration position,

  /// Something that may hold the music still on purpose: a mix, a seek, a
  /// song being loaded by the app.
  bool busy,
});

/// Notices music that should be playing but isn't: a song whose stream never
/// came, or a player stuck waiting. A dead stream otherwise sits there
/// "playing" in silence until the app is restarted.
///
/// After [limit] of silence it asks [recover] to load the song again; if that
/// is still silent after another [limit], it asks again with a higher attempt
/// number, which moves on to the next song.
class StallWatchdog {
  StallWatchdog({
    required this.read,
    required this.recover,
    this.limit = const Duration(seconds: 20),
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  final PlayerReading? Function() read;
  final Future<void> Function(int attempt) recover;
  final Duration limit;
  final DateTime Function() _now;

  Duration? _lastPosition;
  DateTime? _stillSince;
  int _attempts = 0;
  bool _recovering = false;
  Timer? _timer;

  /// How many times in a row the music has had to be recovered.
  int get attempts => _attempts;

  void start({Duration every = const Duration(seconds: 2)}) {
    _timer?.cancel();
    _timer = Timer.periodic(every, (_) => check());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// One look at the player. Public so tests can drive it.
  Future<void> check() async {
    if (_recovering) return;
    final r = read();
    if (r == null || !r.playing || r.busy) {
      _stillSince = null;
      _lastPosition = r?.position;
      return;
    }
    final moved = _lastPosition == null || r.position != _lastPosition;
    _lastPosition = r.position;
    if (r.sounding && moved) {
      // Music is coming out: whatever went wrong before is over.
      _stillSince = null;
      _attempts = 0;
      return;
    }
    final t = _now();
    final since = _stillSince ??= t;
    if (t.difference(since) < limit) return;
    _stillSince = null;
    _attempts++;
    _recovering = true;
    try {
      await recover(_attempts);
    } catch (_) {
      // The next check tries again.
    } finally {
      _recovering = false;
      _lastPosition = null;
    }
  }
}


import '../../domain/entities/video.dart';

/// Decides when a song counts as listened to.
///
/// Counts the music actually heard, not the position in the song, so
/// skipping ahead to the end does not count and pausing does not matter.
class Scrobbler {
  Scrobbler({
    required this.threshold,
    required this.onListened,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  /// Percentage of the song that has to be heard, read on every update so a
  /// changed setting applies at once.
  final int Function() threshold;

  final void Function(Track track, Duration duration, DateTime startedAt)
      onListened;
  final DateTime Function() _now;

  /// Position updates arrive several times a second. A larger step is a seek.
  static const _longestStep = Duration(seconds: 3);

  String? _trackId;
  Duration _last = Duration.zero;
  Duration _heard = Duration.zero;
  DateTime? _startedAt;
  bool _counted = false;

  void onPosition({
    required Track? track,
    required Duration position,
    required Duration duration,
    required bool playing,
  }) {
    if (track == null) return;
    final restarted = _counted &&
        position < const Duration(seconds: 3) &&
        _last > position + _longestStep;
    if (track.id != _trackId || restarted) {
      _trackId = track.id;
      _heard = Duration.zero;
      _counted = false;
      _startedAt = null;
      _last = position;
    }
    final step = position - _last;
    _last = position;
    if (!playing || _counted) return;
    _startedAt ??= _now();
    if (step > Duration.zero && step <= _longestStep) _heard += step;

    if (duration <= Duration.zero) return;
    if (_heard * 100 < duration * threshold()) return;
    _counted = true;
    onListened(track, duration, _startedAt!);
  }
}

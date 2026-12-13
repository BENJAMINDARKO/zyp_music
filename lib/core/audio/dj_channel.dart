import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';

/// One player's DJ mixer channel: the bass, filter, echo, reverb and
/// backspin controls in
/// `DjTransitionProcessor.kt`. Moves are posted ahead of time and timed
/// against the audio natively, so they don't depend on this side being prompt.
class DjChannel {
  DjChannel(AudioPlayer player)
      : _channel =
            MethodChannel('com.ryanheise.just_audio.methods.${player.id}');

  final MethodChannel _channel;

  /// How far the bass is turned down while the other song holds it.
  static const double kBassCutDb = -26;

  /// Moves the bass and/or filter, starting [inMs] from now as heard.
  /// [filter] runs from -1 (muffled) through 0 (off) to 1 (thin).
  Future<void> move({
    double inMs = 0,
    double rampMs = 0,
    double? bassDb,
    double? filter,
  }) =>
      _send({
        'inMs': inMs,
        'rampMs': rampMs,
        'bassDb': bassDb,
        'filter': filter,
      });

  /// From [inMs], feeds the song into an echo for [captureMs], then cuts the
  /// song and leaves the repeats fading.
  Future<void> echoOut({
    required double inMs,
    required double captureMs,
    required double delayMs,
    double feedback = 0.72,
  }) =>
      _send({
        'inMs': inMs,
        'echoCaptureMs': captureMs,
        'echoDelayMs': delayMs,
        'echoFeedback': feedback,
      });

  /// From [inMs], drowns the song in reverb over [captureMs], then cuts the
  /// song and leaves the reverb ringing.
  Future<void> reverbWash({required double inMs, required double captureMs}) =>
      _send({'inMs': inMs, 'washCaptureMs': captureMs});

  /// From [inMs], spins the song backwards for [spinMs], then silence. It
  /// replays what is heard from now on, so give it a couple of seconds.
  Future<void> backspin({required double inMs, required double spinMs}) =>
      _send({'inMs': inMs, 'spinMs': spinMs});

  /// From [inMs], scratches the song's own sound back and forth for
  /// [scratchMs], which is [beats] beats of it, then silence.
  Future<void> scratch({
    required double inMs,
    required double scratchMs,
    required int beats,
  }) =>
      _send({'inMs': inMs, 'scratchMs': scratchMs, 'beats': beats});

  /// Drops any waiting moves and puts every control back to rest.
  Future<void> reset({double rampMs = 80}) =>
      _send({'reset': true, 'rampMs': rampMs});

  /// The exact playback position and the moment it was read.
  Future<({double positionMs, int nanos})?> clock() async {
    try {
      final r = await _channel.invokeMapMethod<String, dynamic>('djClock');
      if (r == null) return null;
      return (
        positionMs: (r['positionMs'] as num).toDouble(),
        nanos: (r['nanos'] as num).toInt(),
      );
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  // A control that can't be reached (the player has gone) only costs the
  // effect, never the transition.
  Future<void> _send(Map<String, Object?> args) async {
    try {
      await _channel.invokeMethod<void>('djMove', args);
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }
}

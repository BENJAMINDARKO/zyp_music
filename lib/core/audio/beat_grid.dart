/// Where a song's beats fall, measured from the audio. Positions are in
/// milliseconds from the start of the song; spans between now and a beat are
/// in real time, allowing for the playback speed.
class BeatGrid {
  final double bpm;

  /// A beat, and the first beat of a bar.
  final double beatMs;
  final double barMs;

  /// How far the beats stand out: about 1 means there is no clear beat.
  final double confidence;

  const BeatGrid({
    required this.bpm,
    required this.beatMs,
    required this.barMs,
    required this.confidence,
  });

  /// Below this the beat isn't clear enough to line songs up by.
  static const double kMinConfidence = 1.8;

  /// Enough when the tempo also matches a clear reading from another part of
  /// the same song. Noise scores up to about 1.6, but rarely lands on the
  /// same tempo.
  static const double kMinConfirmedConfidence = 1.5;
  static const double kSameTempo = 0.003;

  /// Whether songs can be lined up by this grid. [knownBpm] is the tempo
  /// read clearly elsewhere in the song, if any.
  bool isTrusted({double? knownBpm}) =>
      confidence >= kMinConfidence ||
      (knownBpm != null &&
          confidence >= kMinConfirmedConfidence &&
          (bpm / knownBpm - 1).abs() <= kSameTempo);

  double get beatLengthMs => 60000.0 / bpm;

  /// How far into a beat [positionMs] is, from 0 to 1.
  double phaseAt(double positionMs) =>
      ((positionMs - beatMs) / beatLengthMs) % 1.0;

  /// Real time until the next bar line at least [leadMs] away.
  double untilBar(double positionMs, {double speed = 1.0, double leadMs = 0}) {
    final bar = 4 * beatLengthMs / speed;
    final ahead = (barMs - positionMs) / speed - leadMs;
    return leadMs + ahead % bar;
  }

  /// Real time until the bar line closest to [targetMs] from now.
  double barNearest(double positionMs, double targetMs, {double speed = 1.0}) {
    final half = 2 * beatLengthMs / speed;
    return untilBar(positionMs, speed: speed, leadMs: targetMs - half);
  }

  /// How much of its own song the incoming player must gain (or lose, when
  /// negative) for its beats to land on the outgoing one's. Never more than
  /// half a beat.
  static double beatErrorMs({
    required BeatGrid outgoing,
    required double outgoingMs,
    required BeatGrid incoming,
    required double incomingMs,
  }) {
    var d = outgoing.phaseAt(outgoingMs) - incoming.phaseAt(incomingMs);
    if (d > 0.5) d -= 1;
    if (d < -0.5) d += 1;
    return d * incoming.beatLengthMs;
  }
}

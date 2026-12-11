import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// Kinds of turntable scratch Smart DJ plays between songs.
enum ScratchKind {
  /// The record pushed forward and pulled back, fader open throughout.
  baby,

  /// Forward strokes with the fader snapped shut halfway: "chirps".
  chirp,

  /// The fader tapped open and shut quickly while the record moves.
  transform,
}

/// Makes scratch sounds from scratch: a short synthetic vocal stab on a
/// virtual record, read back and forth the way a hand moves vinyl. Pitch
/// follows the hand's speed and the sound runs backwards on back-strokes,
/// which is what makes a scratch sound like one. No recorded audio is used.
class ScratchSynth {
  static const int sampleRate = 44100;

  /// The "record": a 0.5 s vowel-like stab with a noisy attack.
  static Float32List _record(Random r) {
    final n = sampleRate ~/ 2;
    final out = Float32List(n);
    final f0 = 150.0 + r.nextDouble() * 70.0;
    // Harmonics weighted around two vowel formants ("ahh").
    const formants = [(750.0, 160.0), (1250.0, 220.0)];
    final weights = <double>[];
    for (var h = 1; h * f0 < 4000; h++) {
      var w = 0.0;
      for (final (fc, bw) in formants) {
        final d = (h * f0 - fc) / bw;
        w += exp(-d * d);
      }
      weights.add(w + 0.15 / h);
    }
    var phase = 0.0;
    for (var i = 0; i < n; i++) {
      final t = i / sampleRate;
      final vibrato = 1.0 + 0.012 * sin(2 * pi * 5.5 * t);
      phase += 2 * pi * f0 * vibrato / sampleRate;
      var v = 0.0;
      for (var h = 0; h < weights.length; h++) {
        v += weights[h] * sin((h + 1) * phase);
      }
      final env = min(1.0, t / 0.008) * exp(-t * 2.2);
      final attack = t < 0.03 ? (r.nextDouble() * 2 - 1) * (1 - t / 0.03) * 0.6 : 0.0;
      out[i] = (v * 0.25 + attack) * env;
    }
    return out;
  }

  /// One hand movement over the record.
  static List<({double seconds, int dir, double depth})> _strokes(ScratchKind kind, Random r) {
    double jitter(double s) => s * (0.85 + r.nextDouble() * 0.3);
    switch (kind) {
      case ScratchKind.baby:
        return [
          for (var i = 0; i < 4; i++) (seconds: jitter(0.13), dir: i.isEven ? 1 : -1, depth: 0.22),
        ];
      case ScratchKind.chirp:
        return [
          for (var i = 0; i < 6; i++) (seconds: jitter(0.09), dir: i.isEven ? 1 : -1, depth: 0.16),
        ];
      case ScratchKind.transform:
        return [
          (seconds: jitter(0.28), dir: 1, depth: 0.3),
          (seconds: jitter(0.28), dir: -1, depth: 0.3),
        ];
    }
  }

  /// Renders a scratch as mono samples in -1..1.
  static Float32List render(ScratchKind kind, {int seed = 0}) {
    final r = Random(seed);
    final record = _record(r);
    final strokes = _strokes(kind, r);
    final total = strokes.fold<double>(0, (s, k) => s + k.seconds);
    final out = Float32List((total * sampleRate).ceil() + sampleRate ~/ 50);

    var pos = 0.02 * sampleRate; // where the needle sits on the record
    var i = 0;
    var gate = 0.0; // smoothed crossfader, avoids clicks
    var noiseLp = 0.0;
    for (final s in strokes) {
      final len = (s.seconds * sampleRate).round();
      final depth = s.depth * sampleRate;
      final start = pos;
      for (var j = 0; j < len && i < out.length; j++, i++) {
        final u = j / len;
        // Smooth hand motion: starts and stops at rest.
        pos = start + s.dir * depth * (1 - cos(pi * u)) / 2;
        final speed = sin(pi * u); // 0 at the turns, fastest mid-stroke
        final open = switch (kind) {
          ScratchKind.baby => 1.0,
          ScratchKind.chirp => (s.dir > 0 && u < 0.55) ? 1.0 : 0.0,
          ScratchKind.transform => ((u * 9).floor().isEven) ? 1.0 : 0.0,
        };
        gate += (open - gate) * 0.02;
        final p = pos.clamp(0.0, record.length - 2.0);
        final k = p.floor();
        final frac = p - k;
        final sample = record[k] * (1 - frac) + record[k + 1] * frac;
        // Vinyl hiss rises with the record's speed.
        noiseLp += ((r.nextDouble() * 2 - 1) - noiseLp) * 0.3;
        out[i] = (sample * (0.35 + 0.65 * speed) + noiseLp * 0.05 * speed) * gate;
      }
    }
    var peak = 0.0;
    for (final v in out) {
      peak = max(peak, v.abs());
    }
    if (peak > 0) {
      for (var j = 0; j < out.length; j++) {
        out[j] = out[j] / peak * 0.8;
      }
    }
    return out;
  }

  /// 16-bit stereo WAV bytes for [samples]. The right side is a touch
  /// later and quieter: a mono or dead-centre file would trip the vocal
  /// remover's mono notice, or be cancelled by it.
  static Uint8List wav(Float32List samples) {
    const delay = 18; // about 0.4 ms
    final frames = samples.length;
    final data = frames * 4;
    final b = ByteData(44 + data);
    void str(int at, String s) {
      for (var k = 0; k < s.length; k++) {
        b.setUint8(at + k, s.codeUnitAt(k));
      }
    }

    str(0, 'RIFF');
    b.setUint32(4, 36 + data, Endian.little);
    str(8, 'WAVE');
    str(12, 'fmt ');
    b.setUint32(16, 16, Endian.little);
    b.setUint16(20, 1, Endian.little); // PCM
    b.setUint16(22, 2, Endian.little); // stereo
    b.setUint32(24, sampleRate, Endian.little);
    b.setUint32(28, sampleRate * 4, Endian.little);
    b.setUint16(32, 4, Endian.little);
    b.setUint16(34, 16, Endian.little);
    str(36, 'data');
    b.setUint32(40, data, Endian.little);
    int pcm(double v) => (v.clamp(-1.0, 1.0) * 32767).round();
    for (var k = 0; k < frames; k++) {
      final r = k >= delay ? samples[k - delay] * 0.7 : 0.0;
      b.setInt16(44 + k * 4, pcm(samples[k]), Endian.little);
      b.setInt16(46 + k * 4, pcm(r), Endian.little);
    }
    return b.buffer.asUint8List();
  }

  /// A scratch saved as a WAV file in [dir], made once and then reused.
  static Future<File> fileFor(ScratchKind kind, Directory dir, {int variant = 0}) async {
    final f = File('${dir.path}/zyp_scratch_${kind.name}_$variant.wav');
    if (await f.exists() && await f.length() > 44) return f;
    await f.writeAsBytes(wav(render(kind, seed: variant * 31 + kind.index)), flush: true);
    return f;
  }
}

import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

/// Kinds of turntable scratch Smart DJ plays between songs.
enum ScratchKind {
  /// The record pushed forward and pulled back, fader open throughout.
  baby,

  /// Only the pushes are heard; the fader hides the record being pulled back.
  forwardCut,

  /// The fader is shut while the hand turns round, which splits each push and
  /// pull into a high "chip" and a low "errp".
  chirp,

  /// The fader tapped open and shut evenly over one long, steady push.
  transform,
}

/// One movement of the hand: how long it takes, which way it goes, and how
/// much of the record passes under the needle.
typedef _Stroke = ({double seconds, int dir, double depth});

/// Makes scratch sounds from scratch: a short synthetic vocal stab on a
/// virtual record, read back and forth the way a hand moves vinyl. Pitch
/// follows the hand's speed and the sound runs backwards on back-strokes,
/// which is what makes a scratch sound like one. No recorded audio is used.
class ScratchSynth {
  static const int sampleRate = 44100;

  /// The "record": a vowel-like stab with a noisy attack, [seconds] long and
  /// fading at [decay].
  static Float32List _record(Random r, double seconds, double decay) {
    final n = (seconds * sampleRate).ceil();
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
      final env = min(1.0, t / 0.008) * exp(-t * decay);
      final attack = t < 0.03 ? (r.nextDouble() * 2 - 1) * (1 - t / 0.03) * 0.6 : 0.0;
      out[i] = (v * 0.25 + attack) * env;
    }
    return out;
  }

  /// Used when the song's tempo isn't known.
  static const double kDefaultBpm = 110;

  /// The beat a routine is played to, and how many of them it lasts: a bar,
  /// or half of one when the song is slow. Always 1.2 to 2.4 seconds, ending
  /// on a beat when it starts on one.
  static ({int beats, double beatMs}) timing(double? bpm) {
    var tempo = bpm == null || !bpm.isFinite || bpm <= 0 ? kDefaultBpm : bpm;
    while (tempo < 70) {
      tempo *= 2;
    }
    while (tempo > 180) {
      tempo /= 2;
    }
    return (beats: tempo >= 100 ? 4 : 2, beatMs: 60000 / tempo);
  }

  /// How long a routine at [bpm] lasts.
  static double lengthMs(double? bpm) {
    final t = timing(bpm);
    return t.beats * t.beatMs;
  }

  /// How hard the sound is driven, so it stands out over a full song.
  static const double kPeak = 0.95;

  /// Record heard per second of a stroke. It is the same for long and short
  /// strokes, so the pitch holds when the routine tightens up.
  static const double _reach = 1.25;

  /// How fast the record turns under a transformer, against normal speed.
  static const double _steadySpeed = 0.9;

  /// The hand movements over the record, all on the beat: the first half of
  /// the routine in long strokes, the second half twice as quick.
  static List<_Stroke> _strokes(ScratchKind kind, double? bpm) {
    final (:beats, :beatMs) = timing(bpm);
    final beat = beatMs / 1000;
    if (kind == ScratchKind.transform) {
      final s = beats * beat;
      return [(seconds: s, dir: 1, depth: s * _steadySpeed)];
    }
    return [
      for (final (count, length) in [(beats, beat / 2), (beats * 2, beat / 4)])
        for (var i = 0; i < count; i++)
          (seconds: length, dir: i.isEven ? 1 : -1, depth: length * _reach),
    ];
  }

  /// Whether the fader is open, [u] of the way through a stroke that started
  /// on a beat.
  static bool _open(ScratchKind kind, _Stroke s, double u, double beat) =>
      switch (kind) {
        ScratchKind.baby => true,
        ScratchKind.forwardCut => s.dir > 0,
        ScratchKind.chirp => s.dir > 0 ? u < 0.6 : u > 0.4,
        // Four taps to the beat.
        ScratchKind.transform => (u * s.seconds / beat * 4) % 1.0 < 0.55,
      };

  /// Renders a scratch as mono samples in -1..1, in time with [bpm].
  static Float32List render(ScratchKind kind, {int seed = 0, double? bpm}) {
    final r = Random(seed);
    final steady = kind == ScratchKind.transform;
    final strokes = _strokes(kind, bpm);
    final beat = timing(bpm).beatMs / 1000;
    final deepest = strokes.fold<double>(0, (m, s) => max(m, s.depth));
    final record = _record(r, deepest + 0.05, steady ? 0.5 : 2.2);
    final total = strokes.fold<double>(0, (s, k) => s + k.seconds);
    final out = Float32List((total * sampleRate).ceil() + sampleRate ~/ 50);

    var pos = 0.0; // where the needle sits on the record
    var i = 0;
    var ends = 0.0; // when the stroke ends, in samples
    var gate = 0.0; // smoothed crossfader, avoids clicks
    var noiseLp = 0.0;
    for (final s in strokes) {
      final first = i;
      ends += s.seconds * sampleRate;
      final len = ends.round() - first;
      final depth = s.depth * sampleRate;
      final start = pos;
      for (var j = 0; j < len && i < out.length; j++, i++) {
        final u = j / len;
        // A stroke starts and stops at rest. A steady one gets up to speed
        // and stays there.
        final double moved;
        final double speed;
        if (steady) {
          const ramp = 0.04;
          final v = min(1.0, min(u, 1 - u) / ramp);
          final far = u < ramp
              ? u * u / (2 * ramp)
              : u > 1 - ramp
                  ? 1 - ramp - (1 - u) * (1 - u) / (2 * ramp)
                  : u - ramp / 2;
          moved = far / (1 - ramp);
          speed = v / (1 - ramp) * depth / len;
        } else {
          moved = (1 - cos(pi * u)) / 2;
          speed = sin(pi * u) * pi / 2 * depth / len;
        }
        pos = start + s.dir * depth * moved;
        gate += ((_open(kind, s, u, beat) ? 1.0 : 0.0) - gate) * 0.02;
        final p = pos.clamp(0.0, record.length - 2.0);
        final k = p.floor();
        final frac = p - k;
        final sample = record[k] * (1 - frac) + record[k + 1] * frac;
        // Vinyl hiss rises with the record's speed.
        noiseLp += ((r.nextDouble() * 2 - 1) - noiseLp) * 0.3;
        // A record that isn't moving makes no sound.
        out[i] = (sample * min(1.0, speed * 2.5) + noiseLp * 0.03 * speed) *
            gate;
      }
      pos = start + s.dir * depth;
    }
    var peak = 0.0;
    for (final v in out) {
      peak = max(peak, v.abs());
    }
    if (peak > 0) {
      for (var j = 0; j < out.length; j++) {
        // Soft limiting: the quiet strokes come up, the loud ones don't clip.
        final x = out[j] / peak * 2.2;
        out[j] = x / (1 + x.abs()) * (3.2 / 2.2) * kPeak;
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

  /// A scratch at [bpm] saved as a WAV file in [dir]. Only the latest is
  /// kept, since the next song has a tempo of its own.
  static Future<File> fileFor(
    ScratchKind kind,
    Directory dir, {
    int variant = 0,
    double? bpm,
  }) async {
    final tempo = timing(bpm).beatMs.toStringAsFixed(1);
    final f = File('${dir.path}/zyp_scratch3_${kind.name}_${variant}_$tempo.wav');
    if (await f.exists() && await f.length() > 44) return f;
    await for (final old in dir.list()) {
      if (old is File && old.uri.pathSegments.last.startsWith('zyp_scratch')) {
        await old.delete();
      }
    }
    final seed = variant * 31 + kind.index;
    await f.writeAsBytes(
        await Isolate.run(() => wav(render(kind, seed: seed, bpm: bpm))),
        flush: true);
    return f;
  }
}

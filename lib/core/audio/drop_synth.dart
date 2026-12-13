import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'scratch_synth.dart';

/// Sampler sounds Smart DJ throws in as a new song drops.
enum DropSound {
  /// Three short blasts and a long one.
  airhorn,

  /// A dub siren, wailing up and down.
  siren,

  /// A run of falling zaps.
  laser,

  /// Noise and a tone climbing to a boom on the drop.
  riser;

  /// How much of it plays before the drop.
  int get leadMs => this == riser ? DropSynth.riserMs : 0;
}

/// Makes the drop sounds from scratch. No recorded audio is used.
class DropSynth {
  static const int sampleRate = ScratchSynth.sampleRate;
  static const int riserMs = 3600;

  /// A naive sawtooth's corners alias; this rounds them off (PolyBLEP).
  static double _saw(double phase, double step) {
    var v = 2 * phase - 1;
    if (phase < step) {
      final t = phase / step;
      v -= 2 * t - t * t - 1;
    } else if (phase > 1 - step) {
      final t = (phase - 1) / step;
      v -= t * t + 2 * t + 1;
    }
    return v;
  }

  static Float32List _buffer(double seconds) =>
      Float32List((seconds * sampleRate).round());

  static Float32List _airhorn() {
    // The blasts: start, length.
    const blasts = [(0.0, 0.17), (0.25, 0.17), (0.50, 0.17), (0.78, 1.75)];
    // Horns tuned to a chord, each a little out, as the real thing is.
    const horns = [466.2, 470.1, 554.4, 698.5, 703.0];
    final out = _buffer(2.8);
    for (final (from, length) in blasts) {
      final phases = List<double>.filled(horns.length, 0);
      var lp = 0.0;
      final start = (from * sampleRate).round();
      final n = ((length + 0.12) * sampleRate).round();
      for (var i = 0; i < n && start + i < out.length; i++) {
        final t = i / sampleRate;
        // The pitch jumps up as the air hits, and sags as it runs out.
        final bend = 1 -
            0.10 * exp(-t / 0.018) -
            (t > length ? 0.9 * (t - length) : 0);
        var v = 0.0;
        for (var h = 0; h < horns.length; h++) {
          final step = horns[h] * bend / sampleRate;
          phases[h] = (phases[h] + step) % 1.0;
          v += _saw(phases[h], step);
        }
        final env = min(1.0, t / 0.006) *
            (t > length ? exp(-(t - length) / 0.025) : 1.0);
        v = _tanh(v * 0.55) * env;
        lp += (v - lp) * 0.55;
        out[start + i] += lp;
      }
    }
    return out;
  }

  static Float32List _siren() {
    final out = _buffer(3.4);
    var phase = 0.0;
    var lp = 0.0;
    for (var i = 0; i < out.length; i++) {
      final t = i / sampleRate;
      final hz = 850 + 350 * sin(2 * pi * 2.6 * t - pi / 2);
      phase = (phase + hz / sampleRate) % 1.0;
      final v = _tanh(3 * sin(2 * pi * phase));
      lp += (v - lp) * 0.35;
      out[i] = lp * min(1.0, t / 0.02) * (t > 2.3 ? exp(-(t - 2.3) / 0.04) : 1);
    }
    _echo(out, 0.21, 0.45);
    return out;
  }

  static Float32List _laser() {
    final out = _buffer(2.2);
    for (var z = 0; z < 10; z++) {
      final start = (z * 0.11 * sampleRate).round();
      var phase = 0.0;
      for (var i = 0; i < 0.2 * sampleRate; i++) {
        final t = i / sampleRate;
        final hz = 180 + 3600 * exp(-t / 0.035);
        phase += 2 * pi * hz / sampleRate;
        out[start + i] +=
            _tanh(2 * sin(phase)) * min(1.0, t / 0.002) * exp(-t / 0.05);
      }
    }
    _echo(out, 0.165, 0.4);
    return out;
  }

  static Float32List _riser() {
    final r = Random(7);
    const up = riserMs / 1000;
    final out = _buffer(up + 1.6);
    var phase = 0.0;
    var low = 0.0;
    var band = 0.0;
    var boom = 0.0;
    for (var i = 0; i < out.length; i++) {
      final t = i / sampleRate;
      if (t < up) {
        final u = t / up;
        // Noise through a band that climbs from 300 Hz to 7 kHz.
        final f = 2 * sin(pi * 300 * pow(23, u) / sampleRate);
        final high = (r.nextDouble() * 2 - 1) - low - 0.5 * band;
        band += f * high;
        low += f * band;
        phase = (phase + 220 * pow(4, u) / sampleRate) % 1.0;
        out[i] = (band * 0.45 + sin(2 * pi * phase) * 0.22) * u * u;
      } else {
        final s = t - up;
        boom += 2 * pi * (42 + 110 * exp(-s / 0.05)) / sampleRate;
        final hiss = (r.nextDouble() * 2 - 1) * 0.35 * exp(-s / 0.09);
        out[i] = (_tanh(1.6 * sin(boom)) * exp(-s / 0.5) + hiss) *
            min(1.0, s / 0.002);
      }
    }
    return out;
  }

  static double _tanh(double x) {
    final e = exp(2 * x);
    return (e - 1) / (e + 1);
  }

  static void _echo(Float32List x, double seconds, double gain) {
    final d = (seconds * sampleRate).round();
    for (var i = d; i < x.length; i++) {
      x[i] += x[i - d] * gain;
    }
  }

  /// Renders [sound] as mono samples in -1..1, ending in silence.
  static Float32List render(DropSound sound) {
    final out = switch (sound) {
      DropSound.airhorn => _airhorn(),
      DropSound.siren => _siren(),
      DropSound.laser => _laser(),
      DropSound.riser => _riser(),
    };
    var peak = 0.0;
    for (final v in out) {
      peak = max(peak, v.abs());
    }
    final fade = sampleRate ~/ 20;
    for (var i = 0; i < out.length; i++) {
      out[i] = out[i] / peak * 0.95 * min(1.0, (out.length - 1 - i) / fade);
    }
    return out;
  }

  /// [sound] saved as a WAV file in [dir], made once and then reused.
  static Future<File> fileFor(DropSound sound, Directory dir) async {
    final f = File('${dir.path}/zyp_drop_${sound.name}_2.wav');
    if (await f.exists() && await f.length() > 44) return f;
    await f.writeAsBytes(
        await Isolate.run(() => ScratchSynth.wav(render(sound))),
        flush: true);
    return f;
  }
}

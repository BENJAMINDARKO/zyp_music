import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/core/audio/dsp_crossfade_engine.dart';
import 'package:zyp_music/core/audio/gapless_queue_mixer.dart';
import 'package:zyp_music/core/audio/scratch_synth.dart';

void main() {
  group('Scratch sounds', () {
    for (final kind in ScratchKind.values) {
      test('${kind.name} is short, audible and never clips', () {
        final s = ScratchSynth.render(kind, seed: 3);
        final seconds = s.length / ScratchSynth.sampleRate;
        expect(seconds, inInclusiveRange(0.3, 1.0));
        var peak = 0.0;
        for (final v in s) {
          if (v.abs() > peak) peak = v.abs();
        }
        expect(peak, closeTo(0.8, 0.01));
      });
    }

    test('chirps go silent between strokes; baby scratches do not', () {
      double quietShare(Float32List s) =>
          s.where((v) => v.abs() < 0.001).length / s.length;
      expect(quietShare(ScratchSynth.render(ScratchKind.chirp)),
          greaterThan(quietShare(ScratchSynth.render(ScratchKind.baby))));
    });

    test('the same seed gives the same sound', () {
      expect(ScratchSynth.render(ScratchKind.baby, seed: 5),
          ScratchSynth.render(ScratchKind.baby, seed: 5));
    });

    test('WAV is 16-bit stereo, left and right not identical', () {
      final samples = ScratchSynth.render(ScratchKind.baby);
      final wav = ScratchSynth.wav(samples);
      final b = ByteData.sublistView(wav);
      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
      expect(b.getUint16(22, Endian.little), 2);
      expect(b.getUint16(34, Endian.little), 16);
      expect(b.getUint32(40, Endian.little), samples.length * 4);
      var differs = false;
      for (var k = 0; k < samples.length && !differs; k++) {
        differs = b.getInt16(44 + k * 4, Endian.little) !=
            b.getInt16(46 + k * 4, Endian.little);
      }
      expect(differs, isTrue, reason: 'centred audio is cancelled by the vocal remover');
    });
  });

  group('Where a mid-song cut lands', () {
    test('about 82% into a normal song', () {
      expect(GaplessQueueMixer.midSongCutMs(240000), 196800);
    });

    test('never later than 25 s before the end, never before 80%', () {
      for (final d in [150000, 180000, 240000, 420000, 900000]) {
        final cut = GaplessQueueMixer.midSongCutMs(d);
        if (cut == null) continue;
        expect(cut, lessThanOrEqualTo(d - 25000));
        expect(cut, greaterThanOrEqualTo((d * 0.80).round()));
      }
    });

    test('short songs are not cut', () {
      expect(GaplessQueueMixer.midSongCutMs(149999), isNull);
      expect(GaplessQueueMixer.midSongCutMs(90000), isNull);
    });
  });

  group('Blend or cut', () {
    TransitionStyle pick({bool smart = true, bool mid = false, double? a, double? b}) =>
        DspCrossfadeEngine.chooseTransition(
            smartCuts: smart, midSong: mid, bpmA: a, bpmB: b);

    test('other modes always blend', () {
      expect(pick(smart: false, mid: true, a: 90, b: 140), TransitionStyle.blend);
    });

    test('Smart DJ cuts mid-song', () {
      expect(pick(mid: true, a: 100, b: 100), TransitionStyle.cut);
    });

    test('Smart DJ cuts when tempos are too far apart to blend', () {
      expect(pick(a: 90, b: 128), TransitionStyle.cut);
    });

    test('Smart DJ blends close tempos, or when tempo is unknown', () {
      expect(pick(a: 120, b: 124), TransitionStyle.blend);
      expect(pick(a: null, b: 124), TransitionStyle.blend);
    });
  });
}

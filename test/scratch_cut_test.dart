import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/core/audio/dj_effects.dart';
import 'package:zyp_music/core/audio/drop_synth.dart';
import 'package:zyp_music/core/audio/dsp_crossfade_engine.dart';
import 'package:zyp_music/core/audio/gapless_queue_mixer.dart';
import 'package:zyp_music/core/audio/scratch_synth.dart';

void main() {
  group('Scratch sounds', () {
    for (final kind in ScratchKind.values) {
      test('${kind.name} lasts about a second and a half, is loud and never clips', () {
        final s = ScratchSynth.render(kind, seed: 3);
        final seconds = s.length / ScratchSynth.sampleRate;
        expect(seconds, inInclusiveRange(1.2, 2.5));
        var peak = 0.0;
        for (final v in s) {
          if (v.abs() > peak) peak = v.abs();
        }
        expect(peak, closeTo(0.95, 0.01));
      });
    }

    test('sounds are as loud as a finished song', () {
      // Loud masters average around -12 to -8 dB while they play.
      double level(Float32List s) {
        var best = 0.0;
        const n = ScratchSynth.sampleRate ~/ 5;
        for (var i = 0; i + n <= s.length; i += n) {
          var e = 0.0;
          for (var k = i; k < i + n; k++) {
            e += s[k] * s[k];
          }
          if (e / n > best) best = e / n;
        }
        return 10 * log(best) / ln10;
      }

      for (final k in ScratchKind.values) {
        expect(level(ScratchSynth.render(k)), greaterThan(-12), reason: k.name);
      }
      for (final d in DropSound.values) {
        expect(level(DropSynth.render(d)), greaterThan(-12), reason: d.name);
      }
    });

    // 120 BPM: a beat is half a second, so the first push lasts 250 ms and
    // the pull after it another 250 ms.
    double loudness(Float32List s, double fromMs, double toMs) {
      var e = 0.0;
      final a = (fromMs * ScratchSynth.sampleRate / 1000).round();
      final b = (toMs * ScratchSynth.sampleRate / 1000).round();
      for (var i = a; i < b; i++) {
        e += s[i] * s[i];
      }
      return sqrt(e / (b - a));
    }

    Float32List at120(ScratchKind k) => ScratchSynth.render(k, bpm: 120);

    test('a baby scratch is heard both ways', () {
      final s = at120(ScratchKind.baby);
      expect(loudness(s, 80, 170), greaterThan(0.2));
      expect(loudness(s, 330, 420), greaterThan(0.2));
    });

    test('a forward cut is heard only on the push', () {
      final s = at120(ScratchKind.forwardCut);
      expect(loudness(s, 80, 170), greaterThan(0.2));
      expect(loudness(s, 260, 490), lessThan(0.01));
    });

    test('a chirp is heard on the push and the pull, but not the turn', () {
      final s = at120(ScratchKind.chirp);
      expect(loudness(s, 60, 145), greaterThan(0.2)); // chip
      expect(loudness(s, 170, 340), lessThan(0.02));
      expect(loudness(s, 360, 440), greaterThan(0.2)); // errp
    });

    test('a transformer is chopped evenly, four times a beat', () {
      final s = at120(ScratchKind.transform);
      for (var chop = 0; chop < 16; chop++) {
        final t = chop * 125.0;
        // The record is still getting up to speed at either end.
        if (chop > 0 && chop < 15) {
          expect(loudness(s, t + 10, t + 60), greaterThan(0.1), reason: '$chop');
        }
        expect(loudness(s, t + 80, t + 122), lessThan(0.02), reason: '$chop');
      }
    });

    test('pushes start with the attack of the sound', () {
      final s = at120(ScratchKind.baby);
      expect(loudness(s, 15, 50), greaterThan(0.1));
    });

    test('routines last whole beats, for one to two and a half seconds', () {
      for (var bpm = 40.0; bpm < 250; bpm += 3.7) {
        final ms = ScratchSynth.lengthMs(bpm);
        expect(ms, inInclusiveRange(1199, 2401), reason: '$bpm');
        // Double or half time still lands on the song's own beats or
        // halfway between them.
        final beats = ms / (60000 / bpm) * 2;
        expect(beats, closeTo(beats.roundToDouble(), 1e-6), reason: '$bpm');
        final s = ScratchSynth.render(ScratchKind.baby, bpm: bpm);
        expect(s.length / ScratchSynth.sampleRate * 1000, closeTo(ms + 20, 1));
      }
      for (final odd in [null, 0.0, -5.0, double.nan, double.infinity]) {
        expect(ScratchSynth.lengthMs(odd),
            ScratchSynth.lengthMs(ScratchSynth.kDefaultBpm));
      }
    });

    test('only the latest scratch file is kept', () async {
      final dir = await Directory.systemTemp.createTemp('zyp_scratch_test');
      addTearDown(() => dir.delete(recursive: true));
      await File('${dir.path}/zyp_scratch2_baby_0.wav').writeAsString('old');
      await File('${dir.path}/zyp_drop_siren_2.wav').writeAsString('other');
      final a = await ScratchSynth.fileFor(ScratchKind.baby, dir, bpm: 100);
      expect(await a.length(), greaterThan(44));
      final b = await ScratchSynth.fileFor(ScratchKind.chirp, dir, bpm: 93);
      final left = [
        for (final f in dir.listSync()) f.uri.pathSegments.last,
      ]..sort();
      expect(left, ['zyp_drop_siren_2.wav', b.uri.pathSegments.last]);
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

  group('When Smart DJ gets a mix ready', () {
    test('half a minute before the music ends', () {
      expect(GaplessQueueMixer.mixStartMs(240000, null), 210000);
      expect(GaplessQueueMixer.mixStartMs(240000, 232000), 202000);
    });

    test('never before 80% of a short song', () {
      expect(GaplessQueueMixer.mixStartMs(100000, null), 80000);
    });

    test('a silence in the middle of a song is not its end', () {
      expect(GaplessQueueMixer.musicEndMs(240000, 90000), 240000);
      expect(GaplessQueueMixer.musicEndMs(240000, 250000), 240000);
    });
  });

  group('Blend or cut', () {
    TransitionStyle pick({bool smart = true, bool mid = false, double? a, double? b}) =>
        DspCrossfadeEngine.chooseTransition(
            smartCuts: smart,
            midSong: mid,
            mood: DjMood.hype,
            bpmA: a,
            bpmB: b);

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

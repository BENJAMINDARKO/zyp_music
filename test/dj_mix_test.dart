import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zyp_music/core/audio/beat_grid.dart';
import 'package:zyp_music/core/audio/dj_effects.dart';
import 'package:zyp_music/core/audio/drop_synth.dart';
import 'package:zyp_music/core/audio/dsp_crossfade_engine.dart';
import 'package:zyp_music/core/services/local_http_proxy_server.dart';

void main() {
  // 120 BPM: a beat every 500 ms, bars at 300, 2300, 4300...
  const grid = BeatGrid(bpm: 120, beatMs: 300, barMs: 300, confidence: 4);

  test('a weak beat counts only when it confirms a clear tempo', () {
    BeatGrid g(double bpm, double c) =>
        BeatGrid(bpm: bpm, beatMs: 0, barMs: 0, confidence: c);
    expect(g(106.9, 1.8).isTrusted(), isTrue);
    expect(g(106.9, 1.75).isTrusted(), isFalse);
    expect(g(106.9, 1.75).isTrusted(knownBpm: 107.03), isTrue);
    expect(g(106.9, 1.75).isTrusted(knownBpm: 108), isFalse);
    expect(g(106.9, 1.3).isTrusted(knownBpm: 107.03), isFalse);
  });


  group('Beat grid', () {
    test('finds the next bar line, at any speed', () {
      expect(grid.untilBar(1300), closeTo(1000, 1e-6));
      expect(grid.untilBar(2300), closeTo(0, 1e-6));
      expect(grid.untilBar(1300, speed: 1.25), closeTo(800, 1e-6));
    });

    test('a lead puts the bar line at least that far away', () {
      expect(grid.untilBar(1300, leadMs: 1500), closeTo(3000, 1e-6));
    });

    test('the bar closest to a moment is within half a bar of it', () {
      for (var pos = 0.0; pos < 4000; pos += 130) {
        final t = grid.barNearest(pos, 5000);
        expect((t - 5000).abs(), lessThanOrEqualTo(1000.001));
        final intoBar = (pos + t - 300) % 2000;
        expect(intoBar < 1e-3 || intoBar > 1999.999, isTrue);
      }
    });

    test('beat error is signed, and never more than half a beat', () {
      double err(double a, double b) => BeatGrid.beatErrorMs(
          outgoing: grid, outgoingMs: a, incoming: grid, incomingMs: b);
      expect(err(1400, 300), closeTo(100, 1e-6)); // incoming is behind
      expect(err(1300, 400), closeTo(-100, 1e-6)); // incoming is ahead
      expect(err(1700, 300), closeTo(-100, 1e-6)); // the short way round
    });
  });

  group('Transition choice', () {
    TransitionStyle pick(int turn, {double? a = 100, bool smart = true}) =>
        DspCrossfadeEngine.chooseTransition(
            smartCuts: smart,
            midSong: true,
            mood: DjMood.hype,
            bpmA: a,
            bpmB: 100,
            turn: turn);

    test('the hard changes take turns', () {
      expect([for (var t = 0; t < 5; t++) pick(t)], [
        TransitionStyle.cut,
        TransitionStyle.echoOut,
        TransitionStyle.backspin,
        TransitionStyle.reverbWash,
        TransitionStyle.cut,
      ]);
    });

    test('no echo or wash without a tempo, and none outside Smart DJ', () {
      expect(pick(1, a: null), TransitionStyle.cut);
      expect(pick(3, a: null), TransitionStyle.backspin);
      for (var t = 0; t < 4; t++) {
        expect(pick(t, smart: false), TransitionStyle.blend);
      }
    });

    test('every third hard change gets a drop sound, and each has its go', () {
      final sounds = [for (var t = 0; t < 12; t++) DspCrossfadeEngine.dropFor(t)];
      expect(sounds.whereType<DropSound>(), DropSound.values);
      expect(sounds[2], DropSound.airhorn);
      // The riser needs a build-up, so it must not meet a scratch cut.
      expect(pick(sounds.indexOf(DropSound.riser)), TransitionStyle.reverbWash);
    });

    test('blends are swept thin and muffled in turn', () {
      expect(DspCrossfadeEngine.sweepFor(0), greaterThan(0));
      expect(DspCrossfadeEngine.sweepFor(1), lessThan(0));
    });
  });

  group('Exit plan', () {
    ExitPlan? plan(TransitionStyle style,
            {double? bpm = 120, double untilBar = 700, int? left = 60000}) =>
        DspCrossfadeEngine.planExit(
            style: style, bpm: bpm, untilBarMs: untilBar, remainingMs: left);

    test('the next song drops on a bar line', () {
      for (final style in [
        TransitionStyle.echoOut,
        TransitionStyle.backspin,
        TransitionStyle.reverbWash,
      ]) {
        final e = plan(style)!;
        final off = (e.inMs + e.captureMs - 700) % 2000;
        expect(off > 1000 ? 2000 - off : off, closeTo(0, 1e-6),
            reason: style.name);
      }
      expect(plan(TransitionStyle.echoOut)!.captureMs, 4000);
      expect(plan(TransitionStyle.echoOut)!.delayMs, 375);
    });

    test('uses less of the song when short of time, and nothing when too short', () {
      expect(plan(TransitionStyle.echoOut, untilBar: 1000, left: 8500)!.captureMs,
          2000);
      expect(plan(TransitionStyle.echoOut, untilBar: 1000, left: 6500)!.captureMs,
          1000);
      expect(plan(TransitionStyle.echoOut, untilBar: 1000, left: 3000), isNull);
      expect(plan(TransitionStyle.backspin, left: 3000), isNull);
    });

    test('a backspin gets time to record what it plays back', () {
      for (var u = 0.0; u < 2000; u += 130) {
        expect(plan(TransitionStyle.backspin, untilBar: u)!.inMs,
            greaterThanOrEqualTo(DspCrossfadeEngine.kSpinNoticeMs));
      }
    });

    test('a backspin works without a tempo, the others do not', () {
      expect(plan(TransitionStyle.backspin, bpm: null), isNotNull);
      expect(plan(TransitionStyle.echoOut, bpm: null), isNull);
      expect(plan(TransitionStyle.reverbWash, bpm: null), isNull);
    });

    test('time lost to loading keeps the drop on a bar line', () {
      final e = plan(TransitionStyle.reverbWash)!; // starts at 700
      ExitPlan late(int ms, {int? left = 60000}) =>
          DspCrossfadeEngine.catchUp(e, lateMs: ms, remainingMs: left);
      expect(late(200).inMs, closeTo(500, 1e-6));
      expect(late(900).inMs, closeTo(1800, 1e-6));
      expect(late(900, left: 11000).inMs, 0); // no room for another bar
    });
  });

  group('Rewind', () {
    TransitionStyle pick(DjMood mood, {bool smart = true}) =>
        DspCrossfadeEngine.chooseTransition(
            smartCuts: smart,
            midSong: false,
            mood: mood,
            bpmA: 100,
            bpmB: 100,
            rewind: true);

    test('only Smart DJ does it', () {
      expect(pick(DjMood.hype), TransitionStyle.rewind);
      expect(pick(DjMood.hype, smart: false), TransitionStyle.blend);
    });

    test('only genres known for it get one', () {
      expect(pick(DjMood.mild), TransitionStyle.blend);
      expect(pick(DjMood.calm), TransitionStyle.blend);
    });

    test('the scratch lands on a bar line a few seconds in', () {
      const grid = BeatGrid(bpm: 120, beatMs: 300, barMs: 300, confidence: 3);
      expect(DspCrossfadeEngine.rewindAtMs(grid, null), 4300);
      for (var bpm = 60.0; bpm < 190; bpm += 7) {
        expect(DspCrossfadeEngine.rewindAtMs(null, bpm),
            inInclusiveRange(3000, 7000));
      }
      expect(DspCrossfadeEngine.rewindAtMs(null, null), 4000);
    });
  });

  group('Blend levels', () {
    test('both songs are near full through the middle', () {
      for (final t in [0.35, 0.5, 0.65]) {
        expect(DspCrossfadeEngine.fadeIn(t), closeTo(0.85, 0.01));
        expect(DspCrossfadeEngine.fadeOut(t), closeTo(0.85, 0.01));
      }
    });

    test('they start and end where they should, without jumps', () {
      expect(DspCrossfadeEngine.fadeIn(0), 0);
      expect(DspCrossfadeEngine.fadeIn(1), 1);
      expect(DspCrossfadeEngine.fadeOut(0), 1);
      expect(DspCrossfadeEngine.fadeOut(1), 0);
      for (var t = 0.0; t < 0.999; t += 0.001) {
        final step = DspCrossfadeEngine.fadeIn(t + 0.001) -
            DspCrossfadeEngine.fadeIn(t);
        expect(step, inInclusiveRange(-1e-9, 0.01));
      }
    });

    test('songs that line up blend for twice as long as before', () {
      expect(DspCrossfadeEngine.blendLengthMs(lined: true), 20000);
      expect(DspCrossfadeEngine.blendLengthMs(lined: false), 12000);
    });
  });

  group('Calm songs', () {
    TransitionStyle pick(int turn, {double b = 100, bool mid = false}) =>
        DspCrossfadeEngine.chooseTransition(
            smartCuts: true,
            midSong: mid,
            mood: DjMood.calm,
            bpmA: 100,
            bpmB: b,
            turn: turn);

    test('blend whenever their tempos are close', () {
      for (var t = 0; t < 8; t++) {
        expect(pick(t), TransitionStyle.blend);
        expect(pick(t, mid: true), TransitionStyle.blend);
      }
    });

    test('fade or drown in reverb in turn when their tempos clash', () {
      expect([for (var t = 0; t < 4; t++) pick(t, b: 140)], [
        TransitionStyle.blend,
        TransitionStyle.reverbWash,
        TransitionStyle.blend,
        TransitionStyle.reverbWash,
      ]);
    });
  });

  group('Mood', () {
    test('goes by the genre an artist is best known for', () {
      expect(DjMood.of(['Dancehall', 'Afrobeats']), DjMood.hype);
      expect(DjMood.of(['Hip-Hop', 'R&B']), DjMood.hype);
      expect(DjMood.of(['Afro-Fusion', 'Dancehall']), DjMood.mild);
      for (final g in [
        'House', 'Techno', 'Trance', 'Amapiano', 'Highlife', 'Gospel', //
        'Christian Hip-Hop', 'Pop', 'Nothing We Know',
      ]) {
        expect(DjMood.of([g, 'Dancehall']), DjMood.calm, reason: g);
      }
      expect(DjMood.of([]), DjMood.calm);
    });

    test('is the calmer of two songs', () {
      expect(DjMood.hype.meet(DjMood.calm), DjMood.calm);
      expect(DjMood.mild.meet(DjMood.hype), DjMood.mild);
      expect(DjMood.hype.meet(DjMood.hype), DjMood.hype);
    });

    test('slow songs are calm, unmeasured ones are not held back', () {
      expect(DjMood.isSlow(0.3), isTrue);
      expect(DjMood.isSlow(0.39), isTrue);
      expect(DjMood.isSlow(0.43), isFalse);
      expect(DjMood.isSlow(0.7), isFalse);
      expect(DjMood.isSlow(null), isFalse);
    });
  });

  group('How often drop sounds play', () {
    const horn = DropSound.airhorn;
    late DateTime now;
    late DropBudget budget;
    setUp(() {
      now = DateTime(2026);
      budget = DropBudget(now: () => now);
    });
    void after(int minutes) => now = now.add(Duration(minutes: minutes));

    test('two horns an hour, a quarter of an hour apart', () {
      expect(budget.allows(horn, DjMood.hype), isTrue);
      budget.played(horn);
      after(14);
      expect(budget.allows(horn, DjMood.hype), isFalse);
      after(1);
      expect(budget.allows(horn, DjMood.hype), isTrue);
      budget.played(horn);
      after(44);
      expect(budget.allows(horn, DjMood.hype), isFalse);
      after(1); // an hour since the first
      expect(budget.allows(horn, DjMood.hype), isTrue);
    });

    test('one horn an hour for afrobeats, none for calm songs', () {
      expect(budget.allows(horn, DjMood.calm), isFalse);
      expect(budget.allows(horn, DjMood.mild), isTrue);
      budget.played(horn);
      after(30);
      expect(budget.allows(horn, DjMood.mild), isFalse);
      expect(budget.allows(horn, DjMood.hype), isTrue);
    });

    test('four sounds an hour of any kind', () {
      for (final s in [horn, DropSound.siren, DropSound.riser, DropSound.laser]) {
        expect(budget.allows(s, DjMood.hype), isTrue);
        budget.played(s);
      }
      after(30);
      for (final s in DropSound.values) {
        expect(budget.allows(s, DjMood.hype), isFalse);
      }
      after(30);
      expect(budget.allows(DropSound.siren, DjMood.hype), isTrue);
    });

    test('asking uses nothing up', () {
      for (var i = 0; i < 20; i++) {
        expect(budget.allows(horn, DjMood.hype), isTrue);
      }
    });

    test('blends never get a horn', () {
      final s = [for (var t = 0; t < 6; t++) DspCrossfadeEngine.blendSoundFor(t)];
      expect(s.whereType<DropSound>(), [DropSound.riser, DropSound.riser]);
    });
  });

  group('Nudging', () {
    double nudge(double off, int pass, {bool silent = false}) =>
        DspCrossfadeEngine.nudgeFor(off, pass: pass, silent: silent);

    test('leaves beats that are close enough alone', () {
      expect(nudge(11, 0), 0);
      expect(nudge(-11, 5), 0);
    });

    test('is quick in silence and gentle once both songs are heard', () {
      expect(nudge(60, 0, silent: true), 0.25);
      expect(nudge(30, 1), 0.10);
      expect(nudge(-20, 4), -0.05);
    });
  });

  group('Drop sounds', () {
    for (final sound in DropSound.values) {
      test('${sound.name} is loud, unclipped and ends in silence', () {
        final x = DropSynth.render(sound);
        final seconds = x.length / DropSynth.sampleRate;
        expect(seconds, inInclusiveRange(2.0, 5.5));
        final peak = x.fold<double>(0, (m, v) => v.abs() > m ? v.abs() : m);
        expect(peak, closeTo(0.95, 0.05));
        expect(x.every((v) => v.isFinite), isTrue);
        expect(x.last.abs(), lessThan(0.001));
      });
    }

    test('the riser hits its boom on the drop', () {
      final x = DropSynth.render(DropSound.riser);
      double level(double from, double to) {
        var e = 0.0;
        final a = (from * DropSynth.sampleRate).round();
        final b = (to * DropSynth.sampleRate).round();
        for (var i = a; i < b; i++) {
          e += x[i] * x[i];
        }
        return e / (b - a);
      }

      expect(level(3.3, 3.6), greaterThan(level(0.4, 1.0) * 4));
      expect(level(3.6, 3.75), greaterThan(level(3.3, 3.6)));
    });
  });

  group('Waiting for the bar', () {
    (int, int) fit(int delay, int fade, int? left) =>
        DspCrossfadeEngine.fitBarDelay(
            delayMs: delay, crossfadeMs: fade, remainingMs: left);

    test('shortens the blend to make room', () {
      expect(fit(1500, 9400, 10000), (1500, 7900));
    });

    test('skips the wait when the blend would get too short', () {
      expect(fit(1500, 5400, 6000), (0, 5400));
    });

    test('leaves both alone when there is room', () {
      expect(fit(1500, 8000, 20000), (1500, 8000));
      expect(fit(1500, 8000, null), (1500, 8000));
    });
  });

  group('Measuring a song that is still streaming', () {
    late Directory dir;
    late HttpServer upstream;
    const total = 1000000;
    var served = 0;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      served = 0;
      dir = await Directory.systemTemp.createTemp('zyp_measure');
      upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      upstream.listen((req) async {
        final range =
            req.headers.value('range')!.substring(6).split('-').map(int.parse);
        final end = range.last > total - 1 ? total - 1 : range.last;
        await Future<void>.delayed(const Duration(milliseconds: 30));
        served = end + 1;
        req.response.statusCode = 206;
        req.response.headers
            .set('content-range', 'bytes ${range.first}-$end/$total');
        req.response.add(Uint8List(end - range.first + 1));
        await req.response.close();
      });
    });

    tearDown(() async {
      await upstream.close(force: true);
      await dir.delete(recursive: true);
    });

    test('hands over the file before the whole song has arrived', () async {
      final proxy = LocalHttpProxyServer.forTesting(
        resolver: (id, {failedUrl}) async =>
            'http://127.0.0.1:${upstream.port}/a',
        cacheDir: dir,
        segmentSize: 50000,
      );
      final path = await proxy.audioForMeasuring('song', minBytes: 200000);
      expect(path, isNotNull);
      expect(await File(path!).length(), greaterThanOrEqualTo(200000));
      expect(served, lessThan(total));
      await proxy.discardTempFile('song');
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });

    test('gives up when there is no stream', () async {
      final proxy = LocalHttpProxyServer.forTesting(
          resolver: (id, {failedUrl}) async => null, cacheDir: dir);
      expect(await proxy.audioForMeasuring('song'), isNull);
    });
  });
}

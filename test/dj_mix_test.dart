import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/core/audio/beat_grid.dart';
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
            smartCuts: smart, midSong: true, bpmA: a, bpmB: 100, turn: turn);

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
      expect(plan(TransitionStyle.echoOut)!.captureMs, 2000);
      expect(plan(TransitionStyle.echoOut)!.delayMs, 375);
    });

    test('uses half a bar when short of time, and nothing when too short', () {
      expect(plan(TransitionStyle.echoOut, untilBar: 1000, left: 4500)!.captureMs,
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
      expect(late(900, left: 7000).inMs, 0); // no room for another bar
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
        expect(seconds, inInclusiveRange(0.8, 3.0));
        final peak = x.fold<double>(0, (m, v) => v.abs() > m ? v.abs() : m);
        expect(peak, closeTo(0.8, 0.05));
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

      expect(level(1.5, 1.8), greaterThan(level(0.2, 0.5) * 4));
      expect(level(1.8, 1.95), greaterThan(level(1.5, 1.8)));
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

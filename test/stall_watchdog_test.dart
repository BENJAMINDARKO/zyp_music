import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/core/audio/stall_watchdog.dart';

void main() {
  group('StallWatchdog — silent playback is recovered', () {
    late DateTime t;
    late PlayerReading? reading;
    late List<int> recovered;
    late StallWatchdog dog;

    PlayerReading r({
      bool playing = true,
      bool sounding = true,
      int ms = 0,
      bool busy = false,
    }) => (
      playing: playing,
      sounding: sounding,
      position: Duration(milliseconds: ms),
      busy: busy,
    );

    Future<void> after(int seconds) async {
      t = t.add(Duration(seconds: seconds));
      await dog.check();
    }

    setUp(() {
      t = DateTime(2026);
      reading = null;
      recovered = [];
      dog = StallWatchdog(
        read: () => reading,
        recover: (a) async => recovered.add(a),
        clock: () => t,
      );
    });

    test('music that moves is left alone', () async {
      for (var i = 0; i < 30; i++) {
        reading = r(ms: i * 2000);
        await after(2);
      }
      expect(recovered, isEmpty);
    });

    test('a player stuck waiting for data is reloaded, then skipped',
        () async {
      reading = r(sounding: false, ms: 5000);
      for (var i = 0; i < 11; i++) {
        await after(2);
      }
      expect(recovered, [1]);
      for (var i = 0; i < 11; i++) {
        await after(2);
      }
      expect(recovered, [1, 2]);
    });

    test('a position that stands still while "ready" counts as silence',
        () async {
      reading = r(ms: 7000);
      for (var i = 0; i < 12; i++) {
        await after(2);
      }
      expect(recovered, [1]);
    });

    test('paused, mixing or loading is never treated as stuck', () async {
      for (final reading0 in [
        r(playing: false, sounding: false),
        r(sounding: false, busy: true),
      ]) {
        reading = reading0;
        for (var i = 0; i < 30; i++) {
          await after(2);
        }
      }
      expect(recovered, isEmpty);
    });

    test('music coming back resets the count', () async {
      reading = r(sounding: false, ms: 0);
      for (var i = 0; i < 11; i++) {
        await after(2);
      }
      expect(dog.attempts, 1);
      reading = r(ms: 1000);
      await after(2);
      reading = r(ms: 3000);
      await after(2);
      expect(dog.attempts, 0);
    });
  });
}

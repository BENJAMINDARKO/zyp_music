import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/presentation/providers/player_provider.dart';

void main() {
  bool replay(int posS, int? durS) => PlayerProvider.shouldReplayOnModeSwitch(
      Duration(seconds: posS), durS == null ? null : Duration(seconds: durS));

  group('Switching mode near the end of a song replays it', () {
    test('15% or less left replays', () {
      expect(replay(340, 400), isTrue); // 60 s left = 15%
      expect(replay(330, 400), isFalse); // 70 s left = 17.5%
    });

    test('30 s or less left replays, whatever the length', () {
      expect(replay(150, 180), isTrue); // 30 s left, 16.7%
      expect(replay(149, 180), isFalse); // 31 s left
    });

    test('a song of 30 s or less always replays', () {
      expect(replay(0, 30), isTrue);
      expect(replay(0, 25), isTrue);
    });

    test('early in a song carries straight on', () {
      expect(replay(10, 240), isFalse);
      expect(replay(120, 240), isFalse);
    });

    test('unknown length never replays', () {
      expect(replay(100, null), isFalse);
      expect(replay(0, 0), isFalse);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/core/services/audio_feature_service.dart';

void main() {
  List<({double bpm, double score})> c(List<List<double>> v) =>
      [for (final x in v) (bpm: x[0], score: x[1])];

  test('afrobeats prefers a close runner-up in its usual range', () {
    // "Calm Down": 142 is a 4:3 mistake for 106.
    expect(
        AudioFeatureService.pickTempo(
            c([[142, 1], [85, .97], [106, .94]]), 'Afrobeats'),
        106);
  });

  test('keeps the strongest tempo when it already fits the genre', () {
    expect(
        AudioFeatureService.pickTempo(
            c([[112, 1], [150, .53]]), 'Ghana Afrobeats'),
        112);
  });

  test('keeps the strongest tempo when the runner-up is weak', () {
    expect(
        AudioFeatureService.pickTempo(c([[85, 1], [144, .81], [106, .56]]),
            'Amapiano'),
        85);
  });

  test('genres without a range keep the strongest tempo', () {
    expect(
        AudioFeatureService.pickTempo(c([[141, 1], [94, .98]]), 'Hip-Hop'),
        141);
    expect(AudioFeatureService.pickTempo(c([[141, 1]]), null), 141);
    expect(AudioFeatureService.pickTempo(const [], 'Afrobeats'), isNull);
  });
}

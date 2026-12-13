import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/core/services/genre_families.dart';
import 'package:zyp_music/core/services/indian_music.dart';

void main() {
  test('knows Indian artists, also as guests, and Indian titles', () {
    expect(isIndian('Hanumankind & Kalmi'), isTrue);
    expect(isIndian('Rayvanny, Vishal Mishra, Shreya Ghoshal'), isTrue);
    expect(isIndian('KR\$NA'), isTrue);
    expect(isIndian('Alan Walker', title: 'Faded (Hindi Version)'), isTrue);
  });

  test('leaves everyone else alone', () {
    for (final a in ['Ed Sheeran', 'Falz', 'Khalid', 'Karun', 'Sia', null]) {
      expect(isIndian(a), isFalse, reason: '$a');
    }
    for (final f in genreFamilies) {
      for (final a in f.artists) {
        expect(isIndian(a), isFalse, reason: a);
      }
    }
  });
}

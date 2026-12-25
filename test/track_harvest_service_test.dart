import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/core/services/track_harvest_service.dart';
import 'package:zyp_music/domain/entities/video.dart';

void main() {
  late DateTime now;
  final asked = <String>[];
  late List<Track> Function(String) answer;

  TrackHarvestService make() => TrackHarvestService(
        searchTracksByGenre: (q) async {
          asked.add(q);
          return answer(q);
        },
        clock: () => now,
      );

  List<Track> songs(String q) =>
      [for (var i = 0; i < 20; i++) Track(id: '$q$i', title: '$i')];

  Future<void> pass(WidgetTester tester, Duration time) async {
    now = now.add(time);
    await tester.pump(time);
  }

  setUp(() {
    now = DateTime(2026);
    asked.clear();
    answer = songs;
  });

  testWidgets('one search fills the pool, and none follows', (tester) async {
    final s = make()..onTrackStarted('Hip-Hop', country: 'US');
    await pass(tester, const Duration(seconds: 5));
    await pass(tester, const Duration(hours: 1));
    expect(asked, ['Hip-Hop US']);
    s.dispose();
  });

  testWidgets('a refused search is not repeated every few seconds', (tester) async {
    answer = (_) => throw Exception('403');
    final s = make()..onTrackStarted('Hip-Hop', country: 'US');
    for (var i = 0; i < 200; i++) {
      await pass(tester, const Duration(seconds: 5));
    }
    expect(asked, hasLength(1));
    s.dispose();
  });

  testWidgets('it searches again when songs are taken, not for the same ones', (tester) async {
    final s = make()..onTrackStarted('Hip-Hop', country: 'US');
    await pass(tester, const Duration(seconds: 5));
    expect(s.drain('Hip-Hop', count: 18), hasLength(18));
    await pass(tester, const Duration(seconds: 5));
    expect(asked, ['Hip-Hop US', 'Hip-Hop']);
    s.drain('Hip-Hop', count: 30);
    await pass(tester, const Duration(seconds: 5));
    expect(asked, hasLength(2), reason: 'both were just asked');
    await pass(tester, const Duration(minutes: 21));
    s.onTrackStarted('Hip-Hop', country: 'US');
    await pass(tester, const Duration(seconds: 5));
    expect(asked, hasLength(3));
    s.dispose();
  });

  testWidgets('nothing is searched once Auto DJ is off', (tester) async {
    final s = make()
      ..onTrackStarted('Hip-Hop', country: 'US')
      ..stop();
    await pass(tester, const Duration(minutes: 1));
    expect(asked, isEmpty);
    s.dispose();
  });
}

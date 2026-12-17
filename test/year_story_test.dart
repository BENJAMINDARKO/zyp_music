import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:zyp_music/core/services/listening_event_log.dart';
import 'package:zyp_music/core/services/listening_story.dart';
import 'package:zyp_music/core/services/listening_summary.dart';
import 'package:zyp_music/core/services/year_story.dart';
import 'package:zyp_music/ui/widgets/year_story_banner.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('the day is drawn once, always from 20 to 23 December', () async {
    final seen = <int>{};
    for (var i = 0; i < 60; i++) {
      SharedPreferences.setMockInitialValues({});
      final day = await YearStory.dayFor(2026, random: Random(i));
      expect(day, inInclusiveRange(20, 23));
      expect(await YearStory.dayFor(2026, random: Random(i + 1)), day);
      seen.add(day);
    }
    expect(seen, {20, 21, 22, 23});
  });

  test('due from its day on, whatever the day, until closed', () async {
    expect(await YearStory.isDue(DateTime(2026, 12, 19, 23, 59)), isFalse);
    expect(await YearStory.isDue(DateTime(2026, 11, 22)), isFalse);
    expect(await YearStory.isDue(DateTime(2026, 12, 23)), isTrue);
    await YearStory.close(2026);
    expect(await YearStory.isDue(DateTime(2026, 12, 24)), isFalse);
    expect(await YearStory.isDue(DateTime(2027, 12, 23)), isTrue);
  });

  testWidgets('Home shows the year, and closing keeps it away', (t) async {
    final now = DateTime(2026, 12, 23, 12);
    final story = ListeningStory.build(
      plays: [
        for (var i = 0; i < 12; i++)
          {
            'track_id': 'k',
            'artist_name': 'DopeNation',
            'title': 'Kakalika',
            'timestamp': DateTime(2026, 5, 1 + i, 9).millisecondsSinceEpoch,
          },
      ],
      events: const [],
      period: RecapPeriod.year,
      now: now,
      artistLookup: (_) => null,
      neighbors: (_) => const {},
      curatedArtists: const [],
    );
    Future<void> home(DateTime at) async {
      await t.pumpWidget(MaterialApp(
        key: UniqueKey(),
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: YearStoryBanner(
                now: () => at,
                load: (_, _) async =>
                    (story: story, reach: const YearReach(2026, 120, 40))),
          ),
        ),
      ));
      await t.pumpAndSettle();
    }

    await home(DateTime(2026, 12, 19));
    expect(find.text('Play your blueprint'), findsNothing);
    await home(now);
    expect(find.text('Your 2026 blueprint is ready'), findsOneWidget);
    expect(find.text('12 songs'), findsOneWidget);
    await t.tap(find.byTooltip('Close'));
    await t.pumpAndSettle();
    expect(find.text('Play your blueprint'), findsNothing);
    await home(now);
    expect(find.text('Play your blueprint'), findsNothing);
  });

  test('a copy of the older history outlives the DJ trimming it', () async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
    await db.execute('CREATE TABLE dj_listening_history (track_id TEXT, timestamp INTEGER)');
    await db.insert('dj_listening_history', {'track_id': 'a', 'timestamp': 1});
    await ListeningEventLog.keepHistory(db);
    await db.delete('dj_listening_history');
    await ListeningEventLog.keepHistory(db); // the next start changes nothing
    expect(await db.query(ListeningEventLog.archive), hasLength(1));
    await db.close();
  });
}

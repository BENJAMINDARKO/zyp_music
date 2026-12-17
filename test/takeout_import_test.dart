import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:zyp_music/core/services/listening_import.dart';
import 'package:zyp_music/core/services/stats_data.dart';
import 'package:zyp_music/core/services/takeout_reader.dart';
import 'package:zyp_music/core/services/year_story.dart';
import 'package:zyp_music/ui/widgets/year_story_banner.dart';

/// Made-up entries in the shape Google Takeout uses. No real history.
Map<String, Object?> _entry({
  String header = 'YouTube Music',
  String host = 'music.youtube.com',
  required String id,
  required String title,
  String? channel,
  required String time,
  bool ad = false,
}) =>
    {
      'header': header,
      'title': 'Watched $title',
      'titleUrl': 'https://$host/watch?v=$id',
      if (channel != null)
        'subtitles': [
          {'name': channel, 'url': 'https://www.youtube.com/channel/x'},
        ],
      'time': time,
      'products': ['YouTube'],
      if (ad) 'details': [{'name': 'From Google Ads'}],
    };

List<Map<String, Object?>> _sample() => [
      _entry(id: 'aaaaaaaaaaa', title: 'Song One', channel: 'Band A - Topic',
          time: '2026-03-01T10:00:00.000Z'),
      // Followed 10 seconds later: a skip.
      _entry(id: 'bbbbbbbbbbb', title: 'Song Two', channel: 'Band B - Topic',
          time: '2026-03-01T10:05:00.000Z'),
      _entry(id: 'ccccccccccc', title: 'Song Three', channel: 'Band C',
          time: '2026-03-01T10:05:10Z'),
      // Removed from YouTube: no channel.
      _entry(id: 'ddddddddddd', title: 'https://music.youtube.com/watch?v=ddddddddddd',
          time: '2026-03-02T10:00:00.000Z'),
      // A song video in YouTube.
      _entry(header: 'YouTube', host: 'www.youtube.com', id: 'eeeeeeeeeee',
          title: 'Song Five', channel: 'Band E - Topic',
          time: '2025-06-01T08:00:00.000Z'),
      // Another YouTube video, an ad, and a post.
      _entry(header: 'YouTube', host: 'www.youtube.com', id: 'fffffffffff',
          title: 'A vlog', channel: 'Someone', time: '2026-01-01T08:00:00.000Z'),
      _entry(header: 'YouTube', host: 'www.youtube.com', id: 'ggggggggggg',
          title: 'An ad', channel: 'Brand - Topic', ad: true,
          time: '2026-01-02T08:00:00.000Z'),
      {
        'header': 'YouTube',
        'title': 'Viewed A post',
        'titleUrl': 'https://www.youtube.com/post/xyz',
        'time': '2026-01-03T08:00:00.000Z',
      },
    ];

Uint8List _json(Object v) => Uint8List.fromList(utf8.encode(jsonEncode(v)));

void main() {
  group('reader', () {
    test('sorts songs from videos, ads, posts and skips', () {
      final s = TakeoutReader.read(_json(_sample()));
      expect([for (final p in s.music) p.trackId], ['aaaaaaaaaaa', 'ccccccccccc']);
      expect(s.music.first.title, 'Song One');
      expect(s.music.first.artist, 'Band A');
      expect(s.music.last.artist, 'Band C');
      expect(s.music.first.startedAt,
          DateTime.utc(2026, 3, 1, 10).millisecondsSinceEpoch);
      expect([for (final p in s.youtubeSongs) p.trackId], ['eeeeeeeeeee']);
      expect(s.skips, 1);
      expect(s.unavailable, 1);
      expect(s.other, 3);
    });

    test('keeps skips when asked', () {
      final s = TakeoutReader.read(_json(_sample()), dropSkips: false);
      expect(s.music, hasLength(3));
      expect(s.skips, 0);
    });

    test('finds the history in a zip by its contents', () {
      final zip = Archive()
        ..addFile(ArchiveFile.bytes(
            'Takeout/YouTube/historial/busquedas.json',
            _json([
              {'title': 'Searched x', 'titleUrl': 'https://www.youtube.com/results?q=x',
               'time': '2026-01-01T00:00:00Z'},
            ])))
        ..addFile(ArchiveFile.bytes(
            'Takeout/YouTube/historial/historial.json', _json(_sample())));
      final s = TakeoutReader.read(Uint8List.fromList(ZipEncoder().encode(zip)));
      expect(s.music, hasLength(2));
    });

    test('says how to get JSON when given the HTML version', () {
      final html = Uint8List.fromList(utf8.encode('<!DOCTYPE html><html></html>'));
      expect(
          () => TakeoutReader.read(html),
          throwsA(isA<TakeoutFormatException>().having(
              (e) => e.message, 'message', contains('JSON'))));
    });

    test('turns away a file that is not a watch history', () {
      expect(() => TakeoutReader.read(_json({'a': 1})),
          throwsA(isA<TakeoutFormatException>()));
    });

    test('strips the wording in another language', () {
      final s = TakeoutReader.scan([
        for (final (i, t) in ['Uno', 'Dos', 'Tres canciones'].indexed)
          {
            'header': 'YouTube Music',
            'title': 'Has visto $t',
            'titleUrl': 'https://music.youtube.com/watch?v=id$i',
            'subtitles': [{'name': 'X - Topic'}],
            'time': '2026-03-0${i + 1}T10:00:00Z',
          },
      ]);
      expect([for (final p in s.music) p.title], ['Uno', 'Dos', 'Tres canciones']);
      // A removed video shows the wording exactly, even at the end.
      final s2 = TakeoutReader.scan([
        {'header': 'YouTube Music', 'title': 'https://music.youtube.com/watch?v=gone1 visto',
         'titleUrl': 'https://music.youtube.com/watch?v=gone1', 'time': '2026-03-01T09:00:00Z'},
        {'header': 'YouTube Music', 'title': 'Canción visto',
         'titleUrl': 'https://music.youtube.com/watch?v=song1', 'subtitles': [{'name': 'X - Topic'}],
         'time': '2026-03-02T09:00:00Z'},
      ]);
      expect(s2.music.single.title, 'Canción');
    });
  });

  group('store', () {
    late Database db;
    setUp(() async {
      sqfliteFfiInit();
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
      ListeningImport.instance.useDatabase(db);
    });
    tearDown(() => db.close());

    test('importing twice adds nothing, and it can be taken away', () async {
      final plays = TakeoutReader.read(_json(_sample())).music;
      final store = ListeningImport.instance;
      expect(await store.add(plays, genreOf: (a) async => a == 'Band A' ? 'Highlife' : null), 2);
      expect(await store.alreadyThere(plays), 2);
      expect(await store.add(plays), 0);
      final rows = await store.rows();
      expect(rows, hasLength(2));
      expect(rows.first['primary_genre'], 'Highlife');
      expect(rows.last['primary_genre'], 'Unknown');
      expect(rows.first['imported'], true);
      expect(rows.first.containsKey('heardSeconds'), isFalse);
      expect(await store.removeAll(), 2);
      expect(await store.rows(), isEmpty);
    });

    test('what the phone knows about a song fills in an imported row', () {
      final row = ListeningImport.toRow({
        'track_id': 'aaaaaaaaaaa',
        'title': 'Song One',
        'artist': 'Band A',
        'genre': null,
        'started_at': 5,
      });
      final r = StatsData.withInfo(row, {
        'primary_genre': 'Afrobeats',
        'bpm': 110.0,
        'energy_level': 0.7,
        'durationSeconds': 200,
      });
      expect(r['primary_genre'], 'Afrobeats');
      expect(r['bpm'], 110.0);
      expect(r['durationSeconds'], 200);
      expect(row['primary_genre'], 'Unknown'); // the kept row is untouched
    });
  });

  group('blueprint', () {
    List<Map<String, dynamic>> days(DateTime from, int count, {int every = 1}) => [
          for (var i = 0; i < count; i++)
            {'timestamp': from.add(Duration(days: i * every)).millisecondsSinceEpoch},
        ];

    test('needs 80 days of the year and 20 of them with music', () {
      // 20 days, 4 apart: 77 days from first to last.
      expect(YearReach.of(days(DateTime(2026, 1, 1, 12), 20, every: 4), 2026).ready,
          isFalse);
      // 20 days, 5 apart: 96 days.
      final r = YearReach.of(days(DateTime(2026, 1, 1, 12), 20, every: 5), 2026);
      expect(r.days, 96);
      expect(r.activeDays, 20);
      expect(r.ready, isTrue);
      // Long enough, but too few days with music.
      expect(YearReach.of(days(DateTime(2026, 1, 1, 12), 10, every: 20), 2026).ready,
          isFalse);
    });

    test('plays from another year do not count', () {
      final r = YearReach.of(days(DateTime(2025, 6, 1, 12), 100), 2026);
      expect(r.days, 0);
      expect(r.ready, isFalse);
    });

    testWidgets('Home says there is not enough yet, and makes no story',
        (t) async {
      SharedPreferences.setMockInitialValues({});
      await t.pumpWidget(MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: YearStoryBanner(
              now: () => DateTime(2026, 12, 23, 10),
              load: (_, _) async =>
                  (story: null, reach: const YearReach(2026, 30, 12)),
            ),
          ),
        ),
      ));
      await t.pumpAndSettle();
      expect(find.text('Your 2026 blueprint'), findsOneWidget);
      expect(find.textContaining("isn't enough listening yet"), findsOneWidget);
      expect(find.textContaining('30 days of the 80'), findsOneWidget);
      expect(find.text('Play your blueprint'), findsNothing);
      expect(find.textContaining('wrap'), findsNothing);
    });
  });
}

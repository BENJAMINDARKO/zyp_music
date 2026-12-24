import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:zyp_music/core/services/forgotten_favourites.dart';
import 'package:zyp_music/core/services/listening_event_log.dart';
import 'package:zyp_music/core/services/listening_import.dart';
import 'package:zyp_music/presentation/providers/forgotten_favourites_provider.dart';

void main() {
  final now = DateTime(2026, 12, 23);
  Map<String, dynamic> song(String id, int plays, DateTime last,
          {String? title, String artist = 'Act'}) =>
      {
        'track_id': id,
        'title': title ?? 'Song $id',
        'artist_name': artist,
        'plays': plays,
        'last': last.millisecondsSinceEpoch,
      };

  test('picks songs played a lot and left for months', () {
    final got = ForgottenFavourites.pick([
      song('old', 40, DateTime(2024, 5)),
      song('few', 4, DateTime(2024, 5)),
      song('fresh', 40, DateTime(2026, 11)),
      song('gone', 40, DateTime(2024, 5)),
      song('shut', 40, DateTime(2024, 5), artist: 'Blocked'),
      // Another upload of it was heard last month.
      song('two', 40, DateTime(2024, 5), title: 'Same'),
      song('too', 1, DateTime(2026, 11), title: 'Same'),
      // Five plays between two sources.
      song('sum', 3, DateTime(2024, 5)),
      song('sum', 2, DateTime(2025, 5)),
    ], now: now, disliked: {'gone'}, blockedArtists: {'blocked'});
    expect(got.map((t) => t.id).toSet(), {'old', 'sum'});
  });

  test('stays the same all day and changes the next', () {
    final rows = [
      for (var i = 0; i < 60; i++) song('s$i', 60 - i + 5, DateTime(2024, 5)),
    ];
    List<String> on(DateTime d) =>
        [for (final t in ForgottenFavourites.pick(rows, now: d)) t.id];
    expect(on(now), hasLength(ForgottenFavourites.shown));
    expect(on(now), on(now.add(const Duration(hours: 9))));
    expect(on(now), isNot(on(now.add(const Duration(days: 1)))));
  });

  test('reads the log, the history, its archive and the import', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
        options: OpenDatabaseOptions(singleInstance: false));
    addTearDown(db.close);
    await db.execute('CREATE TABLE dj_listening_history (track_id TEXT, '
        'title TEXT, artist_name TEXT, thumbnail_url TEXT, timestamp INTEGER)');
    final then = DateTime.now().subtract(const Duration(days: 500));
    int at(int i) => then.add(Duration(days: i)).millisecondsSinceEpoch;
    for (var i = 0; i < 5; i++) {
      await db.insert('dj_listening_history', {
        'track_id': 'h', 'title': 'Kept', 'artist_name': 'A', 'timestamp': at(i),
      });
      // Three plays, each in both tables: still three.
      if (i < 3) {
        await db.insert('dj_listening_history', {
          'track_id': 'd', 'title': 'Double', 'artist_name': 'A', 'timestamp': at(i),
        });
      }
    }
    await ListeningEventLog.keepHistory(db);
    await ListeningImport.createTable(db);
    for (var i = 0; i < 6; i++) {
      await db.insert(ListeningImport.table, {
        'track_id': 'i', 'title': 'Brought in', 'artist': 'B', 'started_at': at(i),
      });
    }
    // No log, feedback or blocklist table yet: those are only skipped.
    final p = ForgottenFavouritesProvider(database: () async => db);
    addTearDown(p.dispose);
    await p.load();
    expect(p.songs.map((t) => t.id).toSet(), {'h', 'i'});
  });
}

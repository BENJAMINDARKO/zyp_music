import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:zyp_music/core/services/listening_backup.dart';
import 'package:zyp_music/core/services/listening_event_log.dart';
import 'package:zyp_music/core/services/listening_import.dart';

Future<Database> _phone() async {
  sqfliteFfiInit();
  final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false));
  await db.execute('CREATE TABLE dj_listening_history (id INTEGER PRIMARY KEY AUTOINCREMENT, '
      'track_id TEXT NOT NULL, artist_name TEXT NOT NULL, primary_genre TEXT DEFAULT \'Unknown\', '
      'bpm REAL DEFAULT 0.0, energy_level REAL DEFAULT 0.5, timestamp INTEGER NOT NULL, '
      'title TEXT, author TEXT, thumbnail_url TEXT)');
  return db;
}

void main() {
  test('a history file carries every play to another phone, once', () async {
    final a = await _phone();
    await a.insert('dj_listening_history', {
      'track_id': 'old', 'artist_name': 'Band A', 'timestamp': 1000, 'title': 'Old one',
      'bpm': 120.0,
    });
    await ListeningEventLog.createTable(a);
    await a.insert(ListeningEventLog.table, const ListeningEvent(
      trackId: 'new', title: 'New one', artist: 'Band B', startedAt: 5000,
      listenedMs: 9000, durationMs: 200000, completed: false,
      source: PlaySource.smartDj,
    ).toMap());
    await ListeningImport.createTable(a);
    await a.insert(ListeningImport.table, {
      'track_id': 'yt', 'title': 'From YT', 'artist': 'Band C', 'started_at': 3000,
    });

    final bytes = await ListeningBackup(a).export();
    expect(ListeningBackup.looksLike(bytes), isTrue);
    final parts = ListeningBackup.parse(bytes)!;
    final counts = ListeningBackup.count(parts);
    expect([counts.history, counts.events, counts.imports], [1, 1, 1]);
    expect([counts.first, counts.last], [1000, 5000]);

    final b = await _phone();
    ListeningImport.instance.useDatabase(b);
    final added = await ListeningBackup(b).restore(parts);
    expect(added.total, 3);
    final again = await ListeningBackup(b).restore(parts);
    expect(again.total, 0);

    final archived = await b.query(ListeningEventLog.archive);
    expect(archived.single['bpm'], 120.0);
    final events = (await b.query(ListeningEventLog.table)).map(ListeningEvent.fromMap);
    expect(events.single.skipped, isTrue);
    expect(events.single.source, PlaySource.smartDj);
    expect((await ListeningImport.instance.rows()).single['title'], 'From YT');
    await a.close();
    await b.close();
  });

  test('turns away files that are not ours', () {
    expect(ListeningBackup.parse(Uint8List.fromList('[1,2]'.codeUnits)), isNull);
    expect(ListeningBackup.looksLike(Uint8List.fromList('[{"time":1}]'.codeUnits)), isFalse);
  });
}

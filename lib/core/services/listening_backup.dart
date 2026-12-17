import 'dart:convert';
import 'dart:typed_data';

import 'package:sqflite/sqflite.dart';

import '../../data/datasources/local/playlist_database.dart';
import 'listening_event_log.dart';
import 'listening_import.dart';

/// What a ZYP Music listening file holds, or what restoring it would add.
class BackupCounts {
  /// Songs from before the detailed log began.
  final int history;

  /// Songs from the detailed log: finished, skipped, DJ picks.
  final int events;

  /// Plays once brought in from YouTube Music.
  final int imports;

  /// Earliest and latest song, in milliseconds; null when empty.
  final int? first, last;

  const BackupCounts(this.history, this.events, this.imports, this.first, this.last);

  int get total => history + events + imports;
}

/// The listener's own ZYP Music listening, as one file to keep or carry to
/// another phone, and back. Nothing in it leaves the phone unless they send
/// the file themselves.
class ListeningBackup {
  static const kind = 'zyp_listening_history';
  static const version = 1;

  static const _historyColumns = [
    'track_id', 'artist_name', 'primary_genre', 'bpm', 'energy_level',
    'timestamp', 'title', 'author', 'thumbnail_url',
  ];
  static const _importColumns = [
    'track_id', 'title', 'artist', 'genre', 'started_at', 'source',
  ];

  final Database db;
  ListeningBackup(this.db);

  static Future<ListeningBackup> open() async =>
      ListeningBackup(await PlaylistDatabase().database);

  Future<void> _tables() async {
    await ListeningEventLog.createTable(db);
    await ListeningImport.createTable(db);
    try {
      await ListeningEventLog.keepHistory(db);
    } catch (_) {
      // No DJ history on this phone yet: the archive starts empty.
      await db.execute('CREATE TABLE IF NOT EXISTS ${ListeningEventLog.archive} ('
          'id INTEGER PRIMARY KEY AUTOINCREMENT, track_id TEXT NOT NULL, '
          'artist_name TEXT NOT NULL, primary_genre TEXT DEFAULT \'Unknown\', '
          'bpm REAL DEFAULT 0.0, energy_level REAL DEFAULT 0.5, '
          'timestamp INTEGER NOT NULL, title TEXT, author TEXT, thumbnail_url TEXT)');
    }
  }

  Future<List<Map<String, Object?>>> _try(String sql) async {
    try {
      return await db.rawQuery(sql);
    } on DatabaseException {
      return const [];
    }
  }

  /// Everything as the file's JSON.
  Future<Uint8List> export({DateTime? now}) async {
    await _tables();
    final cols = _historyColumns.join(', ');
    final history = <Map<String, Object?>>[];
    final seen = <String>{};
    for (final t in ['dj_listening_history', ListeningEventLog.archive]) {
      for (final r in await _try('SELECT $cols FROM $t ORDER BY timestamp')) {
        if (seen.add('${r['track_id']} ${r['timestamp']}')) history.add(r);
      }
    }
    final events = [
      for (final r in await db.query(ListeningEventLog.table, orderBy: 'started_at'))
        {for (final e in r.entries) if (e.key != 'id') e.key: e.value},
    ];
    final imports = await db.query(ListeningImport.table,
        columns: _importColumns, orderBy: 'started_at');
    return Uint8List.fromList(utf8.encode(jsonEncode({
      'kind': kind,
      'version': version,
      'exported_at': (now ?? DateTime.now()).millisecondsSinceEpoch,
      'history': history,
      'events': events,
      'imports': imports,
    })));
  }

  /// Whether [bytes] look like a file made by [export], from its first bytes.
  static bool looksLike(Uint8List bytes) {
    final head = utf8.decode(bytes.take(300).toList(), allowMalformed: true);
    return head.trimLeft().startsWith('{') && head.contains('"$kind"');
  }

  /// The file's parts, or null if it isn't one of ours. Pure, so it can run
  /// off the main isolate.
  static Map<String, List<Map<String, Object?>>>? parse(Uint8List bytes) {
    final Object? v;
    try {
      v = jsonDecode(utf8.decode(bytes, allowMalformed: true));
    } on FormatException {
      return null;
    }
    if (v is! Map || v['kind'] != kind) return null;
    final file = v;
    List<Map<String, Object?>> rows(String key, String time) => [
          for (final r in (file[key] as List?) ?? const [])
            if (r is Map && r['track_id'] is String && r[time] is int)
              r.cast<String, Object?>(),
        ];
    return {
      'history': rows('history', 'timestamp'),
      'events': rows('events', 'started_at'),
      'imports': rows('imports', 'started_at'),
    };
  }

  static BackupCounts count(Map<String, List<Map<String, Object?>>> parts) {
    final times = [
      for (final r in parts['history']!) r['timestamp'] as int,
      for (final r in parts['events']!) r['started_at'] as int,
      for (final r in parts['imports']!) r['started_at'] as int,
    ];
    return BackupCounts(
      parts['history']!.length,
      parts['events']!.length,
      parts['imports']!.length,
      times.isEmpty ? null : times.reduce((a, b) => a < b ? a : b),
      times.isEmpty ? null : times.reduce((a, b) => a > b ? a : b),
    );
  }

  Future<Set<String>> _keys(String table, String time) async => {
        for (final r in await _try('SELECT track_id, $time FROM $table'))
          '${r['track_id']} ${r[time]}',
      };

  /// What of [parts] is not on this phone yet.
  Future<Map<String, List<Map<String, Object?>>>> fresh(
      Map<String, List<Map<String, Object?>>> parts) async {
    await _tables();
    final history = {
      ...await _keys('dj_listening_history', 'timestamp'),
      ...await _keys(ListeningEventLog.archive, 'timestamp'),
    };
    final events = await _keys(ListeningEventLog.table, 'started_at');
    final imports = await _keys(ListeningImport.table, 'started_at');
    List<Map<String, Object?>> leave(
            List<Map<String, Object?>> rows, Set<String> have, String time) =>
        [
          for (final r in rows)
            if (have.add('${r['track_id']} ${r[time]}')) r,
        ];
    return {
      'history': leave(parts['history']!, history, 'timestamp'),
      'events': leave(parts['events']!, events, 'started_at'),
      'imports': leave(parts['imports']!, imports, 'started_at'),
    };
  }

  /// Adds what of [parts] is new here; returns what was added.
  Future<BackupCounts> restore(Map<String, List<Map<String, Object?>>> parts) async {
    final add = await fresh(parts);
    Map<String, Object?> only(Map<String, Object?> r, Iterable<String> keys) =>
        {for (final k in keys) if (r.containsKey(k)) k: r[k]};
    const eventColumns = [
      'track_id', 'title', 'artist', 'thumbnail_url', 'started_at',
      'listened_ms', 'duration_ms', 'completed', 'source', 'live_dj',
      'lyrics', 'karaoke',
    ];
    await db.transaction((txn) async {
      final b = txn.batch();
      for (final r in add['history']!) {
        b.insert(ListeningEventLog.archive, only(r, _historyColumns));
      }
      for (final r in add['events']!) {
        b.insert(ListeningEventLog.table, only(r, eventColumns));
      }
      for (final r in add['imports']!) {
        b.insert(ListeningImport.table, only(r, _importColumns),
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      await b.commit(noResult: true);
    });
    ListeningImport.instance.forget();
    ListeningEventLog.instance.revision.value++;
    return count(add);
  }
}

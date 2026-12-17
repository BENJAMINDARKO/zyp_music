import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../../data/datasources/local/playlist_database.dart';
import '../../domain/entities/video.dart';
import '../utils/app_logger.dart';
import 'listening_event_log.dart';
import 'takeout_reader.dart';

/// Plays brought in from elsewhere (a Google Takeout of YouTube Music), kept
/// on this phone apart from the app's own log. They count as songs heard
/// with their real dates, but never as finished, skipped or DJ-picked.
class ListeningImport {
  static const table = 'listening_imports';

  ListeningImport._();
  static final instance = ListeningImport._();

  Database? _db;
  Future<Database>? _opening;
  List<Map<String, dynamic>>? _rows;

  @visibleForTesting
  void useDatabase(Database db) {
    _db = db;
    _opening = null;
    _rows = null;
  }

  static Future<void> createTable(DatabaseExecutor db) async {
    await db.execute('CREATE TABLE IF NOT EXISTS $table ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, '
        'track_id TEXT NOT NULL, '
        'title TEXT, '
        'artist TEXT, '
        'genre TEXT, '
        'started_at INTEGER NOT NULL, '
        "source TEXT NOT NULL DEFAULT 'youtube_music', "
        'UNIQUE(track_id, started_at) ON CONFLICT IGNORE'
        ')');
  }

  Future<Database> _open() async {
    final db = _db;
    if (db != null) {
      await createTable(db);
      return db;
    }
    return _opening ??= () async {
      final db = await PlaylistDatabase().database;
      await createTable(db);
      _db = db;
      return db;
    }();
  }

  /// How many of [plays] are already here.
  Future<int> alreadyThere(List<TakeoutPlay> plays) async {
    if (plays.isEmpty) return 0;
    final have = {
      for (final r in await rows()) '${r['track_id']} ${r['timestamp']}',
    };
    return plays.where((p) => have.contains('${p.trackId} ${p.startedAt}')).length;
  }

  /// Adds [plays], leaving out any already here. [genreOf] gives an artist's
  /// genre from what the phone already knows, asked once per artist.
  /// Returns how many were new.
  Future<int> add(List<TakeoutPlay> plays,
      {Future<String?> Function(String artist)? genreOf}) async {
    final db = await _open();
    final genres = <String, String?>{};
    if (genreOf != null) {
      for (final a in {for (final p in plays) p.artist}) {
        try {
          genres[a] = await genreOf(a);
        } catch (_) {
          genres[a] = null;
        }
      }
    }
    final before = await _count(db);
    const chunk = 500;
    await db.transaction((txn) async {
      for (var i = 0; i < plays.length; i += chunk) {
        final batch = txn.batch();
        for (final p in plays.skip(i).take(chunk)) {
          batch.insert(table, {
            'track_id': p.trackId,
            'title': p.title,
            'artist': p.artist,
            'genre': genres[p.artist],
            'started_at': p.startedAt,
            'source': p.music ? 'youtube_music' : 'youtube',
          }, conflictAlgorithm: ConflictAlgorithm.ignore);
        }
        await batch.commit(noResult: true);
      }
    });
    final added = await _count(db) - before;
    _changed();
    return added;
  }

  Future<int> _count(Database db) async =>
      Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM $table')) ?? 0;

  /// How many plays were brought in.
  Future<int> count() async {
    try {
      return await _count(await _open());
    } catch (e) {
      AppLogger.log('[ListeningImport] count failed: $e', name: 'ListeningImport');
      return 0;
    }
  }

  /// Takes every imported play away again.
  Future<int> removeAll() async {
    final db = await _open();
    final n = await db.delete(table);
    _changed();
    return n;
  }

  /// Read the table again next time: something else wrote to it.
  void forget() => _rows = null;

  void _changed() {
    _rows = null;
    ListeningEventLog.instance.revision.value++;
  }

  /// Imported plays as Stats rows, oldest first. Kept in memory between
  /// reads, since Stats reads again after every song.
  Future<List<Map<String, dynamic>>> rows() async {
    final kept = _rows;
    if (kept != null) return kept;
    try {
      final db = await _open();
      final raw = await db.query(table, orderBy: 'started_at ASC');
      return _rows = [for (final r in raw) toRow(r)];
    } catch (e) {
      AppLogger.log('[ListeningImport] read failed: $e', name: 'ListeningImport');
      return const [];
    }
  }

  /// One stored import as a row Stats reads.
  static Map<String, dynamic> toRow(Map<String, Object?> r) {
    final id = r['track_id'] as String;
    final artist = (r['artist'] as String?) ?? 'Unknown';
    final genre = r['genre'] as String?;
    return {
      'track_id': id,
      'artist_name': artist,
      'author': artist,
      'title': r['title'],
      'thumbnail_url': Track.youtubeCoverFor(id),
      'timestamp': r['started_at'] as int,
      'primary_genre': genre == null || genre.isEmpty ? 'Unknown' : genre,
      'bpm': 0.0,
      'energy_level': 0.5,
      'imported': true,
    };
  }
}

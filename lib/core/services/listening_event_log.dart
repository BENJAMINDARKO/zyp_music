import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../../data/datasources/local/playlist_database.dart';
import '../utils/app_logger.dart';

/// Who started a song: the listener, or one of the DJ modes.
enum PlaySource { you, autoDj, smartDj }

extension PlaySourceName on PlaySource {
  String get key => switch (this) {
        PlaySource.you => 'you',
        PlaySource.autoDj => 'auto_dj',
        PlaySource.smartDj => 'smart_dj',
      };

  static PlaySource parse(Object? v) => switch (v) {
        'auto_dj' => PlaySource.autoDj,
        'smart_dj' => PlaySource.smartDj,
        _ => PlaySource.you,
      };
}

/// One song from the moment it started until the next one took over.
class ListeningEvent {
  final String trackId;
  final String? title;
  final String? artist;
  final String? thumbnailUrl;
  final int startedAt;
  final int listenedMs;
  final int durationMs;
  final bool completed;
  final PlaySource source;
  final bool liveDj;
  final bool lyrics;
  final bool karaoke;

  /// Who it counts for in Stats; the whole credit until worked out. Not saved.
  final String? _act;
  String get act => _act ?? artist ?? '';

  const ListeningEvent({
    required this.trackId,
    this.title,
    this.artist,
    this.thumbnailUrl,
    required this.startedAt,
    required this.listenedMs,
    required this.durationMs,
    required this.completed,
    this.source = PlaySource.you,
    this.liveDj = false,
    this.lyrics = false,
    this.karaoke = false,
    String? act,
  }) : _act = act;

  ListeningEvent countedFor(String act) => ListeningEvent(
        trackId: trackId,
        title: title,
        artist: artist,
        thumbnailUrl: thumbnailUrl,
        startedAt: startedAt,
        listenedMs: listenedMs,
        durationMs: durationMs,
        completed: completed,
        source: source,
        liveDj: liveDj,
        lyrics: lyrics,
        karaoke: karaoke,
        act: act,
      );

  /// Moved on before most of the song was heard.
  bool get skipped => !completed;

  Map<String, Object?> toMap() => {
        'track_id': trackId,
        'title': title,
        'artist': artist,
        'thumbnail_url': thumbnailUrl,
        'started_at': startedAt,
        'listened_ms': listenedMs,
        'duration_ms': durationMs,
        'completed': completed ? 1 : 0,
        'source': source.key,
        'live_dj': liveDj ? 1 : 0,
        'lyrics': lyrics ? 1 : 0,
        'karaoke': karaoke ? 1 : 0,
      };

  factory ListeningEvent.fromMap(Map<String, Object?> m) => ListeningEvent(
        trackId: m['track_id'] as String,
        title: m['title'] as String?,
        artist: m['artist'] as String?,
        thumbnailUrl: m['thumbnail_url'] as String?,
        startedAt: m['started_at'] as int,
        listenedMs: m['listened_ms'] as int? ?? 0,
        durationMs: m['duration_ms'] as int? ?? 0,
        completed: (m['completed'] as int? ?? 0) == 1,
        source: PlaySourceName.parse(m['source']),
        liveDj: (m['live_dj'] as int? ?? 0) == 1,
        lyrics: (m['lyrics'] as int? ?? 0) == 1,
        karaoke: (m['karaoke'] as int? ?? 0) == 1,
      );
}

/// What is known about the song playing now; closed into a
/// [ListeningEvent] when another song takes over.
class OpenListen {
  final String trackId;
  final String? title;
  final String? artist;
  final String? thumbnailUrl;
  final int startedAt;
  final PlaySource source;
  final bool liveDj;
  int durationMs;

  /// Music that really went by: what was jumped over is not in it.
  int heardMs = 0;

  /// Its row in the log, once it has one.
  int? row;

  /// Where in the song it was picked up.
  int? _fromMs;
  int _lastMs = 0;
  DateTime? _lastAt;

  bool completed = false;
  bool lyrics = false;
  bool karaoke = false;

  OpenListen({
    required this.trackId,
    this.title,
    this.artist,
    this.thumbnailUrl,
    required this.startedAt,
    required this.source,
    required this.liveDj,
    this.durationMs = 0,
  });

  /// Picked up so near the end that it was counted the time before: neither
  /// a finished song nor a skipped one.
  bool get countedBefore =>
      !completed && durationMs > 0 && (_fromMs ?? 0) >= durationMs * enough;

  /// How far a song has to be heard to count.
  static const enough = 0.8;

  /// Faster than any playback speed: the song was moved, not played.
  static const _speed = 3;

  /// A song gone back to the start after it counted is a new play.
  bool startsOver(Duration position) =>
      completed && position.inMilliseconds < min(5000, durationMs / 2);

  /// Takes in where the song is now. [leaveAtMs] is where Live DJ plans to
  /// mix out of it. True the moment the song has been heard enough to count.
  bool heardTo(Duration position, DateTime at,
      {required bool playing, double? leaveAtMs}) {
    final pos = position.inMilliseconds;
    final since = _lastAt;
    final went = pos - _lastMs;
    if (playing && since != null && went > 0) {
      final gap = at.difference(since).inMilliseconds.clamp(0, 60000);
      if (went <= gap * _speed + 1000) heardMs += went;
    }
    _lastMs = pos;
    _lastAt = playing ? at : null;
    final from = _fromMs = min(_fromMs ?? pos, pos);

    if (completed || durationMs <= 0 || heardMs < min(5000, durationMs / 2)) {
      return false;
    }
    var need = durationMs * enough;
    if (leaveAtMs != null) need = min(need, leaveAtMs - 5000);
    // Picked up past that point, it was counted the time before.
    if (from >= need || from + heardMs < need) return false;
    return completed = true;
  }

  ListeningEvent close() => ListeningEvent(
        trackId: trackId,
        title: title,
        artist: artist,
        thumbnailUrl: thumbnailUrl,
        startedAt: startedAt,
        listenedMs: heardMs,
        durationMs: durationMs,
        completed: completed,
        source: source,
        liveDj: liveDj,
        lyrics: lyrics,
        karaoke: karaoke,
      );
}

/// On-phone log of every song started: how it started, how much was heard,
/// and whether lyrics or karaoke were on. Nothing here leaves the phone.
/// Kept apart from the Smart DJ history so its size never changes how the
/// DJ behaves.
class ListeningEventLog {
  static const table = 'listening_events';
  /// Stats reads the past year; older plays bring back forgotten favourites.
  static const maxRows = 60000;
  static const maxAgeDays = 3650;

  /// Shorter than this is a stray tap or a load that failed, not a listen.
  static const minListenMs = 1500;

  ListeningEventLog._();
  static final instance = ListeningEventLog._();

  Database? _db;
  Future<Database>? _opening;

  static Future<void> createTable(DatabaseExecutor db) async {
    await db.execute(
        'CREATE TABLE IF NOT EXISTS $table ('
        'id INTEGER PRIMARY KEY AUTOINCREMENT, '
        'track_id TEXT NOT NULL, '
        'title TEXT, '
        'artist TEXT, '
        'thumbnail_url TEXT, '
        'started_at INTEGER NOT NULL, '
        'listened_ms INTEGER NOT NULL DEFAULT 0, '
        'duration_ms INTEGER NOT NULL DEFAULT 0, '
        'completed INTEGER NOT NULL DEFAULT 0, '
        "source TEXT NOT NULL DEFAULT 'you', "
        'live_dj INTEGER NOT NULL DEFAULT 0, '
        'lyrics INTEGER NOT NULL DEFAULT 0, '
        'karaoke INTEGER NOT NULL DEFAULT 0'
        ')',
      );
    await db.execute('CREATE INDEX IF NOT EXISTS idx_${table}_started '
        'ON $table(started_at)');
  }

  /// The Smart DJ history as it was when this first ran. That history keeps
  /// only its latest 300 songs, so without a copy the older ones would
  /// drop out of Stats.
  static const archive = 'listening_archive';

  static Future<void> keepHistory(DatabaseExecutor db) =>
      db.execute('CREATE TABLE IF NOT EXISTS $archive AS '
          'SELECT * FROM dj_listening_history');

  @visibleForTesting
  void useDatabase(Database db) => _db = db;

  Future<Database> _open() async {
    final db = _db;
    if (db != null) return db;
    return _opening ??= () async {
      final db = await PlaylistDatabase().database;
      await createTable(db);
      try {
        await keepHistory(db);
      } catch (err) {
        AppLogger.log('[ListeningEventLog] archive failed: $err',
            name: 'ListeningEventLog');
      }
      _db = db;
      return db;
    }();
  }

  /// Goes up with every change to the log.
  final revision = ValueNotifier<int>(0);
  Future<void> _saving = Future.value();

  /// Writes [listen] as it stands; saved again, it updates its own row.
  Future<void> save(OpenListen listen) {
    if (listen.countedBefore) return _saving;
    final e = listen.close();
    return _saving = _saving.then((_) => _save(listen, e));
  }

  Future<void> _save(OpenListen listen, ListeningEvent e) async {
    if (e.listenedMs < minListenMs && !e.completed) return;
    try {
      final db = await _open();
      final row = listen.row;
      if (row != null) {
        await db.update(table, e.toMap(), where: 'id = ?', whereArgs: [row]);
        revision.value++;
        return;
      }
      listen.row = await db.transaction((txn) async {
        final id = await txn.insert(table, e.toMap());
        final cutoff = DateTime.now()
            .subtract(const Duration(days: maxAgeDays))
            .millisecondsSinceEpoch;
        await txn.delete(table, where: 'started_at < ?', whereArgs: [cutoff]);
        await txn.rawDelete(
          'DELETE FROM $table WHERE started_at <= '
          '(SELECT started_at FROM $table ORDER BY started_at DESC '
          'LIMIT 1 OFFSET ?)',
          [maxRows],
        );
        return id;
      });
      revision.value++;
    } catch (err) {
      AppLogger.log('[ListeningEventLog] save failed: $err',
          name: 'ListeningEventLog');
    }
  }

  Future<List<ListeningEvent>> all() async {
    try {
      final db = await _open();
      final rows = await db.query(table, orderBy: 'started_at ASC');
      return rows.map(ListeningEvent.fromMap).toList();
    } catch (err) {
      AppLogger.log('[ListeningEventLog] read failed: $err',
          name: 'ListeningEventLog');
      return const [];
    }
  }
}

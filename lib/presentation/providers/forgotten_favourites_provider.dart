import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../../core/services/forgotten_favourites.dart';
import '../../core/services/listening_event_log.dart';
import '../../core/services/listening_import.dart';
import '../../domain/entities/video.dart';

/// Holds today's forgotten favourites for Home.
class ForgottenFavouritesProvider extends ChangeNotifier {
  ForgottenFavouritesProvider({required Future<Database> Function() database})
      : _database = database {
    ListeningEventLog.instance.revision.addListener(_changed);
  }

  final Future<Database> Function() _database;
  Timer? _later;
  bool _gone = false;

  List<Track> songs = const [];

  @override
  void dispose() {
    _gone = true;
    _later?.cancel();
    ListeningEventLog.instance.revision.removeListener(_changed);
    super.dispose();
  }

  /// The log changes with every song, so it is read again a while after.
  void _changed() {
    if (_later?.isActive ?? false) return;
    _later = Timer(const Duration(minutes: 1), load);
  }

  Future<void> load() async {
    final db = await _database();
    Future<List<Map<String, dynamic>>> q(String sql) async {
      try {
        return await db.rawQuery(sql);
      } catch (e) {
        // A table the app has not needed yet.
        debugPrint('[ForgottenFavourites] $e');
        return const [];
      }
    }

    const log = ListeningEventLog.table;
    final began =
        (await q('SELECT MIN(started_at) AS t FROM $log')).firstOrNull?['t'];
    const history = 'track_id, title, artist_name, thumbnail_url, timestamp';
    final rows = [
      ...await q('SELECT track_id, title, artist AS artist_name, thumbnail_url, '
          'COUNT(*) AS plays, MAX(started_at) AS last FROM $log '
          'WHERE completed = 1 GROUP BY track_id'),
      // The history and its archive share songs, and from its first day the
      // log has them all.
      ...await q('SELECT track_id, title, artist_name, thumbnail_url, '
          'COUNT(DISTINCT timestamp) AS plays, MAX(timestamp) AS last FROM ('
          'SELECT $history FROM dj_listening_history '
          'UNION SELECT $history FROM ${ListeningEventLog.archive}) '
          '${began == null ? '' : 'WHERE timestamp < $began '}'
          'GROUP BY track_id'),
      ...await q('SELECT track_id, title, artist AS artist_name, '
          'COUNT(*) AS plays, MAX(started_at) AS last '
          'FROM ${ListeningImport.table} GROUP BY track_id'),
    ];
    final disliked = await q('SELECT track_id FROM user_track_feedback');
    final blocked = await q('SELECT artist_name FROM user_artist_blocklist');
    if (_gone) return;
    songs = ForgottenFavourites.pick(
      rows,
      now: DateTime.now(),
      disliked: {for (final r in disliked) r['track_id'] as String},
      blockedArtists: {for (final r in blocked) r['artist_name'] as String},
    );
    notifyListeners();
  }
}

import 'package:flutter/foundation.dart';

import '../../core/services/daily_prism_builder.dart';
import '../../data/datasources/local/playlist_database.dart';
import '../../domain/entities/video.dart';

/// Holds the listening history the Daily Prism is built from, and the mix
/// for today.
class DailyPrismProvider extends ChangeNotifier {
  DailyPrismProvider({required PlaylistDatabase database})
      : _database = database;

  final PlaylistDatabase _database;

  List<PlayedTrack> _played = const [];
  DailyPrism _mix = DailyPrism.empty;
  String? _mixKey;

  /// Reads the listening history again. Call when Home opens.
  Future<void> load() async {
    try {
      final db = await _database.database;
      final rows = await db.rawQuery(
        'SELECT track_id, title, author, artist_name, primary_genre, '
        'thumbnail_url, COUNT(*) AS plays, MAX(timestamp) AS last_played '
        'FROM dj_listening_history GROUP BY track_id '
        'ORDER BY plays DESC LIMIT 200',
      );
      _played = [
        for (final row in rows)
          if ((row['track_id'] as String? ?? '').isNotEmpty &&
              (row['title'] as String? ?? '').isNotEmpty)
            PlayedTrack(
              Track(
                id: row['track_id'] as String,
                title: row['title'] as String,
                author: (row['author'] ?? row['artist_name']) as String?,
                thumbnailUrl: row['thumbnail_url'] as String?,
                genre: row['primary_genre'] as String?,
              ),
              plays: (row['plays'] as int?) ?? 1,
              lastPlayed: row['last_played'] is int
                  ? DateTime.fromMillisecondsSinceEpoch(
                      row['last_played'] as int)
                  : null,
            ),
      ];
    } catch (_) {
      _played = const [];
    }
    _mixKey = null;
    notifyListeners();
  }

  /// Today's mix for the given liked songs and suggestions. Rebuilt only
  /// when the day or the inputs change.
  DailyPrism mixFor({
    required List<Track> liked,
    required List<Track> suggestions,
    DateTime? now,
  }) {
    final day = now ?? DateTime.now();
    final key = '${day.year}-${day.month}-${day.day}'
        '/${_played.length}/${liked.length}'
        '/${Object.hashAll(suggestions.map((t) => t.id))}';
    if (key != _mixKey) {
      _mix = DailyPrismBuilder.build(
        played: _played,
        liked: liked,
        suggestions: suggestions,
        day: day,
      );
      _mixKey = key;
    }
    return _mix;
  }
}

import 'dart:math';

import '../../domain/entities/video.dart';
import 'listening_summary.dart';

/// Songs once played a lot and not heard for months, found in every play the
/// phone has, however old.
class ForgottenFavourites {
  /// Plays that make a song a favourite.
  static const minPlays = 5;

  /// Quiet for this long is forgotten.
  static const quietDays = 180;

  static const shown = 18;

  /// How many of the most played ones take turns on the shelf.
  static const _pool = 60;

  /// [songs] hold one row for each upload and source: `track_id`, `title`,
  /// `artist_name`, `thumbnail_url`, `plays` and `last`, when it was last
  /// heard. The pick changes once a day.
  static List<Track> pick(
    Iterable<Map<String, dynamic>> songs, {
    required DateTime now,
    Set<String> disliked = const {},
    Set<String> blockedArtists = const {},
  }) {
    final blocked = {for (final a in blockedArtists) a.trim().toLowerCase()};
    final found = <String, ({int plays, int last, Map<String, dynamic> best})>{};
    final rows = songs.toList();
    final keyOf = ListeningSummary.songKeys(rows);
    for (final r in rows) {
      final id = r['track_id'] as String? ?? '';
      final key = keyOf[id] ?? '';
      if (id.isEmpty || key.isEmpty) continue;
      final plays = r['plays'] as int? ?? 0, last = r['last'] as int? ?? 0;
      final had = found[key];
      found[key] = had == null
          ? (plays: plays, last: last, best: r)
          : (
              plays: had.plays + plays,
              last: max(had.last, last),
              best: plays > (had.best['plays'] as int? ?? 0) ? r : had.best,
            );
    }
    final quietSince =
        now.subtract(const Duration(days: quietDays)).millisecondsSinceEpoch;
    String text(Object? v) => (v as String?)?.trim() ?? '';
    final forgotten = [
      for (final s in found.values)
        if (s.plays >= minPlays &&
            s.last < quietSince &&
            text(s.best['title']).isNotEmpty &&
            !disliked.contains(s.best['track_id']) &&
            !blocked.contains(text(s.best['artist_name']).toLowerCase()))
          s,
    ]..sort((a, b) => b.plays.compareTo(a.plays));
    final today = forgotten.take(_pool).toList()
      ..shuffle(Random(now.year * 10000 + now.month * 100 + now.day));
    return [
      for (final s in today.take(shown))
        Track(
          id: s.best['track_id'] as String,
          title: text(s.best['title']),
          author: text(s.best['artist_name']),
          thumbnailUrl: s.best['thumbnail_url'] as String? ??
              Track.youtubeCoverFor(s.best['track_id'] as String),
        ),
    ];
  }
}

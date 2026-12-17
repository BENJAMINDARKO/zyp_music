import 'package:flutter/foundation.dart';

import '../../data/datasources/local/playlist_database.dart';
import '../../domain/entities/video.dart';
import 'genre_enrichment_service.dart';
import 'genre_proximity_graph.dart';
import 'listening_event_log.dart';
import 'listening_import.dart';
import 'listening_story.dart';
import 'listening_summary.dart';
import 'year_story.dart';

/// Everything Stats reads, loaded once from the phone's own database.
class StatsData {
  final List<Map<String, dynamic>> history;
  final List<Map<String, dynamic>> plays;
  final List<ListeningEvent> events;
  final Map<String, Map<String, dynamic>> trackInfo;
  final List<Map<String, dynamic>> likedSongs;
  final Set<String> likedArtists;
  final List<Map<String, dynamic>> downloads;
  final List<int> dislikedAt;
  StatsData({
    required this.history,
    required this.plays,
    required this.events,
    required this.trackInfo,
    required this.likedSongs,
    required this.likedArtists,
    required this.downloads,
    required this.dislikedAt,
  });

  static Future<StatsData> load() async {
    final db = await PlaylistDatabase().database;
    Future<List<Map<String, dynamic>>> q(String sql) async {
      try {
        return await db.rawQuery(sql);
      } catch (e) {
        debugPrint('[StatsData] $e');
        return const [];
      }
    }

    final history = List.of(await db.rawQuery('''
      SELECT h.track_id, h.artist_name, h.primary_genre, h.timestamp, h.bpm, h.energy_level,
             h.title, h.author, h.thumbnail_url, dt.durationSeconds
      FROM dj_listening_history h
      LEFT JOIN downloaded_tracks dt ON dt.id = h.track_id
    '''));
    final events = await ListeningEventLog.instance.all();
    // Songs the history has since let go of are still in its archive.
    final seen = {for (final r in history) '${r['track_id']} ${r['timestamp']}'};
    history.addAll([
      for (final r in await q('''
        SELECT h.track_id, h.artist_name, h.primary_genre, h.timestamp, h.bpm,
               h.energy_level, h.title, h.author, h.thumbnail_url,
               dt.durationSeconds
        FROM ${ListeningEventLog.archive} h
        LEFT JOIN downloaded_tracks dt ON dt.id = h.track_id'''))
        if (seen.add('${r['track_id']} ${r['timestamp']}')) r,
    ]);

    // Genre, tempo and energy by song, from the history and the scanner.
    final info = <String, Map<String, dynamic>>{};
    for (final r in history) {
      info[r['track_id'] as String] = Map.of(r);
    }
    for (final r in await q(
        'SELECT track_id, genre, bpm, energy_level FROM track_metadata')) {
      final m = info.putIfAbsent(r['track_id'] as String, () => {});
      final g = r['genre'] as String?;
      if (g != null && g.isNotEmpty && (m['primary_genre'] ?? 'Unknown') == 'Unknown') {
        m['primary_genre'] = g;
      }
      final bpm = (r['bpm'] as num?)?.toDouble() ?? 0;
      if (bpm > 0 && ((m['bpm'] as num?)?.toDouble() ?? 0) <= 0) {
        m['bpm'] = bpm;
        m['energy_level'] = r['energy_level'];
      }
    }
    for (final r in await q('SELECT id, durationSeconds FROM downloaded_tracks')) {
      info.putIfAbsent(r['id'] as String, () => {})['durationSeconds'] =
          r['durationSeconds'];
    }

    return StatsData(
      history: history,
      plays: [
        ...ListeningStory.mergePlays(history, events, info),
        // After the merge, which keeps no history row later than the log's
        // start. Imported plays never become events: they are heard songs
        // only, never finished, skipped or DJ picks.
        for (final r in await ListeningImport.instance.rows())
          withInfo(r, info[r['track_id']]),
      ],
      events: events,
      trackInfo: info,
      likedSongs: await q(
          'SELECT id, title, author, thumbnailUrl, durationSeconds, favoritedAt FROM favorite_tracks'),
      likedArtists: {
        for (final r in await q('SELECT name FROM favorite_artists'))
          r['name'] as String,
      },
      downloads: await q('SELECT id, author, downloadedAt FROM downloaded_tracks'),
      dislikedAt: [
        for (final r in await q(
            "SELECT created_at FROM user_track_feedback WHERE feedback_type = 'dislike' "
            'UNION ALL SELECT created_at FROM user_artist_blocklist'))
          r['created_at'] as int,
      ],
    );
  }

  /// Plays brought in from a YouTube Music history.
  late final int imported = plays.where((r) => r['imported'] == true).length;

  /// An imported [row] with what this phone knows about its song.
  static Map<String, dynamic> withInfo(
      Map<String, dynamic> row, Map<String, dynamic>? known) {
    if (known == null) return row;
    final r = Map.of(row);
    final g = known['primary_genre'] as String?;
    if (g != null && g.isNotEmpty && g != 'Unknown') r['primary_genre'] = g;
    final bpm = (known['bpm'] as num?)?.toDouble() ?? 0;
    if (bpm > 0) {
      r['bpm'] = bpm;
      r['energy_level'] = known['energy_level'] ?? 0.5;
    }
    if (known['durationSeconds'] != null) {
      r['durationSeconds'] = known['durationSeconds'];
    }
    return r;
  }

  /// How much of [year] is on record.
  YearReach reach(int year) => YearReach.of(plays, year);

  /// The year's blueprint, made only when [reach] is far enough.
  YearBlueprint blueprint(GenreEnrichmentService enrichment,
      GenreProximityGraph graph, DateTime now) {
    final r = reach(now.year);
    return (
      story: r.ready ? story(RecapPeriod.year, enrichment, graph, now: now) : null,
      reach: r,
    );
  }

  /// The listener's story for [period], or null before any listening.
  ListeningStory? story(RecapPeriod period, GenreEnrichmentService enrichment,
      GenreProximityGraph graph,
      {DateTime? now}) {
    if (plays.isEmpty) return null;
    return ListeningStory.build(
      plays: plays,
      events: events,
      period: period,
      now: now,
      trackInfo: trackInfo,
      likedSongs: likedSongs,
      likedArtists: likedArtists,
      downloads: downloads,
      dislikedAt: dislikedAt,
      artistLookup: (artist) {
        final m = enrichment.readMatrixFor(Track(id: '', title: '', author: artist));
        return m == null
            ? null
            : (country: m.country?.toUpperCase(), genres: m.allGenres);
      },
      neighbors: (g) => graph.neighborsOf(g),
      curatedArtists: enrichment.curatedArtists,
    );
  }
}

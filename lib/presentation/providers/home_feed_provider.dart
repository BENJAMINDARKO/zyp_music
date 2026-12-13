import 'package:zyp_music/core/utils/app_logger.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import '../../data/datasources/local/playlist_database.dart';
import '../../data/datasources/remote/youtube_remote_datasource.dart';
import 'package:audiotags/audiotags.dart';

import '../../domain/entities/video.dart';
import '../../core/services/hybrid_cache_service.dart';

class HomeFeedProvider extends ChangeNotifier {
  final PlaylistDatabase _database;
  final HybridCacheService? _cacheService;
  final YoutubeRemoteDataSource _dataSource;

  ListeningStats? _listeningStats;
  List<Track>? _allDownloadedTracks;

  bool _loadingListeningStats = false;
  bool _loadingAllDownloadedTracks = false;

  HomeFeedProvider({
    required PlaylistDatabase database,
    required YoutubeRemoteDataSource dataSource,
    HybridCacheService? cacheService,
  })  : _database = database,
        _dataSource = dataSource,
        _cacheService = cacheService;

  ListeningStats? get listeningStats => _listeningStats;
  List<Track>? get allDownloadedTracks => _allDownloadedTracks;

  bool get isLoadingListeningStats => _loadingListeningStats;
  bool get isLoadingAllDownloadedTracks => _loadingAllDownloadedTracks;

  bool _hasMetadata(String? title) =>
    title != null && title.isNotEmpty && title != 'Unknown' && title != 'Unknown Track';

  Future<void> loadListeningStats() async {
    if (_loadingListeningStats) return;
    _loadingListeningStats = true;
    notifyListeners();

    try {
      _listeningStats = await _database.getListeningStats();
    } catch (e) {
      _listeningStats = ListeningStats.empty;
      debugPrint('[HomeFeed] loadListeningStats failed: $e');
    } finally {
      _loadingListeningStats = false;
      notifyListeners();
    }
  }

  Future<void> loadAllDownloadedTracks() async {
    if (_loadingAllDownloadedTracks) return;
    _loadingAllDownloadedTracks = true;
    notifyListeners();

    try {
      final rows = await _database.getAllDownloadedTracks();
      
      final List<Track> tracks = [];
      
      for (final row in rows) {
        final id = row['id'] as String;
        if (id.startsWith('local_') || id.startsWith('importstub_')) continue;

        String title = row['title'] as String? ?? '';
        String? author = row['author'] as String?;
        String? thumbnailUrl = row['thumbnailUrl'] as String?;
        
        if (!_hasMetadata(title) || author == null || thumbnailUrl == null) {
          // Try Hive cache first
          final cache = _cacheService;
          if (cache != null) {
            final entry = cache.getTrackerEntry(id);
            if (entry != null) {
              if (!_hasMetadata(title)) title = entry.title ?? title;
              author ??= entry.author;
              thumbnailUrl ??= entry.thumbnailUrl;
            }
          }
          // Fall back to file metadata tags
          if (!_hasMetadata(title)) {
            try {
              final filePath = row['filePath'] as String?;
              if (filePath != null) {
                final tag = await AudioTags.read(filePath);
                if (tag != null && tag.title != null && tag.title!.isNotEmpty) {
                  title = tag.title!;
                  author = tag.trackArtist ?? author;
                }
              }
            } catch (e) {
              AppLogger.log('Ignored error at home_feed_provider:250: $e', name: 'Ignored');
            }
          }
          if (title.isEmpty) title = 'Unknown';
        }
        
        tracks.add(Track(
          id: id,
          title: title,
          author: author,
          album: row['album'] as String?,
          albumId: row['albumId'] as String?,
          year: row['year'] as int?,
          thumbnailUrl: thumbnailUrl,
          duration: (row['durationSeconds'] as int?) != null
              ? Duration(seconds: row['durationSeconds'] as int)
              : null,
        ));
      }

      final cache = _cacheService;
      if (cache != null) {
        final hiveIds = cache.getCachedTrackIds();
        final sqliteIds = tracks.map((t) => t.id).toSet();

        for (final id in hiveIds) {
          if (id.startsWith('local_') || id.startsWith('importstub_')) continue;

          if (!sqliteIds.contains(id)) {
            final entry = cache.getTrackerEntry(id);
            if (entry == null) continue;

            String title = entry.title ?? '';
            String? author = entry.author;
            String? thumbnailUrl = entry.thumbnailUrl;

            tracks.add(Track(
              id: entry.trackId,
              title: title.isNotEmpty ? title : 'Unknown',
              author: author,
              thumbnailUrl: thumbnailUrl,
            ));
          }
        }
      }

      _allDownloadedTracks = tracks;

      // YouTube audio files have no embedded ID3 tags, so the only
      // way to get metadata is from the API.
      if (_cacheService != null) {
        _backfillUnknownTrackMetadata(tracks);
      }
    } catch (e) {
      _allDownloadedTracks = const [];
      debugPrint('[HomeFeed] loadAllDownloadedTracks failed: $e');
    } finally {
      _loadingAllDownloadedTracks = false;
      notifyListeners();
    }
  }

  /// Fetches metadata from YTMusic for tracks with Unknown titles and
  /// persists the result to Hive so future loads don't need the API.
  Future<void> _backfillUnknownTrackMetadata(List<Track> tracks) async {
    final cache = _cacheService;
    if (cache == null) return;

    final unknownIds = tracks
        .where((t) => t.title == 'Unknown' || t.title.isEmpty)
        .map((t) => t.id)
        .toList();

    if (unknownIds.isEmpty) return;

    bool updated = false;

    for (final id in unknownIds) {
      try {
        final video = await _dataSource.getVideo(id);
        if (video.title.isNotEmpty && video.title != 'Unknown') {
          await cache.backfillMetadata(id, video.title, author: video.author);
          // Also update the in-memory list
          final idx = tracks.indexWhere((t) => t.id == id);
          if (idx != -1) {
            tracks[idx] = Track(
              id: id,
              title: video.title,
              author: video.author,
              thumbnailUrl: video.thumbnailUrl,
              duration: video.durationSeconds != null
                  ? Duration(seconds: video.durationSeconds!)
                  : null,
            );
            updated = true;
          }
        }
      } catch (e) {
        AppLogger.log('Ignored error at home_feed_provider:347: $e', name: 'Ignored');
      }
    }

    if (updated) {
      _allDownloadedTracks = List<Track>.from(tracks);
      notifyListeners();
    }
  }

  void invalidate() {
    _listeningStats = null;
    _allDownloadedTracks = null;
    notifyListeners();
  }
}

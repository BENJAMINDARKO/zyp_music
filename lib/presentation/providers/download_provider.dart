import 'dart:async';
import 'package:zyp_music/core/utils/app_logger.dart';
import 'package:flutter/foundation.dart';
import '../../domain/entities/playlist.dart';
import '../../domain/entities/video.dart';
import '../../domain/entities/album.dart';
import '../../presentation/providers/playlist_provider.dart';
import '../../service/download_service.dart';
import '../../core/services/hybrid_cache_service.dart';

class DownloadProvider extends ChangeNotifier {
  final DownloadService _downloadService;
  final HybridCacheService _hybridCache;

  /// Whether several songs are exported as one ZIP file.
  final bool Function() _exportsAsZip;

  DownloadProvider(
    this._downloadService,
    this._hybridCache, {
    bool Function()? exportsAsZip,
  }) : _exportsAsZip = exportsAsZip ?? (() => false);

  Set<String> _downloadedTrackIds = {};
  final Map<String, DownloadProgress> _activeDownloads = {};
  final Set<String> _downloadingPlaylists = {};
  final Set<String> _downloadedPlaylists = {};
  final Map<String, double> _playlistDownloadProgress = {};

  final Map<String, DownloadProgress> _activeExports = {};
  final Set<String> _exportedTrackIds = {};
  final Set<String> _exportedZips = {};
  final Set<String> _exportingAlbums = {};
  final Set<String> _zipping = {};
  final Map<String, Album> _loadedAlbums = {};

  Set<String> get downloadedTrackIds => _downloadedTrackIds;
  Map<String, DownloadProgress> get activeDownloads => _activeDownloads;
  Set<String> get downloadingPlaylists => _downloadingPlaylists;
  Set<String> get downloadedPlaylists => _downloadedPlaylists;
  Map<String, double> get playlistDownloadProgress => _playlistDownloadProgress;

  Map<String, DownloadProgress> get activeExports => _activeExports;
  Set<String> get exportedTrackIds => _exportedTrackIds;

  StreamSubscription? _progressSub;
  StreamSubscription? _completedSub;
  StreamSubscription? _exportProgressSub;

  bool isDownloadingPlaylist(String playlistId) =>
      _downloadingPlaylists.contains(playlistId);

  bool isPlaylistFullyDownloaded(String playlistId) =>
      _downloadedPlaylists.contains(playlistId);

  bool isDownloaded(String trackId) => _downloadedTrackIds.contains(trackId);

  bool isDownloading(String trackId) => _activeDownloads.containsKey(trackId);

  double? getPlaylistDownloadProgress(String playlistId) =>
      _playlistDownloadProgress[playlistId];

  DownloadProgress? getProgress(String trackId) => _activeDownloads[trackId];

  Future<void> init() async {
    _downloadedTrackIds = await _downloadService.getAllDownloadedIds();
    _downloadedPlaylists.addAll(await _downloadService.getFullyDownloadedPlaylistIds());

    // Listen globally to progress & completed streams to sync single-track states.
    // `markCaching` fires the first time we see real bytes for a track; this
    // keeps the download icon spinner bound to the actual write loop instead
    // of a pre-flight placeholder, which fixes the indefinite-spinner bug.
    _downloadService.progressStream.listen((progress) {
      _activeDownloads[progress.trackId] = progress;
      if (progress.currentBytes > 0) {
        _hybridCache.markCaching(progress.trackId);
      }
      notifyListeners();
    });

    _downloadService.completedStream.listen((trackId) async {
      _downloadedTrackIds.add(trackId);
      _hybridCache.noteDownloaded(trackId);
      _activeDownloads.remove(trackId);
      final localPath = await _downloadService.getLocalFilePath(trackId);
      if (localPath != null) {
        await _hybridCache.markSuccessAfterWrite(
          trackId,
          expectedFilePath: localPath,
        );
      } else {
        _hybridCache.markNotCaching(trackId);
      }
      notifyListeners();
    });

    _downloadService.errorStream.listen((_) {
      // On error, any tracks that were actively caching must clear the
      // transient state so the spinner stops looping.
      for (final id in _activeDownloads.keys.toList()) {
        _hybridCache.markNotCaching(id);
      }
    });

    _exportProgressSub = _downloadService.exportProgressStream.listen((progress) {
      _activeExports[progress.trackId] = progress;
      notifyListeners();
    });

    notifyListeners();
  }

  Future<void> downloadPlaylist(Playlist playlist) async {
    if (_downloadingPlaylists.contains(playlist.id)) return;

    _downloadingPlaylists.add(playlist.id);
    _playlistDownloadProgress[playlist.id] = 0.0;
    notifyListeners();

    _progressSub?.cancel();
    _completedSub?.cancel();

    _progressSub = _downloadService.progressStream.listen((progress) {
      _activeDownloads[progress.trackId] = progress;
      if (progress.totalTracks > 0) {
        _playlistDownloadProgress[playlist.id] =
            (progress.tracksCompleted + progress.fraction) / progress.totalTracks;
      }
      notifyListeners();
    });

    _completedSub = _downloadService.completedStream.listen((trackId) {
      _downloadedTrackIds.add(trackId);
      _activeDownloads.remove(trackId);
      notifyListeners();
    });

    await _downloadService.downloadPlaylist(playlist);

    _downloadingPlaylists.remove(playlist.id);
    _playlistDownloadProgress.remove(playlist.id);
    final allDownloaded =
        playlist.tracks.every((t) => _downloadedTrackIds.contains(t.id) || t.id.startsWith('local_'));
    if (allDownloaded) {
      _downloadedPlaylists.add(playlist.id);
    }
    _activeDownloads.clear();
    _progressSub?.cancel();
    _completedSub?.cancel();
    notifyListeners();
  }

  Future<void> downloadTrack(Track track, String playlistId) async {
    if (track.id.startsWith('local_')) return;
    if (_downloadedTrackIds.contains(track.id)) return;
    if (_activeDownloads.containsKey(track.id)) return;

    // Flip the cache state to `caching` on tap so the icon switches to the
    // spinner in the same frame the user pressed it. The byte stream (and
    // the error stream) gate the transition out of `caching` — see init().
    _hybridCache.markCaching(track.id);
    _activeDownloads[track.id] = DownloadProgress(
      trackId: track.id,
      trackTitle: track.title,
      currentBytes: 0,
      totalBytes: 0,
      tracksCompleted: 0,
      totalTracks: 1,
    );
    notifyListeners();

    try {
      await _downloadService.downloadTrack(track, playlistId);
    } catch (e) {
      _activeDownloads.remove(track.id);
      _hybridCache.markNotCaching(track.id);
      notifyListeners();
    }
  }

  Future<ExportResult> exportTrack(Track track) => _export([track]);

  /// Exports every song in [album], as one ZIP or as separate files
  /// depending on the user's setting.
  ///
  /// Albums on cards and in search results come without their songs; [load]
  /// fetches those.
  Future<ExportResult> exportAlbum(
    Album album, {
    Future<Album> Function(String albumId)? load,
  }) async {
    if (!_exportingAlbums.add(album.id)) {
      return const ExportResult(error: 'Already exporting.');
    }
    notifyListeners();
    try {
      var full = _withTracks(album);
      if (full.tracks.isEmpty && load != null) {
        try {
          full = _loadedAlbums[album.id] = await load(album.id);
        } catch (_) {
          return const ExportResult(error: 'The album could not be loaded.');
        }
      }
      return await _export(
        // Songs listed on an album page don't say which album they are from.
        [for (final t in full.tracks) t.copyWith(album: t.album ?? album.title)],
        name: DownloadService.collectionName(album.title, album.artistName),
        asZip: _exportsAsZip(),
      );
    } finally {
      _exportingAlbums.remove(album.id);
      notifyListeners();
    }
  }

  Album _withTracks(Album album) =>
      album.tracks.isEmpty ? _loadedAlbums[album.id] ?? album : album;

  Future<ExportResult> exportPlaylist(Playlist playlist) => _export(
        playlist.tracks,
        name: DownloadService.collectionName(playlist.title, null),
        asZip: _exportsAsZip(),
      );

  Future<ExportResult> _export(
    List<Track> tracks, {
    String name = '',
    bool asZip = false,
  }) async {
    final waiting = tracks
        .where((t) =>
            !t.id.startsWith('local_') &&
            (asZip || !_activeExports.containsKey(t.id)))
        .toList();
    if ((waiting.isEmpty &&
            tracks.any((t) => _activeExports.containsKey(t.id))) ||
        (asZip && !_zipping.add(name))) {
      return const ExportResult(error: 'Already exporting.');
    }
    for (final t in waiting) {
      _activeExports[t.id] = DownloadProgress(
        trackId: t.id,
        trackTitle: t.title,
        currentBytes: 0,
        totalBytes: 0,
        totalTracks: waiting.length,
      );
    }
    notifyListeners();
    try {
      final result = await _downloadService.exportTracks(
        waiting,
        name: name,
        asZip: asZip,
        onTrackDone: (track, saved) {
          _activeExports.remove(track.id);
          if (saved && !asZip) _exportedTrackIds.add(track.id);
          notifyListeners();
        },
      );
      if (asZip && result.complete) _exportedZips.add(name);
      return result;
    } finally {
      if (asZip) _zipping.remove(name);
      for (final t in waiting) {
        _activeExports.remove(t.id);
      }
      notifyListeners();
    }
  }

  Future<bool> isExported(Track track) async {
    if (_exportedTrackIds.contains(track.id)) return true;
    final exported = await _downloadService.isExported(track);
    if (exported) {
      _exportedTrackIds.add(track.id);
      notifyListeners();
    }
    return exported;
  }

  /// Looks on the phone for what has been exported of [album].
  Future<void> checkAlbumExported(Album album) async {
    final name = DownloadService.collectionName(album.title, album.artistName);
    if (await _downloadService.isCollectionZipped(name)) {
      if (_exportedZips.add(name)) notifyListeners();
      return;
    }
    for (final track in _withTracks(album).tracks) {
      await isExported(track);
    }
  }

  bool isAlbumExported(Album album) =>
      _exportedZips.contains(
          DownloadService.collectionName(album.title, album.artistName)) ||
      (_withTracks(album).tracks.isNotEmpty &&
          _withTracks(album)
              .tracks
              .every((t) => _exportedTrackIds.contains(t.id)));

  bool isAlbumExporting(Album album) {
    if (_exportingAlbums.contains(album.id)) return true;
    for (final track in album.tracks) {
      if (_activeExports.containsKey(track.id)) return true;
    }
    return false;
  }

  Future<void> unexportTrack(Track track) async {
    if (track.id.startsWith('local_')) return;
    await _downloadService.removeExportedTrack(track);
    _exportedTrackIds.remove(track.id);
    notifyListeners();
  }

  Future<void> unexportAlbum(Album album) async {
    final name = DownloadService.collectionName(album.title, album.artistName);
    await _downloadService.removeCollectionZip(name);
    _exportedZips.remove(name);
    for (final track in _withTracks(album).tracks) {
      if (track.id.startsWith('local_')) continue;
      await _downloadService.removeExportedTrack(track);
      _exportedTrackIds.remove(track.id);
    }
    notifyListeners();
  }

  Future<void> downloadAlbum(Album album, PlaylistProvider playlistProvider) async {
    if (_downloadingPlaylists.contains(album.id)) return;
    _downloadingPlaylists.add(album.id);
    _playlistDownloadProgress[album.id] = 0.0;
    notifyListeners();

    _progressSub?.cancel();
    _completedSub?.cancel();

    _progressSub = _downloadService.progressStream.listen((progress) {
      _activeDownloads[progress.trackId] = progress;
      if (progress.totalTracks > 0) {
        _playlistDownloadProgress[album.id] =
            (progress.tracksCompleted + progress.fraction) / progress.totalTracks;
      }
      notifyListeners();
    });

    _completedSub = _downloadService.completedStream.listen((trackId) {
      _downloadedTrackIds.add(trackId);
      _activeDownloads.remove(trackId);
      notifyListeners();
    });

    await _downloadService.downloadPlaylist(album.toPlaylist());

    _downloadingPlaylists.remove(album.id);
    _playlistDownloadProgress.remove(album.id);
    final allDownloaded =
        album.tracks.every((t) => _downloadedTrackIds.contains(t.id) || t.id.startsWith('local_'));
    if (allDownloaded) {
      _downloadedPlaylists.add(album.id);
    }
    _activeDownloads.clear();
    _progressSub?.cancel();
    _completedSub?.cancel();
    notifyListeners();
  }

  Future<void> preDownloadUpcoming(List<Track> queue, int currentIndex, String playlistId,
      {int prebufferCount = 3}) async {
    if (queue.isEmpty) return;
    final start = (currentIndex + 1).clamp(0, queue.length);
    final end = (start + prebufferCount).clamp(0, queue.length);
    final futures = <Future<void>>[];
    for (var i = start; i < end; i++) {
      final track = queue[i];
      if (_downloadedTrackIds.contains(track.id)) continue;
      if (_activeDownloads.containsKey(track.id)) continue;
      if (_hybridCache.isCached(track.id)) continue;
      futures.add(_downloadService.downloadTrack(track, playlistId)
          .catchError((e) => AppLogger.log('Pre-download failed for ${track.id}: $e', name: 'DownloadProvider')));
    }
    await Future.wait(futures);
  }

  void cancelDownload() {
    _downloadService.cancelDownload();
    _downloadingPlaylists.clear();
    _activeDownloads.clear();
    notifyListeners();
  }

  Future<bool> isTrackDownloaded(String trackId) async {
    if (trackId.startsWith('local_')) return true;
    return _downloadService.isTrackDownloaded(trackId);
  }

  Future<String?> getLocalFilePath(String trackId) async {
    return _downloadService.getLocalFilePath(trackId);
  }

  Future<void> deleteDownloadedPlaylist(String playlistId) async {
    await _downloadService.deleteDownloadedPlaylist(playlistId);
    await _refreshDownloadedIds();
    notifyListeners();
  }

  Future<void> deleteDownloadedTrack(String trackId) async {
    await _downloadService.deleteDownloadedTrack(trackId);
    await _refreshDownloadedIds();
    notifyListeners();
  }

  /// Removes [track] from every cache tier — the on-disk audio file,
  /// the lyrics file, the Hive tracker, and the SQLite
  /// `downloaded_tracks` row. Wires the dual-source state
  /// (provider-side `_downloadedTrackIds` and `HybridCacheService`
  /// mirror) back to the unsatisfied state. The single call into
  /// `HybridCacheService.removeTrackCompletely` is the source of
  /// truth for the purge pipeline; this method exists so context
  /// menus and any other UI can route through the standard provider
  /// notification path.
  Future<void> removeTrackFromCache(Track track) async {
    await _hybridCache.removeTrackCompletely(track.id);
    _downloadedTrackIds.remove(track.id);
    _activeDownloads.remove(track.id);
    notifyListeners();
  }

  /// Removes every downloadable track belonging to [album] from the
  /// cache. We iterate via the album's `tracks` list because there is
  /// no album-level aggregate in the SQLite schema — the unit of
  /// storage is the track. A album with no tracks falls back to the
  /// single placeholder `Track` synthesised in the album context
  /// menu, which is safe (removeTrackCompletely is idempotent).
  Future<int> removeAlbumFromCache(Album album) async {
    final ids = album.tracks.map((t) => t.id).toSet();
    int removed = 0;
    for (final id in ids) {
      if (_hybridCache.isCached(id) || _downloadedTrackIds.contains(id)) {
        await _hybridCache.removeTrackCompletely(id);
        _downloadedTrackIds.remove(id);
        _activeDownloads.remove(id);
        removed++;
      }
    }
    notifyListeners();
    return removed;
  }

  /// Returns true if any track in [album] is currently held in the
  /// cache (Hive tracker or SQLite row). The context menu uses this
  /// to decide whether to show the "Remove from Cache" entry.
  bool isAlbumCached(Album album) {
    for (final t in album.tracks) {
      if (_hybridCache.isCached(t.id)) return true;
      if (_downloadedTrackIds.contains(t.id)) return true;
    }
    return false;
  }

  Future<int> getTotalCacheSize() => _downloadService.getTotalCacheSize();

  Future<int> getPlaylistCacheSize(String playlistId) =>
      _downloadService.getPlaylistCacheSize(playlistId);

  Future<void> _refreshDownloadedIds() async {
    _downloadedTrackIds = await _downloadService.getAllDownloadedIds();
    await _hybridCache.refreshSqliteDownloadedCache();
  }

  @override
  void dispose() {
    _progressSub?.cancel();
    _completedSub?.cancel();
    _exportProgressSub?.cancel();
    _activeDownloads.clear();
    _activeExports.clear();
    _downloadingPlaylists.clear();
    _playlistDownloadProgress.clear();
    _downloadService.dispose();
    super.dispose();
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive_io.dart';
import 'package:characters/characters.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import '../core/constants/stream_quality.dart';
import '../core/utils/app_logger.dart';
import '../core/utils/audio_container.dart';
import '../core/utils/network_utils.dart';
import '../data/datasources/remote/youtube_audio_extractor.dart';
import '../core/services/audio_cache_service.dart';
import '../data/datasources/local/playlist_database.dart';
import '../domain/repositories/audio_repository.dart';
import '../domain/entities/playlist.dart';
import '../domain/entities/video.dart';
import '../presentation/providers/settings_provider.dart';
import 'package:audiotags/audiotags.dart';
import 'dart:typed_data';

class DownloadProgress {
  final String trackId;
  final String trackTitle;
  final int currentBytes;
  final int totalBytes;
  final int tracksCompleted;
  final int totalTracks;

  DownloadProgress({
    required this.trackId,
    required this.trackTitle,
    required this.currentBytes,
    required this.totalBytes,
    this.tracksCompleted = 0,
    this.totalTracks = 0,
  });

  double get fraction => totalBytes > 0 ? currentBytes / totalBytes : 0.0;
}

/// What came of an export, in words the user can read.
class ExportResult {
  final int saved;
  final int failed;

  /// The ZIP file, or the folder holding the songs.
  final String path;
  final bool zipped;
  final String? error;

  const ExportResult({
    this.saved = 0,
    this.failed = 0,
    this.path = '',
    this.zipped = false,
    this.error,
  });

  bool get complete => error == null && saved > 0 && failed == 0;

  String get message {
    if (error case final error?) return error;
    if (saved == 0) return 'Nothing was exported. Check your connection.';
    final total = saved + failed;
    final songs = failed > 0
        ? '$saved of $total songs'
        : saved == 1
            ? '1 song'
            : '$saved songs';
    return 'Exported $songs to $path';
  }
}

class _Cancelled implements Exception {
  const _Cancelled();
}

class DownloadService {
  late final AudioRepository _audioRepository;
  late final PlaylistDatabase _database;
  late final SettingsProvider? _settingsProvider;
  /// Optional C2 backfill hook. Injected from `main.dart` so
  /// the same `AudioCacheService` singleton used by
  /// `AudioRepositoryImpl`'s `onCacheSuccess` hook also fires
  /// from the explicit download path. Nullable for unit
  /// tests that don't exercise the duration-probe path; the
  /// backfill call is skipped via `?.` in that case.
  late final AudioCacheService? _cacheService;
  final http.Client _client = http.Client();

  final _progressController = StreamController<DownloadProgress>.broadcast();
  final _completedController = StreamController<String>.broadcast();
  final _errorController = StreamController<String>.broadcast();

  Stream<DownloadProgress> get progressStream => _progressController.stream;
  Stream<String> get completedStream => _completedController.stream;
  Stream<String> get errorStream => _errorController.stream;

  final _exportProgressController = StreamController<DownloadProgress>.broadcast();

  Stream<DownloadProgress> get exportProgressStream => _exportProgressController.stream;

  bool _cancelled = false;

  DownloadService({
    required AudioRepository audioRepository,
    required PlaylistDatabase database,
    SettingsProvider? settingsProvider,
    AudioCacheService? cacheService,
  }) {
    _audioRepository = audioRepository;
    _database = database;
    _settingsProvider = settingsProvider;
    _cacheService = cacheService;
  }

  DownloadService.test() {
    // Test subclasses override all methods that use these fields.
  }

  Future<String> _getDownloadDir(String playlistId) async {
    final appDir = await getApplicationDocumentsDirectory();
    final basePath = p.join(appDir.path, 'downloads');
    
    final dir = Directory(p.join(basePath, playlistId));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir.path;
  }

  /// Whether the app may write to shared storage. Asks when [ask] is true.
  Future<bool> _mayWriteToFolder({bool ask = false}) async {
    if (!Platform.isAndroid) return true;
    for (final permission in [
      Permission.manageExternalStorage,
      Permission.storage,
    ]) {
      if (await permission.isGranted) return true;
    }
    if (!ask) return false;
    for (final permission in [
      Permission.manageExternalStorage,
      Permission.storage,
    ]) {
      if ((await permission.request()).isGranted) return true;
    }
    return false;
  }

  /// The folder exports go to, or null when the app may not write there.
  Future<String?> _exportDir({bool ask = false}) async {
    if (!await _mayWriteToFolder(ask: ask)) return null;
    final dir = Directory(
        _settingsProvider?.exportFolder ?? SettingsProvider.defaultExportFolder);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir.path;
  }

  static const _exportExtensions = ['m4a', 'webm', 'mp3', 'ogg', 'flac'];

  static String exportName(Track track) {
    final artist = track.author?.trim() ?? '';
    return sanitizeFilename(
        artist.isEmpty ? track.title : '$artist - ${track.title}');
  }

  static String collectionName(String title, String? artist) =>
      sanitizeFilename(artist == null || artist.trim().isEmpty
          ? title
          : '${artist.trim()} - $title');

  /// Files already exported for [track]. Older versions named them by title
  /// only.
  Future<List<File>> _exportedFiles(Track track) async {
    final String? dir;
    try {
      dir = await _exportDir();
    } catch (_) {
      return const [];
    }
    if (dir == null) return const [];
    return [
      for (final name in {exportName(track), sanitizeFilename(track.title)})
        for (final ext in _exportExtensions) File(p.join(dir, '$name.$ext')),
    ].where((f) => f.existsSync()).toList();
  }

  Future<bool> isExported(Track track) async =>
      (await _exportedFiles(track)).isNotEmpty;

  Future<void> removeExportedTrack(Track track) async {
    for (final file in await _exportedFiles(track)) {
      await file.delete();
    }
  }

  Future<File?> _exportedZip(String name) async {
    try {
      final dir = await _exportDir();
      if (dir == null) return null;
      final file = File(p.join(dir, '$name.zip'));
      return file.existsSync() ? file : null;
    } catch (_) {
      return null;
    }
  }

  Future<bool> isCollectionZipped(String name) async =>
      await _exportedZip(name) != null;

  Future<void> removeCollectionZip(String name) async =>
      (await _exportedZip(name))?.delete();

  /// Exports [tracks] to the export folder: as separate files, or as one ZIP
  /// named [name] when [asZip] is true. A song that fails is left out and
  /// counted; the rest still go through.
  Future<ExportResult> exportTracks(
    List<Track> tracks, {
    String name = '',
    bool asZip = false,
    void Function(Track track, bool saved)? onTrackDone,
  }) async {
    final wanted =
        tracks.where((t) => !t.id.startsWith('local_')).toList();
    if (wanted.isEmpty) {
      return const ExportResult(error: 'There are no songs to export.');
    }
    final String? dir;
    try {
      dir = await _exportDir(ask: true);
    } catch (e) {
      AppLogger.log('Export folder unavailable: $e', name: 'DownloadService');
      return const ExportResult(
          error: 'The export folder can\'t be used. Choose another one in '
              'Settings, Storage.');
    }
    if (dir == null) {
      return const ExportResult(
          error: 'Allow access to files so ZYP Music can save to your folder.');
    }

    _cancelled = false;
    final work = await (await getTemporaryDirectory()).createTemp('export_');
    final zipPath = p.join(dir, '$name.zip');
    final zipPart = File('$zipPath.part');
    ZipFileEncoder? zip;
    var saved = 0;
    try {
      if (asZip) {
        // Audio does not compress further, so it is only packed.
        zip = ZipFileEncoder()
          ..create(zipPart.path, level: ZipFileEncoder.store);
      }
      for (var i = 0; i < wanted.length; i++) {
        if (_cancelled) break;
        final track = wanted[i];
        var ok = false;
        try {
          if (zip != null) {
            final file = await _fetchForExport(track, work, i, wanted.length);
            final number = '${i + 1}'.padLeft(2, '0');
            await zip.addFile(
                file, '$number ${exportName(track)}${p.extension(file.path)}');
            await file.delete();
          } else if (!await isExported(track)) {
            final file = await _fetchForExport(track, work, i, wanted.length);
            final target =
                p.join(dir, '${exportName(track)}${p.extension(file.path)}');
            final part = await file.copy('$target.part');
            await part.rename(target);
            await file.delete();
          }
          ok = true;
          saved++;
        } catch (e) {
          AppLogger.log('Export of ${track.id} failed: $e',
              name: 'DownloadService');
        }
        onTrackDone?.call(track, ok);
      }
      if (zip != null) {
        await zip.close();
        zip = null;
        if (saved > 0 && !_cancelled) {
          await zipPart.rename(zipPath);
        } else {
          await zipPart.delete();
          saved = 0;
        }
      }
      return ExportResult(
        saved: saved,
        failed: wanted.length - saved,
        path: asZip ? zipPath : dir,
        zipped: asZip,
      );
    } catch (e) {
      AppLogger.log('Export failed: $e', name: 'DownloadService');
      try {
        await zip?.close();
      } catch (_) {}
      if (zipPart.existsSync()) await zipPart.delete();
      return const ExportResult(error: 'The export could not be saved.');
    } finally {
      try {
        await work.delete(recursive: true);
      } catch (_) {}
    }
  }

  /// Fetches [track] into [work] with its details and cover written in, named
  /// after the audio that is really inside.
  Future<File> _fetchForExport(
      Track track, Directory work, int index, int total) async {
    final raw = File(p.join(work.path, '$index.audio'));
    final source = await _audioRepository.getAudioUrl(
      track,
      quality: await StreamQuality.forDownloads(),
      format: 'm4a',
    );
    await _downloadFile(source.url, raw.path, track, index, total,
        isExport: true);
    final ext = await audioFileExtension(raw) ?? 'm4a';
    final file = await raw.rename(p.join(work.path, '$index.$ext'));
    await _writeTags(file.path, track);
    return file;
  }

  Future<void> _cacheLyrics(Track track) async {
    try {
      await _audioRepository.getLyrics(track);
    } catch (_) {
      // Don't crash the download process if lyric caching fails
    }
  }

  /// [name] as a file name every phone and computer accepts.
  static String sanitizeFilename(String name) {
    var clean = name
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_')
        .trim()
        .replaceAll(RegExp(r'^\.+|[. ]+$'), '');
    // File systems count bytes, and allow 255 of them.
    while (utf8.encode(clean).length > 180) {
      clean = clean.characters.skipLast(1).string.trimRight();
    }
    return clean.isEmpty ? 'Untitled' : clean;
  }

  Future<void> downloadTrack(Track track, String playlistId) async {
    _cancelled = false;
    if (track.id.startsWith('local_')) return;
    if (await _database.isTrackDownloaded(track.id)) return;
    final dir = await _getDownloadDir(playlistId);
    
    final safeTitle = sanitizeFilename(track.title);
    final safeArtist = sanitizeFilename(track.author ?? 'Unknown');
    final fileName = '$safeArtist - $safeTitle.m4a';
    final filePath = p.join(dir, fileName);

    try {
      final urlResult = await _audioRepository.getAudioUrl(
        track,
        quality: await StreamQuality.forDownloads(),
      );
      final audioUrl = urlResult.url;
      final resolved = await _resolveRedirects(audioUrl);
      await _downloadFile(resolved, filePath, track, 0, 1);
      
      // Cache lyrics with it
      await _cacheLyrics(track);

      await _database.markTrackDownloaded(
        track.id,
        playlistId,
        filePath,
        title: track.title,
        thumbnailUrl: track.thumbnailUrl,
        durationSeconds: track.duration?.inSeconds,
        author: track.author,
        album: track.album,
        year: track.year,
      );
      // C2: fire-and-forget duration backfill. If
      // `track.duration` was null (live stream / unlisted
      // video) the SQLite row was just written with `null`;
      // the probe may recover a real duration from the
      // on-disk file. Bounded to 5s; short-circuits when
      // `track.duration` was non-null.
      unawaited(
        _cacheService?.backfillDurationFromFile(track.id, filePath),
      );
      _completedController.add(track.id);
    } catch (e) {
      _errorController.add('Failed to download ${track.title}: $e');
      _progressController.add(DownloadProgress(
        trackId: track.id,
        trackTitle: track.title,
        currentBytes: 0,
        totalBytes: 0,
        tracksCompleted: 0,
        totalTracks: 1,
      ));
    }
  }

  Future<void> downloadPlaylist(Playlist playlist) async {
    _cancelled = false;
    final dir = await _getDownloadDir(playlist.id);
    final tracks = playlist.tracks;
    final total = tracks.length;

    for (var i = 0; i < total; i++) {
      if (_cancelled) break;
      final track = tracks[i];
      final safeTitle = sanitizeFilename(track.title);
      final safeArtist = sanitizeFilename(track.author ?? 'Unknown');
      final fileName = '$safeArtist - $safeTitle.m4a';
      final filePath = p.join(dir, fileName);

      if (await _database.isTrackDownloaded(track.id)) continue;

      try {
        final urlResult = await _audioRepository.getAudioUrl(
          track,
          quality: await StreamQuality.forDownloads(),
        );
        final audioUrl = urlResult.url;
        final resolved = await _resolveRedirects(audioUrl);
        await _downloadFile(resolved, filePath, track, i, total);
        
        // Cache lyrics with it
        await _cacheLyrics(track);

        await _database.markTrackDownloaded(
          track.id,
          playlist.id,
          filePath,
          title: track.title,
          thumbnailUrl: track.thumbnailUrl,
          durationSeconds: track.duration?.inSeconds,
          author: track.author,
          album: track.album,
          year: track.year,
        );
        // C2: fire-and-forget duration backfill. See
        // `downloadTrack` above for the contract; this
        // site is the per-track inside the playlist-batch
        // download path.
        unawaited(
          _cacheService?.backfillDurationFromFile(track.id, filePath),
        );
        _completedController.add(track.id);
      } catch (e) {
        _errorController.add('Failed to download ${track.title}: $e');
        _progressController.add(DownloadProgress(
          trackId: track.id,
          trackTitle: track.title,
          currentBytes: 0,
          totalBytes: 0,
          tracksCompleted: i,
          totalTracks: total,
        ));
      }
    }
  }

  Future<void> _downloadFile(
    String url,
    String savePath,
    Track track,
    int trackIndex,
    int totalTracks, {
    bool isExport = false,
  }) async {
    final file = File(savePath);
    if (file.existsSync()) return; // Already exists

    final tmpPath = '$savePath.tmp';
    final tmpFile = File(tmpPath);
    if (tmpFile.existsSync()) tmpFile.deleteSync();

    try {
      if (!url.startsWith('http')) {
        final localPath = url.replaceFirst('file://', '');
        final sourceFile = File(localPath);
        if (sourceFile.existsSync()) {
          sourceFile.copySync(savePath);
          final size = sourceFile.lengthSync();
          final progress = DownloadProgress(
            trackId: track.id,
            trackTitle: track.title,
            currentBytes: size,
            totalBytes: size,
            tracksCompleted: trackIndex,
            totalTracks: totalTracks,
          );
          if (isExport) {
            _exportProgressController.add(progress);
          } else {
            _progressController.add(progress);
          }
          return;
        }
      }

      final response = await _client.send(
        http.Request('GET', Uri.parse(url))
          ..headers.addAll(
              YoutubeAudioExtractor.instance.streamHeadersFor(url))
          ..headers['Range'] = 'bytes=0-',
      );
      if (response.statusCode != 200 && response.statusCode != 206) {
        await response.stream.drain<void>();
        throw HttpException(
          'Download refused with status ${response.statusCode}',
          uri: Uri.parse(url),
        );
      }
      final contentLength = response.contentLength ?? 0;
      var downloaded = 0;
      final sink = tmpFile.openWrite();

      await for (final chunk in response.stream) {
        if (_cancelled) {
          await sink.close();
          throw const _Cancelled();
        }
        sink.add(chunk);
        downloaded += chunk.length;
        
        final progress = DownloadProgress(
          trackId: track.id,
          trackTitle: track.title,
          currentBytes: downloaded,
          totalBytes: contentLength,
          tracksCompleted: trackIndex,
          totalTracks: totalTracks,
        );

        if (isExport) {
          _exportProgressController.add(progress);
        } else {
          _progressController.add(progress);
        }
      }

      await sink.close();
      if (!_cancelled && contentLength > 0 && downloaded != contentLength) {
        throw HttpException(
          'Download stopped at $downloaded of $contentLength bytes',
          uri: Uri.parse(url),
        );
      }
      if (!_cancelled) {
        await tmpFile.rename(savePath);
      }
    } catch (e) {
      if (tmpFile.existsSync()) tmpFile.deleteSync();
      rethrow;
    }
  }

  Future<String> _resolveRedirects(String url) async {
    if (!url.startsWith('http')) return url;
    return await NetworkUtils.resolveRedirects(_client, url);
  }

  Future<void> _writeTags(String filePath, Track track) async {
    try {
      List<int>? imageBytes;
      MimeType? mimeType;
      
      if (track.thumbnailUrl != null) {
        try {
          final res = await _client.get(Uri.parse(track.thumbnailUrl!));
          if (res.statusCode == 200) {
            imageBytes = res.bodyBytes;
            final contentType = res.headers['content-type']?.toLowerCase() ?? '';
            if (contentType.contains('png')) {
              mimeType = MimeType.png;
            } else if (contentType.contains('gif')) {
              mimeType = MimeType.gif;
            } else {
              mimeType = MimeType.jpeg; // Default fallback
            }
          }
        } catch (_) {}
      }
      
      final tag = Tag(
        title: track.title,
        trackArtist: track.author,
        album: track.album ?? track.title,
        pictures: imageBytes != null && mimeType != null ? [
          Picture(
            bytes: Uint8List.fromList(imageBytes),
            mimeType: mimeType,
            pictureType: PictureType.coverFront,
          )
        ] : [],
      );
      await AudioTags.write(filePath, tag);
    } catch (e) {
      AppLogger.log('Could not write song details: $e', name: 'DownloadService');
    }
  }

  void cancelDownload() {
    _cancelled = true;
  }

  Future<bool> isTrackDownloaded(String trackId) async {
    return _database.isTrackDownloaded(trackId);
  }

  Future<String?> getLocalFilePath(String trackId) async {
    return _database.getDownloadedFilePath(trackId);
  }

  Future<Set<String>> getAllDownloadedIds() async {
    return _database.getAllDownloadedTrackIds();
  }

  Future<Set<String>> getFullyDownloadedPlaylistIds() async {
    return _database.getFullyDownloadedPlaylistIds();
  }

  Future<void> deleteDownloadedPlaylist(String playlistId) async {
    final paths = await _database.getDownloadedFilePaths(playlistId);
    for (final path in paths) {
      try {
        File(path).deleteSync();
      } catch (_) {}
    }
    await _database.removeDownloadedPlaylist(playlistId);
  }

  Future<void> deleteDownloadedTrack(String trackId) async {
    if (trackId.startsWith('local_')) return;
    final path = await _database.getDownloadedFilePath(trackId);
    if (path != null) {
      try {
        final file = File(path);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    }
    await _database.removeDownloadedTrack(trackId);
  }

  Future<int> getTotalCacheSize() async {
    final tracks = await _database.getAllDownloadedTrackIds();
    var total = 0;
    for (final id in tracks) {
      final path = await _database.getDownloadedFilePath(id);
      if (path != null) {
        try {
          total += File(path).lengthSync();
        } catch (_) {}
      }
    }
    return total;
  }

  Future<int> getPlaylistCacheSize(String playlistId) async {
    final paths = await _database.getDownloadedFilePaths(playlistId);
    var total = 0;
    for (final path in paths) {
      try {
        total += File(path).lengthSync();
      } catch (_) {}
    }
    return total;
  }

  void dispose() {
    _client.close();
    _progressController.close();
    _completedController.close();
    _errorController.close();
    _exportProgressController.close();
  }
}

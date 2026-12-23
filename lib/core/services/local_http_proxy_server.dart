import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/app_logger.dart';
import '../../domain/entities/video.dart';
import '../constants/stream_quality.dart';
import '../../data/datasources/remote/youtube_audio_extractor.dart';
import '../../domain/repositories/audio_repository.dart';

/// Resolves a fresh stream URL for a track. [failedUrl] is the URL that
/// just stopped working, if any, so the resolver can avoid handing it back.
typedef StreamUrlResolver = Future<String?> Function(
  String trackId, {
  String? failedUrl,
});

/// One track being downloaded to a temp file. The download runs on its own;
/// every HTTP response for the track reads from the file as it grows.
class _Download {
  _Download(this.trackId, this.path, this.url, this.contentType);

  final String trackId;
  final String path;
  String url;
  final ContentType contentType;

  /// Size of the whole file, once the upstream has said.
  int? total;

  /// Bytes on disk so far. Always a contiguous run from byte 0.
  int written = 0;
  bool complete = false;
  bool failed = false;
  bool cancelled = false;
  bool promoteWhenComplete = false;

  /// The quality this was asked for in.
  String? quality;

  bool get ended => complete || failed || cancelled;

  Completer<void> _tick = Completer<void>();

  void notify() {
    final t = _tick;
    _tick = Completer<void>();
    if (!t.isCompleted) t.complete();
  }

  /// Completes on the next write or state change, or after [limit].
  Future<void> nextChange([Duration limit = const Duration(seconds: 5)]) {
    return _tick.future.timeout(limit, onTimeout: () {});
  }
}

class _UpstreamStatus implements Exception {
  _UpstreamStatus(this.code);
  final int code;
  @override
  String toString() => 'upstream HTTP $code';
}

class LocalHttpProxyServer {
  LocalHttpProxyServer._();
  static final LocalHttpProxyServer instance = LocalHttpProxyServer._();

  /// A separate server for tests, with its own upstream and cache folder.
  @visibleForTesting
  LocalHttpProxyServer.forTesting({
    required StreamUrlResolver resolver,
    required Directory cacheDir,
    int segmentSize = 256 * 1024,
  })  : _resolverOverride = resolver,
        _cacheDirOverride = cacheDir,
        _segmentSize = segmentSize;

  static const String _tag = 'LocalHttpProxyServer';
  static const String _userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36';

  /// How many times one download may ask for a fresh URL before giving up.
  static const int _maxResolves = 3;

  int _segmentSize = 256 * 1024;
  StreamUrlResolver? _resolverOverride;
  Directory? _cacheDirOverride;

  HttpServer? _server;
  int _port = 0;
  AudioRepository? _audioRepository;

  // First bytes of an upcoming track, fetched ahead of time.
  final Map<String, ({String url, List<int> bytes})> _prefetchCache = {};

  // Downloads that are running or finished but not yet promoted or discarded.
  final Map<String, _Download> _downloads = {};

  // Downloads still resolving their URL, so a second request waits for the
  // first instead of starting its own.
  final Map<String, Future<_Download?>> _starting = {};

  // The songs behind the stream ids, so a stream that has to be found again
  // by search looks for the real title and artist.
  final Map<String, Track> _tracks = {};

  String get baseUrl => 'http://127.0.0.1:$_port';

  /// The address that streams [track], remembering which song it is.
  String streamUrlFor(Track track) {
    _tracks[track.id] = track;
    return '$baseUrl/stream?id=${track.id}';
  }
  int get port => _port;

  /// Whether the listener has downloaded this song. That file is theirs, and
  /// what was streamed must not take its place.
  bool Function(String trackId)? isDownloaded;

  void attachRepository(AudioRepository repo) {
    _audioRepository = repo;
  }

  Future<void> start() async {
    if (_server != null) return;
    try {
      _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _port = _server!.port;
      await _deleteStaleTempFiles();
      AppLogger.log('Proxy Server listening on $baseUrl', name: _tag);
      _server!.listen(
        (request) => _handleRequest(request).catchError((Object e) {
          AppLogger.log('Request failed: $e', name: _tag);
        }),
        onError: (e) {
          AppLogger.log('HttpServer listen error: $e', name: _tag);
        },
      );
    } catch (e) {
      AppLogger.log('Failed to start proxy server: $e', name: _tag);
    }
  }

  Future<void> stop() async {
    await _server?.close(force: true);
    _server = null;
    _prefetchCache.clear();
    for (final d in _downloads.values.toList()) {
      d.cancelled = true;
      d.notify();
    }
  }

  /// Temp files left by an earlier run are of unknown completeness.
  Future<void> _deleteStaleTempFiles() async {
    try {
      final dir = await _cacheDir();
      if (!await dir.exists()) return;
      for (final f in dir.listSync().whereType<File>()) {
        if (f.path.endsWith('.tmp')) await f.delete();
      }
    } catch (e) {
      AppLogger.log('Could not clear old temp files: $e', name: _tag);
    }
  }

  /// Headers for a request to the stream host. They have to match the client
  /// that the URL was issued to.
  /// Whether this song's stream is being saved through the proxy right now.
  bool isDownloading(String trackId) {
    final d = _downloads[trackId];
    return d != null && !d.ended;
  }

  /// A file with the song's audio, for measuring: the cached file, or the
  /// growing download once it holds [minBytes]. Starts the download when
  /// there is none, and playback then joins it. Null when that takes longer
  /// than [timeout] or the download fails.
  Future<String?> audioForMeasuring(
    String trackId, {
    int minBytes = 1200 * 1024,
    Duration timeout = const Duration(seconds: 25),
  }) async {
    final cached = await _resolveFullyCachedPath(trackId);
    if (cached != null) return cached;
    final deadline = DateTime.now().add(timeout);
    final d = _downloads[trackId] ??
        await (_starting[trackId] ??= _startDownload(trackId).whenComplete(() {
          _starting.remove(trackId);
        }));
    if (d == null) return null;
    while (!d.ended && d.written < minBytes) {
      if (DateTime.now().isAfter(deadline)) return null;
      await d.nextChange(const Duration(seconds: 1));
    }
    if (d.failed || d.cancelled) return null;
    // It may have moved to the cache while we waited.
    return await _resolveFullyCachedPath(trackId) ?? d.path;
  }

  Map<String, String> _upstreamHeaders(String url) {
    if (_resolverOverride != null) return {'User-Agent': _userAgent};
    return YoutubeAudioExtractor.instance.streamHeadersFor(url);
  }

  Future<Directory> _cacheDir() async {
    final override = _cacheDirOverride;
    if (override != null) return override;
    final docs = await getApplicationDocumentsDirectory();
    return Directory('${docs.path}/audio_cache');
  }

  /// Prefetch the first 3 segments (~768 KB) of the next track's stream URL
  Future<void> prefetchTrack(String trackId, String streamUrl) async {
    if (_prefetchCache.containsKey(trackId)) return;
    if (_downloads.containsKey(trackId)) return;
    try {
      AppLogger.log('Prefetching first segments for track: $trackId', name: _tag);
      final response = await http.get(
        Uri.parse(streamUrl),
        headers: {
          ..._upstreamHeaders(streamUrl),
          'Range': 'bytes=0-${(3 * _segmentSize) - 1}',
        },
      ).timeout(const Duration(seconds: 10));

      if (response.statusCode == 206) {
        _prefetchCache[trackId] = (url: streamUrl, bytes: response.bodyBytes);
        AppLogger.log('Prefetched ${response.bodyBytes.length} bytes for track: $trackId', name: _tag);
      }
    } catch (e) {
      AppLogger.log('Prefetch failed for $trackId: $e', name: _tag);
    }
  }

  /// Moves the track's temp file into the permanent cache (called when
  /// playback passes 50%). A file that is still downloading is moved once it
  /// is whole; a file that never completes is never moved.
  Future<void> promoteTempFile(String trackId) async {
    final d = _downloads[trackId];
    if (d == null) return;
    if (!d.complete) {
      d.promoteWhenComplete = true;
      return;
    }

    if (isDownloaded?.call(trackId) ?? false) {
      await discardTempFile(trackId);
      return;
    }

    try {
      final file = File(d.path);
      if (!await file.exists()) return;

      final cacheDir = await _cacheDir();
      if (!await cacheDir.exists()) {
        await cacheDir.create(recursive: true);
      }

      String ext = 'mp3';
      if (d.contentType.subType == 'webm') {
        ext = 'webm';
      } else if (d.contentType.subType == 'mp4') {
        ext = 'm4a';
      }

      final finalPath = '${cacheDir.path}/$trackId.$ext';
      await file.rename(finalPath);
      await removeOtherCopies(cacheDir, trackId, finalPath);
      if (d.quality != null) StreamQuality.noteFetched(trackId, d.quality!);
      _downloads.remove(trackId);

      AppLogger.log('Successfully promoted track $trackId cache file to $finalPath', name: _tag);
    } catch (e) {
      AppLogger.log('Failed to promote temp file for $trackId: $e', name: _tag);
    }
  }

  /// Deletes older copies of a song in another format, now that [keep] is the
  /// one to play.
  static Future<void> removeOtherCopies(
      Directory dir, String trackId, String keep) async {
    for (final f in dir.listSync().whereType<File>()) {
      final name = f.path.split('/').last;
      final ours = const ['webm', 'm4a', 'mp3', 'flac']
          .any((ext) => name == '$trackId.$ext');
      if (ours && f.path != keep) await f.delete();
    }
  }

  /// Stops the track's download, if any, and deletes its temp file (called
  /// when the track is skipped before 50%).
  Future<void> discardTempFile(String trackId) async {
    _prefetchCache.remove(trackId);
    final d = _downloads.remove(trackId);
    if (d == null) return;
    d.cancelled = true;
    d.notify();
    try {
      final file = File(d.path);
      if (await file.exists()) {
        await file.delete();
        AppLogger.log('Discarded incomplete temp file for track $trackId', name: _tag);
      }
    } catch (e) {
      AppLogger.log('Failed to delete temp file for $trackId: $e', name: _tag);
    }
  }

  Future<void> _handleRequest(HttpRequest request) async {
    if (request.uri.path != '/stream') {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    final trackId = request.uri.queryParameters['id'];
    if (trackId == null || trackId.isEmpty) {
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      return;
    }

    AppLogger.log('Proxy request received for track: $trackId', name: _tag);

    // 1. A whole file already in the cache.
    final localPath = await _resolveFullyCachedPath(trackId);
    if (localPath != null &&
        (await _isBeingPlayed(request, trackId, localPath) ||
            await _goodEnough(trackId, localPath))) {
      AppLogger.log('Serving from full local cache: $localPath', name: _tag);
      await _serveLocalFile(request, File(localPath));
      return;
    }

    // 2. Join the download for this track, starting one if there is none.
    final d = _downloads[trackId] ??
        await (_starting[trackId] ??= _startDownload(trackId).whenComplete(() {
          _starting.remove(trackId);
        }));
    if (d == null && localPath != null) {
      // Nothing better can be had now.
      await _serveLocalFile(request, File(localPath));
      return;
    }
    if (d == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }

    await _serveFromDownload(request, d,
        otherwise: localPath == null ? null : File(localPath));
  }

  /// Size of the file each song was last played from.
  final Map<String, int> _playedFrom = {};

  /// Whether this asks for the rest of a file that is already playing. The
  /// quality may have been changed since; it applies from the next start.
  Future<bool> _isBeingPlayed(
      HttpRequest request, String trackId, String path) async {
    return !_downloads.containsKey(trackId) &&
        _parseRange(request).start > 0 &&
        _playedFrom[trackId] == await File(path).length();
  }

  /// Whether the saved copy is at least the quality chosen for playback.
  Future<bool> _goodEnough(String trackId, String path) async {
    final length = _tracks[trackId]?.duration;
    return length == null ||
        await StreamQuality.fileFits(
            path, length, await StreamQuality.forPlayback());
  }

  Future<String?> _resolveUrl(String trackId, {String? failedUrl}) async {
    final override = _resolverOverride;
    if (override != null) return override(trackId, failedUrl: failedUrl);

    final repo = _audioRepository;
    if (repo == null) return null;
    if (failedUrl != null) {
      YoutubeAudioExtractor.instance.reportStreamFailure(failedUrl);
    }
    try {
      final track = _tracks[trackId] ??
          Track(
            id: trackId,
            title: '',
            source: trackId.contains('youtube_music')
                ? TrackSource.youtube_music
                : TrackSource.youtube,
          );
      final urlResult = await repo.getAudioUrl(track);
      return urlResult.url;
    } catch (e) {
      AppLogger.log('Failed to resolve stream URL for $trackId: $e', name: _tag);
      return null;
    }
  }

  static bool _isSameFile(String a, String b) {
    final x = Uri.parse(a).queryParameters, y = Uri.parse(b).queryParameters;
    return ['itag', 'clen'].every((k) => x[k] == y[k]);
  }

  Future<_Download?> _startDownload(String trackId) async {
    final quality = await StreamQuality.forPlayback();
    final url = await _resolveUrl(trackId);
    if (url == null || url.isEmpty || !url.startsWith('http')) return null;

    final formatPref = _resolverOverride != null
        ? 'Any'
        : (await SharedPreferences.getInstance()).getString('youtubeMusicFormat') ?? 'Any';

    final cacheDir = await _cacheDir();
    if (!await cacheDir.exists()) {
      await cacheDir.create(recursive: true);
    }
    final d = _Download(
      trackId,
      '${cacheDir.path}/$trackId.tmp',
      url,
      _detectContentTypeFromUrl(url, formatPref),
    );
    d.quality = quality;
    _downloads[trackId] = d;
    unawaited(_runDownload(d));
    return d;
  }

  ContentType _getContentType(String pathOrPref) {
    final lower = pathOrPref.toLowerCase();
    if (lower.endsWith('.webm') || lower == 'webm') {
      return ContentType('audio', 'webm');
    } else if (lower.endsWith('.m4a') || lower.endsWith('.mp4') || lower == 'm4a') {
      return ContentType('audio', 'mp4');
    } else {
      return ContentType('audio', 'mpeg');
    }
  }

  ContentType _detectContentTypeFromUrl(String url, String formatPref) {
    final decodedUrl = Uri.decodeFull(url);
    if (decodedUrl.contains('mime=audio/webm')) {
      return ContentType('audio', 'webm');
    } else if (decodedUrl.contains('mime=audio/mp4') || decodedUrl.contains('mime=audio/m4a')) {
      return ContentType('audio', 'mp4');
    }
    return _getContentType(formatPref);
  }

  /// The file size from a `Content-Range: bytes a-b/total` header.
  int? _totalFromContentRange(String? header) {
    if (header == null) return null;
    final slash = header.lastIndexOf('/');
    if (slash < 0) return null;
    return int.tryParse(header.substring(slash + 1).trim());
  }

  /// Downloads the track to its temp file in segments. When the upstream
  /// refuses a segment it asks for a fresh URL and carries on from the same
  /// byte. If the file cannot be finished the download is marked failed and
  /// the partial file is deleted, so it is never played or cached as whole.
  Future<void> _runDownload(_Download d) async {
    final client = http.Client();
    RandomAccessFile? out;
    var errors = 0;
    var resolves = 0;

    try {
      final file = File(d.path);
      if (await file.exists()) await file.delete();
      await file.create(recursive: true);
      out = await file.open(mode: FileMode.writeOnly);

      final prefetched = _prefetchCache.remove(d.trackId);
      // The quality may have been changed since: the start of one file must not
      // be joined to the rest of another.
      if (prefetched != null &&
          prefetched.bytes.isNotEmpty &&
          _isSameFile(prefetched.url, d.url)) {
        await out.writeFrom(prefetched.bytes);
        d.written = prefetched.bytes.length;
        d.notify();
      }

      while (!d.cancelled) {
        final total = d.total;
        if (total != null && d.written >= total) {
          d.complete = true;
          break;
        }

        final start = d.written;
        var end = start + _segmentSize - 1;
        if (total != null && end > total - 1) end = total - 1;

        try {
          final req = http.Request('GET', Uri.parse(d.url))
            ..headers.addAll(_upstreamHeaders(d.url))
            ..headers['Range'] = 'bytes=$start-$end';
          final resp = await client.send(req).timeout(const Duration(seconds: 12));

          if (resp.statusCode == 416 && start > 0) {
            await resp.stream.drain<void>();
            d.total = start;
            d.complete = true;
            break;
          }
          if (resp.statusCode != 200 && resp.statusCode != 206) {
            await resp.stream.drain<void>();
            throw _UpstreamStatus(resp.statusCode);
          }

          final reported = resp.statusCode == 206
              ? _totalFromContentRange(resp.headers['content-range'])
              : null;
          if (reported != null) {
            if (d.total != null && d.total != reported) {
              // A different file than the one already part-served.
              await resp.stream.drain<void>();
              AppLogger.log(
                'Replacement stream for ${d.trackId} is a different file '
                '($reported bytes, was ${d.total}); restarting playback',
                name: _tag,
              );
              d.failed = true;
              break;
            }
            d.total = reported;
          }

          final bytes = await resp.stream.toBytes().timeout(const Duration(seconds: 20));
          if (d.cancelled) break;
          if (bytes.isEmpty) {
            d.total ??= d.written;
            if (d.written >= d.total!) {
              d.complete = true;
              break;
            }
            throw _UpstreamStatus(resp.statusCode);
          }

          await out.writeFrom(bytes);
          d.written += bytes.length;
          errors = 0;

          if (d.total == null && (resp.statusCode == 200 || bytes.length < _segmentSize)) {
            // No size given: a whole-body answer or a short segment is the end.
            d.total = d.written;
          }
          d.notify();
        } catch (e) {
          if (d.cancelled) break;
          errors++;
          final refused = e is _UpstreamStatus &&
              (e.code == 403 || e.code == 404 || e.code == 410);
          AppLogger.log(
            'Segment at byte $start failed for ${d.trackId}: $e',
            name: _tag,
          );

          if (!refused && errors < 3) {
            await Future.delayed(Duration(milliseconds: 400 * errors));
            continue;
          }
          if (resolves >= _maxResolves) {
            d.failed = true;
            break;
          }
          resolves++;
          final fresh = await _resolveUrl(d.trackId, failedUrl: d.url);
          if (fresh == null || !fresh.startsWith('http') || fresh == d.url) {
            d.failed = true;
            break;
          }
          AppLogger.log('Switched to a fresh stream URL for ${d.trackId}', name: _tag);
          d.url = fresh;
          errors = 0;
        }
      }
    } catch (e) {
      AppLogger.log('Download failed for ${d.trackId}: $e', name: _tag);
      d.failed = true;
    } finally {
      client.close();
      try {
        await out?.close();
      } catch (e) {
        AppLogger.log('Ignored error at local_http_proxy_server:489: $e', name: 'Ignored');
      }

      if (!d.complete) {
        if (!d.cancelled) d.failed = true;
        if (identical(_downloads[d.trackId], d)) _downloads.remove(d.trackId);
        try {
          final file = File(d.path);
          if (await file.exists()) await file.delete();
        } catch (e) {
          AppLogger.log('Ignored error at local_http_proxy_server:497: $e', name: 'Ignored');
        }
        AppLogger.log(
          'Download for ${d.trackId} stopped at ${d.written} of ${d.total ?? '?'} bytes',
          name: _tag,
        );
      } else {
        AppLogger.log('Download complete for ${d.trackId} (${d.written} bytes)', name: _tag);
      }
      d.notify();

      if (d.complete && d.promoteWhenComplete) {
        await promoteTempFile(d.trackId);
      }
    }
  }

  ({int start, int? end}) _parseRange(HttpRequest request) {
    final header = request.headers.value(HttpHeaders.rangeHeader);
    if (header == null || !header.startsWith('bytes=')) return (start: 0, end: null);
    final parts = header.substring(6).split('-');
    final start = int.tryParse(parts[0]) ?? 0;
    final end = parts.length > 1 && parts[1].isNotEmpty ? int.tryParse(parts[1]) : null;
    return (start: start, end: end);
  }

  /// Answers one request from a download's temp file, following the file as
  /// it grows. The response always declares the real length, so if the
  /// download fails the player sees a broken connection, not an early ending.
  /// Sends [otherwise], if there is one, when not a byte could be had.
  Future<void> _serveFromDownload(HttpRequest request, _Download d,
      {File? otherwise}) async {
    final response = request.response;
    final range = _parseRange(request);
    final hasRange = request.headers.value(HttpHeaders.rangeHeader) != null;

    // The length is known after the first segment.
    final deadline = DateTime.now().add(const Duration(seconds: 40));
    while (d.total == null && !d.ended && DateTime.now().isBefore(deadline)) {
      await d.nextChange();
    }
    final total = d.total;
    if (total == null && otherwise != null && await otherwise.exists()) {
      return _serveLocalFile(request, otherwise);
    }
    if (total == null) {
      response.statusCode = HttpStatus.badGateway;
      await response.close();
      return;
    }
    _playedFrom[d.trackId] = total;
    if (range.start >= total) {
      response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
      await response.close();
      return;
    }

    final last = (range.end == null || range.end! > total - 1) ? total - 1 : range.end!;
    response.headers.contentType = d.contentType;
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    response.headers.contentLength = last - range.start + 1;
    if (hasRange) {
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes ${range.start}-$last/$total');
    } else {
      response.statusCode = HttpStatus.ok;
    }

    RandomAccessFile? input;
    var pos = range.start;
    try {
      input = await File(d.path).open();
      while (pos <= last) {
        final available = (d.written < last + 1 ? d.written : last + 1) - pos;
        if (available > 0) {
          await input.setPosition(pos);
          final chunk = await input.read(available > 65536 ? 65536 : available);
          if (chunk.isEmpty) break;
          response.add(chunk);
          await response.flush();
          pos += chunk.length;
        } else if (d.failed || d.cancelled) {
          break;
        } else {
          await d.nextChange();
        }
      }
    } catch (_) {
      // The player closed the connection, or the file went away.
    } finally {
      try {
        await input?.close();
      } catch (e) {
        AppLogger.log('Ignored error at local_http_proxy_server:583: $e', name: 'Ignored');
      }
    }

    if (pos > last) {
      try {
        await response.close();
      } catch (e) {
        AppLogger.log('Ignored error at local_http_proxy_server:589: $e', name: 'Ignored');
      }
    } else {
      // Short of the declared length: drop the connection so the player
      // reports an error and retries, and does not treat this as the end.
      try {
        final socket = await response.detachSocket(writeHeaders: false);
        socket.destroy();
      } catch (_) {
        try {
          await response.close();
        } catch (e) {
          AppLogger.log('Ignored error at local_http_proxy_server:599: $e', name: 'Ignored');
        }
      }
    }
  }

  Future<void> _serveLocalFile(HttpRequest request, File file) async {
    final response = request.response;
    final fileLength = await file.length();
    final id = request.uri.queryParameters['id'];
    if (id != null) _playedFrom[id] = fileLength;

    response.headers.contentType = _getContentType(file.path);
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');

    final range = _parseRange(request);
    if (request.headers.value(HttpHeaders.rangeHeader) != null) {
      if (range.start >= fileLength) {
        response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$fileLength');
        await response.close();
        return;
      }
      final end = (range.end == null || range.end! > fileLength - 1) ? fileLength - 1 : range.end!;

      response.statusCode = HttpStatus.partialContent;
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes ${range.start}-$end/$fileLength');
      response.headers.contentLength = (end - range.start) + 1;

      await response.addStream(file.openRead(range.start, end + 1));
    } else {
      response.statusCode = HttpStatus.ok;
      response.headers.contentLength = fileLength;
      await response.addStream(file.openRead());
    }
    await response.close();
  }

  Future<String?> _resolveFullyCachedPath(String trackId) async {
    try {
      final cacheDir = await _cacheDir();
      if (await cacheDir.exists()) {
        for (final f in cacheDir.listSync().whereType<File>()) {
          final name = f.path.split('/').last;
          if (name.startsWith('$trackId.') && !name.endsWith('.tmp')) {
            return f.path;
          }
        }
      }
    } catch (e) {
      AppLogger.log('Ignored error at local_http_proxy_server:645: $e', name: 'Ignored');
    }
    return null;
  }
}

import 'dart:async';
import 'dart:io' as io;

import 'package:file/local.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;

import '../utils/app_logger.dart';
import '../utils/thumbnail_url.dart';

/// Where every cover in the app is loaded from.
///
/// Covers that were only looked at are stored temporarily: the oldest go
/// first, and Android may clear them. Covers of saved songs are also kept,
/// one copy each, which stands in for any size that can't be loaded.
class CoverCache extends CacheManager with ImageCacheManager {
  CoverCache._()
      : super(Config(
          'zypCovers',
          maxNrOfCacheObjects: 1000,
          stalePeriod: const Duration(days: 180),
        ));

  @visibleForTesting
  CoverCache.withConfig(super.config);

  static final CoverCache instance = CoverCache._();

  /// Size of the kept copy; smaller covers are shown from it too.
  static const int keptSize = 544;

  /// Folder of the kept covers. Null until the app has started.
  io.Directory? folder;

  http.Client client = http.Client();

  /// Tells covers that failed without internet when to load again.
  late final CoverReconnect reconnect = CoverReconnect(_reachable);

  /// Whether covers can be loaded again. An answer that there is no such
  /// cover is still an answer.
  Future<bool> _reachable(String url) async {
    try {
      await super.downloadFile(url).timeout(const Duration(seconds: 10));
    } catch (e) {
      return !CoverReconnect.isNoInternet(e);
    }
    return true;
  }

  /// The file name [url]'s cover is kept under, the same for every size of
  /// it. Null for pictures that don't come from YouTube.
  static String? nameFor(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final String name;
    if (uri.host.endsWith('googleusercontent.com') ||
        uri.host.endsWith('ggpht.com')) {
      name = uri.path.replaceFirst(RegExp(r'=[^=]*$'), '');
    } else if (uri.host.endsWith('ytimg.com') && uri.pathSegments.length > 1) {
      name = uri.pathSegments[uri.pathSegments.length - 2];
    } else {
      return null;
    }
    final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    if (safe.replaceAll('_', '').isEmpty) return null;
    return '${safe.length > 150 ? safe.substring(safe.length - 150) : safe}.jpg';
  }

  /// Whether the kept copy is as good as the size [url] asks for.
  static bool keptIsEnough(String url) {
    if (url.contains('maxresdefault')) return false;
    final size = RegExp(r'=[wsh](\d+)[^=]*$').firstMatch(url);
    return size == null || int.parse(size.group(1)!) <= keptSize;
  }

  io.File? _keptFile(String url) {
    final dir = folder;
    final name = nameFor(url);
    return dir == null || name == null ? null : io.File('${dir.path}/$name');
  }

  FileInfo? _kept(String url) {
    final file = _keptFile(url);
    if (file == null || !file.existsSync()) return null;
    return FileInfo(
      const LocalFileSystem().file(file.path),
      FileSource.Cache,
      DateTime.now().add(const Duration(days: 365)),
      url,
    );
  }

  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool withProgress = false,
  }) {
    final kept = _kept(url);
    if (kept == null) {
      return super.getFileStream(url,
          key: key, headers: headers, withProgress: withProgress);
    }
    return _keptThenBetter(kept, url, key, headers);
  }

  Stream<FileResponse> _keptThenBetter(
    FileInfo kept,
    String url,
    String? key,
    Map<String, String>? headers,
  ) async* {
    if (keptIsEnough(url)) {
      yield kept;
      return;
    }
    if (await getFileFromCache(key ?? url) == null) yield kept;
    try {
      await for (final file
          in super.getFileStream(url, key: key, headers: headers)) {
        yield file;
      }
    } catch (_) {
      // Offline, or there is no larger one: the kept cover stays.
    }
  }

  @override
  Future<FileInfo> downloadFile(
    String url, {
    String? key,
    Map<String, String>? authHeaders,
    bool force = false,
  }) async {
    final kept = _kept(url);
    if (kept != null && keptIsEnough(url)) return kept;
    try {
      return await super
          .downloadFile(url, key: key, authHeaders: authHeaders, force: force);
    } catch (_) {
      if (kept == null) rethrow;
      return kept;
    }
  }

  /// Covers YouTube no longer has; not asked for again until the app restarts.
  final Set<String> _gone = {};

  /// Keeps the covers in [urls] and removes every other kept one. Stops when
  /// the internet is gone; the next run goes on from there.
  Future<void> keepOnly(Iterable<String> urls) async {
    final dir = folder;
    if (dir == null) return;
    await dir.create(recursive: true);
    final wanted = <String, String>{};
    for (final url in urls) {
      final name = nameFor(url);
      if (name != null) wanted.putIfAbsent(name, () => url);
    }
    await for (final file in dir.list()) {
      if (file is io.File && !wanted.containsKey(file.path.split('/').last)) {
        await file.delete();
      }
    }
    var added = 0;
    for (final MapEntry(key: name, value: url) in wanted.entries) {
      final file = io.File('${dir.path}/$name');
      if (file.existsSync() || _gone.contains(name)) continue;
      final List<int>? bytes;
      try {
        bytes = await _coverBytes(url);
      } catch (e) {
        AppLogger.log('Cover not loaded: $e', name: 'CoverCache');
        break;
      }
      if (bytes == null) {
        _gone.add(name);
        continue;
      }
      final part = io.File('${file.path}.part');
      await part.writeAsBytes(bytes, flush: true);
      await part.rename(file.path);
      added++;
    }
    if (added > 0) {
      AppLogger.log('Kept $added covers (${wanted.length} in all)',
          name: 'CoverCache');
    }
  }

  /// Null when YouTube has no such cover; throws when it can't be reached.
  Future<List<int>?> _coverBytes(String url) async {
    for (final size in const [1200, keptSize]) {
      final seen = await getFileFromCache(rewriteThumbnailSize(url, size));
      if (seen != null) return seen.file.readAsBytes();
    }
    // YouTube doesn't have the large cover for every video.
    for (final link in {
      rewriteThumbnailSize(url, keptSize),
      rewriteThumbnailSize(url, 400),
    }) {
      final response = await client
          .get(Uri.parse(link))
          .timeout(const Duration(seconds: 15));
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        return response.bodyBytes;
      }
    }
    return null;
  }
}

/// Notifies covers that failed without internet once it is back. Looks only
/// while such a cover is on a page and the app is open.
class CoverReconnect extends ChangeNotifier {
  CoverReconnect(this.reachable, {this.every = const Duration(seconds: 15)});

  final Future<bool> Function(String url) reachable;
  final Duration every;

  String? _url;
  Timer? _timer;
  bool _checking = false;

  static bool isNoInternet(Object error) =>
      error is! HttpExceptionWithStatus &&
      (error is io.IOException && error is! io.FileSystemException ||
          error is http.ClientException ||
          error is TimeoutException);

  /// Calls [listener] when [url], which just failed, may load again.
  void waitFor(String url, VoidCallback listener) {
    addListener(listener);
    _url = url;
    _timer ??= Timer.periodic(every, (_) {
      final state = WidgetsBinding.instance.lifecycleState;
      if (state == null || state == AppLifecycleState.resumed) check();
    });
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (!hasListeners) _stop();
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }

  /// Looks now, rather than at the next turn.
  Future<void> check() async {
    final url = _url;
    if (url == null || !hasListeners || _checking) return;
    _checking = true;
    try {
      if (await reachable(url)) {
        _stop();
        notifyListeners();
      }
    } finally {
      _checking = false;
    }
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }
}

/// Keeps the covers of saved songs up to date. [savedCovers] lists them.
class CoverKeeper {
  CoverKeeper(this.savedCovers, {this.wait = const Duration(seconds: 10)});

  final Future<Iterable<String>> Function() savedCovers;
  final Duration wait;

  Timer? _timer;
  bool _running = false;
  bool _again = false;

  /// Runs soon, once for calls that come close together.
  void schedule([Object? _]) {
    _timer?.cancel();
    _timer = Timer(wait, _run);
  }

  Future<void> _run() async {
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      await CoverCache.instance.keepOnly(await savedCovers());
    } catch (e) {
      AppLogger.log('Could not keep covers: $e', name: 'CoverCache');
    } finally {
      _running = false;
      if (_again) {
        _again = false;
        schedule();
      }
    }
  }
}

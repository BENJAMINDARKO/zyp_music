import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zyp_music/core/constants/stream_quality.dart';
import 'package:zyp_music/domain/entities/video.dart';
import 'package:zyp_music/core/services/local_http_proxy_server.dart';

/// A stand-in for the stream host. Serves [data] by byte range under any
/// path, and answers 403 for ranges starting at or past a path's cut-off.
class _Upstream {
  _Upstream(this.data);

  final Uint8List data;
  final Map<String, int> cutOffAt = {};
  final Map<String, Uint8List> otherFiles = {};
  final List<String> requests = [];
  late HttpServer _server;

  String url(String path) => 'http://127.0.0.1:${_server.port}/$path';

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen((req) async {
      final path = req.uri.path.substring(1);
      final body = otherFiles[path] ?? data;
      final range = req.headers.value('range')!.substring(6).split('-');
      final start = int.parse(range[0]);
      requests.add('$path@$start');
      final cut = cutOffAt[path];
      if (cut != null && start >= cut) {
        req.response.statusCode = 403;
        await req.response.close();
        return;
      }
      if (start >= body.length) {
        req.response.statusCode = 416;
        await req.response.close();
        return;
      }
      var end = int.parse(range[1]);
      if (end > body.length - 1) end = body.length - 1;
      req.response.statusCode = 206;
      req.response.headers
          .set('content-range', 'bytes $start-$end/${body.length}');
      req.response.add(body.sublist(start, end + 1));
      await req.response.close();
    });
  }

  Future<void> stop() => _server.close(force: true);
}

Uint8List _bytes(int n, [int seed = 7]) =>
    Uint8List.fromList(List.generate(n, (i) => (i * seed + i ~/ 251) % 256));

Future<({int status, List<int> body, int? declared, bool broken})> _get(
  String url, {
  String? range,
}) async {
  final client = HttpClient();
  final body = <int>[];
  var broken = false;
  int status = 0;
  int? declared;
  try {
    final req = await client.getUrl(Uri.parse(url));
    if (range != null) req.headers.set('range', range);
    final resp = await req.close();
    status = resp.statusCode;
    declared = resp.contentLength >= 0 ? resp.contentLength : null;
    await for (final chunk in resp) {
      body.addAll(chunk);
    }
  } catch (_) {
    broken = true;
  } finally {
    client.close(force: true);
  }
  return (status: status, body: body, declared: declared, broken: broken);
}

void main() {
  late _Upstream upstream;
  late Directory cacheDir;
  late LocalHttpProxyServer proxy;
  final data = _bytes(100 * 1024);
  const segment = 16 * 1024;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    upstream = _Upstream(data);
    await upstream.start();
    cacheDir = await Directory.systemTemp.createTemp('zyp_proxy_test');
  });

  tearDown(() async {
    await proxy.stop();
    await upstream.stop();
    if (await cacheDir.exists()) await cacheDir.delete(recursive: true);
  });

  Future<void> startProxy(StreamUrlResolver resolver) async {
    proxy = LocalHttpProxyServer.forTesting(
      resolver: resolver,
      cacheDir: cacheDir,
      segmentSize: segment,
    );
    await proxy.start();
  }

  test('serves the whole track with its real length', () async {
    await startProxy((id, {failedUrl}) async => upstream.url('a'));

    final r = await _get('${proxy.baseUrl}/stream?id=t1');

    expect(r.status, 200);
    expect(r.declared, data.length);
    expect(r.body, data);
  });

  test('carries on from the same byte when the first URL is cut off',
      () async {
    upstream.cutOffAt['a'] = 3 * segment;
    final failed = <String?>[];
    await startProxy((id, {failedUrl}) async {
      failed.add(failedUrl);
      return upstream.url(failedUrl == null ? 'a' : 'b');
    });

    final r = await _get('${proxy.baseUrl}/stream?id=t1');

    expect(r.broken, isFalse);
    expect(r.body, data);
    expect(failed, [null, upstream.url('a')]);
    expect(upstream.requests, contains('b@${3 * segment}'));
    expect(upstream.requests.where((q) => q == 'b@0'), isEmpty);
  });

  test('a track that cannot be finished ends as an error, not a short file',
      () async {
    upstream.cutOffAt['a'] = 3 * segment;
    await startProxy((id, {failedUrl}) async => upstream.url('a'));

    final r = await _get('${proxy.baseUrl}/stream?id=t1');

    expect(r.declared, data.length);
    expect(r.broken, isTrue);
    expect(r.body.length, lessThan(data.length));
    expect(File('${cacheDir.path}/t1.tmp').existsSync(), isFalse);
  });

  test('a cut-off track is never promoted into the cache', () async {
    upstream.cutOffAt['a'] = 3 * segment;
    await startProxy((id, {failedUrl}) async => upstream.url('a'));

    final pending = _get('${proxy.baseUrl}/stream?id=t1');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await proxy.promoteTempFile('t1');
    await pending;
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(cacheDir.listSync(), isEmpty);
  });

  test('a replacement that is a different file fails instead of splicing',
      () async {
    upstream.cutOffAt['a'] = 3 * segment;
    upstream.otherFiles['b'] = _bytes(80 * 1024, 11);
    await startProxy((id, {failedUrl}) async =>
        upstream.url(failedUrl == null ? 'a' : 'b'));

    final r = await _get('${proxy.baseUrl}/stream?id=t1');

    expect(r.broken, isTrue);
    expect(r.body.length, lessThanOrEqualTo(3 * segment));
  });

  test('answers a range request from the middle of the track', () async {
    await startProxy((id, {failedUrl}) async => upstream.url('a'));

    final r = await _get('${proxy.baseUrl}/stream?id=t1',
        range: 'bytes=50000-');

    expect(r.status, 206);
    expect(r.body, data.sublist(50000));
  });

  test('two requests for one track share a single download', () async {
    await startProxy((id, {failedUrl}) async => upstream.url('a'));

    final both = await Future.wait([
      _get('${proxy.baseUrl}/stream?id=t1'),
      _get('${proxy.baseUrl}/stream?id=t1'),
    ]);

    expect(both[0].body, data);
    expect(both[1].body, data);
    expect(upstream.requests.where((q) => q == 'a@0').length, 1);
  });

  test('a finished track is promoted and then served from the cache',
      () async {
    await startProxy((id, {failedUrl}) async => upstream.url('a'));

    await _get('${proxy.baseUrl}/stream?id=t1');
    await proxy.promoteTempFile('t1');
    final before = upstream.requests.length;
    final r = await _get('${proxy.baseUrl}/stream?id=t1');

    expect(r.body, data);
    expect(upstream.requests.length, before);
    expect(File('${cacheDir.path}/t1.tmp').existsSync(), isFalse);
  });

  group('when a saved copy is below the chosen quality', () {
    // 100 KB of new data against a 10 KB copy of a 10 s song: 80 and 8 kbps.
    final old = _bytes(10 * 1024, 3);
    const track = Track(id: 'q1', title: 'Song', duration: Duration(seconds: 10));
    late File saved;

    Future<String> setUpSong(StreamUrlResolver resolver, String quality) async {
      SharedPreferences.setMockInitialValues(
          {StreamQuality.playbackKey: quality});
      await startProxy(resolver);
      saved = File('${cacheDir.path}/q1.webm')..writeAsBytesSync(old);
      return proxy.streamUrlFor(track);
    }

    test('it is fetched anew and the old copy goes', () async {
      final url = await setUpSong(
          (id, {failedUrl}) async => upstream.url('a'), StreamQuality.best);

      expect((await _get(url)).body, data);
      await proxy.promoteTempFile('q1');
      expect(saved.existsSync(), isFalse);
      expect((await _get(url)).body, data);
      expect(upstream.requests.where((q) => q == 'a@0').length, 1);
    });

    test('the old copy plays when nothing can be fetched', () async {
      final url =
          await setUpSong((id, {failedUrl}) async => null, StreamQuality.best);
      expect((await _get(url)).body, old);
    });

    test('the old copy plays when the stream is refused', () async {
      upstream.cutOffAt['a'] = 0;
      final url = await setUpSong(
          (id, {failedUrl}) async => upstream.url('a'), StreamQuality.best);
      expect((await _get(url)).body, old);
    });

    test('raising the quality mid-song leaves the playing file alone',
        () async {
      final url = await setUpSong(
          (id, {failedUrl}) async => upstream.url('a'), StreamQuality.low);
      expect((await _get(url)).body, old);
      SharedPreferences.setMockInitialValues(
          {StreamQuality.playbackKey: StreamQuality.best});
      final rest = await _get(url, range: 'bytes=5000-');
      expect(rest.body, old.sublist(5000));
    });
  });
}

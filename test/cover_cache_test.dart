import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:zyp_music/core/services/cover_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const google = 'https://lh3.googleusercontent.com/AbC-d_1';
  const video = 'https://i.ytimg.com/vi/Ab78JP6aZII';
  late Directory dir;
  late CoverCache cache;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('covers');
    cache = CoverCache.withConfig(Config(
      'test',
      repo: NonStoringObjectProvider(),
      fileSystem: MemoryCacheSystem(),
    ))
      ..folder = dir;
  });
  tearDown(() => dir.delete(recursive: true));

  Set<String> kept() =>
      {for (final f in dir.listSync()) f.path.split('/').last};

  test('every size of a cover has one name', () {
    expect(CoverCache.nameFor('$google=w120-h120-l90-rj'),
        CoverCache.nameFor('$google=w1200-h1200'));
    expect(CoverCache.nameFor('$video/hqdefault.jpg'),
        CoverCache.nameFor('$video/maxresdefault.jpg'));
    expect(CoverCache.nameFor(google), isNot(CoverCache.nameFor('${google}2')));
    expect(CoverCache.nameFor('https://example.com/a.jpg'), isNull);
    expect(CoverCache.nameFor(''), isNull);
  });

  test('the kept copy is enough for sizes up to its own', () {
    expect(CoverCache.keptIsEnough('$google=w150-h150'), isTrue);
    expect(CoverCache.keptIsEnough('$google=w544-h544'), isTrue);
    expect(CoverCache.keptIsEnough('$google=w1200-h1200'), isFalse);
    expect(CoverCache.keptIsEnough('$video/hqdefault.jpg'), isTrue);
    expect(CoverCache.keptIsEnough('$video/maxresdefault.jpg'), isFalse);
  });

  test('keeps wanted covers, drops the rest, and shows them offline',
      () async {
    final asked = <String>[];
    cache.client = MockClient((request) async {
      asked.add(request.url.toString());
      return request.url.path.endsWith('maxresdefault.jpg')
          ? http.Response('', 404)
          : http.Response.bytes([1, 2, 3], 200);
    });
    File('${dir.path}/gone.jpg').writeAsBytesSync([0]);

    await cache.keepOnly(
        ['$google=w120-h120', '$google=w60-h60', '$video/hqdefault.jpg', '']);
    expect(kept(), {'_AbC-d_1.jpg', 'Ab78JP6aZII.jpg'});
    expect(asked, [
      '$google=w544-h544',
      '$video/maxresdefault.jpg',
      '$video/hqdefault.jpg',
    ]);

    asked.clear();
    await cache.keepOnly(['$google=w120-h120', '$video/hqdefault.jpg']);
    expect(asked, isEmpty);

    // The test has no internet, as on a plane.
    for (final size in [150, 1200]) {
      final shown = await cache.getFileStream('$google=w$size-h$size').toList();
      expect((shown.single as dynamic).file.readAsBytesSync(), [1, 2, 3]);
    }
  });

  test('a dead link does not hold up the covers after it', () async {
    var asked = 0;
    cache.client = MockClient((request) async {
      asked++;
      return http.Response('x', request.url.path.contains('dead') ? 404 : 200);
    });
    final urls = [
      for (var i = 0; i < 5; i++) 'https://lh3.googleusercontent.com/dead$i',
      google,
    ];
    await cache.keepOnly(urls);
    expect(kept(), {'_AbC-d_1.jpg'});
    asked = 0;
    await cache.keepOnly(urls);
    expect(asked, 0);
  });

  test('stops asking once the internet is gone', () async {
    var asked = 0;
    cache.client = MockClient((_) async {
      asked++;
      throw const SocketException('offline');
    });
    await cache.keepOnly([for (var i = 0; i < 20; i++) '$google$i=w60-h60']);
    expect(asked, 1);
    expect(kept(), isEmpty);
  });
}

import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:zyp_music/core/services/cover_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('only a missing connection is worth waiting for', () {
    expect(CoverReconnect.isNoInternet(const SocketException('x')), isTrue);
    expect(CoverReconnect.isNoInternet(http.ClientException('x')), isTrue);
    expect(CoverReconnect.isNoInternet(const HttpExceptionWithStatus(404, 'x')),
        isFalse);
    expect(CoverReconnect.isNoInternet(Exception('bad picture')), isFalse);
    expect(CoverReconnect.isNoInternet(const PathNotFoundException('', OSError())),
        isFalse);
  });

  testWidgets('waiting covers load once, when the internet is back',
      (tester) async {
    var online = false, asked = 0, reloads = 0;
    final reconnect = CoverReconnect((_) async {
      asked++;
      return online;
    });
    late void Function() reload;
    reload = () {
      reloads++;
      reconnect.removeListener(reload);
    };
    reconnect.waitFor('cover', reload);

    await tester.pump(const Duration(seconds: 31));
    expect((asked, reloads), (2, 0));

    online = true;
    await reconnect.check();
    expect((asked, reloads), (3, 1));

    // Nothing is waiting any more, so it stops looking.
    await tester.pump(const Duration(minutes: 5));
    expect((asked, reloads), (3, 1));
  });

  testWidgets('stops looking when the page with the cover closes',
      (tester) async {
    var asked = 0;
    final reconnect = CoverReconnect((_) async {
      asked++;
      return false;
    });
    void reload() {}
    reconnect.waitFor('cover', reload);
    reconnect.removeListener(reload);
    await tester.pump(const Duration(minutes: 5));
    expect(asked, 0);
  });
}

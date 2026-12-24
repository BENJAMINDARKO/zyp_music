import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zyp_music/core/services/search_gate.dart';

final _search = Uri.parse('https://music.youtube.com/youtubei/v1/search?alt=json');
final _browse = Uri.parse('https://music.youtube.com/youtubei/v1/browse?alt=json');

class _YouTube extends http.BaseClient {
  int status = 200;
  String type = 'application/json; charset=UTF-8';
  int asked = 0;
  int atOnce = 0;
  int most = 0;
  Completer<void>? hold;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    asked++;
    atOnce++;
    if (atOnce > most) most = atOnce;
    await hold?.future;
    atOnce--;
    return http.StreamedResponse(Stream.value('{}'.codeUnits), status,
        headers: {'content-type': type});
  }

  void block() {
    status = 403;
    type = 'text/html; charset=utf-8';
  }

  void unblock() {
    status = 200;
    type = 'application/json';
  }
}

void main() {
  late DateTime now;
  late _YouTube youTube;
  late SearchGate gate;
  late SearchGateClient client;
  final limited = throwsA(isA<SearchLimited>());

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    now = DateTime(2026, 12, 24, 22);
    youTube = _YouTube();
    gate = SearchGate(clock: () => now, every: Duration.zero);
    client = SearchGateClient(youTube, gate: gate);
  });

  test('the app searches three at a time, and nobody loses their turn', () async {
    youTube.hold = Completer();
    final all = [for (var i = 0; i < 10; i++) client.post(_search)];
    await pumpEventQueue();
    expect(youTube.asked, 3);
    youTube.hold!.complete();
    await Future.wait(all);
    expect(youTube.asked, 10);
    expect(youTube.most, 3);
  });

  test('the listener does not wait behind the app', () async {
    youTube.hold = Completer();
    final app = [for (var i = 0; i < 6; i++) client.post(_search)];
    final theirs = SearchGate.asListener(() => client.post(_search));
    await pumpEventQueue();
    expect(youTube.asked, 4);
    youTube.hold!.complete();
    await Future.wait([...app, theirs]);
  });

  test('one refusal stops the app, those waiting included', () async {
    youTube
      ..block()
      ..hold = Completer();
    final all = [for (var i = 0; i < 20; i++) expectLater(client.post(_search), limited)];
    await pumpEventQueue();
    youTube.hold!.complete();
    await Future.wait(all);
    expect(youTube.asked, 3);
    expect(gate.pauseLeft, const Duration(minutes: 5));
    await expectLater(client.post(_search), limited);
    expect(youTube.asked, 3, reason: 'not even sent');
  });

  test('the listener can still try, and other requests go on', () async {
    gate.refused();
    await SearchGate.asListener(() => client.post(_search));
    await client.post(_browse);
    expect(youTube.asked, 2);
    youTube.block();
    await expectLater(SearchGate.asListener(() => client.post(_search)), limited);
    expect(gate.pauseLeft, const Duration(minutes: 5), reason: 'the same block');
  });

  test('pauses grow while it keeps happening, then start short again', () async {
    for (final minutes in [5, 15, 30, 60, 60]) {
      gate.refused();
      expect(gate.pauseLeft.inMinutes, minutes);
      now = now.add(Duration(minutes: minutes, seconds: 1));
      expect(gate.paused, isFalse);
    }
    now = now.add(const Duration(hours: 4));
    gate.refused();
    expect(gate.pauseLeft.inMinutes, 5);
  });

  test('a 403 about one request is not a block', () async {
    youTube.status = 403;
    expect((await client.post(_search)).statusCode, 403);
    expect(gate.paused, isFalse);
  });

  test('a pause outlives the app', () async {
    gate.refused();
    await pumpEventQueue();
    now = now.add(const Duration(minutes: 2));
    final reopened = SearchGate(clock: () => now);
    await reopened.load();
    expect(reopened.pauseLeft.inMinutes, 3);
    now = now.subtract(const Duration(days: 3));
    final clockSetBack = SearchGate(clock: () => now);
    await clockSetBack.load();
    expect(clockSetBack.paused, isFalse);
  });

  test('what the app asks for stays the app\'s, whoever passes it on', () async {
    gate.refused();
    Future<http.Response> repository() =>
        SearchGate.asListenerUnlessApp(() => client.post(_search));
    await repository();
    await expectLater(SearchGate.asApp(repository), limited);
    expect(youTube.asked, 1);
  });

  testWidgets('after a burst the app searches at a steady pace, reopened or not', (tester) async {
    Future<void> pass(Duration time) async {
      now = now.add(time);
      await tester.pump(time);
    }

    SearchGateClient open(SearchGate g) => SearchGateClient(youTube, gate: g);
    gate = SearchGate(clock: () => now);
    final app = open(gate);
    for (var i = 0; i < 100; i++) {
      unawaited(app.post(_search).then((_) {}, onError: (Object _) {}));
    }
    await pass(Duration.zero);
    expect(youTube.asked, 6);
    for (var i = 0; i < 30; i++) {
      await pass(const Duration(seconds: 1));
    }
    expect(youTube.asked, 16, reason: 'ten more in half a minute');

    final reopened = SearchGate(clock: () => now);
    await reopened.load();
    final again = open(reopened);
    for (var i = 0; i < 6; i++) {
      unawaited(again.post(_search).then((_) {}, onError: (Object _) {}));
    }
    final before = youTube.asked;
    await tester.pump();
    expect(youTube.asked - before, lessThanOrEqualTo(1));
    await SearchGate.asListener(() => again.post(_search));
    expect(youTube.asked - before, greaterThanOrEqualTo(1), reason: 'theirs goes at once');
    for (var i = 0; i < 90; i++) {
      await pass(const Duration(seconds: 1));
    }
  });

  testWidgets('a search that never answers gives up its place', (tester) async {
    youTube.hold = Completer();
    final failed = <Object>[];
    for (var i = 0; i < 4; i++) {
      unawaited(client.post(_search).then((_) {}, onError: failed.add));
    }
    await tester.pump(const Duration(seconds: 21));
    await tester.pump(const Duration(seconds: 21));
    expect(failed, hasLength(4));
    youTube.hold = null;
    await client.post(_search);
  });
}

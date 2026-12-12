import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zyp_music/core/services/scrobbler.dart';
import 'package:zyp_music/domain/entities/video.dart';
import 'package:zyp_music/service/listenbrainz_service.dart';

const song = Track(id: 'a', title: 'Song', author: 'Artist');
const other = Track(id: 'b', title: 'Other', author: 'Artist');
const length = Duration(seconds: 100);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('threshold', () {
    late List<String> listened;
    late Scrobbler s;
    var threshold = 50;

    setUp(() {
      threshold = 50;
      listened = [];
      s = Scrobbler(
        threshold: () => threshold,
        onListened: (t, _, __) => listened.add(t.id),
      );
    });

    void play(int from, int to, {Track track = song, bool playing = true}) {
      for (var ms = from * 1000; ms <= to * 1000; ms += 200) {
        s.onPosition(
            track: track,
            position: Duration(milliseconds: ms),
            duration: length,
            playing: playing);
      }
    }

    test('counts once, when enough has been heard', () {
      play(0, 49);
      expect(listened, isEmpty);
      play(49, 100);
      expect(listened, ['a']);
    });

    test('follows the setting', () {
      threshold = 80;
      play(0, 79);
      expect(listened, isEmpty);
      threshold = 60;
      play(79, 80);
      expect(listened, ['a']);
    });

    test('skipping ahead does not count as listening', () {
      play(0, 5);
      play(90, 100);
      expect(listened, isEmpty);
    });

    test('a repeat counts again, and so does the next song', () {
      play(0, 100);
      play(0, 100);
      play(0, 100, track: other);
      expect(listened, ['a', 'a', 'b']);
    });

    test('going back after it counted does not count twice', () {
      play(0, 60);
      play(30, 100);
      expect(listened, ['a']);
    });

    test('needs a known length', () {
      s.onPosition(track: song, position: Duration.zero, duration: Duration.zero, playing: true);
      s.onPosition(track: song, position: const Duration(seconds: 1), duration: Duration.zero, playing: true);
      expect(listened, isEmpty);
    });
  });

  group('ListenBrainz', () {
    late List<Map<String, dynamic>> sent;
    late http.Response Function(Map<String, dynamic> body) answer;
    late ListenBrainzService service;
    final at = DateTime.fromMillisecondsSinceEpoch(1700000000000);

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      sent = [];
      answer = (_) => http.Response('{}', 200);
      service = ListenBrainzService.test(MockClient((r) async {
        expect(r.url.toString(), 'https://api.listenbrainz.org/1/submit-listens');
        expect(r.headers['Authorization'], 'Token t');
        final body = jsonDecode(r.body) as Map<String, dynamic>;
        sent.add(body);
        return answer(body);
      }), token: 't');
    });

    test('sends what was heard', () async {
      await service.listened(song, length, at);
      expect(sent.single['listen_type'], 'single');
      final listen = (sent.single['payload'] as List).single as Map;
      expect(listen['listened_at'], 1700000000);
      expect(listen['track_metadata']['artist_name'], 'Artist');
      expect(listen['track_metadata']['track_name'], 'Song');
      expect(await service.waitingCount(), 0);
    });

    test('keeps listens until the server takes them', () async {
      answer = (_) => http.Response('', 503);
      await service.listened(song, length, at);
      await service.listened(other, length, at);
      expect(await service.waitingCount(), 2);
      answer = (_) => http.Response('{}', 200);
      sent.clear();
      await service.sendWaiting();
      expect(sent.single['listen_type'], 'import');
      expect(sent.single['payload'], hasLength(2));
      expect(await service.waitingCount(), 0);
    });

    test('one refused listen does not take the others with it', () async {
      answer = (_) => http.Response('', 503);
      await service.listened(song, length, at);
      await service.listened(other, length, at);
      answer = (b) =>
          jsonEncode(b).contains('"Song"') ? http.Response('', 400) : http.Response('{}', 200);
      await service.sendWaiting();
      expect(jsonEncode(sent.last), contains('Other'));
      expect(await service.waitingCount(), 0);
    });

    test('keeps listens when the token is refused', () async {
      answer = (_) => http.Response('', 401);
      await service.listened(song, length, at);
      expect(service.tokenRejected, isTrue);
      expect(await service.waitingCount(), 1);
    });

    test('does nothing when not connected', () async {
      final s = ListenBrainzService.test(
          MockClient((_) async => fail('nothing should be sent')));
      await s.listened(song, length, at);
      expect(await s.waitingCount(), 0);
    });

    test('a wrong token is not accepted', () async {
      Future<TokenCheck> check(String body, int status) =>
          ListenBrainzService.test(
                  MockClient((_) async => http.Response(body, status)))
              .verifyToken('x');
      expect(await check('{"valid": true}', 200), TokenCheck.valid);
      expect(await check('{"valid": false}', 200), TokenCheck.invalid);
      expect(await check('', 500), TokenCheck.unreachable);
    });
  });
}

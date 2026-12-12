import 'dart:async';

import 'package:flutter_inappwebview/flutter_inappwebview.dart' show Cookie;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:zyp_music/data/datasources/remote/authenticated_client.dart';
import 'package:zyp_music/service/auth/stored_cookie.dart';
import 'package:zyp_music/service/auth_service.dart';

void main() {
  const session = [StoredCookie(name: 'SAPISID', value: 'abc')];

  group('reading cookies', () {
    test('from a header, keeping = inside a value', () {
      final c = AuthService.parsePasted('Cookie: SID=1; SAPISID=a/b=c==; X=');
      expect({for (final x in c) x.name: x.value}, {'SID': '1', 'SAPISID': 'a/b=c=='});
      expect(AuthService.hasSigningCookie(c), isTrue);
    });

    test('from a copied cURL command', () {
      for (final curl in [
        "curl 'https://music.youtube.com/' -H 'accept: */*' -H 'cookie: SID=1; SAPISID=z'",
        "curl 'https://music.youtube.com/' -b 'SID=1; SAPISID=z' --compressed",
      ]) {
        expect(AuthService.parsePasted(curl).map((c) => c.name), ['SID', 'SAPISID']);
      }
    });

    test('from an exported list, without other sites', () {
      final c = AuthService.parsePasted(
          '[{"name":"SAPISID","value":"y","domain":".youtube.com"},'
          '{"name":"SID","value":"g","domain":".google.com"}]');
      expect(c.single.value, 'y');
    });

    test('from the web page, each name once', () {
      final c = AuthService.fromWebView([
        Cookie(name: 'SAPISID', value: 'first'),
        Cookie(name: 'SAPISID', value: 'second'),
      ]);
      expect(c.single.value, 'first');
    });

    test('text without a session does not sign in', () {
      expect(AuthService.hasSigningCookie(AuthService.parsePasted('hello')), isFalse);
    });
  });

  test('only YouTube itself ends the sign-in', () {
    expect(AuthService.isSignedInLandingPage('https://m.youtube.com/?x=1'), isTrue);
    expect(AuthService.isSignedInLandingPage('https://music.youtube.com/'), isTrue);
    expect(AuthService.isSignedInLandingPage('https://accounts.google.com/v3'), isFalse);
    expect(AuthService.isSignedInLandingPage('https://accounts.youtube.com/SetSID'), isFalse);
    expect(
        AuthService.isSignedInLandingPage(
            'https://accounts.google.com/?continue=https://www.youtube.com/'),
        isFalse);
  });

  group('asking YouTube', () {
    Future<SessionCheck> ask(String body, [int status = 200]) =>
        AuthService.checkSession(session,
            client: MockClient((_) async => http.Response(body, status)));

    test('understands the answer', () async {
      expect(await ask('x "LOGGED_IN":true y'), SessionCheck.signedIn);
      expect(await ask('"LOGGED_IN": false'), SessionCheck.signedOut);
    });

    test('never calls a session dead when it got no real answer', () async {
      expect(await ask('"LOGGED_IN":false', 302), SessionCheck.unknown);
      expect(await ask('busy', 429), SessionCheck.unknown);
      expect(
          await AuthService.checkSession(session,
              client: MockClient((_) => Completer<http.Response>().future),
              timeout: const Duration(milliseconds: 20)),
          SessionCheck.unknown);
    });
  });

  test('cookies never leave YouTube', () async {
    final seen = <String, String?>{};
    final client = AuthenticatedClient(
      cookieHeader: 'SAPISID=abc',
      inner: MockClient((r) async {
        seen[r.url.host] = r.headers['Cookie'] ?? r.headers['cookie'];
        return http.Response('', 200);
      }),
    );
    await client.get(Uri.parse('https://music.youtube.com/a'));
    await client.get(Uri.parse('https://example.com/a'));
    await client.get(Uri.parse('https://notyoutube.com/a'));
    expect(seen['music.youtube.com'], contains('SAPISID=abc'));
    expect(seen['example.com'], isNull);
    expect(seen['notyoutube.com'], isNull);
  });
}

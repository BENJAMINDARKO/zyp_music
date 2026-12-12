import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'auth/stored_cookie.dart';

/// What YouTube says about a set of cookies.
enum SessionCheck {
  signedIn,
  signedOut,

  /// YouTube could not be asked (offline, timeout, unexpected answer).
  unknown,
}

class AuthService {
  static final AuthService _instance = AuthService._internal();
  factory AuthService() => _instance;
  AuthService._internal();

  static const _keyYoutubeCookies = 'youtube_cookies';
  static const _desktopUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36';

  final FlutterSecureStorage _storage = const FlutterSecureStorage();
  List<StoredCookie>? _cache;

  /// Cookies that sign requests to YouTube Music. Without one of these the
  /// app cannot act as the user.
  static bool hasSigningCookie(Iterable<StoredCookie> cookies) => cookies.any(
      (c) =>
          (c.name == 'SAPISID' || c.name == '__Secure-3PAPISID') &&
          c.value.isNotEmpty);

  /// Whether [url] is a YouTube page shown once Google has finished signing
  /// in. `accounts.youtube.com` is a step on the way and does not count.
  static bool isSignedInLandingPage(String? url) {
    final uri = url == null ? null : Uri.tryParse(url);
    if (uri == null) return false;
    return const {
      'www.youtube.com',
      'm.youtube.com',
      'music.youtube.com',
    }.contains(uri.host);
  }

  static List<StoredCookie> fromWebView(Iterable<Cookie> cookies) => _distinct(
        cookies.map((c) => StoredCookie(
              name: c.name,
              value: '${c.value ?? ''}',
              domain: c.domain ?? '.youtube.com',
              path: c.path ?? '/',
            )),
      );

  /// Reads cookies from pasted text: a `name=value; …` header, a copied
  /// "Copy as cURL" command, or the JSON list a cookie exporter writes.
  static List<StoredCookie> parsePasted(String raw) {
    final text = raw.trim();
    if (text.startsWith('[')) {
      final decoded = jsonDecode(text);
      if (decoded is! List) return const [];
      return _distinct(decoded
          .whereType<Map>()
          .where((e) => e['name'] is String && e['value'] is String)
          .map((e) => StoredCookie.fromJson(e.cast<String, dynamic>()))
          .where((c) => c.domain.isEmpty || c.domain.endsWith('youtube.com')));
    }

    var header = text;
    if (text.startsWith('curl ')) {
      final match = RegExp(
            r'''(?:-H|--header)\s+\$?(['"])cookie:\s*(.*?)\1''',
            caseSensitive: false,
            dotAll: true,
          ).firstMatch(text) ??
          RegExp(r'''(?:-b|--cookie)\s+\$?(['"])(.*?)\1''', dotAll: true)
              .firstMatch(text);
      if (match == null) return const [];
      header = match.group(2)!;
    } else {
      header = text.replaceFirst(RegExp(r'^cookie:\s*', caseSensitive: false), '');
    }

    final out = <StoredCookie>[];
    for (final part in header.split(';')) {
      final eq = part.indexOf('=');
      if (eq <= 0) continue;
      out.add(StoredCookie(
        name: part.substring(0, eq).trim(),
        value: part.substring(eq + 1).trim(),
        domain: '.youtube.com',
      ));
    }
    return _distinct(out);
  }

  /// The first cookie of each name; empty ones are dropped.
  static List<StoredCookie> _distinct(Iterable<StoredCookie> cookies) {
    final byName = <String, StoredCookie>{};
    for (final c in cookies) {
      if (c.name.isEmpty || c.value.isEmpty) continue;
      byName.putIfAbsent(c.name, () => c);
    }
    return byName.values.toList();
  }

  static String _header(Iterable<StoredCookie> cookies) =>
      _distinct(cookies).map((c) => '${c.name}=${c.value}').join('; ');

  Future<void> saveCookies(List<StoredCookie> cookies) async {
    if (cookies.isEmpty) return;
    await _storage.write(
      key: _keyYoutubeCookies,
      value: jsonEncode(cookies.map((c) => c.toJson()).toList()),
    );
    _cache = cookies;
  }

  Future<List<StoredCookie>> getStoredCookies() async {
    if (_cache != null) return _cache!;

    final raw = await _storage.read(key: _keyYoutubeCookies);
    if (raw == null || raw.isEmpty) return [];

    final decoded = jsonDecode(raw) as List<dynamic>;
    _cache = decoded
        .map((e) => StoredCookie.fromJson(e as Map<String, dynamic>))
        .toList();
    return _cache!;
  }

  Future<String?> getCookieHeader() async {
    final cookies = await getStoredCookies();
    if (cookies.isEmpty) return null;
    return _header(cookies);
  }

  /// Whether a session is saved. Does not ask YouTube.
  Future<bool> hasSession() async => hasSigningCookie(await getStoredCookies());

  /// Asks YouTube Music whether [cookies] belong to a signed-in session.
  ///
  /// The address must answer without redirecting: the HTTP client drops the
  /// cookie header when it follows a redirect to another host, which makes
  /// every session look signed out.
  static Future<SessionCheck> checkSession(
    List<StoredCookie> cookies, {
    http.Client? client,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (!hasSigningCookie(cookies)) return SessionCheck.signedOut;
    final c = client ?? http.Client();
    try {
      final request = http.Request('GET', Uri.https('music.youtube.com', '/'))
        ..followRedirects = false
        ..headers['Cookie'] = _header(cookies)
        ..headers['User-Agent'] = _desktopUserAgent;
      final body = await () async {
        final response = await c.send(request);
        if (response.statusCode != 200) {
          await response.stream.drain<void>();
          return '';
        }
        return response.stream.bytesToString();
      }()
          .timeout(timeout);
      return readSessionCheck(body);
    } catch (e) {
      debugPrint('[AuthService] session check failed: ${e.runtimeType}');
      return SessionCheck.unknown;
    } finally {
      if (client == null) c.close();
    }
  }

  @visibleForTesting
  static SessionCheck readSessionCheck(String body) {
    final match =
        RegExp(r'"LOGGED_IN"\s*:\s*(true|false)').firstMatch(body)?.group(1);
    return switch (match) {
      'true' => SessionCheck.signedIn,
      'false' => SessionCheck.signedOut,
      _ => SessionCheck.unknown,
    };
  }

  Future<void> clearCookies() async {
    _cache = null;
    await _storage.delete(key: _keyYoutubeCookies);
    await CookieManager.instance().deleteAllCookies();
  }
}

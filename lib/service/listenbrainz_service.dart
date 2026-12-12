import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../core/utils/app_logger.dart';
import '../domain/entities/video.dart';

enum TokenCheck { valid, invalid, unreachable }

/// Sends the songs you listen to to your ListenBrainz account.
///
/// Listens wait in a list on the phone until the server has taken them, so
/// nothing is lost while offline.
class ListenBrainzService extends ChangeNotifier {
  static const _tokenKey = 'listenbrainz_token';
  static const _waitingKey = 'listenbrainz_waiting';
  static const _host = 'api.listenbrainz.org';
  static const _batch = 50;
  static const _mostWaiting = 2000;
  static const _timeout = Duration(seconds: 20);

  static ListenBrainzService? _instance;
  factory ListenBrainzService() => _instance ??= ListenBrainzService._(
        http.Client(),
        () => _storage.read(key: _tokenKey),
      );

  @visibleForTesting
  ListenBrainzService.test(http.Client client, {String? token})
      : this._(client, () async => token);

  ListenBrainzService._(this._client, this._readToken);

  static const _storage = FlutterSecureStorage();
  final http.Client _client;
  final Future<String?> Function() _readToken;

  Future<void> _lastChange = Future.value();
  bool _sending = false;

  /// The server refused the saved token.
  bool get tokenRejected => _tokenRejected;
  bool _tokenRejected = false;

  Future<String?> getToken() => _readToken();

  Future<bool> hasToken() async => (await getToken())?.isNotEmpty ?? false;

  Future<void> setToken(String token) async {
    await _storage.write(key: _tokenKey, value: token.trim());
    _tokenRejected = false;
    notifyListeners();
    unawaited(sendWaiting());
  }

  /// Disconnects, and drops listens that have not been sent.
  Future<void> clearToken() async {
    await _storage.delete(key: _tokenKey);
    await _changeWaiting((_) => []);
    _tokenRejected = false;
    notifyListeners();
  }

  Future<TokenCheck> verifyToken(String token) async {
    try {
      final res = await _client.get(
        Uri.https(_host, '/1/validate-token'),
        headers: {'Authorization': 'Token ${token.trim()}'},
      ).timeout(_timeout);
      if (res.statusCode == 401) return TokenCheck.invalid;
      if (res.statusCode != 200) return TokenCheck.unreachable;
      // An invalid token is answered with 200 and `valid: false`.
      final body = jsonDecode(res.body);
      return body is Map && body['valid'] == true
          ? TokenCheck.valid
          : TokenCheck.invalid;
    } catch (_) {
      return TokenCheck.unreachable;
    }
  }

  /// Records that [track] was listened to and sends it when possible.
  Future<void> listened(
      Track track, Duration duration, DateTime startedAt) async {
    try {
      if (!await hasToken()) return;
      final listen = listenFor(track, duration, startedAt);
      if (listen == null) return;
      await _changeWaiting((waiting) => [...waiting, listen]);
    } catch (e) {
      AppLogger.log('Listen not saved: ${e.runtimeType}', name: 'ListenBrainz');
    }
    await sendWaiting();
  }

  /// The listen as ListenBrainz expects it, or null when the song has no
  /// artist, which the server does not accept.
  @visibleForTesting
  static Map<String, dynamic>? listenFor(
      Track track, Duration duration, DateTime startedAt) {
    final artist = track.author?.trim() ?? '';
    final title = track.title.trim();
    if (artist.isEmpty || title.isEmpty || artist == 'Unknown') return null;
    final album = track.album?.trim() ?? '';
    return {
      'listened_at': startedAt.millisecondsSinceEpoch ~/ 1000,
      'track_metadata': {
        'artist_name': artist,
        'track_name': title,
        if (album.isNotEmpty) 'release_name': album,
        'additional_info': {
          'media_player': 'ZYP Music',
          'submission_client': 'ZYP Music',
          'duration_ms': duration.inMilliseconds,
        },
      },
    };
  }

  Future<int> waitingCount() async => (await _waiting()).length;

  Future<List<dynamic>> _waiting() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_waitingKey);
    if (raw == null) return [];
    try {
      return jsonDecode(raw) as List<dynamic>;
    } catch (_) {
      return [];
    }
  }

  /// Changes the waiting list one at a time, so a listen added while another
  /// batch is being sent is not overwritten.
  Future<void> _changeWaiting(
      List<dynamic> Function(List<dynamic> waiting) change) {
    final done = _lastChange.then((_) async {
      var next = change(await _waiting());
      if (next.length > _mostWaiting) {
        next = next.sublist(next.length - _mostWaiting);
      }
      final prefs = await SharedPreferences.getInstance();
      if (next.isEmpty) {
        await prefs.remove(_waitingKey);
      } else {
        await prefs.setString(_waitingKey, jsonEncode(next));
      }
    });
    // A failed change must not block the ones after it.
    _lastChange = done.catchError((_) {});
    return done;
  }

  /// Sends everything that is waiting. Stops at the first failure and leaves
  /// the rest for next time.
  Future<void> sendWaiting() async {
    if (_sending) return;
    _sending = true;
    var most = _batch;
    try {
      while (true) {
        final token = await getToken();
        if (token == null || token.isEmpty) return;
        final batch = (await _waiting()).take(most).toList();
        if (batch.isEmpty) return;

        final res = await _client
            .post(
              Uri.https(_host, '/1/submit-listens'),
              headers: {
                'Authorization': 'Token ${token.trim()}',
                'Content-Type': 'application/json',
              },
              body: jsonEncode({
                'listen_type': batch.length == 1 ? 'single' : 'import',
                'payload': batch,
              }),
            )
            .timeout(_timeout);

        if (res.statusCode == 401) {
          _tokenRejected = true;
          notifyListeners();
          return;
        }
        // 400 means the server will never take this. One bad listen spoils a
        // whole batch, so they are tried one by one and only that one is
        // dropped. Any other failure is worth another try later.
        if (res.statusCode == 400) {
          if (batch.length > 1) {
            most = 1;
            continue;
          }
          AppLogger.log('ListenBrainz refused a listen', name: 'ListenBrainz');
        } else if (res.statusCode != 200) {
          return;
        }
        _tokenRejected = false;
        await _changeWaiting((waiting) => waiting.skip(batch.length).toList());
      }
    } catch (e) {
      AppLogger.log('Listens kept for later: ${e.runtimeType}',
          name: 'ListenBrainz');
    } finally {
      _sending = false;
    }
  }
}

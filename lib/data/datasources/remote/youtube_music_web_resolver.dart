import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/js_challenge.dart';

import '../../../core/services/youtube_web/web_po_token_service.dart';
import '../../../core/services/youtube_web/webview_challenge_solver.dart';
import '../../../core/utils/app_logger.dart';
import '../../../service/auth_service.dart';

/// A stream found through the YouTube Music web client.
class WebStream {
  const WebStream(this.url, this.contentLength, this.expiresAt);
  final String url;
  final int? contentLength;
  final DateTime? expiresAt;
}

/// Resolves audio through the YouTube Music web client. This is the only
/// client that is sent the user's sign-in, and the only one whose requests
/// carry proof-of-origin tokens. Its stream URLs come encoded, so they are
/// decoded with the player script before use.
class YoutubeMusicWebResolver {
  YoutubeMusicWebResolver._();
  static final YoutubeMusicWebResolver instance = YoutubeMusicWebResolver._();

  static const String _tag = 'YoutubeMusicWebResolver';
  static const String clientVersion = '1.20260315.01.00';
  static const String userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0';
  static const String origin = 'https://music.youtube.com';

  ({String url, int signatureTimestamp, DateTime fetchedAt})? _player;

  Future<WebStream?> resolve(
    String videoId, {
    required String visitorData,
    String formatPref = 'Any',
    String qualityPref = 'adaptive',
  }) async {
    final tokens = WebPoTokenService.instance;
    final sessionToken = await tokens.mint(visitorData);
    final videoToken = sessionToken == null ? null : await tokens.mint(videoId);
    if (sessionToken == null) {
      AppLogger.log('No token available, asking without one', name: _tag);
    }

    final player = await _playerInfo();
    final response = await _fetchPlayer(
      videoId,
      visitorData: visitorData,
      signatureTimestamp: player.signatureTimestamp,
      token: sessionToken,
    );

    final status = (response['playabilityStatus'] as Map?)?['status'];
    if (status != 'OK') {
      AppLogger.log('Player answered $status for $videoId', name: _tag);
      return null;
    }
    final streamingData = response['streamingData'];
    if (streamingData is! Map) return null;

    final format = pickFormat(
      (streamingData['adaptiveFormats'] as List? ?? const [])
          .whereType<Map>()
          .map((f) => Map<String, dynamic>.from(f))
          .toList(),
      formatPref: formatPref,
      qualityPref: qualityPref,
    );
    if (format == null) return null;

    final parts = splitFormatUrl(format);
    if (parts == null) return null;

    final throttle = Uri.parse(parts.url).queryParameters['n'];
    final requests = <JSChallengeType, List<String>>{
      if (parts.signature != null) JSChallengeType.sig: [parts.signature!],
      if (throttle != null) JSChallengeType.n: [throttle],
    };
    final solved = requests.isEmpty
        ? const <String, String?>{}
        : await WebViewChallengeSolver.instance
            .solveBulk(player.url, requests);

    final url = assembleUrl(
      parts,
      solvedSignature: parts.signature == null ? null : solved[parts.signature],
      solvedThrottle: throttle == null ? null : solved[throttle],
      token: videoToken,
    );
    if (url == null) {
      AppLogger.log('Could not decode the stream URL for $videoId', name: _tag);
      return null;
    }

    final expire = int.tryParse(Uri.parse(url).queryParameters['expire'] ?? '');
    return WebStream(
      url,
      int.tryParse('${format['contentLength'] ?? ''}'),
      expire == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(expire * 1000),
    );
  }

  /// Drops cached tokens after a stream from this client was refused.
  Future<void> reportFailure() => WebPoTokenService.instance.invalidate();

  /// The current player script and the signature timestamp it declares.
  Future<({String url, int signatureTimestamp, DateTime fetchedAt})>
      _playerInfo() async {
    final cached = _player;
    if (cached != null &&
        DateTime.now().difference(cached.fetchedAt) <
            const Duration(hours: 6)) {
      return cached;
    }
    final api = await http.get(
      Uri.parse('https://www.youtube.com/iframe_api'),
      headers: {'User-Agent': userAgent},
    ).timeout(const Duration(seconds: 10));
    final id = RegExp(r'player\\?/([0-9a-zA-Z_-]{8})\\?/')
        .firstMatch(api.body)
        ?.group(1);
    if (id == null) throw StateError('player version not found');

    final url =
        'https://www.youtube.com/s/player/$id/player_ias.vflset/en_US/base.js';
    final script = await http.get(
      Uri.parse(url),
      headers: {'User-Agent': userAgent},
    ).timeout(const Duration(seconds: 20));
    final timestamp = int.tryParse(
      RegExp(r'(?:signatureTimestamp|sts)\s*:\s*(\d{5})')
              .firstMatch(script.body)
              ?.group(1) ??
          '',
    );
    if (timestamp == null) throw StateError('signature timestamp not found');

    return _player =
        (url: url, signatureTimestamp: timestamp, fetchedAt: DateTime.now());
  }

  Future<Map<String, dynamic>> _fetchPlayer(
    String videoId, {
    required String visitorData,
    required int signatureTimestamp,
    String? token,
  }) async {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'User-Agent': userAgent,
      'Accept-Language': 'en-US,en;q=0.9',
      'X-Goog-Api-Format-Version': '1',
      'X-YouTube-Client-Name': '67',
      'X-YouTube-Client-Version': clientVersion,
      'X-Origin': origin,
      'Origin': origin,
      'Referer': '$origin/',
      'X-Goog-Visitor-Id': visitorData,
      ...await _signInHeaders(),
    };
    final body = jsonEncode({
      'context': {
        'client': {
          'clientName': 'WEB_REMIX',
          'clientVersion': clientVersion,
          'hl': 'en',
          'gl': 'US',
          'visitorData': visitorData,
        },
        'user': <String, dynamic>{},
      },
      'videoId': videoId,
      'contentCheckOk': true,
      'racyCheckOk': true,
      'playbackContext': {
        'contentPlaybackContext': {'signatureTimestamp': signatureTimestamp},
      },
      if (token != null) 'serviceIntegrityDimensions': {'poToken': token},
    });
    final resp = await http
        .post(
          Uri.parse('$origin/youtubei/v1/player?prettyPrint=false'),
          headers: headers,
          body: body,
        )
        .timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200) {
      throw StateError('player request failed (${resp.statusCode})');
    }
    final decoded = jsonDecode(resp.body);
    return decoded is Map<String, dynamic> ? decoded : <String, dynamic>{};
  }

  /// Cookie and authorization headers for the signed-in user, or nothing
  /// when no one is signed in.
  Future<Map<String, String>> _signInHeaders() async {
    try {
      final cookies = await AuthService().getStoredCookies();
      if (cookies.isEmpty) return const {};
      String? sapisid;
      for (final name in const ['SAPISID', '__Secure-3PAPISID']) {
        for (final c in cookies) {
          if (sapisid == null && c.name == name && c.value.isNotEmpty) {
            sapisid = c.value;
          }
        }
      }
      if (sapisid == null) return const {};
      final cookieHeader = cookies
          .where((c) => c.value.isNotEmpty)
          .map((c) => '${c.name}=${c.value}')
          .join('; ');
      return {
        'Cookie': cookieHeader,
        'Authorization': sapisidAuthorization(
          sapisid,
          origin,
          DateTime.now().millisecondsSinceEpoch ~/ 1000,
        ),
      };
    } catch (_) {
      return const {};
    }
  }

  @visibleForTesting
  static String sapisidAuthorization(
      String sapisid, String origin, int unixSeconds) {
    final hash = sha1.convert(utf8.encode('$unixSeconds $sapisid $origin'));
    return 'SAPISIDHASH ${unixSeconds}_$hash';
  }

  /// The audio format to play: original-language audio only, filtered by the
  /// user's container preference and ordered by their quality preference.
  @visibleForTesting
  static Map<String, dynamic>? pickFormat(
    List<Map<String, dynamic>> formats, {
    String formatPref = 'Any',
    String qualityPref = 'adaptive',
  }) {
    bool wanted(Map<String, dynamic> f, String container) {
      final mime = '${f['mimeType'] ?? ''}';
      if (!mime.startsWith('audio/')) return false;
      if (f['url'] == null && f['signatureCipher'] == null) return false;
      final track = f['audioTrack'];
      if (track is Map && track['audioIsDefault'] == false) return false;
      if (container == 'm4a') return mime.contains('mp4');
      if (container == 'webm') return mime.contains('webm');
      return true;
    }

    var candidates =
        formats.where((f) => wanted(f, formatPref.toLowerCase())).toList();
    if (candidates.isEmpty) {
      candidates = formats.where((f) => wanted(f, 'any')).toList();
    }
    if (candidates.isEmpty) return null;

    num bitrate(Map<String, dynamic> f) =>
        (f['bitrate'] ?? f['averageBitrate'] ?? 0) as num;
    final target = switch (qualityPref) {
      'yt48' => 48000,
      'yt128' => 128000,
      _ => null,
    };
    if (target != null) {
      candidates.sort((a, b) => (bitrate(a) - target)
          .abs()
          .compareTo((bitrate(b) - target).abs()));
    } else {
      candidates.sort((a, b) => bitrate(b).compareTo(bitrate(a)));
    }
    return candidates.first;
  }

  /// The format's base URL, with the encoded signature and the name of the
  /// parameter it belongs in when the format carries one.
  @visibleForTesting
  static ({String url, String? signature, String signatureParam})?
      splitFormatUrl(Map<String, dynamic> format) {
    final direct = format['url'];
    if (direct is String && direct.isNotEmpty) {
      return (url: direct, signature: null, signatureParam: 'signature');
    }
    final cipher = format['signatureCipher'];
    if (cipher is! String || cipher.isEmpty) return null;
    final fields = Uri.splitQueryString(cipher);
    final url = fields['url'];
    final signature = fields['s'];
    if (url == null || signature == null) return null;
    return (
      url: url,
      signature: signature,
      signatureParam: fields['sp'] ?? 'signature',
    );
  }

  /// The playable URL, or null if a required value could not be decoded.
  @visibleForTesting
  static String? assembleUrl(
    ({String url, String? signature, String signatureParam}) parts, {
    String? solvedSignature,
    String? solvedThrottle,
    String? token,
  }) {
    final uri = Uri.parse(parts.url);
    final params = Map<String, String>.from(uri.queryParameters);
    if (parts.signature != null) {
      if (solvedSignature == null) return null;
      params[parts.signatureParam] = solvedSignature;
    }
    if (params.containsKey('n')) {
      if (solvedThrottle == null) return null;
      params['n'] = solvedThrottle;
    }
    if (token != null && token.isNotEmpty && !params.containsKey('pot')) {
      params['pot'] = token;
    }
    return uri.replace(queryParameters: params).toString();
  }
}

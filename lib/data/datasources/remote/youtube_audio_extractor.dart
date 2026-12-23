import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yt_explode;
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/constants/stream_quality.dart';
import '../../../core/utils/app_logger.dart';
import 'youtube_music_web_resolver.dart';

/// Lightweight, Dart port of PlayTorrio TV's `YouTubeExtractor` + `MusicAudioExtractor`.
///
/// Fast path for music playback:
///   1. Search YouTube HTML once, regex-pick the first 11-char videoId.
///   2. POST to InnerTube `/player` with an `ANDROID_VR` (and fallback) client
///      context. Returns plaintext stream URLs — no signature cipher work.
///   3. Cache InnerTube API key + visitor_data for 3h, and resolved audio URLs
///      until they expire (from the `expire=` query param).
///
/// Audio-only: short-circuits on the first client that yields a usable
/// progressive or adaptive audio stream.
class YoutubeAudioExtractor {
  YoutubeAudioExtractor._();
  static final YoutubeAudioExtractor instance = YoutubeAudioExtractor._();

  static const String _tag = 'YoutubeAudioExtractor';
  static const String _fallbackApiKey = 'AIzaSyAO_FJ2SlqU8Q4STEHLGCilw_Y9_11qcW8';
  static const Duration _configTtl = Duration(hours: 3);
  static const Duration _requestTimeout = Duration(seconds: 15);

  static const String _desktopUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36';

  static final RegExp _videoIdRegex =
      RegExp(r'"videoId"\s*:\s*"([a-zA-Z0-9_-]{11})"');
  static final RegExp _apiKeyRegex = RegExp(r'"INNERTUBE_API_KEY":"([^"]+)"');
  static final RegExp _visitorDataRegex = RegExp(r'"VISITOR_DATA":"([^"]+)"');

  // --- Client definitions (order = priority for audioOnly short-circuit) ---
  static final List<_YtClient> _clients = [
    // Guest clients that currently serve the whole file come first.
    _YtClient(
      key: 'visionos',
      id: '101',
      version: '0.1',
      userAgent:
          'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15',
      context: {
        'clientName': 'VISIONOS',
        'clientVersion': '0.1',
        'deviceMake': 'Apple',
        'deviceModel': 'RealityDevice14,1',
        'osName': 'visionOS',
        'osVersion': '1.3.21O771',
        'hl': 'en',
        'gl': 'US',
      },
    ),
    _YtClient(
      key: 'android_vr_161',
      id: '28',
      version: '1.61.48',
      userAgent:
          'com.google.android.apps.youtube.vr.oculus/1.61.48 (Linux; U; Android 12; en_US; Oculus Quest 3; Build/SQ3A.220605.009.A1; Cronet/132.0.6808.3)',
      context: {
        'clientName': 'ANDROID_VR',
        'clientVersion': '1.61.48',
        'hl': 'en',
        'gl': 'US',
      },
    ),
    _YtClient(
      key: 'android_vr',
      id: '28',
      version: '1.56.21',
      userAgent:
          'com.google.android.apps.youtube.vr.oculus/1.56.21 (Linux; U; Android 12; en_US; Quest 3; Build/SQ3A.220605.009.A1) gzip',
      context: {
        'clientName': 'ANDROID_VR',
        'clientVersion': '1.56.21',
        'deviceMake': 'Oculus',
        'deviceModel': 'Quest 3',
        'osName': 'Android',
        'osVersion': '12',
        'platform': 'MOBILE',
        'androidSdkVersion': 32,
        'hl': 'en',
        'gl': 'US',
      },
      requiresVisitorData: true,
    ),
    _YtClient(
      key: 'android',
      id: '3',
      version: '20.10.35',
      userAgent:
          'com.google.android.youtube/20.10.35 (Linux; U; Android 14; en_US) gzip',
      context: {
        'clientName': 'ANDROID',
        'clientVersion': '20.10.35',
        'osName': 'Android',
        'osVersion': '14',
        'platform': 'MOBILE',
        'androidSdkVersion': 34,
        'hl': 'en',
        'gl': 'US',
      },
    ),
    _YtClient(
      key: 'ios',
      id: '5',
      version: '20.10.1',
      userAgent:
          'com.google.ios.youtube/20.10.1 (iPhone16,2; U; CPU iOS 17_4 like Mac OS X)',
      context: {
        'clientName': 'IOS',
        'clientVersion': '20.10.1',
        'deviceModel': 'iPhone16,2',
        'osName': 'iPhone',
        'osVersion': '17.4.0.21E219',
        'platform': 'MOBILE',
        'hl': 'en',
        'gl': 'US',
      },
    ),
    _YtClient(
      key: 'tv_embed',
      id: '54',
      version: '2.0',
      userAgent: 'Mozilla/5.0 (SMART-TV; Linux; Tizen 5.0) AppleWebKit/538.1 (KHTML, like Gecko) Version/5.0 TV Safari/538.1',
      context: {
        'clientName': 'TVHTML5_SIMPLY_EMBEDDED_PLAYER',
        'clientVersion': '2.0',
        'osName': 'Tizen',
        'osVersion': '5.0',
        'platform': 'TV',
        'hl': 'en',
        'gl': 'US',
      },
    ),
    _YtClient(
      key: 'web_creator',
      id: '62',
      version: '1.20231130.05.00',
      userAgent: _desktopUserAgent,
      context: {
        'clientName': 'WEB_CREATOR',
        'clientVersion': '1.20231130.05.00',
        'osName': 'Windows',
        'osVersion': '10.0',
        'platform': 'DESKTOP',
        'hl': 'en',
        'gl': 'US',
      },
    ),
    _YtClient(
      key: 'mweb',
      id: '2',
      version: '2.20231201.00.00',
      userAgent: 'Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0 Mobile Safari/537.36',
      context: {
        'clientName': 'MWEB',
        'clientVersion': '2.20231201.00.00',
        'osName': 'Android',
        'osVersion': '10',
        'platform': 'MOBILE',
        'hl': 'en',
        'gl': 'US',
      },
    ),
    _YtClient(
      key: 'web',
      id: '1',
      version: '2.20231201.00.00',
      userAgent: _desktopUserAgent,
      context: {
        'clientName': 'WEB',
        'clientVersion': '2.20231201.00.00',
        'osName': 'Windows',
        'osVersion': '10.0',
        'platform': 'DESKTOP',
        'hl': 'en',
        'gl': 'US',
      },
    ),
  ];

  // --- State ---
  _CachedConfig? _config;
  Future<_CachedConfig>? _configInFlight;

  final Map<String, _CachedVideoId> _videoIdCache = {};
  final Map<String, _CachedStream> _streamCache = {};

  /// Sources whose URLs stopped serving part-way through a file, and until
  /// when to skip them. Keyed by client key, or `explode` / `piped`.
  final Map<String, DateTime> _cutOffSources = {};

  /// YouTube serves only this many bytes of some streams before answering
  /// 403. A URL has to serve past it to be usable for a whole track.
  static const int _cutOffProbeOffset = 1024 * 1024;
  static const Duration _cutOffTtl = Duration(minutes: 30);

  bool _isCutOff(String source) {
    final until = _cutOffSources[source];
    if (until == null) return false;
    if (DateTime.now().isAfter(until)) {
      _cutOffSources.remove(source);
      return false;
    }
    return true;
  }

  void _markCutOff(String source) {
    _cutOffSources[source] = DateTime.now().add(_cutOffTtl);
    _log('$source: stream is cut off part-way, skipping it for now');
  }

  /// The older guest clients start here. The YouTube Music web client is
  /// tried just before them, after the guests that usually work.
  static const String _firstOlderClient = 'android_vr';
  static const String _musicWeb = 'web_remix';

  /// Resolves through the YouTube Music web client, with tokens and the
  /// user's sign-in. Returns null when it has nothing usable.
  Future<String?> _tryMusicWeb(
    String videoId,
    _CachedConfig config,
    String formatPref,
    String qualityPref,
  ) async {
    final cacheKey = '$videoId|$qualityPref|$formatPref';
    if (_isCutOff(_musicWeb)) return null;
    final visitorData = config.visitorData ?? await _fetchVisitorData();
    if (visitorData == null || visitorData.isEmpty) return null;
    try {
      final stream = await YoutubeMusicWebResolver.instance
          .resolve(
            videoId,
            visitorData: visitorData,
            formatPref: formatPref,
            qualityPref: qualityPref,
          )
          .timeout(const Duration(seconds: 30));
      if (stream == null) return null;
      if (!await _servesWholeFile(
          stream.url, stream.contentLength, _musicWeb)) {
        _markCutOff(_musicWeb);
        unawaited(YoutubeMusicWebResolver.instance.reportFailure());
        return null;
      }
      _log('$_musicWeb: using stream');
      _streamCache[cacheKey] =
          _CachedStream(stream.url, stream.expiresAt, _musicWeb);
      return stream.url;
    } catch (e) {
      _log('$_musicWeb failed: $e');
      // Do not pay for the same failure on every track.
      _cutOffSources[_musicWeb] = DateTime.now().add(_cutOffTtl);
      return null;
    }
  }

  /// How many songs have been asked for in 256 kbps. Not every song has it, so
  /// one without doesn't settle the matter.
  int _premiumChecks = 0;

  /// Only the signed-in client is offered 256 kbps, and only with Premium. The
  /// guests are quicker, so it goes first only once that is known to be so.
  Future<void> _checkPremium(String videoId, _CachedConfig config) async {
    try {
      if (!await YoutubeMusicWebResolver.isSignedIn) return;
      final url =
          await _tryMusicWeb(videoId, config, 'Any', StreamQuality.best);
      final itag = url == null ? null : Uri.parse(url).queryParameters['itag'];
      if (itag == '141' || itag == '774') StreamQuality.premium = true;
    } catch (e) {
      _log('could not check for 256 kbps: $e');
    }
  }

  /// Headers to send with every request to a stream URL from [source].
  /// The stream host checks them against the client that asked for the URL.
  Map<String, String> _streamHeaders(String? source) {
    String userAgent = _desktopUserAgent;
    String origin = 'https://www.youtube.com';
    if (source == _musicWeb) {
      userAgent = YoutubeMusicWebResolver.userAgent;
      origin = YoutubeMusicWebResolver.origin;
    }
    for (final c in _clients) {
      if (c.key == source) userAgent = c.userAgent;
    }
    return {
      'User-Agent': userAgent,
      'Accept': '*/*',
      'Accept-Language': 'en-US,en;q=0.9',
      'Referer': '$origin/',
      'Origin': origin,
    };
  }

  /// Headers the streaming proxy must send when it downloads [url].
  Map<String, String> streamHeadersFor(String url) {
    for (final e in _streamCache.values) {
      if (e.url == url) return _streamHeaders(e.source);
    }
    return _streamHeaders(null);
  }

  /// Whether [url] serves both its first byte and a byte from the middle of
  /// the file. Only a definite refusal counts as no; a timeout or any other
  /// answer leaves the URL usable.
  Future<bool> _servesWholeFile(
      String url, int? contentLength, String source) async {
    final length = contentLength ??
        int.tryParse(Uri.parse(url).queryParameters['clen'] ?? '');
    if (await _isRefusedAt(url, 0, source)) return false;
    if (length != null && length ~/ 2 > _cutOffProbeOffset) {
      if (await _isRefusedAt(url, length ~/ 2, source)) return false;
    } else if (length == null) {
      if (await _isRefusedAt(url, _cutOffProbeOffset + 1, source)) return false;
    }
    return true;
  }

  Future<bool> _isRefusedAt(String url, int offset, String source) async {
    final client = http.Client();
    try {
      final req = http.Request('GET', Uri.parse(url))
        ..headers.addAll(_streamHeaders(source))
        ..headers['Range'] = 'bytes=$offset-$offset';
      final resp = await client.send(req).timeout(const Duration(seconds: 6));
      await resp.stream.drain<void>();
      const refused = {401, 403, 404, 410};
      return refused.contains(resp.statusCode);
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }

  /// Called by the streaming proxy when [url] failed while a track was being
  /// read. Forgets the URL and skips its source on the next resolution.
  void reportStreamFailure(String url) {
    final dead = _streamCache.entries
        .where((e) => e.value.url == url)
        .map((e) => e.key)
        .toList();
    for (final id in dead) {
      final source = _streamCache.remove(id)?.source;
      if (source == null) continue;
      _markCutOff(source);
      if (source == _musicWeb) {
        unawaited(YoutubeMusicWebResolver.instance.reportFailure());
      }
    }
  }

  // =========================================================================
  // Public API
  // =========================================================================

  /// Search YouTube for `"$title $artist lyrics"` and return the first videoId.
  Future<String?> searchVideoId(String title, String artist) async {
    final query = '$title $artist lyrics';
    final cached = _videoIdCache[query];
    if (cached != null && !cached.isExpired) return cached.videoId;

    try {
      final encoded = Uri.encodeQueryComponent(query);
      final url = Uri.parse(
          'https://www.youtube.com/results?search_query=$encoded');
      final resp = await http.get(url, headers: {
        'User-Agent': _desktopUserAgent,
        'Accept-Language': 'en-US,en;q=0.9',
      }).timeout(_requestTimeout);

      if (resp.statusCode != 200) {
        _log('search HTTP ${resp.statusCode}');
        return null;
      }
      final match = _videoIdRegex.firstMatch(resp.body);
      final id = match?.group(1);
      if (id != null) {
        _videoIdCache[query] = _CachedVideoId(id);
      }
      return id;
    } catch (e) {
      _log('searchVideoId failed: $e');
      return null;
    }
  }

  /// Resolve a plaintext audio URL for [videoId]. Picks the highest-bitrate
  /// audio (adaptive preferred; falls back to progressive video+audio).
  ///
  /// [quality] and [format] override the user's playback settings; see
  /// [StreamQuality]. [format] is `m4a` or `webm`.
  Future<String?> getAudioUrl(
    String videoId, {
    String? quality,
    String? format,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final formatPref = format ?? prefs.getString('youtubeMusicFormat') ?? 'Any';
    final qualityPref = StreamQuality.isOverride(quality)
        ? quality!
        : StreamQuality.normalise(prefs.getString(StreamQuality.playbackKey));

    final cacheKey = '$videoId|$qualityPref|$formatPref';
    final cached = _streamCache[cacheKey];
    if (cached != null && !cached.isExpired) return cached.url;

    final config = await _ensureConfig();
    if (qualityPref == StreamQuality.best) {
      if (StreamQuality.premium) {
        final url = await _tryMusicWeb(videoId, config, formatPref, qualityPref);
        if (url != null) return url;
      } else if (_premiumChecks < 3) {
        _premiumChecks++;
        // In the background: this song shouldn't wait for the answer.
        unawaited(_checkPremium(videoId, config));
      }
    }
    for (final client in _clients) {
      if (client.key == _firstOlderClient) {
        final webUrl =
            await _tryMusicWeb(videoId, config, formatPref, qualityPref);
        if (webUrl != null) return webUrl;
      }
      if (_isCutOff(client.key)) continue;
      if (client.requiresVisitorData &&
          (config.visitorData == null || config.visitorData!.isEmpty)) {
        continue;
      }
      try {
        final player = await _fetchPlayer(config, videoId, client);
        final status = _str(_map(player['playabilityStatus']), 'status');
        if (status == 'LOGIN_REQUIRED') {
          _log('${client.key}: LOGIN_REQUIRED');
          continue;
        }
        final streamingData = _map(player['streamingData']);
        if (streamingData == null) continue;

        final best = _pickBestAudio(streamingData, formatPref, qualityPref);
        if (best != null) {
          if (!await _servesWholeFile(
              best.url, best.contentLength, client.key)) {
            _markCutOff(client.key);
            continue;
          }
          _streamCache[cacheKey] =
              _CachedStream(best.url, best.expiresAt, client.key);
          return best.url;
        }
      } catch (e) {
        _log('${client.key} failed: $e');
      }
    }
    // One retry with a forced config refresh (visitor_data / api key may have rotated).
    if (!config.forced) {
      _config = null;
      final retryUrl = 
          await _getAudioUrlForceRefresh(videoId, formatPref, qualityPref);
      if (retryUrl != null) return retryUrl;
    }

    // FALLBACK 1: If all InnerTube clients fail (e.g. LOGIN_REQUIRED block),
    // use youtube_explode_dart which has built-in PO Token bypasses.
    if (!_isCutOff('explode')) try {
      _log('InnerTube clients failed, falling back to youtube_explode_dart...');
      final yt = yt_explode.YoutubeExplode();
      final manifest = await yt.videos.streamsClient.getManifest(videoId);
      final container =
          formatPref.toLowerCase() == 'webm' ? 'webm' : 'mp4';
      final preferred =
          manifest.audioOnly.where((s) => s.container.name == container);
      final audioInfo = closestToQuality(
        (preferred.isNotEmpty ? preferred : manifest.audioOnly).toList(),
        qualityPref,
        (s) => s.bitrate.bitsPerSecond,
      )!;
      yt.close();

      final explodeUrl = audioInfo.url.toString();
      if (await _servesWholeFile(
          explodeUrl, audioInfo.size.totalBytes, 'explode')) {
        _streamCache[cacheKey] = _CachedStream(explodeUrl, null, 'explode');
        return explodeUrl;
      }
      _markCutOff('explode');
    } catch (e) {
      _log('youtube_explode_dart fallback failed: $e');
    }

    // FALLBACK 2: Piped API
    // If youtube is aggressively blocking this IP or client, try a third-party open source API proxy.
    if (!_isCutOff('piped')) try {
      _log('Falling back to Piped APIs...');
      final pipedInstances = [
        'https://pipedapi.kavin.rocks',
        'https://pipedapi.smnz.de',
        'https://api.piped.projectsegfau.lt',
      ];
      for (final base in pipedInstances) {
        try {
          final resp = await http.get(Uri.parse('$base/streams/$videoId')).timeout(_requestTimeout);
          if (resp.statusCode == 200) {
            final json = jsonDecode(resp.body);
            final audioStreams = _listOfMaps(json['audioStreams']);
            if (audioStreams.isNotEmpty) {
              final best = closestToQuality(audioStreams, qualityPref,
                  (s) => (s['bitrate'] ?? 0) as num)!;
              final url = _str(best, 'url');
              if (url != null) {
                _streamCache[cacheKey] = _CachedStream(url, null, 'piped');
                return url;
              }
            }
          }
        } catch (e) {
          AppLogger.log('Ignored error at youtube_audio_extractor:480: $e', name: 'Ignored');
        }
      }
    } catch (e) {
      _log('Piped API fallback failed: $e');
    }

    return null;
  }

  Future<String?> _getAudioUrlForceRefresh(
    String videoId,
    String formatPref,
    String qualityPref,
  ) async {
    final cacheKey = '$videoId|$qualityPref|$formatPref';
    final config = await _ensureConfig(forceRefresh: true);

    for (final client in _clients) {
      if (client.key == _firstOlderClient) {
        final webUrl =
            await _tryMusicWeb(videoId, config, formatPref, qualityPref);
        if (webUrl != null) return webUrl;
      }
      if (_isCutOff(client.key)) continue;
      if (client.requiresVisitorData &&
          (config.visitorData == null || config.visitorData!.isEmpty)) {
        continue;
      }
      try {
        final player = await _fetchPlayer(config, videoId, client);
        final streamingData = _map(player['streamingData']);
        if (streamingData == null) continue;
        final best = _pickBestAudio(streamingData, formatPref, qualityPref);
        if (best != null) {
          if (!await _servesWholeFile(
              best.url, best.contentLength, client.key)) {
            _markCutOff(client.key);
            continue;
          }
          _streamCache[cacheKey] =
              _CachedStream(best.url, best.expiresAt, client.key);
          return best.url;
        }
      } catch (e) {
        AppLogger.log('Ignored error at youtube_audio_extractor:521: $e', name: 'Ignored');
      }
    }
    return null;
  }

  /// Convenience: `search + getAudioUrl` in one call.
  Future<({String videoId, String audioUrl})?> extract(
      String title, String artist) async {
    final id = await searchVideoId(title, artist);
    if (id == null) return null;
    final url = await getAudioUrl(id);
    if (url == null) return null;
    return (videoId: id, audioUrl: url);
  }

  // =========================================================================
  // Internals
  // =========================================================================

  Future<_CachedConfig> _ensureConfig({bool forceRefresh = false}) {
    final existing = _config;
    if (!forceRefresh && existing != null && !existing.isExpired) {
      return Future.value(existing);
    }
    final inflight = _configInFlight;
    if (inflight != null) return inflight;
    final future = _fetchConfig(forceRefresh).whenComplete(() {
      _configInFlight = null;
    });
    _configInFlight = future;
    return future;
  }

  Future<_CachedConfig> _fetchConfig(bool forced) async {
    try {
      final resp = await http.get(
        Uri.parse('https://www.youtube.com/watch?v=dQw4w9WgXcQ&hl=en'),
        headers: {
          'User-Agent': _desktopUserAgent,
          'Accept-Language': 'en-US,en;q=0.9',
        },
      ).timeout(_requestTimeout);
      if (resp.statusCode == 200) {
        final apiKey = _apiKeyRegex.firstMatch(resp.body)?.group(1);
        final visitor = _visitorDataRegex.firstMatch(resp.body)?.group(1);
        final c = _CachedConfig(
          apiKey: apiKey ?? _fallbackApiKey,
          visitorData: visitor,
          forced: forced,
        );
        _config = c;
        return c;
      }
      _log('watch page HTTP ${resp.statusCode}, using fallback key');
    } catch (e) {
      _log('watch page fetch failed: $e, using fallback key');
    }
    final c = _CachedConfig(
        apiKey: _fallbackApiKey,
        visitorData: await _fetchVisitorData(),
        forced: forced);
    _config = c;
    return c;
  }

  /// A guest visitor id from YouTube Music's service-worker data, for when
  /// the watch page is refused.
  Future<String?> _fetchVisitorData() async {
    try {
      final resp = await http.get(
        Uri.parse('https://music.youtube.com/sw.js_data'),
        headers: {'User-Agent': _desktopUserAgent},
      ).timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return null;
      return RegExp(r'"(Cg[t|s][A-Za-z0-9_%-]{20,})"')
          .firstMatch(resp.body)
          ?.group(1);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>> _fetchPlayer(
      _CachedConfig config, String videoId, _YtClient client) async {
    final uri = Uri.parse(
        'https://www.youtube.com/youtubei/v1/player?key=${Uri.encodeQueryComponent(config.apiKey)}');
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept-Language': 'en-US,en;q=0.9',
      'Origin': 'https://www.youtube.com',
      'X-Origin': 'https://www.youtube.com',
      'Referer': 'https://www.youtube.com/',
      'X-Goog-Api-Format-Version': '1',
      'User-Agent': client.userAgent,
      'X-YouTube-Client-Name': client.id,
      'X-YouTube-Client-Version': client.version,
      if (config.visitorData != null && config.visitorData!.isNotEmpty)
        'X-Goog-Visitor-Id': config.visitorData!,
    };
    final body = jsonEncode({
      'videoId': videoId,
      'contentCheckOk': true,
      'racyCheckOk': true,
      'context': {
        'client': {
          ...client.context,
          if (config.visitorData != null && config.visitorData!.isNotEmpty)
            'visitorData': config.visitorData!,
        },
      },
      'playbackContext': {
        'contentPlaybackContext': {'html5Preference': 'HTML5_PREF_WANTS'}
      },
    });
    final resp = await http
        .post(uri, headers: headers, body: body)
        .timeout(_requestTimeout);
    if (resp.statusCode != 200) {
      throw StateError(
          'player API ${client.key} failed (${resp.statusCode})');
    }
    final decoded = jsonDecode(resp.body);
    if (decoded is Map<String, dynamic>) return decoded;
    return <String, dynamic>{};
  }

  _AudioCandidate? _pickBestAudio(
    Map<String, dynamic> streamingData,
    String formatPref,
    String qualityPref,
  ) {
    final adaptive = _listOfMaps(streamingData['adaptiveFormats']);
    final progressive = _listOfMaps(streamingData['formats']);

    List<_AudioCandidate> candidates = [];
    for (final f in adaptive) {
      final mime = _str(f, 'mimeType') ?? '';
      if (!mime.contains('audio/')) continue;
      final url = _str(f, 'url');
      if (url == null || url.isEmpty) continue;

      if (formatPref.toLowerCase() == 'm4a' && !mime.contains('mp4')) continue;
      if (formatPref.toLowerCase() == 'webm' && !mime.contains('webm')) continue;

      final bitrate =
          (_num(f, 'bitrate') ?? _num(f, 'averageBitrate') ?? 0).toDouble();

      candidates.add(_AudioCandidate(
            url, bitrate, _expiresAt(url), _num(f, 'contentLength')?.toInt()));
    }

    if (candidates.isEmpty && formatPref.toLowerCase() != 'any') {
      for (final f in adaptive) {
        final mime = _str(f, 'mimeType') ?? '';
        if (!mime.contains('audio/')) continue;
        final url = _str(f, 'url');
        if (url == null || url.isEmpty) continue;

        final bitrate =
            (_num(f, 'bitrate') ?? _num(f, 'averageBitrate') ?? 0).toDouble();

        candidates.add(_AudioCandidate(
            url, bitrate, _expiresAt(url), _num(f, 'contentLength')?.toInt()));
      }
    }

    if (candidates.isEmpty) {
      for (final f in progressive) {
        final url = _str(f, 'url');
        if (url == null || url.isEmpty) continue;
        final bitrate =
            (_num(f, 'bitrate') ?? _num(f, 'averageBitrate') ?? 0).toDouble();
        candidates.add(_AudioCandidate(
            url, bitrate, _expiresAt(url), _num(f, 'contentLength')?.toInt()));
      }
    }

    if (candidates.isEmpty) return null;

    return closestToQuality(candidates, qualityPref, (c) => c.bitrate);
  }

  /// The stream in [streams] that fits [quality]: the nearest bitrate for a
  /// fixed choice, otherwise the highest.
  static T? closestToQuality<T>(
    List<T> streams,
    String quality,
    num Function(T) bitsPerSecond,
  ) {
    final target = switch (quality) {
      StreamQuality.low => 48000,
      StreamQuality.normal => 128000,
      _ => null,
    };
    num cost(T s) => target == null
        ? -bitsPerSecond(s)
        : (bitsPerSecond(s) - target).abs();
    T? closest;
    for (final s in streams) {
      if (closest == null || cost(s) < cost(closest)) closest = s;
    }
    return closest;
  }

  DateTime? _expiresAt(String url) {
    try {
      final expire = Uri.parse(url).queryParameters['expire'];
      final secs = int.tryParse(expire ?? '');
      if (secs == null) return null;
      return DateTime.fromMillisecondsSinceEpoch(secs * 1000);
    } catch (_) {
      return null;
    }
  }

  // --- tiny JSON helpers ---
  static Map<String, dynamic>? _map(Object? v) =>
      v is Map<String, dynamic> ? v : (v is Map ? Map<String, dynamic>.from(v) : null);
  static List<Map<String, dynamic>> _listOfMaps(Object? v) {
    if (v is! List) return const [];
    return v
        .whereType<Map>()
        .map<Map<String, dynamic>>((e) => Map<String, dynamic>.from(e))
        .toList();
  }
  static String? _str(Map<String, dynamic>? m, String key) =>
      m == null ? null : m[key]?.toString();
  static num? _num(Map<String, dynamic> m, String key) {
    final v = m[key];
    if (v is num) return v;
    if (v is String) return num.tryParse(v);
    return null;
  }

  static void _log(String msg) {
    debugPrint('[$_tag] $msg');
    AppLogger.log(msg, name: _tag);
  }
}

// --- private types ---

class _YtClient {
  final String key;
  final String id;
  final String version;
  final String userAgent;
  final Map<String, Object> context;
  final bool requiresVisitorData;
  _YtClient({
    required this.key,
    required this.id,
    required this.version,
    required this.userAgent,
    required this.context,
    this.requiresVisitorData = false,
  });
}

class _CachedConfig {
  final String apiKey;
  final String? visitorData;
  final DateTime fetchedAt;
  final bool forced;
  _CachedConfig({
    required this.apiKey,
    required this.visitorData,
    this.forced = false,
  }) : fetchedAt = DateTime.now();
  bool get isExpired =>
      DateTime.now().difference(fetchedAt) >= YoutubeAudioExtractor._configTtl;
}

class _CachedVideoId {
  final String videoId;
  final DateTime cachedAt;
  _CachedVideoId(this.videoId) : cachedAt = DateTime.now();
  bool get isExpired =>
      DateTime.now().difference(cachedAt) >= const Duration(hours: 12);
}

class _CachedStream {
  final String url;
  final DateTime? expiresAt;

  /// Which client or fallback produced the URL.
  final String source;
  final DateTime cachedAt;
  _CachedStream(this.url, this.expiresAt, this.source)
      : cachedAt = DateTime.now();
  bool get isExpired {
    final exp = expiresAt;
    if (exp != null) {
      // Expire 60s early to avoid racing the CDN.
      return DateTime.now().isAfter(exp.subtract(const Duration(seconds: 60)));
    }
    return DateTime.now().difference(cachedAt) >= const Duration(hours: 4);
  }
}

class _AudioCandidate {
  final String url;
  final double bitrate;
  final DateTime? expiresAt;
  final int? contentLength;
  _AudioCandidate(this.url, this.bitrate, this.expiresAt, this.contentLength);
}

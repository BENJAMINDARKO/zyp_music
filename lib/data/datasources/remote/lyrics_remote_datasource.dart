import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:zyp_music/core/utils/app_logger.dart';
import 'package:zyp_music/core/utils/lyrics_match.dart';
import 'package:zyp_music/core/utils/word_lyrics.dart';
import 'package:zyp_music/domain/entities/video.dart';

/// Looks lyrics up on LrcLib, keeping only those of the song asked for, and
/// on a second service that knows who sings each line.
class LyricsRemoteDataSource {
  static const String _logTag = 'LyricsRemoteDataSource';
  static const String _host = 'lrclib.net';

  final http.Client? _client;

  LyricsRemoteDataSource({http.Client? client}) : _client = client;

  /// Signals that the upstream network is back. The data source keeps no
  /// connection open, so there is nothing to reconnect; this is the hook
  /// [ConnectivityService] calls on an `offline -> online` transition.
  void retryPendingConnections() {
    AppLogger.log(
      'Retrying pending lyrics connections after connectivity restoration',
      name: _logTag,
    );
  }

  /// [track]'s synced and plain lyrics, each null when LrcLib has none that
  /// are surely this song's. [words] are synced ones with a time for each word.
  Future<({String? synced, String? words, String? plain})> find(Track track) async {
    String? synced, plain;
    for (final name in lyricsNames(track)) {
      if (name.title.isEmpty) continue;
      final ask = {
        'track_name': name.title,
        if (name.artist.isNotEmpty) 'artist_name': name.artist,
      };
      final seconds = track.duration?.inSeconds ?? 0;
      if (seconds > 0 && name.artist.isNotEmpty) {
        final exact = lyricsFor(
            track, await _ask('/api/get', {...ask, 'duration': '$seconds'}));
        if (exact.words != null) return exact;
        synced = exact.synced;
        plain ??= exact.plain;
      }
      final found = lyricsFor(track, await _ask('/api/search', ask));
      synced ??= found.synced;
      plain ??= found.plain;
      if (synced != null) {
        return (synced: synced, words: found.words, plain: plain);
      }
    }
    return (synced: null, words: null, plain: plain);
  }

  /// Lyrics with word times, singers and background vocals, or null. The
  /// service gives out the songs it has saved and wants a key for the rest;
  /// those come back as null.
  Future<String?> withSingers(Track track) async {
    final seconds = track.duration?.inSeconds ?? 0;
    if (seconds <= 0) return null;
    for (final name in lyricsNames(track)) {
      if (name.title.isEmpty || name.artist.isEmpty) continue;
      try {
        final uri = Uri.https('lyrics-api.boidu.dev', '/getLyrics',
            {'s': name.title, 'a': name.artist, 'd': '$seconds'});
        final response = await (_client?.get(uri) ?? http.get(uri))
            .timeout(const Duration(seconds: 6));
        if (response.statusCode != 200) continue;
        final body = json.decode(utf8.decode(response.bodyBytes));
        final ttml = body is Map ? body['ttml'] : null;
        final got = ttml is String ? ttmlToLrc(ttml) : null;
        if (got == null) continue;
        final length = got.length;
        if (length != null &&
            (length.inSeconds - seconds).abs() <= 3) {
          return got.lrc;
        }
      } catch (e) {
        AppLogger.log('Singer lyrics failed: $e', name: _logTag);
      }
    }
    return null;
  }

  Future<List<LyricsListing>> _ask(String path, Map<String, String> query) async {
    try {
      final uri = Uri.https(_host, path, query);
      final response = await (_client?.get(uri) ?? http.get(uri))
          .timeout(const Duration(seconds: 10));
      if (response.statusCode != 200) {
        AppLogger.log('LrcLib $path: ${response.statusCode}', name: _logTag);
        return const [];
      }
      final body = json.decode(utf8.decode(response.bodyBytes));
      return [
        for (final item in body is List ? body : [body])
          if (item is Map)
            (
              title: '${item['trackName'] ?? ''}',
              artist: '${item['artistName'] ?? ''}',
              length: item['duration'] is num
                  ? Duration(milliseconds: ((item['duration'] as num) * 1000).round())
                  : null,
              synced: item['syncedLyrics'] as String?,
              plain: item['plainLyrics'] as String?,
              words: item['lyricsfile'] as String?,
            ),
      ];
    } catch (e) {
      AppLogger.log('LrcLib $path failed: $e', name: _logTag);
      return const [];
    }
  }
}

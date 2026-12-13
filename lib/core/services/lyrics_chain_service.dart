import 'package:dart_ytmusic_api/types.dart' as ytm;

import '../../data/datasources/remote/lyrics_remote_datasource.dart';
import '../../data/repositories/audio_repository_impl.dart' show stripTrackIdPrefixes;
import '../../domain/entities/video.dart';
import '../utils/app_logger.dart';
import '../utils/lyrics_match.dart';
import '../utils/word_lyrics.dart';

/// Finds a song's lyrics online, synced ones first:
///
/// 1. Ones with a time for each word, and who sings it where known.
/// 2. YouTube Music's synced lyrics for the song's own id.
/// 3. LrcLib's synced lyrics for the same song, version and length.
/// 4. Plain lyrics from YouTube Music, then from LrcLib.
///
/// Saving them is the audio repository's job.
class LyricsChainService {
  static const String _logTag = 'LyricsChainService';
  static const Duration _patience = Duration(seconds: 10);

  final Future<ytm.TimedLyricsRes?> Function(String videoId) _timedLyrics;
  final Future<String?> Function(String videoId) _plainLyrics;
  final LyricsRemoteDataSource _lrclib;

  LyricsChainService({
    required Future<ytm.TimedLyricsRes?> Function(String videoId) timedLyrics,
    required Future<String?> Function(String videoId) plainLyrics,
    required LyricsRemoteDataSource lrclib,
  })  : _timedLyrics = timedLyrics,
        _plainLyrics = plainLyrics,
        _lrclib = lrclib;

  /// LRC text when synced lyrics exist, else plain text, else null.
  Future<String?> fetchLyrics(Track track) async {
    final id = stripTrackIdPrefixes(track.id);
    final onYouTube = id.length == 11;

    final asked = await (
      onYouTube
          ? _try('YouTube synced', id, () => _timedLyrics(id))
          : Future<ytm.TimedLyricsRes?>.value(),
      _lrclib.find(track),
      _lrclib.withSingers(track),
    ).wait;
    final timed = asked.$1 == null ? null : _timedToLrc(asked.$1!);
    final youtube = isSyncedLyrics(timed) ? timed : null;
    final lrclib = asked.$2;
    final singers = asked.$3;

    // Word times only count when the words are the ones the surer sources have.
    final known = youtube ?? lrclib.synced ?? lrclib.plain;
    if (singers != null && known != null && sameWords(singers, known)) {
      return _found('Word and singer', track, singers);
    }
    final words = lrclib.words;
    if (words != null && (youtube == null || sameWords(words, youtube))) {
      return _found('LrcLib word', track, words);
    }
    if (youtube != null) return _found('YouTube synced', track, youtube);
    if (lrclib.synced != null) {
      return _found('LrcLib synced', track, lrclib.synced!);
    }

    if (onYouTube) {
      final plain = await _try('YouTube plain', id, () => _plainLyrics(id));
      if (plain != null && plain.trim().isNotEmpty) {
        return _found('YouTube plain', track, plain.trim());
      }
    }
    if (lrclib.plain != null) return _found('LrcLib plain', track, lrclib.plain!);
    AppLogger.log('No lyrics for "${track.title}" (${track.id})', name: _logTag);
    return null;
  }

  String _found(String source, Track track, String lyrics) {
    AppLogger.log('$source lyrics for "${track.title}" (${track.id})', name: _logTag);
    return lyrics;
  }

  Future<T?> _try<T>(String source, String id, Future<T?> Function() ask) async {
    try {
      return await ask().timeout(_patience);
    } catch (e) {
      AppLogger.log('$source failed for $id: $e', name: _logTag);
      return null;
    }
  }

  String? _timedToLrc(ytm.TimedLyricsRes res) {
    final buf = StringBuffer();
    for (final line in res.timedLyricsData) {
      final text = line.lyricLine?.trim() ?? '';
      final ms = line.cueRange?.startTimeMilliseconds;
      if (text.isEmpty || ms == null) continue;
      buf.writeln('${lrcTime(ms)}$text');
    }
    return buf.isEmpty ? null : buf.toString();
  }
}

import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/entities/video.dart';
import '../utils/app_logger.dart';

/// Swaps a music video for the YouTube Music song version of the same
/// track, so playlists and Auto DJ play the album audio instead of a
/// video's intro, skits and outro.
///
/// The lookup is one YouTube Music song search per track. Answers are
/// remembered (on disk too), so each song is only looked up once.
class SongVersionResolver {
  SongVersionResolver({required this.searchSongs});

  /// YouTube Music's song search (songs only, never videos).
  final Future<List<Track>> Function(String query) searchSongs;

  static const _prefsKey = 'song_version_map_v1';
  static const _maxRemembered = 2000;

  /// Video id → song id. An empty value means "already a song, or no
  /// song version found": play the original.
  final Map<String, String> _known = {};
  final Map<String, Future<Track>> _inFlight = {};
  bool _loaded = false;
  Timer? _saveTimer;

  static final RegExp _videoWords = RegExp(
    r'official\s+(music\s+)?video|music\s+video|\bm/?v\b|visuali[sz]er|'
    r'lyrics?\s+video|official\s+lyric|\(video\)|\[video\]|performance\s+video|'
    r'dance\s+video|\bofficial\s+clip\b|\bclip\s+officiel\b',
    caseSensitive: false,
  );

  /// True when a title reads like a video upload rather than a song.
  static bool looksLikeVideo(Track t) => _videoWords.hasMatch(t.title);

  /// Whether [id] was already looked up.
  bool isKnown(String id) => _known.containsKey(id);

  /// Returns the song version of [t], or [t] itself when it's already a
  /// song, has no song version, or the lookup fails or times out.
  Future<Track> resolve(Track t, {Duration timeout = const Duration(seconds: 4)}) {
    if (!_eligible(t)) return Future.value(t);
    return _inFlight.putIfAbsent(t.id, () async {
      try {
        return await _resolve(t).timeout(timeout, onTimeout: () => t);
      } catch (e) {
        AppLogger.log('[SongVersion] lookup failed for ${t.id}: $e', name: 'SongVersionResolver');
        return t;
      } finally {
        _inFlight.remove(t.id);
      }
    });
  }

  bool _eligible(Track t) {
    if (t.source == TrackSource.youtube_music) return false;
    if (t.id.startsWith('local_') || t.id.startsWith('importstub_')) return false;
    return RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(t.id);
  }

  Future<Track> _resolve(Track t) async {
    await _load();
    final remembered = _known[t.id];
    if (remembered != null && remembered.isEmpty) return t;

    final query = '${cleanTitle(t.title, t.author)} ${t.author ?? ''}'.trim();
    final results = await searchSongs(query);

    if (remembered != null) {
      final hit = results.where((s) => s.id == remembered).firstOrNull;
      if (hit != null) return _swap(t, hit);
    }

    // Already a song: YouTube Music lists it under songs.
    if (results.any((s) => s.id == t.id)) {
      _remember(t.id, '');
      return t;
    }

    final match = bestMatch(t, results);
    if (match == null) {
      _remember(t.id, '');
      return t;
    }
    _remember(t.id, match.id);
    AppLogger.log(
      '[SongVersion] "${t.title}" (${t.id}) → song "${match.title}" (${match.id})',
      name: 'SongVersionResolver',
    );
    return _swap(t, match);
  }

  Track _swap(Track video, Track song) => song.copyWith(
        author: (song.author?.isNotEmpty ?? false) ? song.author : video.author,
        thumbnailUrl: (song.rawThumbnailUrl?.isNotEmpty ?? false) ? song.rawThumbnailUrl : video.rawThumbnailUrl,
        genre: video.genre,
        bpm: null,
        country: video.country,
        source: TrackSource.youtube_music,
      );

  /// The search result that is the same song as [video], or null.
  static Track? bestMatch(Track video, List<Track> songs) {
    final wanted = _key(cleanTitle(video.title, video.author));
    if (wanted.length < 2) return null;
    final videoArtist = _key(video.author ?? '');
    final rawTitle = video.title.toLowerCase();

    for (final song in songs.take(6)) {
      final got = _key(cleanTitle(song.title, song.author));
      final titleOk = got == wanted ||
          (got.length >= 4 && wanted.length >= 4 && (got.startsWith(wanted) || wanted.startsWith(got)));
      if (!titleOk) continue;

      final songArtist = _key(song.author ?? '');
      final artistOk = videoArtist.isEmpty ||
          songArtist.isEmpty ||
          songArtist.contains(videoArtist) ||
          videoArtist.contains(songArtist) ||
          _key(rawTitle).contains(songArtist);
      if (!artistOk) continue;

      // Don't trade the original for a remix, live take or edit.
      if (_variantWords.hasMatch(song.title) && !_variantWords.hasMatch(video.title)) continue;

      final a = video.duration?.inSeconds;
      final b = song.duration?.inSeconds;
      if (a != null && b != null && a > 0 && b > 0) {
        if (b < 45) continue;
        final slack = a * 0.4 < 90 ? 90 : a * 0.4;
        if ((a - b).abs() > slack) continue;
      }
      return song;
    }
    return null;
  }

  static final RegExp _variantWords = RegExp(
    r'\b(remix|live|acoustic|sped\s*up|slowed|instrumental|karaoke|cover|reverb|nightcore|8d|edit)\b',
    caseSensitive: false,
  );

  /// The song name inside a video title: no "Artist - " prefix, bracketed
  /// tags or featured artists.
  static String cleanTitle(String title, String? author) {
    var s = title;
    s = s.replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]|\{[^}]*\}'), ' ');
    final dash = RegExp(r'\s[-–—|]\s').firstMatch(s);
    if (dash != null) {
      final left = s.substring(0, dash.start).trim();
      final right = s.substring(dash.end).trim();
      final a = _key(author ?? '');
      final l = _key(left);
      // "Artist - Song": keep the song side.
      if (a.isNotEmpty && (l.contains(a) || a.contains(l))) {
        s = right;
      } else if (a.isNotEmpty && _key(right).contains(a)) {
        s = left;
      } else {
        s = right.isNotEmpty ? right : left;
      }
    }
    s = s.replaceAll(RegExp(r'\b(feat|ft|featuring)\.?\s.*$', caseSensitive: false), ' ');
    s = s.replaceAll(_videoWords, ' ');
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _key(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9À-￿]'), '');

  void _remember(String videoId, String songId) {
    _known[videoId] = songId;
    if (_known.length > _maxRemembered) {
      _known.remove(_known.keys.first);
    }
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 3), _save);
  }

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null) return;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      map.forEach((k, v) => _known.putIfAbsent(k, () => v as String));
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey, jsonEncode(_known));
    } catch (_) {}
  }
}

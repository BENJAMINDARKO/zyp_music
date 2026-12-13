import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../data/datasources/remote/youtube_remote_datasource.dart';
import '../../domain/entities/video.dart';
import '../utils/app_logger.dart';
import '../utils/few_at_once.dart';
import '../utils/normalise.dart';
import 'artist_pages.dart';
import 'dj_rules.dart';

/// Reads the playlists of the catalogue and keeps them on the phone, so a
/// mood or genre page doesn't fetch the same list again every time.
class SongLists {
  SongLists(
    this._source, {
    required this.isAfrican,
    Future<File> Function()? file,
    Future<String> Function(Uri)? fetch,
  })  : _file = file ?? _defaultFile,
        _fetch = fetch ?? _get;

  final YoutubeRemoteDataSource _source;

  /// Whether a name is a known African artist. Listeners' playlists also hold
  /// artists from elsewhere, and videos under their uploader's name.
  final Future<bool> Function(String name) isAfrican;
  final Future<File> Function() _file;
  final Future<String> Function(Uri) _fetch;

  static const keepFor = Duration(days: 2);

  /// Listeners' playlists change slowly and take many requests to compare.
  static const keepSearchFor = Duration(days: 10);
  static const _listsPerSearch = 8;
  static const _maxLists = 120;
  static const _maxMatches = 3000;

  final _few = FewAtOnce(6);
  final _lists = <String, ({DateTime at, List<Track> songs})>{};

  /// Apple Music's songs on YouTube Music, by [keyOf]. Null when not there.
  final _matches = <String, Track?>{};
  final _artistIds = <String, String>{};
  final _loading = <String, Future<List<Track>>>{};
  final _matching = <String, Future<Track?>>{};
  Future<void>? _restored;
  Timer? _saveSoon;

  static Future<File> _defaultFile() async =>
      File('${(await getApplicationSupportDirectory()).path}/song_lists.json');

  static Future<String> _get(Uri uri) async {
    final answer = await http.get(uri);
    if (answer.statusCode != 200) {
      throw HttpException('${answer.statusCode}', uri: uri);
    }
    return utf8.decode(answer.bodyBytes);
  }

  /// The same song from either service has the same key.
  static String keyOf(Track t) {
    final [title, _] = AnchoredDj.songKey(t).split('|');
    return '${artistKey(title)}|${artistKey(leadArtist(t.author))}';
  }

  /// The songs of list [id] in its own order, or none if it can't be read.
  /// Songs from Apple Music have no id: [match] finds them.
  Future<List<Track>> read(String id) =>
      _loading[id] ??= _read(id).whenComplete(() {
        _loading.remove(id);
      });

  Future<List<Track>> _read(String id) async {
    await _restore();
    final saved = _lists[id];
    final search = id.startsWith('search:');
    if (saved != null &&
        DateTime.now().difference(saved.at) <
            (search ? keepSearchFor : keepFor)) {
      return saved.songs;
    }
    try {
      final songs = search
          ? await _agreedOn(id)
          : id.startsWith('pl.')
              ? await _few(() => _apple(id))
              : await _youTube(id);
      if (songs.isEmpty) return saved?.songs ?? const [];
      _lists[id] = (at: DateTime.now(), songs: songs);
      _save();
      return songs;
    } catch (e) {
      AppLogger.log('Could not read playlist $id: $e', name: 'SongLists');
      return saved?.songs ?? const [];
    }
  }

  Future<List<Track>> _youTube(String id) async {
    final read = await _few(() => _source.playlistSongs(id));
    for (final (:song, :artistId) in read) {
      if (artistId != null) _artistIds[artistKey(song.author)] = artistId;
    }
    return [for (final r in read) _tidy(r.song)];
  }

  /// YouTube Music's id for an artist seen in a playlist.
  String? artistId(String name) => _artistIds[artistKey(name)];

  static final _label = RegExp(
      r'\s*[(\[][^)\]]*\b(?:official|video|visuali[sz]er|lyrics?|audio|4k|hd)\b[^)\]]*[)\]]',
      caseSensitive: false);

  static final _tail = RegExp(
      r'(?:\s*#\S+|\s+official\s+(?:music\s+)?(?:video|audio))+$',
      caseSensitive: false);

  /// "Young Jonn - Cash Flow (Official Video)" by Young Jonn is "Cash Flow".
  static Track _tidy(Track t) {
    var title = t.title.replaceAll(_label, '').replaceAll(_tail, '').trim();
    final dash = RegExp(r'\s+[-–—]\s+').firstMatch(title);
    if (dash != null &&
        artistKey(leadArtist(title.substring(0, dash.start))) ==
            artistKey(leadArtist(t.author))) {
      title = title.substring(dash.end).trim();
    }
    return title.isEmpty || title == t.title ? t : t.copyWith(title: title);
  }

  // --- Apple Music ---

  Future<List<Track>> _apple(String id) async => compute(
      applePlaylist,
      await _fetch(Uri.https('music.apple.com', '/gh/playlist/x/$id')));

  /// The songs in the page of an Apple Music playlist.
  @visibleForTesting
  static List<Track> applePlaylist(String page) {
    final data = RegExp(
            r'<script[^>]*id="serialized-server-data"[^>]*>(.*?)</script>',
            dotAll: true)
        .firstMatch(page)?[1];
    if (data == null) return const [];
    final songs = <Track>[];
    void walk(Object? x) {
      if (x is List) return x.forEach(walk);
      if (x is! Map) return;
      if (x case {
        'id': final String id,
        'title': final String title,
        'artistName': final String artist,
      } when id.startsWith('track-lockup')) {
        final length = x['duration'];
        songs.add(Track(
          id: '',
          title: title,
          author: artist,
          duration: length is num ? Duration(milliseconds: length.round()) : null,
        ));
        return;
      }
      x.values.forEach(walk);
    }

    walk(jsonDecode(data));
    return songs;
  }

  /// Whether [match] can answer for [song] without asking YouTube Music.
  bool isMatched(Track song) => _matches.containsKey(keyOf(song));

  /// [song] as it is on YouTube Music, or null when it isn't there.
  Future<Track?> match(Track song) async {
    if (song.id.isNotEmpty) return song;
    await _restore();
    final key = keyOf(song);
    if (_matches.containsKey(key)) return _matches[key];
    return _matching[key] ??= () async {
      try {
        final found = await _few(() =>
            _source.searchTracks('${song.title} ${leadArtist(song.author)}'));
        _matches[key] = found
            .map((t) => t.toEntity())
            .where((t) => isSame(song, t))
            .firstOrNull;
        _save();
        return _matches[key];
      } catch (e) {
        AppLogger.log('Could not look up ${song.title}: $e', name: 'SongLists');
        return null;
      }
    }()
        .whenComplete(() {
      _matching.remove(key);
    });
  }

  /// The same recording: title, artist, kind (live, remix, …) and length.
  @visibleForTesting
  static bool isSame(Track wanted, Track found) {
    if (keyOf(wanted).split('|').first != keyOf(found).split('|').first) {
      return false;
    }
    Set<String> names(Track t) =>
        AnchoredDj.credits(t.author).map(artistKey).toSet();
    if (names(wanted).intersection(names(found)).isEmpty) return false;
    if (!setEquals(AnchoredDj.junkTags(wanted.title),
        AnchoredDj.junkTags(found.title))) {
      return false;
    }
    final a = wanted.duration, b = found.duration;
    return a == null || b == null || (a - b).inSeconds.abs() <= 15;
  }

  // --- listeners' playlists ---

  /// The songs that at least two listeners' playlists have. A search also
  /// returns general mixes, so the playlist's name has to fit too.
  Future<List<Track>> _agreedOn(String id) async {
    final [_, words, terms] = id.split(':');
    final searches = terms.split('|');
    final named = words.split(',');
    final found = await Future.wait([
      for (final s in searches) _few(() => _source.searchPlaylists(s)),
    ]);
    final ids = {
      for (final f in found)
        ...f
            .where((p) => named.any(p.title.toLowerCase().contains))
            .take(_listsPerSearch)
            .map((p) => p.id),
    };
    final lists = await Future.wait(ids.map((id) async {
      try {
        return await _youTube(id);
      } catch (_) {
        return const <Track>[]; // Someone's private or deleted playlist.
      }
    }));
    final count = <String, int>{};
    final song = <String, Track>{};
    for (final list in lists) {
      final here = <String>{};
      for (final t in list) {
        final seconds = t.duration?.inSeconds ?? 0;
        // Mixes and whole services are passed around as one video.
        if (seconds < 90 || seconds > 8 * 60) continue;
        final key = keyOf(t);
        if (key.startsWith('|') || !here.add(key)) continue;
        count.update(key, (n) => n + 1, ifAbsent: () => 1);
        song.putIfAbsent(key, () => t);
      }
    }
    final agreed = [
      for (final e in count.entries)
        if (e.value > 1 && await isAfrican(leadArtist(song[e.key]!.author))) e.key,
    ]..sort((a, b) => count[b]!.compareTo(count[a]!));
    return [for (final key in agreed) song[key]!];
  }

  // --- saved on the phone ---

  Future<void> _restore() => _restored ??= () async {
        try {
          final file = await _file();
          if (!await file.exists()) return;
          final json = jsonDecode(await file.readAsString()) as Map;
          for (final e in (json['lists'] as Map).entries) {
            _lists[e.key as String] = (
              at: DateTime.fromMillisecondsSinceEpoch(e.value['at'] as int),
              songs: [for (final t in e.value['songs'] as List) trackFromJson(t)],
            );
          }
          _artistIds.addAll((json['artists'] as Map).cast());
          for (final e in (json['matches'] as Map).entries) {
            _matches[e.key as String] =
                e.value == null ? null : trackFromJson(e.value);
          }
        } catch (e) {
          AppLogger.log('Saved playlists unreadable: $e', name: 'SongLists');
        }
      }();

  void _save() {
    _saveSoon?.cancel();
    _saveSoon = Timer(const Duration(seconds: 2), save);
  }

  Future<void> save() async {
    _saveSoon?.cancel();
    final newest = _lists.entries.toList()
      ..sort((a, b) => b.value.at.compareTo(a.value.at));
    final found = _matches.entries.toList();
    try {
      await (await _file()).writeAsString(jsonEncode({
        'lists': {
          for (final e in newest.take(_maxLists))
            e.key: {
              'at': e.value.at.millisecondsSinceEpoch,
              'songs': [for (final t in e.value.songs) trackToJson(t)],
            },
        },
        'artists': _artistIds,
        'matches': {
          for (final e in found.skip(
              found.length > _maxMatches ? found.length - _maxMatches : 0))
            e.key: e.value == null ? null : trackToJson(e.value!),
        },
      }));
    } catch (e) {
      AppLogger.log('Could not save playlists: $e', name: 'SongLists');
    }
  }
}

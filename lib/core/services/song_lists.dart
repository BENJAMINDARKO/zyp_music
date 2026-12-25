import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../data/datasources/remote/youtube_remote_datasource.dart';
import '../../domain/entities/album.dart';
import '../../domain/entities/playlist.dart';
import '../../domain/entities/video.dart';
import '../utils/app_logger.dart';
import '../utils/few_at_once.dart';
import '../utils/normalise.dart';
import '../utils/thumbnail_url.dart';
import 'artist_pages.dart';
import 'dj_rules.dart';

/// A playlist of Apple Music or Deezer, as read from there.
typedef ListPage = ({Playlist? card, List<Track> songs});

/// An album or playlist on one of Apple Music's charts.
typedef Charting = ({
  String id,
  String name,
  String artist,
  String? picture,
  List<String> genres,
});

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
  static const _maxMatches = 4000;

  final _few = FewAtOnce(6);

  /// Searches wait their turn at the SearchGate, so these take longer.
  final _searches = FewAtOnce(6, timeout: const Duration(seconds: 80));
  final _lists = <String, ({DateTime at, List<Track> songs})>{};

  /// Other services' songs on YouTube Music, by [keyOf]. Null when not there.
  final _matches = <String, Track?>{};

  /// When a song wasn't there. It may be uploaded later, so it is looked for
  /// again after [_keepMissFor].
  final _missedAt = <String, DateTime>{};
  static const _keepMissFor = Duration(days: 7);

  bool _knows(String key) {
    if (!_matches.containsKey(key)) return false;
    if (_matches[key] != null) return true;
    final at = _missedAt[key];
    return at != null && DateTime.now().difference(at) < _keepMissFor;
  }
  final _artistIds = <String, String>{};
  final _loading = <String, Future<List<Track>>>{};
  final _matching = <String, Future<Track?>>{};
  Future<void>? _restored;
  Timer? _saveSoon;

  static Future<File> _defaultFile() async =>
      File('${(await getApplicationSupportDirectory()).path}/song_lists.json');

  /// Apple's charts drop about one request in three, so this asks again.
  static Future<String> _get(Uri uri) async {
    for (var attempt = 1;; attempt++) {
      try {
        final answer = await http.get(uri).timeout(const Duration(seconds: 6));
        if (answer.statusCode == 200) return utf8.decode(answer.bodyBytes);
        throw HttpException('${answer.statusCode}', uri: uri);
      } on SocketException {
        rethrow; // Offline.
      } catch (_) {
        if (attempt == 5) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 200 * attempt));
      }
    }
  }

  /// Whether list [id] is from Apple Music or Deezer. Its songs have to be
  /// found on YouTube Music before they can be played.
  static bool isElsewhere(String id) =>
      id.startsWith('pl.') || id.startsWith('dz:');

  /// The same song from either service has the same key.
  static String keyOf(Track t) {
    final [title, _] = AnchoredDj.songKey(t).split('|');
    return '${artistKey(title)}|${artistKey(leadArtist(t.author))}';
  }

  /// The songs of list [id] in its own order, or none if it can't be read.
  /// Songs from Apple Music and Deezer have no id: [match] finds them.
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
      final List<Track> songs;
      if (isElsewhere(id)) {
        final page = await _few(() => _elsewhere(id));
        songs = page.songs;
        if (page.card case final card?) {
          _cards[id] = (at: DateTime.now(), list: card);
        }
      } else {
        songs = search ? await _agreedOn(id) : await _youTube(id);
      }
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

  // --- names and covers ---

  static const _keepCardFor = Duration(days: 30);
  final _cards = <String, ({DateTime at, Playlist list})>{};

  /// The name and cover of playlist [id], without its songs, or null when it
  /// can't be read.
  Future<Playlist?> card(String id) async {
    await _restore();
    final saved = _cards[id];
    if (saved != null && DateTime.now().difference(saved.at) < _keepCardFor) {
      return saved.list;
    }
    if (isElsewhere(id)) {
      // They come with the songs.
      if (saved == null) _lists.remove(id);
      await read(id);
      return _cards[id]?.list;
    }
    try {
      final p = await _few(() => _source.getPlaylistFull(id));
      if (p.name.isEmpty) return saved?.list;
      final list = Playlist(
        id: id,
        title: p.name,
        author: 'YouTube Music',
        thumbnailUrl: rewriteThumbnailSize(p.thumbnails.lastOrNull?.url),
      );
      _cards[id] = (at: DateTime.now(), list: list);
      _save();
      return list;
    } catch (e) {
      AppLogger.log('No name for playlist $id: $e', name: 'SongLists');
      return saved?.list;
    }
  }

  /// Listeners' playlists with [label] in their name, for a genre YouTube Music
  /// has none of its own for.
  Future<List<Playlist>> named(String label) async {
    try {
      final found = await _searches(() => _source.searchPlaylists(label));
      return [
        for (final p in found)
          if (p.title.toLowerCase().contains(label.toLowerCase())) p.toEntity(),
      ];
    } catch (e) {
      AppLogger.log('No playlists named $label: $e', name: 'SongLists');
      return const [];
    }
  }

  // --- Apple Music and Deezer ---

  Future<ListPage> _elsewhere(String id) async => id.startsWith('dz:')
      ? deezerPlaylist(
          id, await _fetch(Uri.https('api.deezer.com', '/playlist/${id.substring(3)}')))
      : await compute(
          _appleOf,
          (
            id: id,
            page: await _fetch(Uri.https('music.apple.com', '/gh/playlist/x/$id')),
          ));

  static ListPage _appleOf(({String id, String page}) a) =>
      applePlaylist(a.id, a.page);

  /// What Deezer says about a playlist. It reports errors in a good answer.
  @visibleForTesting
  static ListPage deezerPlaylist(String id, String answer) {
    final json = jsonDecode(answer);
    if (json is! Map || json['error'] != null) {
      throw FormatException('${json is Map ? json['error'] : json}');
    }
    return (
      card: Playlist(
        id: id,
        title: '${json['title']}',
        author: 'Deezer',
        thumbnailUrl: json['picture_big'] as String?,
      ),
      songs: [
        for (final t in json['tracks']?['data'] as List? ?? const [])
          if (t case {
            'title': final String title,
            'artist': {'name': final String artist},
          })
            Track(
              id: '',
              title: title,
              author: artist,
              duration: t['duration'] is int
                  ? Duration(seconds: t['duration'] as int)
                  : null,
            ),
      ],
    );
  }

  /// The name, cover and songs in the page of an Apple Music playlist.
  @visibleForTesting
  static ListPage applePlaylist(String id, String page) {
    final data = RegExp(
            r'<script[^>]*id="serialized-server-data"[^>]*>(.*?)</script>',
            dotAll: true)
        .firstMatch(page)?[1];
    if (data == null) return (card: null, songs: const []);
    Playlist? card;
    final songs = <Track>[];
    void walk(Object? x) {
      if (x is List) return x.forEach(walk);
      if (x is! Map) return;
      if (x case {
        'id': final String header,
        'title': final String title,
      } when header.startsWith('playlist-detail-header')) {
        final picture = switch (x['artwork']) {
          {'dictionary': {'url': final String url}} => url,
          _ => null,
        };
        card = Playlist(
          id: id,
          title: title,
          author: 'Apple Music',
          thumbnailUrl: picture
              ?.replaceFirst('{w}x{h}', '600x600')
              .replaceFirst('{f}', 'jpg'),
        );
        return;
      }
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
    return (card: card, songs: songs);
  }

  /// Playlist [id] of Apple Music or Deezer with its songs as they are on
  /// YouTube Music. Finding them takes a while the first time, so [soFar] gets
  /// the playlist with the songs found until then, in order. Not [whole] when
  /// some could not be looked up.
  Future<({Playlist list, bool whole})> open(String id,
      {void Function(Playlist)? soFar}) async {
    final songs = await read(id);
    final about = await card(id);
    if (songs.isEmpty || about == null) {
      throw Exception('This playlist could not be read');
    }
    final tracks = <Track>[];
    Playlist list() => Playlist(
          id: id,
          title: about.title,
          author: about.author,
          thumbnailUrl: about.thumbnailUrl,
          videoCount: tracks.length,
          tracks: [...tracks],
        );
    final ids = <String>{};
    final matching = songs.map(match).toList();
    for (final (i, m) in matching.indexed) {
      if (await m case final t? when ids.add(t.id)) tracks.add(t);
      if (i % 12 == 11 && tracks.isNotEmpty) soFar?.call(list());
    }
    if (tracks.isEmpty) throw Exception('None of its songs could be found');
    return (
      list: list(),
      whole: songs.every((t) => t.id.isNotEmpty || isMatched(t)),
    );
  }

  // --- Apple Music's charts ---

  static const _keepChartFor = Duration(days: 1);
  final _charts = <String, ({DateTime at, List<Charting> entries})>{};
  final _charting = <String, Future<List<Charting>>>{};

  /// The most played [kind], `albums` or `playlists`, on Apple Music in
  /// [country].
  Future<List<Charting>> chart(String kind, String country) {
    final id = '${country.toLowerCase()}/$kind';
    return _charting[id] ??= () async {
      await _restore();
      final saved = _charts[id];
      if (saved != null && DateTime.now().difference(saved.at) < _keepChartFor) {
        return saved.entries;
      }
      try {
        final answer = await _few(() => _fetch(Uri.https(
            'rss.marketingtools.apple.com',
            '/api/v2/${country.toLowerCase()}/music/most-played/50/$kind.json')));
        final entries = <Charting>[
          for (final x in jsonDecode(answer)['feed']['results'] as List)
            (
              id: x['id'] as String,
              name: x['name'] as String,
              artist: x['artistName'] as String? ?? '',
              picture: (x['artworkUrl100'] as String?)
                  ?.replaceFirst('100x100', '600x600'),
              genres: [
                for (final g in x['genres'] as List? ?? const [])
                  ...'${g['name']}'.split('/'),
              ],
            ),
        ];
        if (entries.isEmpty) return saved?.entries ?? const <Charting>[];
        _charts[id] = (at: DateTime.now(), entries: entries);
        _save();
        return entries;
      } catch (e) {
        AppLogger.log('Could not read the chart $id: $e', name: 'SongLists');
        return saved?.entries ?? const <Charting>[];
      }
    }()
        .whenComplete(() {
      _charting.remove(id);
    });
  }

  final _albums = <String, Album?>{};
  static const _maxAlbums = 500;

  static String _albumTitle(String title) => artistKey(title.replaceAll(
      RegExp(r'\s+-\s+(?:EP|Single)$', caseSensitive: false), ''));

  /// A charting album as it is on YouTube Music, or null when it isn't there.
  Future<Album?> matchAlbum(Charting album) async {
    await _restore();
    final title = _albumTitle(album.name);
    final key = '$title|${artistKey(leadArtist(album.artist))}';
    if (_albums.containsKey(key)) return _albums[key];
    try {
      Set<String> names(String? by) =>
          AnchoredDj.credits(by).map(artistKey).toSet();
      final found = await _searches(
          () => _source.searchAlbums('${album.name} ${leadArtist(album.artist)}'));
      _albums[key] = found
          .where((a) =>
              _albumTitle(a.title) == title &&
              names(a.artistName).intersection(names(album.artist)).isNotEmpty)
          .firstOrNull;
      _save();
      return _albums[key];
    } catch (e) {
      AppLogger.log('Could not look up ${album.name}: $e', name: 'SongLists');
      return null;
    }
  }

  /// Whether [match] can answer for [song] without asking YouTube Music.
  bool isMatched(Track song) => _knows(keyOf(song));

  /// [song] as it is on YouTube Music, or null when it isn't there.
  Future<Track?> match(Track song) async {
    if (song.id.isNotEmpty) return song;
    await _restore();
    final key = keyOf(song);
    if (_knows(key)) return _matches[key];
    return _matching[key] ??= () async {
      try {
        final found = await _searches(() =>
            _source.searchTracks('${song.title} ${leadArtist(song.author)}'));
        _matches[key] = found
            .map((t) => t.toEntity())
            .where((t) => isSame(song, t))
            .firstOrNull;
        if (_matches[key] == null) _missedAt[key] = DateTime.now();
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
      for (final s in searches) _searches(() => _source.searchPlaylists(s)),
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
          for (final e in (json['cards'] as Map? ?? const {}).entries) {
            _cards[e.key as String] = (
              at: DateTime.fromMillisecondsSinceEpoch(e.value['at'] as int),
              list: playlistFromJson(e.value),
            );
          }
          for (final e in (json['charts'] as Map? ?? const {}).entries) {
            _charts[e.key as String] = (
              at: DateTime.fromMillisecondsSinceEpoch(e.value['at'] as int),
              entries: [
                for (final x in e.value['entries'] as List)
                  (
                    id: x['id'] as String,
                    name: x['name'] as String,
                    artist: x['artist'] as String,
                    picture: x['picture'] as String?,
                    genres: (x['genres'] as List).cast<String>(),
                  ),
              ],
            );
          }
          for (final e in (json['albums'] as Map? ?? const {}).entries) {
            _albums[e.key as String] =
                e.value == null ? null : albumFromJson(e.value);
          }
          _artistIds.addAll((json['artists'] as Map).cast());
          for (final e in (json['matches'] as Map).entries) {
            _matches[e.key as String] =
                e.value == null ? null : trackFromJson(e.value);
          }
          // Those saved before their time was kept count from now.
          final misses = json['misses'] as Map? ?? const {};
          for (final e in _matches.entries) {
            if (e.value != null) continue;
            final at = misses[e.key];
            _missedAt[e.key] = at is int
                ? DateTime.fromMillisecondsSinceEpoch(at)
                : DateTime.now();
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
        'cards': {
          for (final e in _cards.entries)
            e.key: {
              'at': e.value.at.millisecondsSinceEpoch,
              ...playlistToJson(e.value.list),
            },
        },
        'charts': {
          for (final e in _charts.entries)
            e.key: {
              'at': e.value.at.millisecondsSinceEpoch,
              'entries': [
                for (final x in e.value.entries)
                  {
                    'id': x.id,
                    'name': x.name,
                    'artist': x.artist,
                    'picture': x.picture,
                    'genres': x.genres,
                  },
              ],
            },
        },
        'albums': {
          for (final e in _albums.entries.skip(max(0, _albums.length - _maxAlbums)))
            e.key: e.value == null ? null : albumToJson(e.value!),
        },
        'artists': _artistIds,
        'matches': {
          for (final e in found.skip(
              found.length > _maxMatches ? found.length - _maxMatches : 0))
            e.key: e.value == null ? null : trackToJson(e.value!),
        },
        'misses': {
          for (final e in _missedAt.entries)
            if (_matches.containsKey(e.key) && _matches[e.key] == null)
              e.key: e.value.millisecondsSinceEpoch,
        },
      }));
    } catch (e) {
      AppLogger.log('Could not save playlists: $e', name: 'SongLists');
    }
  }
}

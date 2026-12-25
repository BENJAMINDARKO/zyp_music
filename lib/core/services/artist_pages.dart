import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

import '../../data/datasources/remote/youtube_remote_datasource.dart';
import '../../domain/entities/album.dart';
import '../../domain/entities/artist.dart';
import '../../domain/entities/playlist.dart';
import '../../domain/entities/video.dart';
import '../utils/app_logger.dart';
import '../utils/few_at_once.dart';
import '../utils/normalise.dart';

Map<String, dynamic> trackToJson(Track t) => {
      'id': t.id,
      'title': t.title,
      'author': t.author,
      'picture': t.thumbnailUrl,
      'seconds': t.duration?.inSeconds,
      'album': t.album,
      'albumId': t.albumId,
    };

Track trackFromJson(dynamic j) => Track(
      id: j['id'] as String,
      title: j['title'] as String,
      author: j['author'] as String?,
      thumbnailUrl: j['picture'] as String?,
      duration:
          j['seconds'] == null ? null : Duration(seconds: j['seconds'] as int),
      album: j['album'] as String?,
      albumId: j['albumId'] as String?,
    );

Map<String, dynamic> playlistToJson(Playlist p) => {
      'id': p.id,
      'title': p.title,
      'author': p.author,
      'picture': p.thumbnailUrl,
    };

Playlist playlistFromJson(dynamic j) => Playlist(
      id: j['id'] as String,
      title: j['title'] as String,
      author: j['author'] as String?,
      thumbnailUrl: j['picture'] as String?,
    );

Map<String, dynamic> albumToJson(Album a) => {
      'id': a.id,
      'title': a.title,
      'artist': a.artistName,
      'year': a.year,
      'picture': a.thumbnailUrl,
    };

Album albumFromJson(dynamic j) => Album(
      id: j['id'] as String,
      title: j['title'] as String,
      artistName: j['artist'] as String?,
      year: j['year'] as String?,
      thumbnailUrl: j['picture'] as String?,
    );

/// What an artist's YouTube Music page offers Home and the Music page.
class ArtistPage {
  final String id;
  final String name;
  final String? picture;
  final List<Track> songs;

  /// Both newest first, as YouTube Music lists them.
  final List<Album> albums;
  final List<Album> singles;

  /// Both null until asked for: they take a request of their own.
  List<String>? similar;

  /// Those Deezer relates to this artist. Null until asked for.
  List<String>? onDeezer;

  /// YouTube Music's playlists that have this artist.
  List<Playlist>? playlists;
  final DateTime readAt;

  ArtistPage({
    required this.id,
    required this.name,
    this.picture,
    this.songs = const [],
    this.albums = const [],
    this.singles = const [],
    this.similar,
    this.onDeezer,
    this.playlists,
    required this.readAt,
  });

  Artist get artist => Artist(id: id, name: name, thumbnailUrl: picture);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'picture': picture,
        'readAt': readAt.millisecondsSinceEpoch,
        'similar': similar,
        'onDeezer': onDeezer,
        'playlists': playlists?.map(playlistToJson).toList(),
        'songs': [
          for (final t in songs) trackToJson(t),
        ],
        'albums': [for (final a in albums) albumToJson(a)],
        'singles': [for (final a in singles) albumToJson(a)],
      };

  factory ArtistPage.fromJson(Map<String, dynamic> j) => ArtistPage(
        id: j['id'] as String,
        name: j['name'] as String,
        picture: j['picture'] as String?,
        readAt: DateTime.fromMillisecondsSinceEpoch(j['readAt'] as int),
        similar: (j['similar'] as List?)?.cast<String>(),
        onDeezer: (j['onDeezer'] as List?)?.cast<String>(),
        playlists: (j['playlists'] as List?)?.map(playlistFromJson).toList(),
        songs: [
          for (final t in j['songs'] as List) trackFromJson(t),
        ],
        albums: [for (final a in j['albums'] as List) albumFromJson(a)],
        singles: [for (final a in j['singles'] as List) albumFromJson(a)],
      );
}

/// Reads artists' pages by name, a few at a time, and keeps them on the phone
/// for [keepFor], so Home and the Music page don't fetch the same artist twice.
class ArtistPages {
  ArtistPages(this._source, {this.deezer, Future<File> Function()? file})
      : _file = file ?? _defaultFile;

  final YoutubeRemoteDataSource _source;

  /// The artists Deezer relates to [name], who sings [song]: two artists can
  /// have the same name. Empty when it doesn't have them.
  final Future<List<String>> Function(String name, String? song)? deezer;
  final Future<File> Function() _file;

  static const keepFor = Duration(days: 2);
  static const _maxSaved = 200;

  final _few = FewAtOnce(6);

  /// Searches wait their turn at the SearchGate, so these take longer.
  final _searches = FewAtOnce(6, timeout: const Duration(seconds: 80));
  final _pages = <String, ArtistPage>{};
  final _loading = <String, Future<ArtistPage?>>{};
  final _found = <String, Future<Artist?>>{};
  Future<void>? _restored;
  Timer? _saveSoon;

  static Future<File> _defaultFile() async => File(
      '${(await getApplicationSupportDirectory()).path}/artist_pages.json');

  /// The artist called [name], or null when YouTube Music has nobody by
  /// exactly that name. Only a search, so quicker than [read].
  Future<Artist?> find(String name) {
    final key = artistKey(name);
    return _found[key] ??= () async {
      try {
        await _restore();
        final saved = _pages[key];
        if (saved != null) return saved.artist;
        final want = key.replaceAll(' ', '');
        return (await _searches(() => _source.searchArtists(name)))
            .where((a) => artistKey(a.name).replaceAll(' ', '') == want)
            .firstOrNull;
      } catch (e) {
        _found.remove(key);
        AppLogger.log('Could not find $name: $e', name: 'ArtistPages');
        return null;
      }
    }();
  }

  Future<ArtistPage?> read(String name, {String? id}) {
    final key = artistKey(name);
    return _loading[key] ??= _read(name, key, id).whenComplete(() {
      _loading.remove(key);
    });
  }

  Future<ArtistPage?> _read(String name, String key, String? id) async {
    await _restore();
    final saved = _pages[key];
    if (saved != null && DateTime.now().difference(saved.readAt) < keepFor) {
      return saved;
    }
    try {
      final artistId = id ?? saved?.id ?? (await find(name))?.id;
      if (artistId == null) return null;
      final a = await _few(() => _source.getArtist(artistId));
      Album album(dynamic x) => Album(
            id: x.albumId as String,
            title: x.name as String,
            artistName: a.name,
            year: x.year?.toString(),
            thumbnailUrl: x.thumbnails.isEmpty
                ? null
                : x.thumbnails.last.url as String,
          );
      final page = ArtistPage(
        id: a.artistId,
        name: a.name,
        picture: a.thumbnails.lastOrNull?.url,
        readAt: DateTime.now(),
        similar: saved?.similar,
        onDeezer: saved?.onDeezer,
        playlists: saved?.playlists,
        songs: [
          for (final s in a.topSongs)
            Track(
              id: s.videoId,
              title: s.name,
              author: s.artist.name,
              thumbnailUrl: s.thumbnails.lastOrNull?.url,
              duration:
                  s.duration == null ? null : Duration(seconds: s.duration!),
              album: s.album?.name,
              albumId: s.album?.albumId,
            ),
        ],
        albums: a.topAlbums.map(album).toList(),
        singles: a.topSingles.map(album).toList(),
      );
      _keep(key, page);
      return page;
    } catch (e) {
      AppLogger.log('Could not read $name: $e', name: 'ArtistPages');
      return saved;
    }
  }

  /// Artists similar to [name]: those that YouTube Music and Deezer agree on,
  /// then one from each in turn.
  Future<List<String>> similarTo(String name, {String? id}) async {
    final page = await _related(name, id);
    final here = page?.similar ?? const [], there = page?.onDeezer ?? const [];
    final both = {
      ...here.map(artistKey),
    }.intersection({...there.map(artistKey)});
    final seen = <String>{};
    return [
      for (final n in [
        ...here.where((n) => both.contains(artistKey(n))),
        for (var i = 0; i < max(here.length, there.length); i++) ...[
          if (i < here.length) here[i],
          if (i < there.length) there[i],
        ],
      ])
        if (seen.add(artistKey(n))) n,
    ];
  }

  /// YouTube Music's own playlists that [name] is on.
  Future<List<Playlist>> playlistsWith(String name, {String? id}) async =>
      (await _related(name, id))?.playlists ?? const [];

  final _relating = <String, Future<ArtistPage?>>{};

  /// [name]'s page with what it leads to filled in.
  Future<ArtistPage?> _related(String name, String? id) {
    final key = artistKey(name);
    return _relating[key] ??= () async {
      final page = await read(name, id: id);
      if (page == null) return null;
      await Future.wait([
        if (page.similar == null || page.playlists == null)
          () async {
            try {
              final found = await _few(() => _source.relatedTo(page.id));
              page.similar = found.artists;
              page.playlists = found.playlists;
              _keep(key, page);
            } catch (e) {
              AppLogger.log('Nothing related to $name: $e',
                  name: 'ArtistPages');
            }
          }(),
        if (page.onDeezer == null && deezer != null)
          () async {
            try {
              page.onDeezer = await _few(
                  () => deezer!(page.name, page.songs.firstOrNull?.title));
              _keep(key, page);
            } catch (e) {
              AppLogger.log('Deezer has nothing for $name: $e',
                  name: 'ArtistPages');
            }
          }(),
      ]);
      return page;
    }()
        .whenComplete(() {
      _relating.remove(key);
    });
  }

  // --- saved on the phone ---

  Future<void> _restore() => _restored ??= () async {
        try {
          final file = await _file();
          if (!await file.exists()) return;
          final json = jsonDecode(await file.readAsString()) as Map;
          for (final e in json.entries) {
            _pages[e.key as String] =
                ArtistPage.fromJson(e.value as Map<String, dynamic>);
          }
        } catch (e) {
          AppLogger.log('Saved artist pages unreadable: $e',
              name: 'ArtistPages');
        }
      }();

  void _keep(String key, ArtistPage page) {
    _pages[key] = page;
    _saveSoon?.cancel();
    _saveSoon = Timer(const Duration(seconds: 2), save);
  }

  Future<void> save() async {
    _saveSoon?.cancel();
    final newest = _pages.entries.toList()
      ..sort((a, b) => b.value.readAt.compareTo(a.value.readAt));
    try {
      await (await _file()).writeAsString(jsonEncode({
        for (final e in newest.take(_maxSaved)) e.key: e.value.toJson(),
      }));
    } catch (e) {
      AppLogger.log('Could not save artist pages: $e', name: 'ArtistPages');
    }
  }
}

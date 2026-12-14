import 'dart:convert';
import 'dart:io';

import 'package:dart_ytmusic_api/types.dart' as ytm;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:zyp_music/core/services/artist_pages.dart';
import 'package:zyp_music/core/services/genre_families.dart';
import 'package:zyp_music/core/services/song_list_catalogue.dart';
import 'package:zyp_music/core/services/song_lists.dart';
import 'package:zyp_music/core/utils/normalise.dart';
import 'package:zyp_music/data/datasources/remote/youtube_remote_datasource.dart';
import 'package:zyp_music/data/models/playlist_model.dart';
import 'package:zyp_music/data/models/video_model.dart';
import 'package:zyp_music/domain/entities/album.dart';
import 'package:zyp_music/domain/entities/artist.dart';
import 'package:zyp_music/domain/entities/playlist.dart';
import 'package:zyp_music/domain/entities/video.dart';
import 'package:zyp_music/presentation/providers/charts_provider.dart';
import 'package:zyp_music/presentation/providers/discovery_provider.dart';
import 'package:zyp_music/presentation/providers/playlist_provider.dart';
import 'package:zyp_music/presentation/providers/settings_provider.dart';
import 'package:zyp_music/ui/screens/walkthrough_screen.dart';

/// YouTube Music with a page for every name, each with five songs, an album
/// and a single from [year].
class _Source implements YoutubeRemoteDataSource {
  int year = 2026;
  bool offline = false;
  Map<String, List<String>> similar = {};
  final read = <String>[];

  void _connect() {
    if (offline) throw const SocketException('offline');
  }

  @override
  Future<List<Artist>> searchArtists(String query) async {
    _connect();
    return [
      Artist(id: 'tribute', name: '$query Tribute Band'),
      Artist(id: query, name: query),
    ];
  }

  @override
  Future<ytm.ArtistFull> getArtist(String id) async {
    _connect();
    read.add(id);
    final who = ytm.ArtistBasic(artistId: id, name: id);
    ytm.AlbumDetailed album(String kind, int year) => ytm.AlbumDetailed(
        type: 'ALBUM',
        albumId: '$id $kind $year',
        playlistId: '',
        name: '$kind by $id',
        artist: who,
        year: year,
        thumbnails: const []);
    return ytm.ArtistFull(
      artistId: id,
      name: id,
      type: 'ARTIST',
      thumbnails: const [],
      topSongs: [
        for (var i = 0; i < 5; i++)
          ytm.SongDetailed(
              type: 'SONG',
              videoId: '$id$i',
              name: '$id song ${'abcde'[i]}',
              artist: who,
              album: null,
              duration: 200,
              thumbnails: const []),
      ],
      topAlbums: [album('Album', year), album('Album', 2019)],
      topSingles: [album('Single', year)],
      topVideos: const [],
      featuredOn: const [],
      similarArtists: const [],
    );
  }

  @override
  Future<List<String>> similarTo(String artistId) async {
    _connect();
    return similar[artistId] ?? const [];
  }

  /// YouTube Music's playlists that an artist is on.
  Map<String, List<String>> featured = {};

  @override
  Future<({List<String> artists, List<Playlist> playlists})> relatedTo(
      String artistId) async {
    _connect();
    return (
      artists: similar[artistId] ?? const <String>[],
      playlists: [
        for (final t in featured[artistId] ?? const <String>[])
          Playlist(id: t, title: t),
      ],
    );
  }

  @override
  Future<ytm.PlaylistFull> getPlaylistFull(String id) async {
    _connect();
    return ytm.PlaylistFull(
        type: 'PLAYLIST',
        playlistId: id,
        name: 'Name of $id',
        artist: ytm.ArtistBasic(artistId: null, name: 'YouTube Music'),
        videoCount: 10,
        thumbnails: const []);
  }

  /// Playlists by id. Any other is empty.
  Map<String, List<Track>> playlists = {};
  Map<String, List<String>> playlistSearch = {};
  List<Track> songs = [];
  final readLists = <String>[];
  final searched = <String>[];
  List<Album> albums = [];

  @override
  Future<List<Album>> searchAlbums(String query) async {
    _connect();
    return albums;
  }

  @override
  Future<List<({Track song, String? artistId})>> playlistSongs(String id) async {
    _connect();
    readLists.add(id);
    return [
      for (final t in playlists[id] ?? const <Track>[])
        (song: t, artistId: t.author),
    ];
  }

  @override
  Future<List<PlaylistModel>> searchPlaylists(String query) async => [
        for (final id in playlistSearch[query] ?? const <String>[])
          PlaylistModel(id: id, title: id, author: '', videoCount: 0),
      ];

  @override
  Future<List<TrackModel>> searchTracks(String query,
      {int page = 1, int limit = 20}) async {
    _connect();
    searched.add(query);
    return [
      for (final (i, t) in songs.indexed)
        TrackModel(
            id: t.id,
            title: t.title,
            author: t.author ?? '',
            durationSeconds: t.duration?.inSeconds,
            index: i),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Track _song(String title, String by, {String? id, int seconds = 200}) => Track(
    id: id ?? '$by $title',
    title: title,
    author: by,
    duration: Duration(seconds: seconds));

/// What Apple Music's page of a playlist holds.
String _applePage(List<Track> songs, {String name = 'A list'}) =>
    '<html><script type="application/json" id="serialized-server-data">'
    '${jsonEncode({
      'data': [
        {
          'sections': [
            {
              'id': 'playlist-detail-header - $name',
              'title': name,
              'artwork': {
                'dictionary': {'url': 'https://a.example/{w}x{h}bb.{f}'},
              },
            },
            {'id': 'album-lockup - 1', 'title': 'An album', 'artistName': 'X'},
            for (final (i, t) in songs.indexed)
              {
                'id': 'track-lockup - $i',
                'title': t.title,
                'artistName': t.author,
                'duration': t.duration!.inMilliseconds,
              },
          ],
        },
      ],
    })}</script></html>';

/// What Deezer answers about a playlist.
String _deezerList(String name, List<Track> songs) => jsonEncode({
      'title': name,
      'picture_big': 'https://d.example/500.jpg',
      'tracks': {
        'data': [
          for (final t in songs)
            {
              'title': t.title,
              'duration': t.duration!.inSeconds,
              'artist': {'name': t.author},
            },
        ],
      },
    });

const _genres = {
  'Asake': ['Nigerian Afrobeats', 'Amapiano'],
  'Tems': ['Afrobeats', 'R&B'],
  'Olivia Dean': ['Soul', 'R&B'],
  'Seyi Vibez': ['Nigerian Afrobeats'],
  'RAYE': ['Pop'],
  'Joe Mettle': ['Contemporary Gospel'],
  'Daddy Lumba': ['Highlife'],
  'Al Green': ['Soul', 'Gospel'],
};

void main() {
  late _Source source;
  late File file;
  var plays = <({String name, int plays})>[];
  var followed = <Artist>[];
  var picked = <String>[];
  var chart = <String>[];
  var apple = <String, List<Track>>{};
  var deezer = <String, List<Track>>{};
  var charts = <String, List<Map<String, Object>>>{};
  var deezerSimilar = <String, List<String>>{};

  setUp(() {
    source = _Source();
    file = File('${Directory.systemTemp.createTempSync('zyp').path}/p.json');
    plays = [];
    followed = [];
    picked = [];
    chart = [];
    apple = {};
    deezer = {};
    charts = {};
    deezerSimilar = {};
  });

  SongLists makeLists() => SongLists(
        source,
        isAfrican: (a) async => _genres.containsKey(a),
        file: () async => File('${file.parent.path}/lists.json'),
        fetch: (uri) async {
          source._connect();
          final id = uri.pathSegments.last;
          if (uri.host.startsWith('rss')) {
            return jsonEncode({
              'feed': {'results': charts[id.split('.').first] ?? const []},
            });
          }
          if (uri.host == 'api.deezer.com') {
            return _deezerList('Deezer $id', deezer[id] ?? const []);
          }
          return _applePage(apple[id] ?? const [], name: 'Apple $id');
        },
      );

  DiscoveryProvider make({void Function()? onNewPicks}) => DiscoveryProvider(
        onNewPicks: onNewPicks,
        pages: ArtistPages(source,
            deezer: (a, song) async => deezerSimilar[a] ?? const [],
            file: () async => file),
        lists: makeLists(),
        plays: () async => plays,
        followed: () => followed,
        pickedGenres: () => picked,
        chartArtists: () => chart,
        region: () => 'GH',
        genresOf: (a) async => _genres[a] ?? const [],
        countryOf: (a) async => const {'KiDi': 'GH', 'arijit singh': 'IN'}[a],
        now: () => DateTime(2026, 12, 12),
      );

  group('genre families', () {
    test('exact genres that belong together make one tab', () {
      expect(
        familiesOf(['Nigerian Afrobeats', 'Afro-Fusion', 'Amapiano', 'Nope'])
            .map((f) => f.id),
        ['afrobeats', 'amapiano'],
      );
    });

    test('no genre is in two', () {
      final all = [for (final f in genreFamilies) ...f.genres];
      expect(all.toSet().length, all.length);
    });

    test('a pick shows at once, and heavy listening still leads', () {
      List<GenreFamily> f(List<String> ids) => ids.map((i) => familyById(i)!).toList();
      final ranked = rankFamilies(listened: [
        (weight: 10, families: f(['afrobeats', 'amapiano'])),
        (weight: 0.5, families: f(['metal'])),
      ], picked: ['gospel']);
      expect(ranked.map((g) => g.id), ['afrobeats', 'gospel', 'amapiano']);
    });
  });

  group('tabs', () {
    test('come from what is played, followed and picked', () async {
      final d = make();
      await d.refreshTaste();
      expect(d.genres, isEmpty);
      expect(d.knowsTaste, isFalse);

      plays = [(name: 'Asake & Olamide', plays: 40)];
      followed = const [Artist(id: 'Olivia Dean', name: 'Olivia Dean')];
      picked = ['gospel'];
      await d.refreshTaste();
      expect(d.genres.first.id, 'afrobeats');
      expect(d.genres.map((g) => g.id), containsAll(['soul', 'gospel']));
    });

    test('each has songs of its own', () async {
      plays = [(name: 'Asake', plays: 40), (name: 'Olivia Dean', plays: 30)];
      source.similar = {'Asake': ['Seyi Vibez', 'RAYE']};
      final d = make();
      await d.load('afrobeats');
      await d.load('soul');

      final afro = d.feedOf('afrobeats')!;
      final soul = d.feedOf('soul')!;
      expect(afro.because, ['Asake']);
      expect(afro.artists.map((a) => a.name),
          allOf(contains('Asake'), contains('Seyi Vibez'), isNot(contains('RAYE'))),
          reason: 'a similar artist of another genre stays out');
      expect(soul.artists.first.name, 'Olivia Dean');
      expect(
          afro.songs.map((s) => s.id).toSet()
              .intersection(soul.songs.map((s) => s.id).toSet()),
          isEmpty);
      for (var i = 1; i < afro.artists.length; i++) {
        expect(afro.songs[i].author, isNot(afro.songs[i - 1].author));
      }
    });

    test('a picked genre nobody was played from has its best known artists, '
        'those from here first', () async {
      picked = ['afrobeats'];
      final d = make();
      await d.load('afrobeats');
      expect(d.feedOf('afrobeats')!.artists.first.name, 'KiDi');
    });
  });

  group('playlists', () {
    Mood mood(String id) => moods.firstWhere((m) => m.id == id);
    String listOf(String id, String? family) => mood(id)
        .lists
        .where((l) => l.family == family)
        .expand((l) => l.ids)
        .firstWhere((i) => i.startsWith('RDCLAK'));

    test('every genre and mood has some, each with a real id and family', () {
      expect(genreLists.keys.toSet(), {for (final f in genreFamilies) f.id});
      expect(moods.map((m) => m.label),
          containsAll(['Heartbreak', 'Workout', 'Praise', 'In the Spirit']));
      for (final l in [
        ...genreLists.values.expand((l) => l),
        ...moods.expand((m) => m.lists),
      ]) {
        if (l.family case final f?) expect(familyById(f), isNotNull, reason: f);
        for (final id in l.ids) {
          expect(id, matches(r'^(RDCLAK5uy_[\w-]{33}|pl\.[0-9a-f]{32}|dz:\d+|search:.+)$'));
        }
      }
    });

    test('a mood has only songs from its playlists', () async {
      plays = [(name: 'Asake', plays: 40)];
      source.playlists = {
        listOf('mood-heartbreak', 'rnb'): [
          _song('So Sick (Official Video)', 'Ne-Yo'),
          _song('Gone', 'Asake'),
          for (var i = 0; i < 4; i++) _song('Tears ${'abcd'[i]}', 'Usher'),
          _song('Sad mix', 'DJ', seconds: 3600),
        ],
      };
      final d = make();
      await d.load('mood-heartbreak');
      final feed = d.feedOf('mood-heartbreak')!;
      expect(feed.songs.map((s) => s.title),
          containsAll(['So Sick', 'Gone']));
      expect(feed.songs.where((s) => s.author == 'Usher').length, 2);
      expect(feed.songs.length, 4, reason: 'not the mix, nor Asake\'s hits');
      expect(feed.artists.map((a) => a.name).toSet(), {'Ne-Yo', 'Asake', 'Usher'});
      expect(feed.albums, isEmpty);
    });

    test('worship playlists count only for gospel artists', () async {
      source.playlistSearch = {
        'ghana worship songs': ['worship one', 'worship two'],
      };
      source.playlists = {
        for (final id in ['worship one', 'worship two'])
          id: [_song('Aben Waha', 'Daddy Lumba'), _song('Bo Noo Ni', 'Joe Mettle')],
      };
      final it = make();
      await it.load('mood-spirit');
      expect(it.feedOf('mood-spirit')!.songs.map((t) => t.title), ['Bo Noo Ni']);
    });

    test('an artist with a side of gospel is not on the Gospel page', () async {
      plays = [(name: 'Al Green', plays: 50), (name: 'Joe Mettle', plays: 1)];
      final it = make();
      await it.load('gospel');
      final feed = it.feedOf('gospel')!;
      expect(feed.because, ['Joe Mettle']);
      expect(feed.songs.map((t) => t.author), isNot(contains('Al Green')));
      await it.load('soul');
      expect(it.feedOf('soul')!.because, ['Al Green']);
    });

    test('Heartbreak is worldwide', () {
      for (final l in mood('mood-heartbreak').lists) {
        expect(africanFamilies, isNot(contains(l.family)));
        expect(l.ids.where((i) => i.startsWith('search:')), isEmpty);
      }
    });

    test('no Indian songs, even from a worldwide playlist', () async {
      source.playlists = {
        listOf('mood-heartbreak', 'pop'): [
          _song('Easy On Me', 'Adele'),
          _song('Sajana', 'Someone & Arijit Singh'),
          _song('\u0926\u093f\u0932', 'Unknown'),
        ],
      };
      final d = make();
      await d.load('mood-heartbreak');
      expect(d.feedOf('mood-heartbreak')!.songs.map((s) => s.title),
          ['Easy On Me']);
    });

    test('a mood offline says so', () async {
      source.offline = true;
      final d = make();
      await d.load('mood-party');
      expect(d.feedOf('mood-party'), isNull);
      expect(d.hasFailed('mood-party'), isTrue);
    });

    test('a genre has songs by their own artists and from both services',
        () async {
      plays = [(name: 'Asake', plays: 40)];
      final ids = genreLists['afrobeats']!.expand((l) => l.ids).toList();
      source.playlists = {
        ids.firstWhere((i) => i.startsWith('RDCLAK')): [
          for (var i = 0; i < 14; i++) _song('Yt', 'Singer $i'),
        ],
      };
      apple = {
        ids.firstWhere((i) => i.startsWith('pl.')): [
          _song('Yt', 'Singer 1'),
          _song('Only Apple (feat. B)', 'Tems & B'),
          _song('Not there', 'Tems'),
        ],
      };
      source.songs = [
        _song('Only Apple (Live)', 'Tems', id: 'live'),
        _song('Only Apple', 'Tems', id: 'long', seconds: 400),
        _song('Only Apple', 'Tems', id: 'right'),
      ];
      final d = make();
      await d.load('afrobeats');
      final songs = d.feedOf('afrobeats')!.songs;
      expect(songs.where((s) => s.author == 'Asake').length, 2);
      expect(songs.take(3).map((s) => s.author), contains('Asake'));
      expect(songs.map((s) => s.id), contains('right'));
      expect(songs.map((s) => s.id),
          isNot(anyOf(contains('live'), contains('long'), contains(''))));
      expect(songs.length, 17);
      expect(source.searched.length, 2, reason: 'YouTube Music had the other');
    });

    test('what is read and looked up is kept on the phone', () async {
      source.playlists = {'RDx': [_song('A', 'Tems')]};
      source.songs = [_song('B', 'Tems', id: 'b')];
      final lists = makeLists();
      await lists.read('RDx');
      await lists.match(_song('B', 'Tems', id: ''));
      await lists.match(_song('C', 'Tems', id: ''));
      await lists.save();
      final later = makeLists();
      expect((await later.read('RDx')).single.title, 'A');
      expect((await later.match(_song('B', 'Tems', id: '')))!.id, 'b');
      expect(await later.match(_song('C', 'Tems', id: '')), isNull);
      expect(source.readLists, ['RDx']);
      expect(source.searched.length, 2);
    });

    test('listeners\' playlists count where two agree on an artist\'s song',
        () async {
      source.playlistSearch = {
        'sad': ['sad one', 'party', 'sad two'],
        'blue': ['sad two', 'so sad'],
      };
      source.playlists = {
        'party': [_song('B', 'Asake')],
        'sad one': [_song('A', 'Tems'), _song('Upload', 'Oma Vibe'), _song('B', 'Asake')],
        'sad two': [
          _song('A (Official Audio)', 'Tems', id: 'other'),
          _song('Upload', 'Oma Vibe'),
          _song('Long', 'Asake', seconds: 3000),
        ],
        'so sad': [_song('C', 'Asake'), _song('Long', 'Asake', seconds: 3000)],
      };
      expect((await makeLists().read('search:sad:sad|blue')).map((t) => t.title), ['A']);
      expect(source.readLists, ['sad one', 'sad two', 'so sad']);
    });
  });

  test('For you has artists like theirs, but none they know', () async {
    plays = [(name: 'Asake', plays: 9), (name: 'Tems', plays: 4)];
    source.similar = {
      'Asake': ['Tems', 'Seyi Vibez'],
      'Tems': ['RAYE', 'Asake'],
    };
    final d = make();
    await d.load(DiscoveryProvider.forYou);
    final feed = d.feedOf(DiscoveryProvider.forYou)!;
    expect(feed.artists.map((a) => a.name).toSet(), {'Seyi Vibez', 'RAYE'});
    expect(feed.because.toSet(), {'Asake', 'Tems'});
  });

  test('artists followed after the first feed change it', () async {
    picked = ['afrobeats'];
    source.similar = {'Olivia Dean': ['RAYE']};
    final d = make();
    d.picksMayHaveChanged();
    final first = d.load(DiscoveryProvider.forYou);
    followed = const [Artist(id: 'Olivia Dean', name: 'Olivia Dean')];
    d.picksMayHaveChanged();
    await first;
    for (var i = 0; i < 100; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
      if (d.feedOf(DiscoveryProvider.forYou)?.because.isNotEmpty ?? false) break;
    }
    final feed = d.feedOf(DiscoveryProvider.forYou)!;
    expect(feed.because, ['Olivia Dean']);
    expect(feed.artists.map((a) => a.name), ['RAYE']);
  });

  group('picks, next to years of listening:', () {
    // Twenty artists played far more than any picked one.
    setUp(() {
      plays = [
        for (var i = 0; i < 20; i++) (name: 'Played ${'abcdefghijklmnopqrst'[i]}', plays: 900 - i),
        (name: 'Asake', plays: 2000),
      ];
      followed = const [Artist(id: 'Olivia Dean', name: 'Olivia Dean')];
    });

    test('the artist is in songs, albums, releases and playlists', () async {
      source.similar = {
        'Olivia Dean': ['RAYE'],
        'Asake': ['Seyi Vibez'],
      };
      source.featured = {
        'Olivia Dean': ['Soul Now', 'Soul Hits 2025', 'Soul Hits 2026'],
      };
      final d = make();
      await d.load(DiscoveryProvider.forYou);
      final feed = d.feedOf(DiscoveryProvider.forYou)!;
      expect(feed.fromPicks.map((t) => t.author).toSet(), {'Olivia Dean'});
      expect(feed.because, contains('Olivia Dean'));
      expect(feed.artists.map((a) => a.name), contains('RAYE'));
      expect([
        for (final p in feed.playlists)
          if (p.author == null) p.title,
      ], ['Soul Now', 'Soul Hits 2026'],
          reason: 'last year\'s list is left out');
      expect(await d.artistsForAlbums(), contains('Olivia Dean'));

      await d.loadReleases();
      expect(d.newReleases.first.album.artistName, 'Olivia Dean');
    });

    test('a new pick shows at once, releases too', () async {
      var told = 0;
      final d = make(onNewPicks: () => told++);
      d.picksMayHaveChanged();
      await d.load(DiscoveryProvider.forYou);
      await d.loadReleases();
      followed = const [
        Artist(id: 'Joe Mettle', name: 'Joe Mettle'),
        Artist(id: 'Olivia Dean', name: 'Olivia Dean'),
      ];
      d.picksMayHaveChanged();
      for (var i = 0; i < 200; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        if (d.newReleases.first.album.artistName == 'Joe Mettle' &&
            !d.isLoading(DiscoveryProvider.forYou)) {
          break;
        }
      }
      expect(d.newReleases.first.album.artistName, 'Joe Mettle');
      expect(
          d.feedOf(DiscoveryProvider.forYou)!.fromPicks.first.author, 'Joe Mettle');
      expect(told, greaterThan(0));
    });

    test('a picked genre keeps its tab, and has playlists', () async {
      picked = ['metal', 'jazz', 'country', 'gospel', 'reggae', 'latin'];
      final d = make();
      await d.refreshTaste();
      expect(d.genres.map((g) => g.id), containsAll([...picked, 'afrobeats']));
      await d.load(DiscoveryProvider.genrePlaylists);
      expect(d.feedOf(DiscoveryProvider.genrePlaylists)!.playlists, isNotEmpty);
      await d.load('metal');
      expect(d.feedOf('metal')!.playlists.first.title, startsWith('Name of RDCLAK'));
    });

    test('the chart starts with them and keeps its order after', () async {
      picked = ['gospel'];
      final chart = [
        _song('One', 'Asake'),
        _song('Two', 'Joe Mettle'),
        _song('Three', 'RAYE'),
        _song('Four', 'Asake & Olivia Dean'),
      ];
      expect((await make().picksFirst(chart)).map((t) => t.title),
          ['Four', 'Two', 'One', 'Three']);
    });
  });

  group('three services', () {
    String idOf(String family, String service) => genreLists[family]!
        .expand((l) => l.ids)
        .firstWhere((i) => i.startsWith(service));

    test('a genre\'s songs come from each of them', () async {
      picked = ['afrobeats'];
      List<Track> by(String service) =>
          [for (var i = 0; i < 20; i++) _song('Tune', '$service $i', id: '')];
      source.playlists = {
        idOf('afrobeats', 'RDCLAK'): [
          for (var i = 0; i < 20; i++) _song('Tune', 'tube $i'),
        ],
      };
      apple = {idOf('afrobeats', 'pl.'): by('apple')};
      deezer = {idOf('afrobeats', 'dz:').substring(3): by('deezer')};
      source.songs = [
        for (final t in [...by('apple'), ...by('deezer')])
          _song(t.title, t.author!),
      ];
      final d = make();
      await d.load('afrobeats');
      final from = [
        for (final t in d.feedOf('afrobeats')!.songs) t.author!.split(' ').first,
      ];
      for (final s in ['tube', 'apple', 'deezer']) {
        expect(from.where((f) => f == s).length, greaterThanOrEqualTo(12),
            reason: s);
      }
    });

    test('a genre\'s playlists too, with whose they are', () async {
      picked = ['afrobeats'];
      apple = {idOf('afrobeats', 'pl.'): [_song('A', 'Tems')]};
      deezer = {idOf('afrobeats', 'dz:').substring(3): [_song('B', 'Tems')]};
      final d = make();
      await d.load('afrobeats');
      final row = d.feedOf('afrobeats')!.playlists;
      expect(row.take(3).map((p) => p.author).toList(),
          ['YouTube Music', 'Apple Music', 'Deezer']);
      expect(row[1].thumbnailUrl, 'https://a.example/600x600bb.jpg');
    });

    test('each genre starts with another service, editors before anyone else',
        () async {
      picked = ['afrobeats', 'highlife'];
      source.playlistSearch = {'Highlife': ['My Highlife mix']};
      final d = make();
      await d.load('highlife');
      final row = d.feedOf('highlife')!.playlists;
      expect(row.first.author, 'Apple Music');
      expect(row.last.id, 'My Highlife mix');
      await d.load(DiscoveryProvider.genrePlaylists);
      final mixed =
          d.feedOf(DiscoveryProvider.genrePlaylists)!.playlists;
      expect(mixed.take(2).map((p) => p.author).toList(),
          ['YouTube Music', 'Apple Music']);
      expect(mixed.map((p) => p.id),
          isNot(contains('My Highlife mix')));
    });

    test('artists both services call similar come first', () async {
      source.similar = {'Asake': ['Seyi Vibez', 'Tems', 'Olivia Dean']};
      deezerSimilar = {'Asake': ['RAYE', 'tems']};
      final pages = ArtistPages(source,
          deezer: (a, song) async => deezerSimilar[a] ?? const [],
          file: () async => file);
      expect(await pages.similarTo('Asake'),
          ['Tems', 'Seyi Vibez', 'RAYE', 'Olivia Dean']);
    });

    test('Deezer failing leaves YouTube Music\'s, and is asked again', () async {
      source.similar = {'Asake': ['Tems']};
      var up = false;
      final pages = ArtistPages(source,
          deezer: (a, song) async => up ? ['RAYE'] : throw Exception('limit'),
          file: () async => file);
      expect(await pages.similarTo('Asake'), ['Tems']);
      up = true;
      expect(await pages.similarTo('Asake'), ['Tems', 'RAYE']);
    });

    test('"For you" has songs from the lists, by artists new to them', () async {
      plays = [(name: 'Asake', plays: 40)];
      source.similar = {'Asake': ['Seyi Vibez']};
      final listed = [_song('Known', 'Asake', id: ''), _song('Fresh', 'Tems', id: '')];
      deezer = {idOf('afrobeats', 'dz:').substring(3): listed};
      source.songs = [_song('Known', 'Asake'), _song('Fresh', 'Tems')];
      final d = make();
      await d.load(DiscoveryProvider.forYou);
      final songs = d.feedOf(DiscoveryProvider.forYou)!.songs;
      expect(songs.map((t) => t.title), contains('Fresh'));
      expect(songs.map((t) => t.author), contains('Seyi Vibez'));
      expect(songs.map((t) => t.author), isNot(contains('Asake')));
    });

    test('Apple\'s charts bring the albums and playlists that suit them',
        () async {
      plays = [(name: 'Asake', plays: 40)];
      source.similar = {'Asake': ['Seyi Vibez']};
      Map<String, Object> album(String name, String by) => {
            'id': name, 'name': name, 'artistName': by,
            'genres': [{'name': 'Music'}],
          };
      Map<String, Object> list(String name) => {'id': name, 'name': name};
      charts = {
        'albums': [
          album('21', 'Adele'),
          album('Party (DJ Mix)', 'Asake'),
          album('Love - EP', 'Tems'),
          album('M\$NEY', 'Asake'),
        ],
        'playlists': [
          list('Adele Essentials'),
          list('Asake Essentials'),
          list('Asake 2026 🔥'),
          list('Christmas Hits'),
        ],
      };
      source.albums = const [
        Album(id: 'money', title: 'M\$NEY', artistName: 'Asake'),
        Album(id: 'love', title: 'Love', artistName: 'Tems'),
        Album(id: 'other', title: 'Love', artistName: 'Someone'),
      ];
      final d = make();
      expect((await d.popularAlbums()).map((a) => a.id), ['money', 'love']);
      await d.load(DiscoveryProvider.forYou);
      final names = d.feedOf(DiscoveryProvider.forYou)!.playlists.map((p) => p.title);
      expect(names, contains('Asake Essentials'));
      expect(
          names.toSet().intersection(
              {'Adele Essentials', 'Asake 2026 🔥', 'Christmas Hits'}),
          isEmpty);
      await d.load('afrobeats');
      expect(d.feedOf('afrobeats')!.albums.map((a) => a.id), contains('love'));
    });

    test('a playlist of theirs opens with its songs from YouTube Music',
        () async {
      deezer = {
        '7': [for (var i = 0; i < 13; i++) _song('Tune', 'singer $i', id: '')],
      };
      source.songs = [for (var i = 0; i < 12; i++) _song('Tune', 'singer $i')];
      final lists = makeLists();
      final soFar = <int>[];
      final (:list, :whole) = await lists.open('dz:7',
          soFar: (p) => soFar.add(p.tracks.length));
      expect(list.title, 'Deezer 7');
      expect(list.tracks.length, 12, reason: 'one is not on YouTube Music');
      expect(soFar, [12]);
      expect(whole, isTrue);

      source.offline = true;
      expect((await lists.open('dz:7')).list.tracks.length, 12);
      expect(makeLists().open('dz:8'), throwsException);
    });

    test('Deezer\'s error inside a good answer is an error', () {
      expect(
          () => SongLists.deezerPlaylist('dz:1', '{"error":{"code":4}}'),
          throwsFormatException);
    });
  });

  test('YouTube Music\'s own playlists are found on an artist\'s page', () {
    Map card(String id, String title) => {
          'musicTwoRowItemRenderer': {
            'title': {
              'runs': [
                {
                  'text': title,
                  'navigationEndpoint': {
                    'browseEndpoint': {'browseId': id},
                  },
                },
              ],
            },
          },
        };
    final found = YoutubeRemoteDataSource.playlistCards({
      'contents': [
        card('VLRDCLAK5uy_a', ' Naija Hits'),
        card('VLPLabc', 'Album by the artist'),
        card('MPREb_x', 'An album'),
      ],
    });
    expect(found.map((p) => (p.id, p.title)), [('RDCLAK5uy_a', 'Naija Hits')]);
  });

  test('new releases are this year\'s, and older ones are left out', () async {
    plays = [(name: 'Asake', plays: 9)];
    final d = make();
    await d.loadReleases();
    expect(d.newReleases.map((r) => (r.album.title, r.single)),
        [('Single by Asake', true), ('Album by Asake', false)]);

    source.year = 2024;
    file.parent.deleteSync(recursive: true);
    final old = make();
    await old.loadReleases();
    expect(old.newReleases, isEmpty);
  });

  test('a page is read once, then kept on the phone', () async {
    final pages = ArtistPages(source, file: () async => file);
    expect((await pages.read('Asake'))!.id, 'Asake',
        reason: 'the exact name, not the tribute band');
    await pages.read('asake');
    await pages.save();
    final later = await ArtistPages(source, file: () async => file).read('Asake');
    expect(later!.songs.length, 5);
    expect(later.albums.first.year, '2026');
    expect(source.read, ['Asake']);
  });

  test('offline says so, and loads once there is a connection', () async {
    plays = [(name: 'Asake', plays: 9)];
    source.offline = true;
    final d = make();
    await d.load('afrobeats');
    expect(d.hasFailed('afrobeats'), isTrue);
    source.offline = false;
    await d.load('afrobeats');
    expect(d.hasFailed('afrobeats'), isFalse);
    expect(d.feedOf('afrobeats')!.songs, isNotEmpty);
  });

  group('walkthrough', () {
    late SettingsProvider settings;
    late _Library library;

    Future<void> open(WidgetTester tester, {Map<String, Object> prefs = const {}}) async {
      tester.view.physicalSize = const Size(480, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      SharedPreferences.setMockInitialValues(prefs);
      settings = SettingsProvider();
      await settings.load();
      library = _Library();
      followed = library.favoriteArtists;
      chart = ['Asake', 'Tems', 'Olivia Dean', 'Seyi Vibez'];
      // Nothing is saved to a file here: widget tests have a fake clock.
      final discovery = DiscoveryProvider(
        pages: _NoFilePages(source),
        lists: makeLists(),
        plays: () async => [],
        followed: () => followed,
        pickedGenres: () => settings.tasteGenres,
        chartArtists: () => chart,
        region: () => 'GH',
        genresOf: (a) async => _genres[a] ?? const [],
        countryOf: (a) async => null,
      );
      await tester.pumpWidget(MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: settings),
          ChangeNotifierProvider<PlaylistProvider>.value(value: library),
          ChangeNotifierProvider<ChartsProvider>.value(value: _Charts()),
          ChangeNotifierProvider.value(value: discovery),
        ],
        child: const MaterialApp(home: WalkthroughScreen()),
      ));
    }

    Future<void> tap(WidgetTester tester, String text) async {
      await tester.tap(find.text(text).first);
      await tester.pumpAndSettle();
    }

    testWidgets('saves the country, artists and genres', (tester) async {
      await open(tester);
      source.similar = {'Asake': ['RAYE']};
      await tap(tester, 'Nigeria');
      await tap(tester, 'Next');
      expect(settings.preferredGl, 'NG');

      expect(find.text('Pick 3 more'), findsOneWidget);
      await tap(tester, 'Asake');
      expect(find.text('RAYE'), findsOneWidget, reason: 'similar to the pick');
      await tap(tester, 'Pick 2 more');
      expect(find.text('Step 2 of 3'), findsOneWidget, reason: 'not enough yet');
      await tap(tester, 'Tems');
      await tap(tester, 'Olivia Dean');
      await tap(tester, 'Next');

      final afro = tester.widget<FilterChip>(
          find.widgetWithText(FilterChip, 'Afrobeats'));
      expect(afro.selected, isTrue, reason: 'from the artists picked');
      await tap(tester, 'Gospel');
      await tap(tester, 'Finish');

      expect(library.favoriteArtists.map((a) => a.name),
          ['Asake', 'Tems', 'Olivia Dean']);
      expect(settings.tasteGenres, ['afrobeats', 'gospel', 'soul']);
      expect(settings.walkthroughDone, isTrue);
    });

    testWidgets('can be skipped, keeping the country it guessed', (tester) async {
      await open(tester);
      await tap(tester, 'Skip');
      expect(settings.walkthroughDone, isTrue);
      expect(settings.preferredGl, isNotNull);
      expect(library.favoriteArtists, isEmpty);
    });
  });
}

class _NoFilePages extends ArtistPages {
  _NoFilePages(YoutubeRemoteDataSource source)
      : _s = source,
        super(source);
  final YoutubeRemoteDataSource _s;
  @override
  Future<Artist?> find(String name) async => (await _s.searchArtists(name))
      .where((a) => artistKey(a.name) == artistKey(name))
      .firstOrNull;
  @override
  Future<List<String>> similarTo(String name, {String? id}) =>
      _s.similarTo(id ?? name);
}

class _Library extends ChangeNotifier implements PlaylistProvider {
  @override
  final List<Artist> favoriteArtists = [];
  @override
  bool isArtistFavorite(String id) => favoriteArtists.any((a) => a.id == id);
  @override
  Future<void> toggleFavoriteArtist(Artist a) async =>
      isArtistFavorite(a.id)
          ? favoriteArtists.removeWhere((x) => x.id == a.id)
          : favoriteArtists.add(a);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Charts extends ChangeNotifier implements ChartsProvider {
  @override
  bool get isLoadingRegion => false;
  @override
  List<Track> get regionTopSongs => const [];
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

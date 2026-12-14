import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../core/services/artist_pages.dart';
import '../../core/services/dj_rules.dart';
import '../../core/services/genre_families.dart';
import '../../core/services/indian_music.dart';
import '../../core/services/song_list_catalogue.dart';
import '../../core/services/song_lists.dart';
import '../../core/utils/app_logger.dart';
import '../../core/utils/normalise.dart';
import '../../domain/entities/album.dart';
import '../../domain/entities/artist.dart';
import '../../domain/entities/playlist.dart';
import '../../domain/entities/video.dart';

/// Songs, artists and albums for one tab or page.
class Feed {
  final List<Track> songs;
  final List<Artist> artists;
  final List<Album> albums;
  final List<Playlist> playlists;

  /// "For you" only: songs by the artists the listener follows. The other
  /// songs there are by artists new to them.
  final List<Track> fromPicks;

  /// The artists this was built from, for "Because you play …".
  final List<String> because;

  const Feed({
    this.songs = const [],
    this.artists = const [],
    this.albums = const [],
    this.playlists = const [],
    this.fromPicks = const [],
    this.because = const [],
  });

  Feed plus({
    List<Track>? songs,
    List<Album>? albums,
    List<Playlist>? playlists,
    List<Track>? fromPicks,
  }) =>
      Feed(
        songs: songs ?? this.songs,
        artists: artists,
        albums: albums ?? this.albums,
        playlists: playlists ?? this.playlists,
        fromPicks: fromPicks ?? this.fromPicks,
        because: because,
      );

  bool get isEmpty =>
      songs.isEmpty &&
      artists.isEmpty &&
      albums.isEmpty &&
      playlists.isEmpty &&
      fromPicks.isEmpty;
}

/// Works out what the listener is into, from what they play, the artists they
/// follow and the genres they picked, and finds music to match.
class DiscoveryProvider extends ChangeNotifier {
  DiscoveryProvider({
    required this.pages,
    required this.lists,
    required this.plays,
    required this.followed,
    required this.pickedGenres,
    required this.chartArtists,
    required this.region,
    required this.genresOf,
    required this.countryOf,
    this.onNewPicks,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final ArtistPages pages;
  final SongLists lists;
  final Future<List<({String name, int plays})>> Function() plays;
  final List<Artist> Function() followed;
  final List<String> Function() pickedGenres;
  final List<String> Function() chartArtists;
  final String Function() region;
  final Future<List<String>> Function(String artist) genresOf;
  final Future<String?> Function(String artist) countryOf;

  /// Called once changed picks have been taken in.
  final void Function()? onNewPicks;
  final DateTime Function() _now;

  static const forYou = 'forYou';

  /// Playlists of the listener's genres, for the Music tab.
  static const genrePlaylists = 'genrePlaylists';
  static const _artistsPerFeed = 12;
  static const _songsPerArtist = 3;

  List<GenreFamily> _genres = const [];

  /// The listener's top genres, strongest first. Home has a tab for each.
  List<GenreFamily> get genres => _genres;

  List<_Own> _own = const [];

  /// Whether there is anything to go on yet.
  bool get knowsTaste => _own.isNotEmpty || pickedGenres().isNotEmpty;

  // --- taste ---

  Future<void>? _refreshing;

  /// Reads the listener's history, follows and picks again.
  Future<void> refreshTaste() =>
      _refreshing ??= _refreshTaste().whenComplete(() => _refreshing = null);

  /// The [_signature] that [_own] and [_genres] were read for.
  String? _tasteFor;

  /// Reads the taste when it isn't known, or is from before a change.
  Future<void> _knowTaste() async {
    if (_own.isEmpty || _tasteFor != _signature) await refreshTaste();
  }

  Future<void> _refreshTaste() async {
    final signature = _signature;
    final weights =
        <String, ({String name, String? id, double weight, int? pick})>{};
    void add(String name, double weight, {String? id, int? pick}) {
      final key = artistKey(name);
      if (key.isEmpty) return;
      final old = weights[key];
      weights[key] = (
        name: old?.name ?? name,
        id: id ?? old?.id,
        weight: (old?.weight ?? 0) + weight,
        pick: pick ?? old?.pick,
      );
    }

    try {
      for (final p in await plays()) {
        // The square root stops one artist on repeat from deciding everything.
        add(leadArtist(p.name), sqrt(p.plays));
      }
    } catch (e) {
      AppLogger.log('Listening history unavailable: $e', name: 'Discovery');
    }
    // A pick counts as half of the most played artist, or years of listening
    // would leave it no say.
    final pickWeight =
        max(3.0, weights.values.fold(0.0, (m, w) => max(m, w.weight)) / 2);
    for (final (i, a) in followed().indexed) {
      add(a.name, pickWeight, id: a.id, pick: i);
    }
    final own = <_Own>[];
    for (final w in weights.values) {
      own.add((
        name: w.name,
        id: w.id,
        weight: w.weight,
        pick: w.pick,
        families: familiesOf(await genresOf(w.name)),
      ));
    }
    own.sort((a, b) => b.weight.compareTo(a.weight));
    _own = own;
    _genres = rankFamilies(
      listened: [for (final a in own) (weight: a.weight, families: a.families)],
      picked: pickedGenres(),
    );
    _tasteFor = signature;
    notifyListeners();
  }

  /// [count] of [from], which is in order of weight: followed artists and
  /// played ones by turns, so that neither hides the other. The two followed
  /// last are always there, and the rest take turns by the day.
  List<_Own> _leading(Iterable<_Own> from, String id, int count) {
    final dice = _dice(id);
    final picks = from.where((a) => a.pick != null).toList()
      ..sort((a, b) => a.pick!.compareTo(b.pick!));
    final played = from.where((a) => a.pick == null).take(max(8, count));
    return _turns([
      [...picks.take(2), ...picks.skip(2).toList()..shuffle(dice)],
      played.toList()..shuffle(dice),
    ]).take(count).toList();
  }

  /// Artists to look for albums by, those followed and those played by turns.
  Future<List<String>> artistsForAlbums({int count = 8}) async {
    await _knowTaste();
    return [for (final a in _leading(_own, 'albums', count)) a.name];
  }

  /// [songs] with those by followed artists first, then those in a picked
  /// genre, and otherwise in the order they came.
  Future<List<Track>> picksFirst(List<Track> songs) async {
    final artists = {for (final a in followed()) artistKey(a.name)};
    final genres = pickedGenres().toSet();
    if (artists.isEmpty && genres.isEmpty) return songs;
    final ranked = <List<Track>>[[], [], []];
    for (final t in songs) {
      final theirs = [t.author ?? '', ...AnchoredDj.credits(t.author)]
          .map(artistKey)
          .any(artists.contains);
      final main = theirs
          ? null
          : familiesOf(await genresOf(leadArtist(t.author))).firstOrNull;
      ranked[theirs ? 0 : (genres.contains(main?.id) ? 1 : 2)].add(t);
    }
    return [for (final r in ranked) ...r];
  }

  String? _picks;

  /// Call when the followed artists or picked genres may have changed.
  void picksMayHaveChanged() {
    final picks =
        [...pickedGenres(), ...followed().map((a) => a.id)].join('/');
    if (picks == _picks) return;
    _picks = picks;
    unawaited(_follow(picks));
  }

  /// Reads the taste again, then brings the feeds made from the old one up to
  /// date. At launch the followed artists can arrive after the first feed.
  Future<void> _follow(String picks) async {
    await _refreshing; // It may have started from the old picks.
    if (picks != _picks) return; // A later change does the rest.
    await refreshTaste();
    onNewPicks?.call();
    if (_releasesFor != null || _loading.containsKey(releases)) {
      unawaited(() async {
        await _loading[releases];
        await loadReleases();
      }());
    }
    for (final id in {..._feeds.keys, ..._loading.keys}) {
      if (id == releases) continue;
      await _loading[id];
      if (picks != _picks) return;
      await load(id);
    }
  }

  // --- feeds ---

  /// Remixes, covers and live takes are judged against a plain title.
  static const _plain = Track(id: '', title: '');

  final _feeds = <String, ({String signature, Feed feed})>{};
  final _loading = <String, Future<void>>{};
  final _failed = <String>{};

  Feed? feedOf(String id) => _feeds[id]?.feed;
  bool isLoading(String id) => _loading.containsKey(id);

  /// The last try found nothing, most likely for want of a connection.
  bool hasFailed(String id) => _failed.contains(id);

  /// A feed is good for a day, or until the listener changes their picks.
  String get _signature => [
        _day,
        region(),
        ...pickedGenres(),
        ...followed().map((a) => a.id),
      ].join('/');

  int get _day => _now().difference(DateTime(2020)).inDays;

  /// Loads [id]: [forYou], or the id of a genre or a mood.
  Future<void> load(String id, {bool again = false}) {
    if (!again && _feeds[id]?.signature == _signature) return Future.value();
    return _loading[id] ??= _load(id).whenComplete(() {
      _loading.remove(id);
      notifyListeners();
    });
  }

  Future<void> _load(String id) async {
    await null; // [_loading] is set before anyone is told.
    _failed.remove(id);
    notifyListeners();
    await _knowTaste();
    final signature = _tasteFor!;
    if (id == genrePlaylists) {
      final found = await _genrePlaylists(_genres.take(4), each: 3);
      if (found.isEmpty) {
        if (_genres.isNotEmpty) _failed.add(id);
        return;
      }
      _feeds[id] = (signature: signature, feed: Feed(playlists: found));
      return;
    }
    if (moods.where((m) => m.id == id).firstOrNull case final mood?) {
      final songs = await _fromLists(id, _listsFor(mood));
      if (songs.isEmpty) {
        _failed.add(id);
        return;
      }
      // The songs can be shown while the artists are still being read.
      _feeds[id] = (signature: signature, feed: Feed(songs: songs));
      notifyListeners();
      final names = _unique(songs.map((t) => leadArtist(t.author)));
      final read = await Future.wait(names
          .take(_artistsPerFeed)
          .map((n) => pages.read(n, id: _idOf(n) ?? lists.artistId(n))));
      _feeds[id] = (
        signature: signature,
        feed: Feed(
          songs: songs,
          // No albums: a love song doesn't make its artist's album romantic.
          artists: [for (final p in read.nonNulls) p.artist],
        ),
      );
      return;
    }

    final family = familyById(id);
    final charting =
        family == null ? null : _chartingAlbums(family: family, count: 8);
    final elsewhere = id == forYou ? _newFromLists() : null;
    final (names: all, :because) = await _artistsFor(id);
    final names = [
      for (final n in all)
        if (!await _isIndian(n)) n,
    ];
    final [listed as List<Track>, read as List<ArtistPage?>] = await Future.wait([
      _fromLists(id, genreLists[id] ?? const [], perArtist: 3),
      Future.wait(names.map((n) => pages.read(n, id: _idOf(n)))),
    ]);
    final found = read.nonNulls.toList();
    var feed = _feed(id, found, because);
    if (listed.length >= _fewestListed) {
      // Two songs by each of their own artists, then what the lists have.
      final own = because.map(artistKey).toSet();
      final theirs = _feed(id, [
        for (final p in found)
          if (own.contains(artistKey(p.name))) p,
      ], because).songs.take(own.length * 2);
      final seen = <String>{};
      feed = Feed(
        songs: _spread([
          for (final t in theirs.followedBy(listed))
            if (seen.add(SongLists.keyOf(t))) t,
        ].take(_songsPerFeed)),
        artists: feed.artists,
        albums: feed.albums,
        because: because,
      );
    }
    if (charting != null) {
      feed = feed.plus(albums: _albums(_turns([feed.albums, await charting])));
    }
    if (elsewhere != null) {
      final [picks, listed] = await Future.wait([_fromPicks(), elsewhere]);
      final seen = <String>{};
      feed = feed.plus(
        fromPicks: picks,
        songs: _spread([
          for (final t in _turns([
            [for (final (i, t) in feed.songs.indexed) if (i.isEven) t],
            listed,
            [for (final (i, t) in feed.songs.indexed) if (i.isOdd) t],
          ]))
            if (seen.add(SongLists.keyOf(t))) t,
        ]),
      );
    }
    if (feed.isEmpty) {
      if (names.isNotEmpty || _own.any((a) => a.pick != null)) _failed.add(id);
      return;
    }
    // The songs can be shown while the playlists are still being read.
    _feeds[id] = (signature: signature, feed: feed);
    notifyListeners();
    final playlists = id == forYou
        ? await _playlistsWithThem()
        : await _genrePlaylists([?family], each: 6);
    _feeds[id] = (signature: signature, feed: feed.plus(playlists: playlists));
  }

  /// Songs by the artists they follow.
  Future<List<Track>> _fromPicks() async {
    final picks = _leading(_own.where((a) => a.pick != null), 'picks', 8);
    final read =
        await Future.wait(picks.map((a) => pages.read(a.name, id: a.id)));
    return _feed('picks', read.nonNulls.toList(), const []).songs;
  }

  // --- playlists ---

  static const _playlistsPerRow = 12;

  /// Playlists for "For you", from each service in turn: YouTube Music's that
  /// have the artists they follow and play, Apple Music's most played in their
  /// country that suit them, and Deezer's for their genres.
  Future<List<Playlist>> _playlistsWithThem() async {
    final found = await Future.wait([
      Future.wait(_leading(_own, forYou, 8)
              .map((a) => pages.playlistsWith(a.name, id: a.id)))
          .then(_turns),
      _chartingPlaylists(),
      _cards(_turns([
        for (final f in _genres.take(4))
          [for (final id in _idsOf(f)) if (id.startsWith('dz:')) id],
      ]).take(5)),
    ]);
    return _current(_turns([for (final f in found) _current(f)]));
  }

  static List<String> _idsOf(GenreFamily f) =>
      [for (final l in genreLists[f.id] ?? const <SongList>[]) ...l.ids];

  Future<List<Playlist>> _cards(Iterable<String> ids) async =>
      (await Future.wait(ids.map(lists.card))).nonNulls.toList();

  /// Those of Apple Music's most played playlists that are about an artist
  /// they follow or play, or are for one of their genres. When few are, its
  /// playlists for those genres are added.
  Future<List<Playlist>> _chartingPlaylists() async {
    final genreOf = {
      for (final (i, f) in _genres.indexed)
        for (final id in _idsOf(f)) id: i,
    };
    final artists = <(int, Playlist)>[], genres = <(int, Playlist)>[];
    for (final p in await lists.chart('playlists', region())) {
      // Those by others than Apple's editors.
      if (p.name.contains(RegExp(r'[|\p{Extended_Pictographic}]', unicode: true))) {
        continue;
      }
      final list = Playlist(
          id: p.id, title: p.name, author: 'Apple Music', thumbnailUrl: p.picture);
      if (genreOf[p.id] case final i?) {
        genres.add((i, list));
        continue;
      }
      final name = '${artistKey(p.name)} ';
      final i = _own.indexWhere((a) => name.startsWith('${artistKey(a.name)} '));
      if (i >= 0) artists.add((i, list));
    }
    int byRank((int, Playlist) a, (int, Playlist) b) => a.$1.compareTo(b.$1);
    final found = _turns([
      [for (final (_, p) in genres..sort(byRank)) p],
      [for (final (_, p) in artists..sort(byRank)) p],
    ]);
    if (found.length >= 4) return found;
    return [
      ...found,
      ...await _cards(_turns([
        for (final f in _genres.take(4))
          [for (final id in _idsOf(f)) if (id.startsWith('pl.')) id],
      ]).take(4)),
    ];
  }

  /// [each] of the playlists for every one of [families], from the services
  /// in turn. Each family starts with another service.
  Future<List<Playlist>> _genrePlaylists(Iterable<GenreFamily> families,
      {required int each}) async {
    return _current(_turns(await Future.wait(families.indexed.map((at) async {
      final (i, f) = at;
      final ids = _idsOf(f).where((id) => !id.startsWith('search:'));
      final own = await _cards(ids.take(each));
      final start = own.isEmpty ? 0 : i % own.length;
      return [
        ...own.skip(start),
        ...own.take(start),
        // YouTube Music has none of its own for some genres. Anyone may have
        // made these, so they come last.
        if (own.length < each && !ids.any((id) => id.startsWith('RDCLAK')))
          ...(await lists.named(f.label)).take(each - own.length),
      ];
    }))));
  }

  static final _year = RegExp(r'\b20\d\d\b');

  /// [from] without the same one twice, or last year's "Hits 2025".
  List<Playlist> _current(Iterable<Playlist> from) {
    final seen = <String>{};
    return [
      for (final p in from)
        if ((int.tryParse(_year.stringMatch(p.title) ?? '') ?? _thisYear) >=
                _thisYear &&
            !isIndian('', title: p.title) &&
            seen.add(p.id))
          p,
    ].take(_playlistsPerRow).toList();
  }

  // --- albums ---

  static List<Album> _albums(Iterable<Album> from) {
    final seen = <String>{};
    return [for (final a in from) if (seen.add(a.id)) a];
  }

  /// Albums much played in their country by their artists, then by others in
  /// their genres.
  Future<List<Album>> popularAlbums({int count = 8}) async {
    await _knowTaste();
    return _chartingAlbums(count: count);
  }

  /// [count] of Apple Music's most played albums in their country: those in
  /// [family], or those that suit their taste.
  Future<List<Album>> _chartingAlbums(
      {GenreFamily? family, required int count}) async {
    final own = {for (final a in _own) artistKey(a.name)};
    final theirs = <Charting>[], others = <Charting>[];
    for (final a in await lists.chart('albums', region())) {
      if (a.name.toLowerCase().contains('dj mix') ||
          await _isIndian(a.artist, title: a.name)) {
        continue;
      }
      final lead = leadArtist(a.artist);
      var families = familiesOf(await genresOf(lead));
      if (families.isEmpty) families = familiesOf(a.genres);
      if (family != null) {
        if (_plays(families, family)) theirs.add(a);
      } else if (own.contains(artistKey(lead))) {
        theirs.add(a);
      } else if (_genres.contains(families.firstOrNull)) {
        others.add(a);
      }
    }
    final seen = <String>{};
    final found = await Future.wait([
      for (final a in _turns([theirs, others]))
        if (seen.add(artistKey(leadArtist(a.artist)))) a,
    ].take(count).map(lists.matchAlbum));
    return found.nonNulls.toList();
  }

  /// The oldest year that still counts as new. January and February have
  /// little of their own.
  int get _thisYear {
    final now = _now();
    return now.month <= 2 ? now.year - 1 : now.year;
  }

  // --- songs from playlists ---

  static const _songsPerFeed = 45;
  static const _listsPerFeed = 8;

  /// With fewer than this the lists failed, and the artists' songs are used.
  static const _fewestListed = 12;

  /// Songs from Apple Music and Deezer to look up for one feed: their share.
  /// Those found before are free.
  static const _lookUps = 30;

  /// Songs from Apple Music's and Deezer's playlists for their top genres, by
  /// artists new to them.
  Future<List<Track>> _newFromLists() => _fromLists(
        'new',
        [
          for (final f in _genres.take(4))
            for (final service in const ['pl.', 'dz:'])
              if (_idsOf(f).where((id) => id.startsWith(service)).firstOrNull
                  case final id?)
                SongList([id], gospelOnly: f.id == 'gospel'),
        ],
        perArtist: 1,
        count: 18,
        except: {for (final a in _own) artistKey(a.name)},
      );

  /// A mood's lists from the genres they play, then from their part of the
  /// world, then the rest.
  List<SongList> _listsFor(Mood mood) {
    final here = africanCountries.contains(region().toUpperCase());
    int rank(int i) {
      final family = mood.lists[i].family;
      final taste = _genres.indexWhere((g) => g.id == family);
      if (taste >= 0) return taste;
      return here && africanFamilies.contains(family) ? 50 : 100;
    }

    final order = List.generate(mood.lists.length, (i) => i)
      ..sort((a, b) {
        final byRank = rank(a).compareTo(rank(b));
        return byRank != 0 ? byRank : a.compareTo(b);
      });
    return [for (final i in order.take(_listsPerFeed)) mood.lists[i]];
  }

  /// Songs from [from], a few from each in turn. Within a list, the artists
  /// they play and the songs more than one list has tend to come first.
  Future<List<Track>> _fromLists(String id, List<SongList> from,
      {int perArtist = 2,
      int count = _songsPerFeed,
      Set<String> except = const {}}) async {
    final read = await Future.wait([
      for (final l in from)
        Future.wait(l.ids.map(lists.read)).then((r) async => [
              for (final s in r)
                for (final t in s)
                  if (!l.gospelOnly || await _mayBeGospel(t)) t,
            ]),
    ]);
    final times = <String, int>{};
    final onYouTube = <String, Track>{};
    for (final list in read) {
      final keys = {for (final t in list) SongLists.keyOf(t): t};
      for (final MapEntry(:key, value: t) in keys.entries) {
        times.update(key, (n) => n + 1, ifAbsent: () => 1);
        if (t.id.isNotEmpty) onYouTube.putIfAbsent(key, () => t);
      }
    }
    // Followed artists count for more than those who were only played.
    final own = {
      for (final a in _own) artistKey(a.name): a.pick == null ? 0.6 : 1.0,
    };
    final dice = _dice(id);
    final ranked = [
      for (final list in read)
        (() {
          final score = <String, double>{};
          for (final t in list) {
            score.putIfAbsent(
                SongLists.keyOf(t),
                () =>
                    dice.nextDouble() +
                    (own[artistKey(leadArtist(t.author))] ?? 0) +
                    (times[SongLists.keyOf(t)]! > 1 ? 0.4 : 0));
          }
          final song = {for (final t in list) SongLists.keyOf(t): t};
          return score.keys.toList()
            ..sort((a, b) => score[b]!.compareTo(score[a]!))
            ..removeWhere((key) => _tooLong(song[key]!));
        })(),
    ];
    final song = {
      for (final list in read)
        for (final t in list) SongLists.keyOf(t): t,
      ...onYouTube,
    };

    // Two at a time from the lists that are first in line for them.
    final order = _turns([
      for (final (i, keys) in ranked.indexed)
        if (i < 3) ...[
          [for (final (n, k) in keys.indexed) if (n.isEven) k],
          [for (final (n, k) in keys.indexed) if (n.isOdd) k],
        ] else
          keys,
    ]);
    final seen = <String>{};
    final byArtist = <String, int>{};
    final picked = <Track>[];
    // Without a YouTube Music list, all of a page's songs need a look-up.
    var lookUps = onYouTube.isEmpty ? count : _lookUps;
    for (final key in order) {
      if (picked.length >= count) break;
      final t = song[key]!;
      final artist = artistKey(leadArtist(t.author));
      if (artist.isEmpty || seen.contains(key)) continue;
      if (except.contains(artist)) continue;
      if ((byArtist[artist] ?? 0) >= perArtist) continue;
      if (await _isIndian('${t.author}', title: t.title)) continue;
      if (t.id.isEmpty && !lists.isMatched(t) && lookUps-- <= 0) continue;
      seen.add(key);
      byArtist.update(artist, (n) => n + 1, ifAbsent: () => 1);
      picked.add(t);
    }
    final found = await Future.wait(picked.map(lists.match));
    final ids = <String>{};
    return _spread([
      for (final t in found.nonNulls)
        if (ids.add(t.id)) t,
    ]);
  }

  /// False when the artist is known, and for other music only.
  Future<bool> _mayBeGospel(Track t) async {
    final genres = await genresOf(leadArtist(t.author));
    return genres.isEmpty || familiesOf(genres).any((f) => f.id == 'gospel');
  }

  final _indian = <String, bool>{};

  /// Also asks what the app has learnt about the artist.
  Future<bool> _isIndian(String artists, {String title = ''}) async {
    if (isIndian(artists, title: title)) return true;
    for (final name in AnchoredDj.credits(artists)) {
      final known = _indian[name] ??= await countryOf(name) == 'IN' ||
          (await genresOf(name)).any(const {'Bollywood', 'Filmi'}.contains);
      if (known) return true;
    }
    return false;
  }

  static bool _tooLong(Track t) => (t.duration?.inMinutes ?? 0) >= 12;

  /// Keeps two songs by one artist from coming one after the other.
  static List<Track> _spread(Iterable<Track> songs) {
    final left = songs.toList();
    final out = <Track>[];
    while (left.isNotEmpty) {
      final last = out.isEmpty ? null : leadArtist(out.last.author);
      final i = left.indexWhere((t) => leadArtist(t.author) != last);
      out.add(left.removeAt(i < 0 ? 0 : i));
    }
    return out;
  }

  String? _idOf(String name) {
    final key = artistKey(name);
    return _own.where((a) => artistKey(a.name) == key).firstOrNull?.id;
  }

  Random _dice(String id) => Random(Object.hash(_day, id.codeUnits.join()));

  Future<({List<String> names, List<String> because})> _artistsFor(
      String id) async {
    if (id == forYou) return _newToThem();
    final family = familyById(id);
    if (family != null) return _forFamily(family);
    return (names: const <String>[], because: const <String>[]);
  }

  /// Artists like the ones they follow and play, leaving out those they know.
  Future<({List<String> names, List<String> because})> _newToThem() async {
    final seeds = _leading(_own, forYou, 6);
    final known = {for (final a in _own) artistKey(a.name)};
    final similar = await Future.wait(
        seeds.map((a) => pages.similarTo(a.name, id: a.id)));
    final names = _unique(_turns(similar), except: known);
    if (names.isNotEmpty) {
      return (
        names: names.take(_artistsPerFeed).toList(),
        because: [
          for (final (i, s) in seeds.indexed)
            if (similar[i].isNotEmpty) s.name,
        ],
      );
    }
    final picked = [
      for (final g in pickedGenres())
        if (familyById(g) case final f?) await _wellKnown(f),
    ];
    return (
      names: _unique(_turns(picked), except: known)
          .take(_artistsPerFeed)
          .toList(),
      because: const <String>[],
    );
  }

  /// Whether [family] is an artist's main genre, or close to it. Gospel has
  /// to be the main one: a page of an artist's songs can't tell which few of
  /// a soul or highlife singer's are gospel.
  static bool _plays(List<GenreFamily> families, GenreFamily family) =>
      families.take(family.id == 'gospel' ? 1 : 2).contains(family);

  /// The listener's own artists in a genre, then similar ones, then the
  /// chart's and the best known.
  Future<({List<String> names, List<String> because})> _forFamily(
      GenreFamily family) async {
    final theirs = [
      for (final a in _own)
        if (_plays(a.families, family)) a,
    ];
    final own = _leading(theirs, family.id, 5);
    final similar = <String>[];
    for (final a in own.take(2)) {
      for (final name in await pages.similarTo(a.name, id: a.id)) {
        final families = familiesOf(await genresOf(name));
        if (_plays(families, family)) similar.add(name);
      }
    }
    final charting = <String>[];
    for (final name in chartArtists()) {
      final lead = leadArtist(name);
      if (familiesOf(await genresOf(lead)).firstOrNull == family) {
        charting.add(lead);
      }
    }
    final ownKeys = {for (final a in own) artistKey(a.name)};
    final fresh = _unique([
      ..._turns([similar..shuffle(_dice(family.id)), charting]),
      ...await _wellKnown(family),
    ], except: ownKeys);
    return (
      names: [
        for (final a in own) a.name,
        ...fresh.take(_artistsPerFeed - own.length),
      ],
      because: [for (final a in own) a.name],
    );
  }

  /// A genre's best known artists, the listener's country first.
  Future<List<String>> _wellKnown(GenreFamily family) async {
    final here = region().toUpperCase();
    final names = [...family.artists]..shuffle(_dice(family.id));
    final local = <String>[], others = <String>[];
    for (final n in names) {
      (await countryOf(n) == here ? local : others).add(n);
    }
    return [...local, ...others];
  }

  Feed _feed(String id, List<ArtistPage> pages, List<String> because) {
    final seen = <String>{};
    final songs = _turns([
      for (final p in pages)
        ([
          for (final t in p.songs)
            if (!AnchoredDj.isJunk(t, _plain) &&
                !isIndian(t.author, title: t.title) &&
                seen.add(AnchoredDj.songKey(t)))
              t,
        ]..shuffle(_dice('$id${p.id}')))
            .take(_songsPerArtist)
            .toList(),
    ]);
    return Feed(
      songs: songs,
      artists: [for (final p in pages) p.artist],
      albums: [for (final p in pages) ?p.albums.firstOrNull],
      because: because,
    );
  }

  // --- new releases ---

  static const releases = 'releases';

  List<({Album album, bool single})> _releases = const [];

  /// This year's albums and singles by artists the listener plays or follows.
  List<({Album album, bool single})> get newReleases => _releases;

  String? _releasesFor;

  Future<void> loadReleases({bool again = false}) {
    if (!again && _releasesFor == _signature) return Future.value();
    return _loading[releases] ??= _loadReleases().whenComplete(() {
      _loading.remove(releases);
      notifyListeners();
    });
  }

  Future<void> _loadReleases() async {
    await null;
    notifyListeners();
    await _knowTaste();
    final signature = _tasteFor;
    final read = await Future.wait(_leading(_own, releases, 20)
        .map((a) => pages.read(a.name, id: a.id)));
    if (read.nonNulls.isEmpty) return;
    // YouTube Music gives only a year.
    bool isNew(Album a) => (int.tryParse(a.year ?? '') ?? 0) >= _thisYear;
    final seen = <String>{};
    _releases = _turns([
      for (final p in read.nonNulls)
        [
          for (final (album, single) in [
            for (final a in p.singles.where(isNew).take(1)) (a, true),
            for (final a in p.albums.where(isNew).take(1)) (a, false),
          ])
            if (seen.add(album.id)) (album: album, single: single),
        ],
    ]);
    _releasesFor = signature;
  }

  // --- the walkthrough ---

  /// Artists to offer someone from [country]: its chart first, then its best
  /// known artists, then the world's.
  Future<List<String>> artistsToOffer(String country, {int limit = 48}) async {
    final here = country.toUpperCase();
    final local = <List<String>>[], others = <List<String>>[];
    for (final f in genreFamilies) {
      final l = <String>[], o = <String>[];
      for (final n in f.artists) {
        (await countryOf(n) == here ? l : o).add(n);
      }
      local.add(l);
      others.add(o);
    }
    return _unique([
      ...chartArtists().map(leadArtist).take(24),
      ..._turns(local),
      ..._turns(others),
    ]).take(limit).toList();
  }

  /// The genres of [artists], most common first.
  Future<List<GenreFamily>> genresFrom(Iterable<String> artists) async =>
      rankFamilies(listened: [
        for (final a in artists)
          (weight: 1.0, families: familiesOf(await genresOf(a)).take(1).toList()),
      ]);

  // --- lists ---

  /// The first of each list, then the second of each, and so on.
  static List<T> _turns<T>(List<List<T>> lists) {
    final longest = lists.fold(0, (n, l) => max(n, l.length));
    return [
      for (var i = 0; i < longest; i++)
        for (final l in lists)
          if (i < l.length) l[i],
    ];
  }

  static List<String> _unique(Iterable<String> names,
      {Set<String> except = const {}}) {
    final seen = {...except};
    return [
      for (final n in names)
        if (artistKey(n).isNotEmpty && seen.add(artistKey(n))) n,
    ];
  }
}

typedef _Own = ({
  String name,
  String? id,
  double weight,

  /// Its place among the followed artists, newest first. Null when the
  /// listener only plays them.
  int? pick,
  List<GenreFamily> families,
});

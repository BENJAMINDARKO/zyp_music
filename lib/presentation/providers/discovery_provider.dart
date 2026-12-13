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
import '../../domain/entities/video.dart';

/// Songs, artists and albums for one tab or page.
class Feed {
  final List<Track> songs;
  final List<Artist> artists;
  final List<Album> albums;

  /// The artists this was built from, for "Because you play …".
  final List<String> because;

  const Feed({
    this.songs = const [],
    this.artists = const [],
    this.albums = const [],
    this.because = const [],
  });

  bool get isEmpty => songs.isEmpty && artists.isEmpty && albums.isEmpty;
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
  final DateTime Function() _now;

  static const forYou = 'forYou';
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

  Future<void> _refreshTaste() async {
    final weights = <String, ({String name, String? id, double weight})>{};
    void add(String name, double weight, {String? id}) {
      final key = artistKey(name);
      if (key.isEmpty) return;
      final old = weights[key];
      weights[key] = (
        name: old?.name ?? name,
        id: id ?? old?.id,
        weight: (old?.weight ?? 0) + weight,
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
    for (final a in followed()) {
      add(a.name, 3, id: a.id);
    }
    final own = <_Own>[];
    for (final w in weights.values) {
      own.add((
        name: w.name,
        id: w.id,
        weight: w.weight,
        families: familiesOf(await genresOf(w.name)),
      ));
    }
    own.sort((a, b) => b.weight.compareTo(a.weight));
    _own = own;
    _genres = rankFamilies(
      listened: [for (final a in own) (weight: a.weight, families: a.families)],
      picked: pickedGenres(),
    );
    notifyListeners();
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
    final signature = _signature;
    if (_own.isEmpty) await refreshTaste();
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
    if (feed.isEmpty) {
      if (names.isNotEmpty) _failed.add(id);
      return;
    }
    _feeds[id] = (signature: signature, feed: feed);
  }

  // --- songs from playlists ---

  static const _songsPerFeed = 45;
  static const _listsPerFeed = 6;

  /// With fewer than this the lists failed, and the artists' songs are used.
  static const _fewestListed = 12;

  /// Songs from Apple Music to look up for one feed. Those found before are
  /// free, so a page has more of them day by day.
  static const _lookUps = 18;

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
      {int perArtist = 2}) async {
    final read = await Future.wait([
      for (final l in from)
        Future.wait(l.ids.map(lists.read)).then((r) => [for (final s in r) ...s]),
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
    final own = {for (final a in _own) artistKey(a.name)};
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
                    (own.contains(artistKey(leadArtist(t.author))) ? 0.6 : 0) +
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
    var lookUps = onYouTube.isEmpty ? _songsPerFeed : _lookUps;
    for (final key in order) {
      if (picked.length >= _songsPerFeed) break;
      final t = song[key]!;
      final artist = artistKey(leadArtist(t.author));
      if (artist.isEmpty || seen.contains(key)) continue;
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

  /// Artists like the ones they play most, leaving out those they know.
  Future<({List<String> names, List<String> because})> _newToThem() async {
    final seeds = (_own.take(8).toList()..shuffle(_dice(forYou))).take(4);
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

  /// The listener's own artists in a genre, then similar ones, then the
  /// chart's and the best known.
  Future<({List<String> names, List<String> because})> _forFamily(
      GenreFamily family) async {
    final theirs = [
      for (final a in _own)
        // The main genre, or close to it: not a minor side of the artist.
        if (a.families.take(2).contains(family)) a,
    ];
    final own = (theirs.take(10).toList()..shuffle(_dice(family.id)))
        .take(5)
        .toList();
    final similar = <String>[];
    for (final a in theirs.take(2)) {
      for (final name in await pages.similarTo(a.name, id: a.id)) {
        final families = familiesOf(await genresOf(name));
        if (families.take(2).contains(family)) similar.add(name);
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
    final signature = _signature;
    if (_own.isEmpty) await refreshTaste();
    final read = await Future.wait(
        _own.take(20).map((a) => pages.read(a.name, id: a.id)));
    if (read.nonNulls.isEmpty) return;
    final now = _now();
    // YouTube Music gives only a year, and January has few of its own.
    final since = now.month <= 2 ? now.year - 1 : now.year;
    bool isNew(Album a) => (int.tryParse(a.year ?? '') ?? 0) >= since;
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
  List<GenreFamily> families,
});

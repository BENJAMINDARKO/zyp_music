import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import '../../data/repositories/charts_repository_impl.dart';
import '../../domain/entities/album.dart';
import '../../domain/entities/video.dart';
import '../../../core/services/dj_rules.dart';
import '../../core/services/indian_music.dart';
import '../../core/services/search_gate.dart';
import '../../core/utils/normalise.dart';
import '../../../core/utils/app_logger.dart';

class ChartsProvider extends ChangeNotifier {
  final ChartsRepositoryImpl _repository;
  
  /// The whole of the region's chart in its own order and in the order it is
  /// shown, still without ids, and as much of it as has been looked up.
  List<Track> _chart = [];
  List<Track> _ordered = [];
  List<Track> _regionTopSongs = [];
  List<Album> _featuredAlbums = [];
  List<String> _regionTopArtists = [];
  
  bool _isLoadingRegion = false;
  bool _isLoadingAlbums = false;

  List<Track> get regionTopSongs => _regionTopSongs;
  List<Album> get featuredAlbums => _featuredAlbums;
  List<String> get regionTopArtists => _regionTopArtists;
  
  bool get isLoadingRegion => _isLoadingRegion;
  bool get isLoadingAlbums => _isLoadingAlbums;

  ChartsProvider(this._repository) {
    // Runs after the creator has had a chance to call [configureRegion].
    Future.microtask(_init);
  }

  String _region = 'GH';
  bool _localOnly = true;
  Future<String?> Function(Track track)? _countryOf;

  /// The country whose chart Home shows.
  String get region => _region;

  /// Sets the chart's country and whether to drop songs whose lead artist is
  /// known to be from another country. Refetches when either changes.
  void configureRegion({
    required String region,
    required bool localOnly,
    Future<String?> Function(Track track)? countryOf,
  }) {
    _countryOf = countryOf ?? _countryOf;
    final changed = region.toUpperCase() != _region || localOnly != _localOnly;
    _region = region.toUpperCase();
    _localOnly = localOnly;
    if (changed && _initialised) fetchRegionTopSongs();
  }

  bool _initialised = false;

  /// Keeps songs whose lead artist is from the chosen country, plus songs whose
  /// artist's country is unknown. If the filter would leave almost nothing,
  /// the full chart is shown instead of an empty section.
  Future<List<Track>> _keepLocal(List<Track> songs) async {
    final countryOf = _countryOf;
    if (!_localOnly || countryOf == null) return songs;
    final kept = <Track>[];
    for (final t in songs) {
      String? country;
      try {
        country = await countryOf(t);
      } catch (e) {
        AppLogger.log('Country lookup failed for ${t.author}: $e',
            name: 'ChartsProvider');
      }
      if (country == null || country.toUpperCase() == _region) kept.add(t);
    }
    return kept.length >= 8 ? kept : songs;
  }

  Future<String?> searchArtistId(String artistName) {
    return _repository.searchArtistId(artistName);
  }

  Future<void> _init() async {
    _initialised = true;
    await fetchRegionTopSongs();
    // After the chart, so a new listener's albums can follow its artists.
    await fetchFeaturedAlbums();
  }

  Future<void> fetchRegionTopSongs({bool forceRefresh = false}) async {
    _isLoadingRegion = true;
    notifyListeners();
    
    try {
      final seen = <String>{};
      final chart = [
        for (final t in await _repository.regionChart(_region,
            forceRefresh: forceRefresh))
          // India's own chart is the one place it belongs.
          if ((_region == 'IN' || !isIndian(t.author, title: t.title)) &&
              seen.add(AnchoredDj.songKey(t)))
            t,
      ];
      _chart = await _keepLocal(chart);
      _extractRegionArtists();
      await _showChart();
    } catch (e) {
      AppLogger.log('Error fetching the $_region chart: $e', name: 'ChartsProvider');
    } finally {
      _isLoadingRegion = false;
      notifyListeners();
    }
  }

  void _extractRegionArtists() {
    final Set<String> artists = {};
    for (final track in _chart) {
      if (track.author != null && track.author!.isNotEmpty) {
        artists.add(leadArtist(track.author));
      }
    }
    _regionTopArtists = artists.toList();
  }

  /// How many songs of the chart to look up at a time: each is a search, and
  /// YouTube refuses everyone's once there are too many.
  static const _chartStep = 6;
  int _chartUpTo = 0;
  int _chartShown = 0;
  int _chartTries = 0;
  bool _lookingUp = false;
  bool _disposed = false;
  Timer? _chartAgain;

  /// Puts the chart in order and shows the start of it.
  Future<void> _showChart() async {
    final shown = ++_chartShown;
    final ordered = await _inOrder(_chart);
    if (shown != _chartShown) return;
    _ordered = ordered;
    _chartUpTo = 0;
    _chartTries = 0;
    _lookingUp = false;
    _chartAgain?.cancel();
    if (ordered.isEmpty) {
      _regionTopSongs = [];
      notifyListeners();
      return;
    }
    await showMoreOfChart();
  }

  /// Looks up the next songs of the chart. Call when the end of
  /// [regionTopSongs] comes into view.
  Future<void> showMoreOfChart() async {
    // After a step that failed only the timer goes on: the list calls this
    // each time it is drawn.
    if (_lookingUp ||
        _chartUpTo >= _ordered.length ||
        (_chartAgain?.isActive ?? false)) {
      return;
    }
    _lookingUp = true;
    final shown = _chartShown;
    final upTo = min(_chartUpTo + _chartStep, _ordered.length);
    // Those before are remembered, except any that couldn't be asked for.
    final songs = _ordered.take(upTo).toList();
    final found = await Future.wait(songs.map(_repository.match));
    if (shown != _chartShown || _disposed) return;
    _lookingUp = false;
    final ids = <String>{};
    _regionTopSongs = [
      for (final t in found)
        if (t != null && ids.add(t.id)) t,
    ];
    final answered = songs.skip(_chartUpTo).any(_repository.isMatched);
    if (answered) {
      _chartUpTo = upTo;
      _chartTries = 0;
    } else {
      _chartAgain = Timer(_waitFor(_chartTries), showMoreOfChart);
      _chartTries = min(_chartTries + 1, _waits.length - 1);
    }
    notifyListeners();
    // A whole step of songs that YouTube Music doesn't have shows nothing.
    if (answered && _regionTopSongs.isEmpty) await showMoreOfChart();
  }

  Future<List<String>> Function()? _topArtists;
  Future<List<Track>> Function(List<Track> songs)? _order;
  Future<List<Album>> Function()? _popular;

  /// Where to read the artists whose albums to show, and how to put what the
  /// listener picked first in the chart. [albums] are much played ones that
  /// suit the listener.
  void setTaste({
    required Future<List<String>> Function() artists,
    required Future<List<Track>> Function(List<Track> songs) order,
    Future<List<Album>> Function()? albums,
  }) {
    _popular = albums;
    _topArtists = artists;
    _order = order;
  }

  Future<List<Track>> _inOrder(List<Track> songs) async =>
      await _order?.call(songs) ?? songs;

  Timer? _picksSoon;

  /// The listener picked other artists or genres. Picks are saved one by one,
  /// so this waits for the last.
  void picksChanged() {
    _picksSoon?.cancel();
    _picksSoon = Timer(const Duration(seconds: 1), () async {
      await _showChart();
      // Before the first albums there is nothing to replace.
      if (_albumsRead > 0) await fetchFeaturedAlbums();
    });
  }

  @override
  void dispose() {
    _picksSoon?.cancel();
    _albumsAgain?.cancel();
    _chartAgain?.cancel();
    _disposed = true;
    super.dispose();
  }

  int _albumsRead = 0;

  /// When to try again after no search got through.
  static const _waits = [
    Duration(seconds: 5),
    Duration(seconds: 30),
    Duration(minutes: 2),
    Duration(minutes: 10),
  ];

  /// The wait after so many tries, and no less than searches are held back.
  static Duration _waitFor(int tries) {
    final held = SearchGate.instance.pauseLeft;
    return held > _waits[tries] ? held : _waits[tries];
  }

  int _albumTries = 0;

  /// The albums being looked for, by artist: this is read again with every
  /// change of picks.
  final _albumsBy = <String, Future<List<Album>>>{};

  Future<List<Album>> _albumsOf(String artist) =>
      _albumsBy[artist] ??= _repository.albumsOf(artist).whenComplete(() {
        _albumsBy.remove(artist);
      });

  Timer? _albumsAgain;

  /// Albums by the artists the listener follows and plays, with popular ones
  /// in between. With no artists yet, it uses those on the region's chart.
  Future<void> fetchFeaturedAlbums({bool forceRefresh = false}) async {
    final read = ++_albumsRead;
    _albumsAgain?.cancel();
    var answered = false;
    _isLoadingAlbums = true;
    notifyListeners();
    try {
      var artists = <String>[];
      try {
        artists = await _topArtists?.call() ?? const [];
      } catch (e) {
        AppLogger.log('Top artists unavailable: $e', name: 'ChartsProvider');
      }
      if (artists.isEmpty) artists = _regionTopArtists;
      final popular = _popular?.call();
      final lists = await Future.wait(artists.take(8).map((artist) async {
        try {
          final found = await _albumsOf(artist);
          answered = true;
          final lead = artist.toLowerCase();
          return found
              .where((a) => (a.artistName ?? '').toLowerCase().contains(lead))
              .take(2)
              .toList();
        } catch (e) {
          AppLogger.log('Album search failed for $artist: $e',
              name: 'ChartsProvider');
          return const <Album>[];
        }
      }));
      var known = const <Album>[];
      try {
        known = await popular ?? const [];
      } catch (e) {
        AppLogger.log('Popular albums unavailable: $e', name: 'ChartsProvider');
      }
      // Alternate artists so one artist doesn't fill the row.
      final theirs = [
        for (var round = 0; round < 2; round++)
          for (final list in lists)
            if (round < list.length) list[round],
      ];
      final seen = <String>{};
      final albums = [
        for (var i = 0; i < max(theirs.length, known.length); i++) ...[
          if (i < theirs.length && seen.add(theirs[i].id)) theirs[i],
          if (i < known.length && seen.add(known[i].id)) known[i],
        ],
      ];
      // A newer read, for newer picks, has the say. One that found nothing,
      // most likely offline, leaves what was there.
      if (read == _albumsRead && albums.isNotEmpty) _featuredAlbums = albums;
      if (answered) {
        _albumTries = 0;
      } else if (read == _albumsRead &&
          artists.isNotEmpty &&
          _albumTries < _waits.length) {
        _albumsAgain = Timer(_waitFor(_albumTries++), fetchFeaturedAlbums);
      }
    } catch (e) {
      AppLogger.log('Error fetching Featured Albums: $e', name: 'ChartsProvider');
    } finally {
      if (read == _albumsRead) {
        _isLoadingAlbums = false;
        notifyListeners();
      }
    }
  }
}

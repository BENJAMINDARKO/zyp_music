import 'package:flutter/foundation.dart';
import '../../data/repositories/charts_repository_impl.dart';
import '../../domain/entities/album.dart';
import '../../domain/entities/video.dart';
import '../../../core/services/dj_rules.dart';
import '../../core/services/indian_music.dart';
import '../../../core/utils/app_logger.dart';

class ChartsProvider extends ChangeNotifier {
  final ChartsRepositoryImpl _repository;
  
  List<Track> _regionTopSongs = [];
  List<Track> _globalTopSongs = [];
  List<Album> _featuredAlbums = [];
  List<String> _regionTopArtists = [];
  
  bool _isLoadingRegion = false;
  bool _isLoadingGlobal = false;
  bool _isLoadingAlbums = false;

  List<Track> get regionTopSongs => _regionTopSongs;
  List<Track> get globalTopSongs => _globalTopSongs;
  List<Album> get featuredAlbums => _featuredAlbums;
  List<String> get regionTopArtists => _regionTopArtists;
  
  bool get isLoadingRegion => _isLoadingRegion;
  bool get isLoadingGlobal => _isLoadingGlobal;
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
    // Load all concurrently
    await Future.wait([
      fetchRegionTopSongs(),
      fetchGlobalTopSongs(),
    ]);
    // After the chart, so a new listener's albums can follow its artists.
    await fetchFeaturedAlbums();
  }

  Future<void> fetchRegionTopSongs({bool forceRefresh = false}) async {
    _isLoadingRegion = true;
    notifyListeners();
    
    try {
      final seen = <String>{};
      final chart = [
        for (final t in await _repository.getRegionTopSongs(_region,
            forceRefresh: forceRefresh))
          // India's own chart is the one place it belongs.
          if ((_region == 'IN' || !isIndian(t.author, title: t.title)) &&
              seen.add(AnchoredDj.songKey(t)))
            t,
      ];
      _regionTopSongs = await _keepLocal(chart);
      _extractRegionArtists();
    } catch (e) {
      AppLogger.log('Error fetching the $_region chart: $e', name: 'ChartsProvider');
    } finally {
      _isLoadingRegion = false;
      notifyListeners();
    }
  }

  void _extractRegionArtists() {
    final Set<String> artists = {};
    for (final track in _regionTopSongs) {
      if (track.author != null && track.author!.isNotEmpty) {
        // Strip common prefixes or split by commas if needed, simple extract for now
        artists.add(track.author!);
      }
    }
    _regionTopArtists = artists.toList();
  }

  Future<void> fetchGlobalTopSongs({bool forceRefresh = false}) async {
    _isLoadingGlobal = true;
    notifyListeners();
    
    try {
      _globalTopSongs = [
        for (final t
            in await _repository.getGlobalTopSongs(forceRefresh: forceRefresh))
          if (!isIndian(t.author, title: t.title)) t,
      ];
    } catch (e) {
      AppLogger.log('Error fetching Global charts: $e', name: 'ChartsProvider');
    } finally {
      _isLoadingGlobal = false;
      notifyListeners();
    }
  }

  Future<List<String>> Function()? _topArtists;

  /// Where to read the artists the user plays most, newest data first.
  void setTopArtistsSource(Future<List<String>> Function() source) {
    _topArtists = source;
  }

  /// Albums by the artists the user plays most. With no listening history
  /// yet, it uses the artists on the region's chart instead.
  Future<void> fetchFeaturedAlbums({bool forceRefresh = false}) async {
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
      final albums = <Album>[];
      final seen = <String>{};
      final lists = await Future.wait(artists.take(6).map((artist) async {
        try {
          final found = await _repository.remoteDataSource.youtubeDataSource
              .searchAlbums(artist);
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
      // Alternate artists so one artist doesn't fill the row.
      for (var round = 0; round < 2; round++) {
        for (final list in lists) {
          if (round < list.length && seen.add(list[round].id)) {
            albums.add(list[round]);
          }
        }
      }
      _featuredAlbums = albums;
    } catch (e) {
      AppLogger.log('Error fetching Featured Albums: $e', name: 'ChartsProvider');
    } finally {
      _isLoadingAlbums = false;
      notifyListeners();
    }
  }
}

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/artist_pages.dart'
    show albumFromJson, albumToJson, trackFromJson, trackToJson;
import '../../core/services/song_lists.dart';
import '../../core/utils/app_logger.dart';
import '../../domain/entities/album.dart';
import '../../domain/entities/video.dart';
import '../datasources/remote/charts_remote_datasource.dart';

class ChartsRepositoryImpl {
  final ChartsRemoteDataSource remoteDataSource;

  ChartsRepositoryImpl({required this.remoteDataSource});

  /// Finds a chart's songs on YouTube Music and remembers them, so a song is
  /// looked up once however long it stays on the chart.
  SongLists? songLists;

  Future<String?> searchArtistId(String artistName) async {
    final results =
        await remoteDataSource.youtubeDataSource.searchArtists(artistName);
    return results.isEmpty ? null : results.first.id;
  }

  static const _albumsKey = 'albums_by_artist_v1';
  static const _keepAlbumsFor = Duration(days: 1);
  Map<String, dynamic>? _albums;

  /// The first albums a search for [artist] finds, looked up once a day.
  /// Throws when it can't be asked.
  Future<List<Album>> albumsOf(String artist) async {
    final prefs = await SharedPreferences.getInstance();
    final all = _albums ??= _readAlbums(prefs);
    final now = DateTime.now();
    if (all[artist] case final saved?) {
      final at = DateTime.fromMillisecondsSinceEpoch(saved['at'] as int);
      if (now.difference(at) < _keepAlbumsFor) {
        return [for (final a in saved['albums'] as List) albumFromJson(a)];
      }
    }
    final found =
        await remoteDataSource.youtubeDataSource.searchAlbums(artist);
    all[artist] = {
      'at': now.millisecondsSinceEpoch,
      'albums': [for (final a in found.take(10)) albumToJson(a)],
    };
    all.removeWhere((_, saved) =>
        now.millisecondsSinceEpoch - (saved['at'] as int) >
        _keepAlbumsFor.inMilliseconds);
    await prefs.setString(_albumsKey, jsonEncode(all));
    return found;
  }

  static Map<String, dynamic> _readAlbums(SharedPreferences prefs) {
    try {
      return jsonDecode(prefs.getString(_albumsKey) ?? '{}')
          as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  /// The songs on a country's chart. They have no id yet: see [match].
  Future<List<Track>> regionChart(String countryCode,
      {bool forceRefresh = false}) {
    final cc = countryCode.toLowerCase();
    return _saved('charts_${cc}_v4', const Duration(days: 1), forceRefresh,
        () => remoteDataSource.regionChart(cc));
  }

  /// [song] as it is on YouTube Music. Null when it isn't there, or when it
  /// couldn't be asked: then [isMatched] is false.
  Future<Track?> match(Track song) async => await songLists?.match(song);

  bool isMatched(Track song) => songLists?.isMatched(song) ?? false;

  /// The first song of the world's chart, for when there is nothing else to
  /// start from.
  Future<List<Track>> getGlobalTopSongs({bool forceRefresh = false}) async {
    final chart = await _saved('charts_global_v4', const Duration(days: 3),
        forceRefresh, remoteDataSource.globalChart);
    for (final song in chart.take(5)) {
      if (await match(song) case final found?) return [found];
    }
    return const [];
  }

  /// The chart kept as [key], read again once it is older than [keepFor]. An
  /// old one is better than none.
  Future<List<Track>> _saved(String key, Duration keepFor, bool forceRefresh,
      Future<List<Track>> Function() read) async {
    final prefs = await SharedPreferences.getInstance();
    List<Track>? saved;
    DateTime? at;
    try {
      if (prefs.getString(key) case final text?) {
        final json = jsonDecode(text);
        at = DateTime.fromMillisecondsSinceEpoch(json['at'] as int);
        saved = [for (final t in json['songs'] as List) trackFromJson(t)];
      }
    } catch (e) {
      AppLogger.log('Saved chart $key unreadable: $e',
          name: 'ChartsRepository');
    }
    if (saved != null &&
        !forceRefresh &&
        DateTime.now().difference(at!) < keepFor) {
      return saved;
    }
    try {
      final songs = await read();
      if (songs.isNotEmpty) {
        await prefs.setString(
            key,
            jsonEncode({
              'at': DateTime.now().millisecondsSinceEpoch,
              'songs': [for (final t in songs) trackToJson(t)],
            }));
        return songs;
      }
    } catch (e) {
      AppLogger.log('Could not read the chart $key: $e',
          name: 'ChartsRepository');
    }
    return saved ?? const [];
  }
}

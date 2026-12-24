import '../../../core/constants/stream_quality.dart';
import '../../../core/services/artist_learner.dart';
import '../../../core/services/search_gate.dart';
import '../../../core/utils/normalise.dart';

import 'dart:async';
import 'package:zyp_music/core/utils/app_logger.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart'
    hide Playlist, Video;
import 'package:dart_ytmusic_api/yt_music.dart' as ytm;
import 'package:dart_ytmusic_api/types.dart' as ytm_types;
import 'package:dart_ytmusic_api/parsers/video_parser.dart';
import 'package:dart_ytmusic_api/utils/traverse.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../domain/entities/album.dart';
import '../../../domain/entities/artist.dart';
import '../../../domain/entities/playlist.dart';
import '../../../domain/entities/video.dart' show Track;
import '../../models/playlist_model.dart';
import '../../models/video_model.dart';
import '../../../service/auth_service.dart';
import '../../../core/utils/thumbnail_url.dart';
import '../../../core/utils/album_match.dart';
import 'authenticated_client.dart';
import 'youtube_audio_extractor.dart';

class YoutubeRemoteDataSource {
  static const _timeout = Duration(seconds: 30);

  static YoutubeRemoteDataSource? _instance;
  static YoutubeRemoteDataSource? get instance => _instance;

  final AuthService _authService;
  late YoutubeExplode _yt;
  late ytm.YTMusic _ytMusic;

  /// The YouTube Music client, set up. Its set-up needs the internet, so one
  /// that failed (the app was opened offline) is tried again here. Without
  /// it every request is refused, long after the internet is back.
  Future<ytm.YTMusic> get ytMusic async {
    if (!_ytMusic.hasInitialized) {
      await (_settingUp ??= _ytMusic
          .initialize(cookies: _cookies)
          .timeout(const Duration(seconds: 10))
          .whenComplete(() => _settingUp = null));
      final region = _region;
      if (region != null) _ytMusic.config['GL'] = region;
    }
    return _ytMusic;
  }

  Future<void>? _settingUp;
  String? _cookies;
  String? _region;

  YoutubeRemoteDataSource({AuthService? authService})
      : _authService = authService ?? AuthService() {
    _instance = this;
  }

  /// The package makes its web client the first time this runs, and has no
  /// other way to be given one.
  static ytm.YTMusic _gatedYtMusic() {
    final inner = http.Client();
    return http.runWithClient(ytm.YTMusic.new, () => SearchGateClient(inner));
  }

  Future<void> init() async {
    await SearchGate.instance.load();
    final cookieHeader = await _authService.getCookieHeader();
    _cookies = cookieHeader == null || cookieHeader.isEmpty ? null : cookieHeader;
    if (cookieHeader != null && cookieHeader.isNotEmpty) {
      final inner = AuthenticatedClient(cookieHeader: cookieHeader);
      final ytHttp = YoutubeHttpClient(inner);
      _yt = YoutubeExplode(httpClient: ytHttp);
      _ytMusic = _gatedYtMusic();
    } else {
      final inner = http.Client();
      final ytHttp = YoutubeHttpClient(inner);
      _yt = YoutubeExplode(httpClient: ytHttp);
      _ytMusic = _gatedYtMusic();
    }
    // In the background: nothing waits for it but the calls that need it.
    unawaited(ytMusic.then((_) {}, onError: (Object e) {
      AppLogger.log('Failed to initialize YTMusic (possibly offline): $e', name: 'YoutubeRemoteDataSource');
    }));
  }

  /// Rebuilds the YouTube + YTMusic clients against a fresh cookie read.
  ///
  /// Called by [ConnectivityService] when the device transitions from
  /// `offline -> online`, so the clients that were initialised against
  /// a dead radio at app start are replaced with a working pair before
  /// the next search / stream / metadata call lands.
  ///
  /// Safe to call repeatedly; the existing `_yt` client is closed before
  /// the new one is constructed. No audio playback is touched.
  Future<void> refreshNetworkClientHeaders() async {
    try {
      _yt.close();
    } catch (_) {
      // The previous client may already be closed (e.g. first launch
      // where `init` succeeded end-to-end). Swallow — we are about to
      // overwrite the reference anyway.
    }
    await init();
    AppLogger.log(
      'Network client headers refreshed after connectivity restoration',
      name: 'YoutubeRemoteDataSource',
    );
  }

  /// YouTube Music's own playlists open only as a page, with VL in front. The
  /// library adds that to listeners' playlists alone.
  static String _pageOf(String playlistId) =>
      playlistId.startsWith('RDCLAK') ? 'VL$playlistId' : playlistId;

  Future<PlaylistModel> getPlaylist(String playlistId) async {
    var attempt = 0;
    final stopwatch = Stopwatch()..start();

    while (true) {
      attempt++;
      try {
        try {
          // Try YT Music API first (fixes YouTube Music playlists)
          final page = _pageOf(playlistId);
          final p = await (await ytMusic).getPlaylist(page).timeout(_timeout);
          final videos = await (await ytMusic).getPlaylistVideos(page).timeout(_timeout);
          
          final tracks = <TrackModel>[];
          for (var i = 0; i < videos.length; i++) {
            final v = videos[i];
            tracks.add(TrackModel(
              id: v.videoId,
              title: v.name,
              author: cleanArtistName(v.artist.name),
              durationSeconds: v.duration,
              thumbnailUrl: v.thumbnails.lastOrNull?.url,
              index: i,
            ));
          }
          
          return PlaylistModel(
            id: playlistId,
            title: p.name,
            author: cleanArtistName(p.artist.name),
            thumbnailUrl: p.thumbnails.lastOrNull?.url,
            videoCount: p.videoCount,
            tracks: tracks,
          );
        } catch (e) {
          AppLogger.log('YT Music playlist fetch failed for $playlistId: $e, falling back to YoutubeExplode', name: 'YoutubeRemoteDataSource');
          // Fallback to YoutubeExplode
          final ytPlaylist = await _yt.playlists
              .get(playlistId)
              .timeout(_timeout);

          final title = ytPlaylist.title;
          final author = ytPlaylist.author;

          final videos = await () async {
            try {
              return await _yt.playlists
                  .getVideos(playlistId)
                  .toList()
                  .timeout(_timeout);
            } catch (e) {
              AppLogger.log('Playlist videos fetch failed for $playlistId (attempt $attempt): $e',
                  name: 'YoutubeRemoteDataSource');
              return <dynamic>[];
            }
          }();

          if (videos.isEmpty) {
            if (playlistId.startsWith('OLAK')) {
              throw Exception('This album format is no longer supported by YouTube due to recent changes. Please delete it from your library/history and search for the album again.');
            }
            throw Exception('No videos found for playlist/mix $playlistId');
          }

          final tracks = <TrackModel>[];
          for (var i = 0; i < videos.length; i++) {
            final video = videos[i];
            tracks.add(TrackModel(
              id: video.id.value,
              title: video.title,
              author: cleanArtistName(video.author),
              durationSeconds: video.duration?.inSeconds,
              thumbnailUrl: video.thumbnails.mediumResUrl,
              index: i,
            ));
          }

          final thumbnailUrl = tracks.isNotEmpty ? tracks.first.thumbnailUrl : null;

          return PlaylistModel(
            id: playlistId,
            title: title,
            author: cleanArtistName(author),
            thumbnailUrl: thumbnailUrl,
            videoCount: tracks.length,
            tracks: tracks,
          );
        }
      } on TimeoutException {
        AppLogger.log('Attempt $attempt timed out for playlist $playlistId',
            name: 'YoutubeRemoteDataSource');
        if (attempt >= 3 || stopwatch.elapsed > const Duration(seconds: 45)) {
          rethrow;
        }
        await Future.delayed(Duration(seconds: 2 * attempt));
      } on Exception catch (e) {
        final msg = e.toString();
        AppLogger.log('Playlist fetch attempt $attempt failed for $playlistId: $msg',
            name: 'YoutubeRemoteDataSource');
        if (attempt >= 3 || stopwatch.elapsed > const Duration(seconds: 45)) {
          rethrow;
        }
        await Future.delayed(Duration(seconds: 2 * attempt));
      }
    }
  }

  Future<TrackModel> getVideo(String videoId) async {
    final video = await _yt.videos.get(videoId);
    return TrackModel(
      id: video.id.value,
      title: video.title,
      author: cleanArtistName(video.author),
      durationSeconds: video.duration?.inSeconds,
      thumbnailUrl: video.thumbnails.mediumResUrl,
      index: 0,
    );
  }

  Future<String> getAudioUrl(
    String videoId, {
    String quality = StreamQuality.asSet,
    String? format,
  }) async {
    var attempt = 0;
    final stopwatch = Stopwatch()..start();
    while (true) {
      try {
        String? url = await YoutubeAudioExtractor.instance
            .getAudioUrl(videoId, quality: quality, format: format);
        
        if (url == null) {
          try {
            AppLogger.log('Falling back to ytMusic.getSong for $videoId', name: 'YoutubeRemoteDataSource');
            final song = await (await ytMusic).getSong(videoId);
            final adaptive = song.adaptiveFormats ?? [];
            for (var f in adaptive) {
              if (f['mimeType']?.toString().contains('audio/') == true) {
                final audioUrl = f['url']?.toString();
                if (audioUrl != null && audioUrl.isNotEmpty) {
                  url = audioUrl;
                  AppLogger.log('Successfully extracted URL from ytMusic fallback', name: 'YoutubeRemoteDataSource');
                  break;
                }
              }
            }
          } catch (e) {
            AppLogger.log('ytMusic fallback failed: $e', name: 'YoutubeRemoteDataSource');
          }
        }

        if (url != null) {
          unawaited(_verifyUrl(url).then((verified) {
            if (!verified) {
              AppLogger.log('Background verification failed for $videoId', name: 'YoutubeRemoteDataSource');
            }
          }));
          return url;
        }

        throw Exception('No playable audio streams available for video $videoId');
      } on TimeoutException {
        attempt++;
        AppLogger.log('Attempt $attempt timed out for video $videoId',
            name: 'YoutubeRemoteDataSource');
        if (attempt >= 3 || stopwatch.elapsed > const Duration(seconds: 45)) {
          rethrow;
        }
        await Future.delayed(Duration(seconds: 2 * attempt));
      } on Exception catch (e) {
        attempt++;
        final msg = e.toString();
        if (attempt >= 3 || stopwatch.elapsed > const Duration(seconds: 45)) {
          AppLogger.log('All $attempt attempts failed for video $videoId: $msg',
              name: 'YoutubeRemoteDataSource');
          rethrow;
        }
        if (msg.contains('requestLimit') || msg.contains('429')) {
          AppLogger.log('Rate limited on attempt $attempt for video $videoId',
              name: 'YoutubeRemoteDataSource');
          await Future.delayed(Duration(seconds: 2 * attempt));
        } else if (msg.contains('ClientException') || msg.contains('Connection closed')) {
          AppLogger.log('Connection error on attempt $attempt for video $videoId',
              name: 'YoutubeRemoteDataSource');
          await Future.delayed(Duration(seconds: 2 * attempt));
        } else {
          AppLogger.log('Non-retryable error on attempt $attempt for video $videoId: $msg',
              name: 'YoutubeRemoteDataSource');
          rethrow;
        }
      }
    }
  }

  Future<bool> _verifyUrl(String url) async {
    try {
      final client = http.Client();
      final req = http.Request('GET', Uri.parse(url));
      req.headers['User-Agent'] = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/125.0.0.0 Safari/537.36';
      req.headers['Range'] = 'bytes=0-1'; // Request minimal data
      
      final http.StreamedResponse resp;
      try {
        resp = await client.send(req).timeout(const Duration(seconds: 10));
        await resp.stream.drain();
      } finally {
        client.close();
      }
      
      if (resp.statusCode >= 200 && resp.statusCode < 400) {
        return true;
      }
      AppLogger.log('URL verification failed with status: ${resp.statusCode}', name: 'YoutubeRemoteDataSource');
      return false;
    } catch (e) {
      AppLogger.log('URL verification threw: $e', name: 'YoutubeRemoteDataSource');
      return false;
    }
  }

  Future<List<TrackModel>> search(String query) async {
    // Append 'official audio' or 'music' to prioritize high-quality tracks if not already present
    var searchQuery = query;
    if (!searchQuery.toLowerCase().contains('official') && !searchQuery.toLowerCase().contains('music')) {
      searchQuery = '$searchQuery official audio';
    }
    
    final prefs = await SharedPreferences.getInstance();
    final explicitFilter = prefs.getString('explicitFilter') ?? 'both';
    if (explicitFilter == 'clean') {
      searchQuery = '$searchQuery clean';
    } else if (explicitFilter == 'explicit') {
      searchQuery = '$searchQuery explicit';
    }
    
    final results = await _yt.search.search(searchQuery);
    final tracks = <TrackModel>[];
    
    void addVideos(Iterable videos) {
      for (final video in videos) {
        String author = video.author;
        String? album;
        if (author.endsWith(' - Topic')) {
          author = author.replaceAll(' - Topic', '');
        }
        
        tracks.add(TrackModel(
          id: video.id.value,
          title: video.title,
          author: cleanArtistName(author),
          album: album,
          durationSeconds: video.duration?.inSeconds,
          thumbnailUrl: video.thumbnails.mediumResUrl,
          index: tracks.length,
        ));
      }
    }

    addVideos(results);

    // Fetch up to 2 additional pages to ensure >20 results
    try {
      var currentPage = results;
      for (int i = 0; i < 2; i++) {
        final nextPage = await currentPage.nextPage();
        if (nextPage != null && nextPage.isNotEmpty) {
          addVideos(nextPage);
          currentPage = nextPage;
        } else {
          break;
        }
      }
    } catch (e) {
      AppLogger.log('Ignored error at youtube_remote_datasource:358: $e', name: 'Ignored');
    }

    return tracks;
  }

  Future<List<TrackModel>> searchTracks(String query) async {
    // Pagination: `dart_ytmusic_api` 1.3.6's `searchSongs`
    // signature is `(String query)` only — there is no
    // `limit`/`offset` parameter and no continuation-token
    // accessor. The upstream response is capped at the
    // library's default page size; the UI's
    // infinite-scroll handler therefore re-invokes this
    // method with a refined query rather than paging the
    // same query. If a future version exposes pagination,
    // thread the `limit`/`page` arguments through here.
    
    var searchQuery = query;
    final prefs = await SharedPreferences.getInstance();
    final explicitFilter = prefs.getString('explicitFilter') ?? 'both';
    if (explicitFilter == 'clean') {
      searchQuery = '$searchQuery clean';
    } else if (explicitFilter == 'explicit') {
      searchQuery = '$searchQuery explicit';
    }

    final results = await (await ytMusic).searchSongs(searchQuery);
    final tracks = <TrackModel>[];

    for (var i = 0; i < results.length; i++) {
      final song = results[i];
      final albumId = song.album?.albumId ?? '';
      tracks.add(TrackModel(
        id: song.videoId,
        title: song.name,
        author: cleanArtistName(song.artist.name),
        album: song.album?.name,
        albumId: albumId.isEmpty ? null : albumId,
        durationSeconds: song.duration,
        thumbnailUrl: rewriteThumbnailSize(song.thumbnails.lastOrNull?.url),
        index: i,
      ));
    }

    // Removed YoutubeExplode generic search fallback to keep tracks pure YT Music.

    return tracks;
  }

  /// Songs matching [query] with the album each is on.
  Future<List<SongOnAlbum>> searchSongAlbums(String query) async => [
        for (final s in await (await ytMusic).searchSongs(query))
          (
            id: s.videoId,
            title: s.name,
            artist: s.artist.name,
            albumId: s.album?.albumId,
          ),
      ];

  Future<List<Album>> searchAlbums(String query) async {
    // Pagination: `dart_ytmusic_api` 1.3.6's `searchAlbums`
    // signature is `(String query)` only — no
    // `limit`/`offset` and no continuation-token
    // accessor. Same constraint as `searchTracks` above.
    final results = await (await ytMusic).searchAlbums(query);
    return results.map((a) => Album(
      id: a.albumId, // We use albumId to fetch album tracks later
      title: a.name,
      artistName: a.artist.name,
      year: a.year?.toString(),
      thumbnailUrl: rewriteThumbnailSize(a.thumbnails.lastOrNull?.url),
    )).toList();
  }

  Future<List<Artist>> searchArtists(String query) async {
    // Pagination: `dart_ytmusic_api` 1.3.6's `searchArtists`
    // signature is `(String query)` only — no
    // `limit`/`offset` and no continuation-token
    // accessor. Same constraint as `searchTracks` above.
    final results = await (await ytMusic).searchArtists(query);
    return results.map((a) => Artist(
      id: a.artistId,
      name: a.name,
      thumbnailUrl: rewriteThumbnailSize(a.thumbnails.lastOrNull?.url),
    )).toList();
  }

  /// The artists YouTube Music lists as similar to the first of [names] it
  /// has: the one who made [title] if that is found, since names are shared.
  /// Null when it has none of them. Read from the artist page itself: the
  /// package's own `similarArtists` is often a row of playlists.
  Future<Similar?> similarArtists(List<String> names, {String? title}) async {
    for (final name in names) {
      if (title != null && title.isNotEmpty) {
        final id = (await (await ytMusic).searchSongs('$name $title'))
            .where((s) => ArtistLookup.sameSong(title, name, s.name, s.artist.name))
            .map((s) => s.artist.artistId)
            .nonNulls
            .firstOrNull;
        if (id != null) {
          return (name: name, similar: await similarTo(id), bySong: true);
        }
      }
      final want = artistKey(name).replaceAll(' ', '');
      final hit = (await (await ytMusic).searchArtists(name))
          .where((a) => artistKey(a.name).replaceAll(' ', '') == want)
          .firstOrNull;
      if (hit == null) continue;
      return (name: hit.name, similar: await similarTo(hit.artistId), bySong: false);
    }
    return null;
  }

  /// The artists on the "Fans might also like" row of an artist's page.
  Future<List<String>> similarTo(String artistId) async => artistCards(
      await (await ytMusic).constructRequest('browse', body: {'browseId': artistId}));

  /// What an artist's page leads to: the artists on "Fans might also like",
  /// and the playlists YouTube Music itself put them on.
  Future<({List<String> artists, List<Playlist> playlists})> relatedTo(
      String artistId) async {
    final page = await (await ytMusic)
        .constructRequest('browse', body: {'browseId': artistId});
    return (artists: artistCards(page), playlists: playlistCards(page));
  }

  /// YouTube Music's own playlists among the cards of a page. Those made by
  /// the artist are mostly their albums over again.
  static List<Playlist> playlistCards(Object? page) {
    final found = <String, Playlist>{};
    void walk(Object? x) {
      if (x is List) return x.forEach(walk);
      if (x is! Map) return;
      final card = x['musicTwoRowItemRenderer'];
      if (card is Map) {
        final run = card['title']?['runs']?[0];
        final id = run?['navigationEndpoint']?['browseEndpoint']?['browseId'];
        if (id is String && id.startsWith('VLRDCLAK')) {
          final covers = card['thumbnailRenderer']?['musicThumbnailRenderer']
              ?['thumbnail']?['thumbnails'];
          found[id] = Playlist(
            id: id.substring(2),
            title: run['text'].toString().trim(),
            author: 'YouTube Music',
            thumbnailUrl: covers is List && covers.isNotEmpty
                ? rewriteThumbnailSize(covers.last['url'] as String?)
                : null,
          );
        }
      }
      x.values.forEach(walk);
    }

    walk(page);
    return found.values.toList();
  }

  /// The names on the artist cards anywhere in a YouTube Music page.
  static List<String> artistCards(Object? page) {
    final names = <String>[];
    void walk(Object? x) {
      if (x is List) return x.forEach(walk);
      if (x is! Map) return;
      final card = x['musicTwoRowItemRenderer'];
      if (card is Map) {
        final run = card['title']?['runs']?[0];
        final type = run?['navigationEndpoint']?['browseEndpoint']
                ?['browseEndpointContextSupportedConfigs']
            ?['browseEndpointContextMusicConfig']?['pageType'];
        if (type == 'MUSIC_PAGE_TYPE_ARTIST') names.add(run['text'].toString());
      }
      x.values.forEach(walk);
    }

    walk(page);
    return names;
  }

  /// The first hundred or so songs of a YouTube Music playlist, in a single
  /// request. [getPlaylist] asks for all of them, and for more than songs.
  Future<List<({Track song, String? artistId})>> playlistSongs(String playlistId) async {
    final page = await (await ytMusic).constructRequest('browse', body: {
      'browseId': playlistId.startsWith('VL') ? playlistId : 'VL$playlistId',
    });
    final songs = traverseList(
      page,
      ['musicPlaylistShelfRenderer', 'musicResponsiveListItemRenderer'],
    ).map(VideoParser.parsePlaylistVideo).nonNulls;
    return [
      for (final s in songs)
        (
          artistId: s.artist.artistId,
          song: Track(
            id: s.videoId,
            title: s.name,
            author: cleanArtistName(s.artist.name),
            duration:
                s.duration == null ? null : Duration(seconds: s.duration!),
            thumbnailUrl: rewriteThumbnailSize(s.thumbnails.lastOrNull?.url),
          ),
        ),
    ];
  }

  Future<List<PlaylistModel>> searchPlaylists(String query) async {
    // Pagination: `dart_ytmusic_api` 1.3.6's `searchPlaylists`
    // signature is `(String query)` only — no
    // `limit`/`offset` and no continuation-token
    // accessor. Same constraint as `searchTracks` above.
    final results = await (await ytMusic).searchPlaylists(query);
    return results.map((p) => PlaylistModel(
      id: p.playlistId,
      title: p.name,
      author: cleanArtistName(p.artist.name),
      thumbnailUrl: rewriteThumbnailSize(p.thumbnails.lastOrNull?.url),
      videoCount: 0,
    )).toList();
  }

  Future<ytm_types.AlbumFull> getAlbum(String albumId) async {
    return await (await ytMusic).getAlbum(albumId);
  }

  Future<ytm_types.ArtistFull> getArtist(String artistId) async {
    return await (await ytMusic).getArtist(artistId);
  }

  Future<List<ytm_types.SongDetailed>> getArtistSongs(String artistId) async {
    return await (await ytMusic).getArtistSongs(artistId);
  }

  Future<ytm_types.PlaylistFull> getPlaylistFull(String playlistId) async {
    return await (await ytMusic).getPlaylist(_pageOf(playlistId));
  }

  Future<List<ytm_types.UpNextsDetails>> getUpNexts(String videoId) async {
    return await (await ytMusic).getUpNexts(videoId);
  }

  void setGl(String code) {
    _region = code;
    _ytMusic.config['GL'] = code;
    AppLogger.log('GL set to $code on live YTMusic instance', name: 'YoutubeRemoteDataSource');
  }

  void dispose() {
    _yt.close();
  }
}

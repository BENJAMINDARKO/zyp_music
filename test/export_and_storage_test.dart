import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:zyp_music/core/constants/stream_quality.dart';
import 'package:zyp_music/core/services/hybrid_cache_service.dart';
import 'package:zyp_music/data/datasources/local/playlist_database.dart';
import 'package:zyp_music/data/datasources/remote/youtube_audio_extractor.dart';
import 'package:zyp_music/data/models/cache_tracker_model.dart';
import 'package:zyp_music/data/models/video_model.dart';
import 'package:zyp_music/domain/entities/album.dart';
import 'package:zyp_music/domain/entities/video.dart';
import 'package:zyp_music/domain/repositories/audio_repository.dart';
import 'package:zyp_music/presentation/providers/download_provider.dart';
import 'package:zyp_music/presentation/providers/settings_provider.dart';
import 'package:zyp_music/service/download_service.dart';

const _m4a = [0, 0, 0, 24, 0x66, 0x74, 0x79, 0x70, 1, 2, 3, 4];
const _webm = [0x1A, 0x45, 0xDF, 0xA3, 1, 2, 3, 4, 5, 6, 7, 8];

/// Serves songs from files; a song without one fails, as when offline.
class _Repo implements AudioRepository {
  _Repo(this.dir);
  final Directory dir;
  final asked = <String>[];

  @override
  Future<({String url, bool fromCache})> getAudioUrl(Track track,
      {String quality = 'adaptive', String? format}) async {
    asked.add(quality);
    final file = File('${dir.path}/${track.id}');
    if (!file.existsSync()) throw const SocketException('offline');
    return (url: 'file://${file.path}', fromCache: true);
  }

  @override
  Future<String?> getLyrics(Track track) async => null;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Directory out;
  late _Repo repo;
  late SettingsProvider settings;
  late PlaylistDatabase db;
  late DownloadService service;

  const one = Track(id: 'one', title: 'AC/DC: Live?', author: 'Band');
  const two = Track(id: 'two', title: 'Second', author: 'Band');
  const missing = Track(id: 'missing', title: 'Gone', author: 'Band');

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    root = Directory.systemTemp.createTempSync('zyp_export_');
    out = Directory('${root.path}/out')..createSync();
    final src = Directory('${root.path}/src')..createSync();
    File('${src.path}/one').writeAsBytesSync(_m4a);
    File('${src.path}/two').writeAsBytesSync(_webm);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => root.path);
    SharedPreferences.setMockInitialValues(
        {'androidDownloadFolder': out.path});
    settings = SettingsProvider();
    await settings.load();
    databaseFactory = databaseFactoryFfi;
    db = PlaylistDatabase.forTesting('${root.path}/library.db');
    repo = _Repo(src);
    service = DownloadService(
        audioRepository: repo, database: db, settingsProvider: settings);
  });

  tearDown(() async {
    await db.close();
    await Hive.close();
    try {
      root.deleteSync(recursive: true);
    } catch (_) {}
  });

  Set<String> exported() =>
      out.listSync().map((f) => f.path.split('/').last).toSet();

  test('separate files get safe names and the right extension', () async {
    final r = await service.exportTracks([one, two]);
    expect(r.complete, isTrue);
    expect(exported(), {'Band - AC_DC_ Live_.m4a', 'Band - Second.webm'});
    expect(await service.isExported(one), isTrue);
    await service.removeExportedTrack(one);
    expect(exported(), {'Band - Second.webm'});
  });

  test('a ZIP holds every song, in order', () async {
    final r = await service.exportTracks([one, two], name: 'Band - Hits', asZip: true);
    expect(r.message, 'Exported 2 songs to ${out.path}/Band - Hits.zip');
    expect(exported(), {'Band - Hits.zip'});
    final zip = ZipDecoder()
        .decodeBytes(File('${out.path}/Band - Hits.zip').readAsBytesSync());
    expect(zip.files.map((f) => f.name),
        ['01 Band - AC_DC_ Live_.m4a', '02 Band - Second.webm']);
    expect(zip.files.last.content, _webm);
  });

  test('a song that fails is reported and the rest still go through', () async {
    final r = await service.exportTracks([one, missing], name: 'Mix', asZip: true);
    expect((r.saved, r.failed), (1, 1));
    expect(r.message, contains('1 of 2 songs'));
  });

  test('nothing is left behind when every song fails', () async {
    final r = await service.exportTracks([missing], name: 'Mix', asZip: true);
    expect(r.message, contains('Nothing was exported'));
    expect(exported(), isEmpty);
  });

  test('albums follow the ZIP setting, and load their songs first', () async {
    final downloads = DownloadProvider(service, HybridCacheService(),
        exportsAsZip: () => settings.exportAsZip);
    const card = Album(id: 'al', title: 'Hits', artistName: 'Band');
    Future<Album> load(String _) async => const Album(
        id: 'al', title: 'Hits', artistName: 'Band', tracks: [one, two]);

    await downloads.exportAlbum(card, load: load);
    expect(exported(), hasLength(2));
    expect(downloads.isAlbumExported(card), isTrue);
    await downloads.unexportAlbum(card);
    expect(exported(), isEmpty);

    await settings.setBoolSetting('exportAsZip', true);
    await downloads.exportAlbum(card, load: load);
    expect(exported(), {'Band - Hits.zip'});
    expect(downloads.isAlbumExported(card), isTrue);
    expect(downloads.isAlbumExporting(card), isFalse);
  });

  test('downloads and exports ask for the download quality', () async {
    await service.exportTracks([one]);
    await settings.setStringSetting(StreamQuality.downloadKey, StreamQuality.low);
    await service.exportTracks([two]);
    await service.downloadTrack(one, 'list');
    expect(repo.asked, [StreamQuality.asSet, StreamQuality.low, StreamQuality.low]);
  });

  test('quality picks the closest stream', () {
    num pick(String q) => YoutubeAudioExtractor.closestToQuality<int>(
        [250000, 129000, 50000], q, (b) => b)!;
    expect(pick(StreamQuality.best), 250000);
    expect(pick(StreamQuality.normal), 129000);
    expect(pick(StreamQuality.low), 50000);
  });

  test('choices saved by older versions still mean something', () async {
    SharedPreferences.setMockInitialValues({
      'downloadQuality': 'FLAC Lossless',
      'bulkDownloadMethod': 'ZIP Archive',
      'androidDownloadFolder': 'content://old',
      'scrobbleThreshold': 100,
    });
    final s = SettingsProvider();
    await s.load();
    expect(s.downloadQuality, StreamQuality.best);
    expect(s.exportAsZip, isTrue);
    expect(s.exportFolder, SettingsProvider.defaultExportFolder);
    expect(s.scrobbleThreshold, SettingsProvider.maxScrobbleThreshold);
  });

  test('file names fit the file system', () {
    final name = DownloadService.sanitizeFilename('é' * 400);
    expect(utf8.encode(name).length, lessThanOrEqualTo(180));
    expect(DownloadService.sanitizeFilename('...'), 'Untitled');
  });

  test('clearing loaded songs keeps liked, downloaded and current ones',
      () async {
    final cache = Directory('${root.path}/audio_cache')..createSync();
    for (final id in ['loose', 'liked', 'saved', 'playing']) {
      File('${cache.path}/$id.m4a').writeAsBytesSync(_m4a);
    }
    final arriving = File('${cache.path}/new.m4a.part')..writeAsBytesSync(_m4a);
    await db.toggleFavoriteTrack(TrackModel(id: 'liked', title: 'L', author: 'A'));
    await db.markTrackDownloaded('saved', 'p', '${cache.path}/saved.m4a', title: 'S');
    final service = HybridCacheService(libraryDatabase: db);

    final cleared = await service.clearLoadedSongs(keep: {'playing'});
    expect(cleared, (songs: 1, bytes: _m4a.length));
    expect(File('${cache.path}/loose.m4a').existsSync(), isFalse);
    for (final id in ['liked', 'saved', 'playing']) {
      expect(File('${cache.path}/$id.m4a').existsSync(), isTrue, reason: id);
    }
    expect(arriving.existsSync(), isTrue);
  });

  test('only songs with audio on the phone count as loaded', () async {
    Hive.init(root.path);
    if (!Hive.isAdapterRegistered(1)) {
      Hive.registerAdapter(CacheTrackerModelAdapter());
    }
    final cache = Directory('${root.path}/audio_cache')..createSync();
    for (final id in ['loaded', 'found']) {
      File('${cache.path}/$id.m4a').writeAsBytesSync(_m4a);
    }
    await db.markTrackDownloaded('saved', 'p', '/elsewhere.m4a', title: 'S');
    final before = await Hive.openBox<CacheTrackerModel>(
        HybridCacheService.boxName);
    for (final id in ['loaded', 'saved', 'lyricsOnly']) {
      await before.put(id, CacheTrackerModel(trackId: id, cachedAt: 1));
    }
    final service = HybridCacheService(libraryDatabase: db);
    await service.init();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(service.getCachedTrackIds(),
        unorderedEquals(['loaded', 'saved', 'found']));

    await service.setLyrics('skipped', '[00:01.00]Words');
    expect(service.isCached('skipped'), isFalse);
    await service.setLyrics('loaded', '[00:01.00]Words');
    expect(service.getLyrics('loaded'), '[00:01.00]Words');
    await Hive.close();
  });
}

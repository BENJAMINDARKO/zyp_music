import 'package:zyp_music/presentation/providers/settings_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:zyp_music/core/services/genre_families.dart';
import 'package:zyp_music/presentation/providers/discovery_provider.dart';
import 'package:zyp_music/presentation/providers/charts_provider.dart';
import 'package:zyp_music/core/services/hybrid_cache_service.dart';
import 'package:zyp_music/presentation/providers/download_provider.dart';
import 'package:zyp_music/domain/entities/video.dart';
import 'package:zyp_music/domain/entities/album.dart';
import 'package:zyp_music/domain/entities/playlist.dart';
import 'package:zyp_music/presentation/providers/player_provider.dart';
import 'package:zyp_music/ui/screens/music_now_screen.dart';

class _MockChartsProvider extends ChangeNotifier implements ChartsProvider {
  @override
  String get region => 'GH';
  @override
  void configureRegion({required String region, required bool localOnly, Future<String?> Function(Track track)? countryOf}) {}
  @override
  void setTaste({required Future<List<String>> Function() artists, required Future<List<Track>> Function(List<Track> songs) order, Future<List<Album>> Function()? albums}) {}
  @override void picksChanged() {}
  @override
  List<Track> get regionTopSongs => [
        Track(
          id: 'tr1',
          title: 'Trending Track 1',
          author: 'Artist A',
          thumbnailUrl: 'http://example.com/t1.jpg',
        ),
      ];
  @override List<Track> get globalTopSongs => [];
  @override List<Album> get featuredAlbums => [];
  @override List<String> get regionTopArtists => [];
  @override bool get isLoadingRegion => false;
  @override bool get isLoadingGlobal => false;
  @override bool get isLoadingAlbums => false;
  @override Future<String?> searchArtistId(String artistName) async => null;
  @override Future<void> fetchRegionTopSongs({bool forceRefresh = false}) async {}
  @override Future<void> fetchGlobalTopSongs({bool forceRefresh = false}) async {}
  @override Future<void> fetchFeaturedAlbums({bool forceRefresh = false}) async {}
}

class _Discovery extends ChangeNotifier implements DiscoveryProvider {
  _Discovery({this.newReleases = const [], this.playlists = const []});
  final List<Playlist> playlists;
  int loads = 0;
  final opened = <String>[];

  @override
  final List<({Album album, bool single})> newReleases;
  @override
  List<GenreFamily> get genres => [familyById('highlife')!];
  @override
  bool isLoading(String id) => false;
  @override
  bool hasFailed(String id) => false;
  @override
  Feed? feedOf(String id) => id == DiscoveryProvider.genrePlaylists
      ? Feed(playlists: playlists)
      : null;
  @override
  Future<void> loadReleases({bool again = false}) async => loads++;
  @override
  Future<void> load(String id, {bool again = false}) async => opened.add(id);
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _MockPlayerProvider extends ChangeNotifier implements PlayerProvider {
  @override Track? get currentTrack => null;
  @override ValueNotifier<Duration> get positionNotifier => ValueNotifier(Duration.zero);
  @override dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MockDownloadProvider extends ChangeNotifier implements DownloadProvider {
  @override dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _MockHybridCacheService extends ChangeNotifier implements HybridCacheService {
  @override bool isCached(String trackId) => false;
  @override bool isDownloadedInSqlite(String trackId) => false;
  @override Stream<CachedStateEvent> get stateStream => const Stream.empty();
  @override CachedState getCachedState(String trackId) => CachedState.idle;
  @override dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  Future<void> open(
    WidgetTester tester, {
    required ChartsProvider charts,
    required DiscoveryProvider discovery,
    bool visible = true,
  }) async {
    tester.view.physicalSize = const Size(480, 1700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => SettingsProvider()),
        ChangeNotifierProvider<ChartsProvider>.value(value: charts),
        ChangeNotifierProvider<DiscoveryProvider>.value(value: discovery),
        ChangeNotifierProvider<PlayerProvider>.value(value: _MockPlayerProvider()),
        ChangeNotifierProvider<DownloadProvider>.value(value: _MockDownloadProvider()),
        ChangeNotifierProvider<HybridCacheService>.value(value: _MockHybridCacheService()),
      ],
      child: MaterialApp(
        home: IndexedStack(
          index: visible ? 0 : 1,
          children: const [MusicNowScreen(), SizedBox()],
        ),
      ),
    ));
    await tester.pump();
  }

  const release = (
    album: Album(id: 'al1', title: 'Iron Boy', artistName: 'Black Sherif'),
    single: false,
  );

  testWidgets('new releases, then the chart, then moods and genres',
      (tester) async {
    await open(tester,
        charts: _MockChartsProvider(),
        discovery: _Discovery(newReleases: [
          release
        ], playlists: [
          Playlist(id: 'RDCLAK1', title: 'Highlife Now', author: 'YouTube Music')
        ]));

    expect(find.text('Album · Black Sherif'), findsOneWidget);
    final tops = [
      for (final title in [
        'New from your artists',
        'Playlists in your genres',
        'Popular in Ghana',
        'Moods',
        'Genres',
      ])
        tester.getTopLeft(find.text(title)).dy,
    ];
    expect(tops, [...tops]..sort());
    expect(tester.getTopLeft(find.text('Highlife')).dy,
        tester.getTopLeft(find.text('Afrobeats')).dy,
        reason: 'the listener\'s genre comes first, in the same row');
    expect(tester.getTopLeft(find.text('Highlife')).dx,
        lessThan(tester.getTopLeft(find.text('Afrobeats')).dx));
  });

  testWidgets('releases wait until the tab is opened', (tester) async {
    final discovery = _Discovery();
    await open(tester,
        charts: _EmptyChartsProvider(), discovery: discovery, visible: false);
    expect(discovery.loads, 0);
    await open(tester, charts: _EmptyChartsProvider(), discovery: discovery);
    expect(discovery.loads, greaterThan(0));
  });

  testWidgets('empty sections are hidden, and a genre opens its page',
      (tester) async {
    final discovery = _Discovery();
    await open(tester, charts: _EmptyChartsProvider(), discovery: discovery);
    expect(find.text('New from your artists'), findsNothing);
    expect(find.text('Popular in Ghana'), findsNothing);

    await tester.tap(find.text('Highlife'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(discovery.opened, [DiscoveryProvider.genrePlaylists, 'highlife']);
  });
}

class _EmptyChartsProvider extends ChangeNotifier implements ChartsProvider {
  @override
  String get region => 'GH';
  @override
  void configureRegion({required String region, required bool localOnly, Future<String?> Function(Track track)? countryOf}) {}
  @override
  void setTaste({required Future<List<String>> Function() artists, required Future<List<Track>> Function(List<Track> songs) order, Future<List<Album>> Function()? albums}) {}
  @override void picksChanged() {}
  @override List<Track> get regionTopSongs => [];
  @override List<Track> get globalTopSongs => [];
  @override List<Album> get featuredAlbums => [];
  @override List<String> get regionTopArtists => [];
  @override bool get isLoadingRegion => false;
  @override bool get isLoadingGlobal => false;
  @override bool get isLoadingAlbums => false;
  @override Future<String?> searchArtistId(String artistName) async => null;
  @override Future<void> fetchRegionTopSongs({bool forceRefresh = false}) async {}
  @override Future<void> fetchGlobalTopSongs({bool forceRefresh = false}) async {}
  @override Future<void> fetchFeaturedAlbums({bool forceRefresh = false}) async {}
}


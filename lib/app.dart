import 'presentation/providers/daily_prism_provider.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:audio_service/audio_service.dart';
import 'core/theme/app_theme.dart';
import 'core/audio/dsp_crossfade_engine.dart';
import 'domain/repositories/audio_repository.dart';
import 'domain/repositories/playlist_repository.dart';
import 'presentation/providers/player_provider.dart';
import 'presentation/providers/playlist_provider.dart';
import 'presentation/providers/download_provider.dart';
import 'presentation/providers/home_feed_provider.dart';
import 'presentation/providers/settings_provider.dart';
import 'presentation/providers/miniplayer_visibility_provider.dart';
import 'presentation/providers/equalizer_provider.dart';
import 'presentation/providers/jump_back_in_provider.dart';
import 'presentation/providers/charts_provider.dart';
import 'presentation/providers/discovery_provider.dart';
import 'core/services/artist_pages.dart';
import 'core/services/genre_families.dart';
import 'core/services/song_list_catalogue.dart';
import 'core/services/song_lists.dart';
import 'ui/screens/walkthrough_screen.dart';
import 'data/repositories/charts_repository_impl.dart';
import 'package:zyp_music/domain/entities/video.dart';
import 'ui/layout/main_layout.dart';
import 'ui/widgets/bottom_player.dart';
import 'ui/widgets/global_background.dart';
import 'presentation/widgets/enrichment_dialog.dart';
import 'core/navigation/navigator_key.dart';
import 'core/services/auto_dj_routing_service.dart';
import 'core/services/hybrid_cache_service.dart';
import 'core/services/connectivity_service.dart';
import 'core/services/dj_history_ledger.dart';
import 'core/services/queue_manager.dart';
import 'core/services/artist_learner.dart';
import 'core/services/genre_enrichment_service.dart';
import 'core/services/genre_proximity_graph.dart';
import 'core/services/track_harvest_service.dart';
import 'core/services/track_feedback_service.dart';
import 'data/datasources/local/playlist_database.dart';
import 'core/audio/gapless_queue_mixer.dart';

class ZYPMusic extends StatelessWidget {
  final PlaylistRepository playlistRepository;
  final AudioRepository audioRepository;
  final dynamic chartsRepository;
  final DownloadProvider downloadProvider;
  final SettingsProvider settingsProvider;
  final AudioHandler audioHandler;
  final HybridCacheService hybridCache;
  final ConnectivityService connectivityService;
  final QueueManager queueManager;
  final DJHistoryLedger historyLedger;
  final GaplessQueueMixer mixer;
  final DspCrossfadeEngine dspEngine;

  /// Smart-DJ bootstrap-fusion wiring: the routing service
  /// is built in `main.dart` and handed down here so the
  /// [PlayerProvider] can chain `setRoutingService(...)`
  /// after construction. Nullable so unit tests that
  /// exercise [ZYPMusic] in isolation can run without
  /// the AI DJ engine.
  final AutoDjRoutingService? routingService;

  /// Background search harvester. Injected through to PlayerProvider
  /// so it can signal genre changes during playback.
  final TrackHarvestService? harvestService;

  /// "Suggest Less" feedback service. Exposed to the widget tree
  /// via [Provider] so the track context menu can record
  /// dislikes / DJ-mix reports / AI-artist reports on tap.
  final TrackFeedbackService? trackFeedbackService;

  /// Phase 6: MusicBrainz enrichment service. Built in
  /// `main.dart` and bound to [PlayerProvider] via the
  /// `setGenreEnrichmentService` setter so every successful
  /// track transition fires background enrichment.
  final GenreEnrichmentService genreEnrichmentService;
  final GenreProximityGraph genreProximityGraph;

  /// Looks up artists the matrix doesn't know, in the background.
  final ArtistLearner? artistLearner;

  /// Spec 2H: the [PlaylistDatabase] singleton is exposed
  /// to the widget tree so the Shuffle Library filter
  /// sub-menu can query `getGenreClusterCounts()` on open.
  final PlaylistDatabase playlistDatabase;
  final HomeFeedProvider homeFeedProvider;

  const ZYPMusic({
    super.key,
    required this.playlistRepository,
    required this.audioRepository,
    required this.chartsRepository,
    required this.downloadProvider,
    required this.settingsProvider,
    required this.audioHandler,
    required this.hybridCache,
    required this.connectivityService,
    required this.queueManager,
    required this.historyLedger,
    required this.mixer,
    required this.dspEngine,
    required this.genreEnrichmentService,
    required this.genreProximityGraph,
    this.artistLearner,
    required this.playlistDatabase,
    required this.homeFeedProvider,
    this.routingService,
    this.harvestService,
    this.trackFeedbackService,
  });

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        Provider<PlaylistDatabase>.value(value: playlistDatabase),
        Provider<AudioRepository>.value(value: audioRepository),
        ChangeNotifierProvider.value(value: settingsProvider),
        ChangeNotifierProvider.value(value: hybridCache),
        ChangeNotifierProvider.value(value: connectivityService),
        ChangeNotifierProvider.value(value: queueManager),
        ChangeNotifierProvider(
          create: (_) {
            // Spec 2G Fix #6: wire the routing service into
            // the PlaylistProvider so debounced post-favorite
            // refreshes can reach [AutoDjRoutingService.refreshLikedSongsCache].
            final provider = PlaylistProvider(playlistRepository);
            if (routingService != null) {
              provider.setRoutingService(routingService!);
            }
            return provider;
          },
        ),
        ChangeNotifierProvider(
          create: (context) {
            final playlists = context.read<PlaylistProvider>();
            final charts = ChartsProvider(chartsRepository);
            // Judge a song by its lead artist: "Black Sherif & Burna Boy"
            // counts as Ghanaian.
            final splitter = RegExp(r'\s*(?:,|&| x | feat\.?| ft\.?| featuring )\s*',
                caseSensitive: false);
            Future<String?> countryOf(Track t) async {
              final lead = (t.author ?? '').split(splitter).first.trim();
              if (lead.isEmpty) return null;
              return genreEnrichmentService.resolveCountry(
                  Track(id: t.id, title: t.title, author: lead));
            }
            void sync() => charts.configureRegion(
                  region: settingsProvider.preferredGl ?? 'GH',
                  localOnly: settingsProvider.chartsLocalOnly,
                  countryOf: countryOf,
                );
            charts.setTopArtistsSource(() async => {
                  for (final a in await playlistDatabase
                      .getTopArtistsFromHistory(limit: 6))
                    a.artistName,
                  // Someone new has picks but no history.
                  for (final a in playlists.favoriteArtists) a.name,
                }.toList());
            settingsProvider.addListener(sync);
            sync();
            return charts;
          },
        ),
        ChangeNotifierProvider(
          create: (_) {
            final provider = PlayerProvider(
              audioRepository,
              settingsProvider,
              hybridCache,
              queueManager: queueManager,
            )
              ..setAudioHandler(audioHandler)
              ..setHistoryLedger(historyLedger)
              ..setMixer(mixer)
              ..setDspEngine(dspEngine)
              ..setChartsRepository(chartsRepository)
              ..setConnectivityService(connectivityService)
              ..setGenreEnrichmentService(genreEnrichmentService)
              ..setArtistLearner(artistLearner);
            // Smart-DJ bootstrap-fusion: bind the routing
            // service and the playlist repository AFTER the
            // base wiring so the bootstrap method's
            // ordering guard fires only after both
            // dependencies are in place. The chain-call
            // pattern is split out here because we need
            // explicit null handling on the routing service
            // (it's optional in [ZYPMusic]).
            if (routingService != null) {
              provider.setRoutingService(routingService!);
              // Bind the enrichment-needed callback. When the engine
              // encounters a seed artist not in the 618 matrix or
              // local cache, it asks the user to supply genre + country
              // via a modal sheet. navigatorKey.currentContext is null
              // during boot but guaranteed available by the time the
              // callback fires (user-initiated, post-boot).
              routingService!.onEnrichmentNeeded = (Track track) async {
                final ctx = navigatorKey.currentContext;
                if (ctx == null) return null;
                return showEnrichmentDialog(ctx, track);
              };
            }
            if (harvestService != null) {
              provider.setHarvestService(harvestService!);
            }
            provider.setPlaylistRepository(playlistRepository);
            return provider;
          },
        ),
        ChangeNotifierProvider.value(
          value: downloadProvider,
        ),
        ChangeNotifierProvider.value(
          value: homeFeedProvider,
        ),
        ChangeNotifierProvider(
          create: (context) {
            final playlists = context.read<PlaylistProvider>();
            final charts = context.read<ChartsProvider>();
            Track by(String artist) => Track(id: '', title: '', author: artist);
            final discovery = DiscoveryProvider(
              pages: ArtistPages(
                  chartsRepository.remoteDataSource.youtubeDataSource),
              lists: SongLists(
                chartsRepository.remoteDataSource.youtubeDataSource,
                isAfrican: (a) async =>
                    africanCountries.contains(
                        await genreEnrichmentService.resolveCountry(by(a))) ||
                    familiesOf(await genreEnrichmentService
                            .readNormalized(by(a)))
                        .any((f) => africanFamilies.contains(f.id)),
              ),
              plays: playlistDatabase.getArtistPlays,
              followed: () => playlists.favoriteArtists,
              pickedGenres: () => settingsProvider.tasteGenres,
              chartArtists: () => charts.regionTopArtists,
              region: () => settingsProvider.preferredGl ?? 'GH',
              genresOf: (a) => genreEnrichmentService.readNormalized(by(a)),
              countryOf: (a) => genreEnrichmentService.resolveCountry(by(a)),
            );
            playlists.addListener(discovery.picksMayHaveChanged);
            settingsProvider.addListener(discovery.picksMayHaveChanged);
            return discovery;
          },
        ),
        Provider<GenreProximityGraph>.value(
          value: genreProximityGraph,
        ),
        Provider<GenreEnrichmentService>.value(
          value: genreEnrichmentService,
        ),
        if (artistLearner != null)
          Provider<ArtistLearner>.value(value: artistLearner!),
        if (trackFeedbackService != null)
          Provider<TrackFeedbackService>.value(value: trackFeedbackService!),
        ChangeNotifierProvider(
          create: (_) => MiniplayerVisibilityProvider(),
        ),
        ChangeNotifierProvider(
          create: (_) => EqualizerProvider()..load(),
        ),
        ChangeNotifierProvider(
          create: (context) => DailyPrismProvider(
            database: context.read<PlaylistDatabase>(),
          )..load(),
        ),
        ChangeNotifierProvider(
          create: (context) => JumpBackInProvider(
            database: context.read<PlaylistDatabase>(),
            playerProvider: context.read<PlayerProvider>(),
            playlistProvider: context.read<PlaylistProvider>(),
          )..load(),
        ),
      ],
      child: MaterialApp(
        title: 'ZYP Music',
        theme: AppTheme.darkTheme,
        debugShowCheckedModeBanner: false,
        navigatorKey: navigatorKey,
        builder: (context, child) {
          return Stack(
            children: [
              const GlobalBackground(),
              if (child != null) child,
            ],
          );
        },
        home: Selector<SettingsProvider, bool>(
          selector: (_, settings) => settings.walkthroughDone,
          builder: (_, done, _) =>
              done ? const MainLayout() : const WalkthroughScreen(),
        ),
      ),
    );
  }
}

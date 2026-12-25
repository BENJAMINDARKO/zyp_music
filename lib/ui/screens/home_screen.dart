import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/entities/video.dart';
import '../../core/services/daily_prism_builder.dart';
import '../../core/services/jump_back_in_service.dart';
import '../../presentation/providers/charts_provider.dart';
import '../../presentation/providers/daily_prism_provider.dart';
import '../../presentation/providers/discovery_provider.dart';
import '../../presentation/providers/forgotten_favourites_provider.dart';
import '../../presentation/providers/home_feed_provider.dart';
import '../../presentation/providers/jump_back_in_provider.dart';
import '../../presentation/providers/player_provider.dart';
import '../../presentation/providers/playlist_provider.dart';
import '../../presentation/providers/settings_provider.dart';
import '../widgets/feed_sections.dart';
import '../widgets/jump_back_in_compact.dart';
import '../widgets/jump_back_in_sheet.dart';
import '../widgets/year_story_banner.dart';
import 'playlist_screen.dart';
import 'walkthrough_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _all = 'all';
  static const _downloaded = 'downloaded';

  /// [_all], [_downloaded], or the id of a [DiscoveryProvider] feed.
  String _active = _all;

  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _follow);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<DailyPrismProvider>().load();
      _follow();
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  /// Catches up with what has been played since: it decides the genre tabs.
  Future<void> _follow() async {
    final discovery = context.read<DiscoveryProvider?>();
    if (discovery == null) return;
    await discovery.refreshTaste();
    await discovery.load(DiscoveryProvider.forYou);
    if (_active != _all && _active != _downloaded) {
      await discovery.load(_active);
    }
  }

  void _open(String id) {
    setState(() => _active = id);
    if (id == _downloaded) {
      context.read<HomeFeedProvider>().loadAllDownloadedTracks();
    } else if (id != _all) {
      context.read<DiscoveryProvider>().load(id);
    }
  }

  Future<void> _refresh() async {
    if (_active == _downloaded) {
      return context.read<HomeFeedProvider>().loadAllDownloadedTracks();
    }
    await Future.wait([
      _follow(),
      if (_active == _all) context.read<ChartsProvider>().fetchFeaturedAlbums(),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final discovery = context.watch<DiscoveryProvider?>();
    final tabs = [
      (id: _all, label: 'All'),
      if (discovery != null) ...[
        (id: DiscoveryProvider.forYou, label: 'For you'),
        for (final g in discovery.genres) (id: g.id, label: g.label),
      ],
      (id: _downloaded, label: 'Downloaded'),
    ];
    // A genre can drop out of the top ones while its tab is open.
    final active =
        tabs.where((t) => t.id == _active).firstOrNull ?? tabs.first;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const YearStoryBanner(),
          _buildTabs(tabs, active.id),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              switchInCurve: Curves.easeOutCubic,
              // Keep a short feed at the top instead of centring it.
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.topCenter,
                children: [...previous, if (current != null) current],
              ),
              child: RefreshIndicator(
                key: ValueKey(active.id),
                onRefresh: _refresh,
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    _buildActiveFeed(active),
                    // Room for the mini player and the bottom bar.
                    SliverToBoxAdapter(
                      child: SizedBox(
                          height: MediaQuery.paddingOf(context).bottom + 16),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTabs(List<({String id, String label})> tabs, String active) {
    return SizedBox(
      height: 52,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: tabs.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final filter = tabs[index];
          final selected = active == filter.id;
          return Semantics(
            key: ValueKey(filter.id),
            button: true,
            selected: selected,
            label: filter.label,
            excludeSemantics: true,
            child: Builder(builder: (context) => GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                _open(filter.id);
                // One half off the edge comes fully into view.
                Scrollable.ensureVisible(
                  context,
                  alignment: 0.5,
                  duration: const Duration(milliseconds: 180),
                );
              },
              child: Center(
                child: Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected ? ZypColors.accent : ZypColors.raised,
                    borderRadius: BorderRadius.circular(ZypRadius.control),
                    border: Border.all(
                      color: selected ? ZypColors.accent : ZypColors.line,
                    ),
                  ),
                  child: Text(
                    filter.label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: selected ? ZypColors.onAccent : ZypColors.text2,
                    ),
                  ),
                ),
              ),
            )),
          );
        },
      ),
    );
  }

  /// A sliver, so that a long list of songs is built as it is scrolled.
  Widget _buildActiveFeed(({String id, String label}) active) {
    return switch (active.id) {
      _all => SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildDailyPrism(),
              _buildJumpBackIn(),
              _buildForgottenFavourites(),
              _buildSuggestedSongsSection(),
              _buildFeaturedAlbumsSection(),
              _buildPlaylistsForYou(),
              _buildArtistsSection(),
              _buildLikedSongsSection(),
            ],
          ),
        ),
      _downloaded => _buildDownloadedFeed(),
      DiscoveryProvider.forYou => _buildForYou(),
      _ => _buildGenre(active.id, active.label),
    };
  }

  Widget _buildForYou() {
    final discovery = context.watch<DiscoveryProvider>();
    if (!discovery.knowsTaste) {
      return SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildFeedIntro('For you',
                'Play a few songs, or pick some artists, and this fills with artists like them.'),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: FilledButton(
                onPressed: () =>
                    Navigator.of(context, rootNavigator: true).push(
                  MaterialPageRoute(builder: (_) => const WalkthroughScreen()),
                ),
                child: const Text('Pick artists'),
              ),
            ),
          ],
        ),
      );
    }
    final because = discovery.feedOf(DiscoveryProvider.forYou)?.because ?? [];
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: _buildFeedIntro(
            'For you',
            because.isEmpty
                ? 'Artists you have not played yet.'
                : 'Artists you have not played yet, because you like ${_list(because)}.',
          ),
        ),
        const FeedSections(id: DiscoveryProvider.forYou, label: null),
      ],
    );
  }

  Widget _buildGenre(String id, String label) {
    final feed = context.watch<DiscoveryProvider>().feedOf(id);
    final because = feed?.because ?? [];
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: _buildFeedIntro(
            label,
            feed == null
                ? 'Based on what you play and the artists you follow.'
                : because.isEmpty
                ? 'Well-known artists to start with. It follows what you play.'
                : '${because.take(3).join(', ')} and more like them.',
          ),
        ),
        FeedSections(id: id, label: label),
      ],
    );
  }

  /// "Asake, Tems and KiDi".
  static String _list(Iterable<String> names) {
    final all = names.toList();
    if (all.length < 2) return all.join();
    return '${all.take(all.length - 1).join(', ')} and ${all.last}';
  }

  Widget _buildDailyPrism() {
    return Consumer3<DailyPrismProvider, PlaylistProvider, ChartsProvider>(
      builder: (context, prism, playlists, charts, _) {
        final mix = prism.mixFor(
          liked: playlists.favoriteTracks,
          suggestions: _suggestions(context, charts),
        );
        if (mix.isEmpty) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
          child: _DailyPrismRow(
            mix: mix,
            onPlay: () => context
                .read<PlayerProvider>()
                .playQueueWithNewSession(mix.tracks),
          ),
        );
      },
    );
  }

  Widget _buildJumpBackIn() {
    return Consumer<JumpBackInProvider>(
      builder: (context, jb, _) {
        if (!jb.hasData) return const SizedBox.shrink();
        void play(JumpBackInRecommendation item) =>
            context.read<PlayerProvider>().playTrackWithNewSession(
                  Track(
                    id: item.id,
                    title: item.title,
                    author: item.subtitle,
                    thumbnailUrl: item.thumbnailUrl,
                  ),
                );
        return JumpBackInCompactGrid(
          items: jb.compactItems,
          onPlay: play,
          onMore: () => JumpBackInSheet.show(context, onPlay: play),
        );
      },
    );
  }

  /// Songs played a lot once and not for months, from every year on record.
  Widget _buildForgottenFavourites() {
    final songs = context.watch<ForgottenFavouritesProvider?>()?.songs ??
        const <Track>[];
    if (songs.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const FeedHeader('Forgotten favourites'),
        TrackColumns(tracks: songs),
      ],
    );
  }

  Widget _buildDownloadedFeed() {
    return Consumer<HomeFeedProvider>(
      builder: (context, feed, _) {
        final tracks = feed.allDownloadedTracks;
        final count = tracks?.length ?? 0;
        return SliverMainAxisGroup(
          slivers: [
            SliverToBoxAdapter(
              child: _buildFeedIntro(
                'Downloaded',
                tracks == null
                    ? 'Checking this phone for saved music.'
                    : count == 0
                        ? 'Nothing is saved on this phone yet.'
                        : '$count ${count == 1 ? 'track' : 'tracks'} saved on this phone. They play without a connection.',
              ),
            ),
            if (tracks == null)
              const SliverToBoxAdapter(child: FeedLoading())
            else if (tracks.isEmpty)
              const SliverToBoxAdapter(
                child: FeedNote(
                  'Use the download button on a track or an album to keep it here.',
                ),
              )
            else ...[
              SliverToBoxAdapter(child: PlayAllButton(tracks: tracks)),
              const SliverToBoxAdapter(
                  child: FeedHeader('Recently downloaded')),
              TrackList(tracks: tracks),
            ],
            SliverToBoxAdapter(child: _buildPlaylistsSection()),
          ],
        );
      },
    );
  }

  Widget _buildFeedIntro(String title, String description) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w700,
              color: ZypColors.text,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            description,
            style: const TextStyle(
              fontSize: 15,
              height: 1.4,
              color: ZypColors.text2,
            ),
          ),
        ],
      ),
    );
  }

  /// Songs by the artists they follow and songs new to them, by turns. The new
  /// ones are from the other end of "For you", so the two don't open with the
  /// same ones. The chart stands in until there is a taste to go by.
  List<Track> _suggestions(BuildContext context, ChartsProvider charts) {
    final discovery = context.watch<DiscoveryProvider?>();
    final feed = discovery?.feedOf(DiscoveryProvider.forYou);
    final theirs = feed?.fromPicks ?? const <Track>[];
    final fresh = [...?feed?.songs.reversed];
    if (theirs.isEmpty && fresh.isEmpty) return charts.regionTopSongs;
    return [
      for (var i = 0; i < theirs.length || i < fresh.length; i++) ...[
        if (i < theirs.length) theirs[i],
        if (i < fresh.length) fresh[i],
      ],
    ].take(18).toList();
  }

  Widget _buildPlaylistsForYou() {
    final playlists = context
            .watch<DiscoveryProvider?>()
            ?.feedOf(DiscoveryProvider.forYou)
            ?.playlists ??
        const [];
    if (playlists.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const FeedHeader('Playlists for you'),
        PlaylistRail(playlists: playlists),
      ],
    );
  }

  Widget _buildSuggestedSongsSection() {
    if (!context.watch<SettingsProvider>().showRecommendedSongs) return const SizedBox.shrink();
    return Consumer<ChartsProvider>(
      builder: (context, charts, _) {
        final songs = _suggestions(context, charts);
        if (songs.isEmpty && !charts.isLoadingRegion) {
          return const SizedBox.shrink();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const FeedHeader('Suggested songs'),
            if (songs.isEmpty)
              const FeedLoading()
            else
              TrackColumns(
                tracks: songs,
                onNearEnd: identical(songs, charts.regionTopSongs)
                    ? charts.showMoreOfChart
                    : null,
              ),
          ],
        );
      },
    );
  }

  Widget _buildFeaturedAlbumsSection() {
    if (!context.watch<SettingsProvider>().showRecommendedAlbums) return const SizedBox.shrink();
    return Consumer<ChartsProvider>(
      builder: (context, charts, _) {
        final albums = charts.featuredAlbums;
        if (albums.isEmpty && !charts.isLoadingAlbums) {
          return const SizedBox.shrink();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const FeedHeader('Albums for you'),
            if (albums.isEmpty)
              const FeedLoading()
            else
              AlbumRail(albums: albums),
          ],
        );
      },
    );
  }

  Widget _buildArtistsSection() {
    if (!context.watch<SettingsProvider>().showRecommendedArtists) return const SizedBox.shrink();
    return Consumer<PlaylistProvider>(
      builder: (context, pp, _) {
        final artists = pp.favoriteArtists;
        if (artists.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const FeedHeader('Artists you like'),
            ArtistRail(artists: artists),
          ],
        );
      },
    );
  }

  Widget _buildLikedSongsSection() {
    if (!context.watch<SettingsProvider>().showJumpBackIn) return const SizedBox.shrink();
    return Consumer<PlaylistProvider>(
      builder: (context, pp, _) {
        final tracks = pp.favoriteTracks;
        if (tracks.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const FeedHeader('Songs you like'),
            for (final track in tracks.take(5))
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: TrackRow(track: track, showMenu: true),
              ),
          ],
        );
      },
    );
  }

  Widget _buildPlaylistsSection() {
    return Consumer<PlaylistProvider>(
      builder: (context, pp, _) {
        final playlists = pp.playlists;
        if (playlists.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const FeedHeader('Your playlists'),
            for (final playlist in playlists)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: MediaRow(
                  title: playlist.title,
                  subtitle:
                      '${playlist.tracks.length} ${playlist.tracks.length == 1 ? 'track' : 'tracks'}',
                  fallbackIcon: PhosphorIconsRegular.playlist,
                  trailing: const Icon(
                    PhosphorIconsRegular.caretRight,
                    color: ZypColors.text3,
                    size: 18,
                  ),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => PlaylistScreen(playlistId: playlist.id),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Today's Daily Prism: what is in it, and a button to play it.
class _DailyPrismRow extends StatelessWidget {
  const _DailyPrismRow({required this.mix, required this.onPlay});
  final DailyPrism mix;
  final VoidCallback onPlay;

  /// Says where today's songs came from, in the listener's terms.
  String get _detail {
    final count = mix.tracks.length;
    final songs = '$count ${count == 1 ? 'song' : 'songs'} for today';
    if (!mix.isPersonal) {
      return '$songs, from the charts. It follows your taste once you have played a few.';
    }
    final parts = [
      if (mix.fromHistory > 0) '${mix.fromHistory} you play',
      if (mix.fromLiked > 0) '${mix.fromLiked} you like',
      if (mix.fresh > 0) '${mix.fresh} new to you',
    ];
    return '$songs: ${parts.join(', ')}.';
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Play Daily Prism. $_detail',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(ZypRadius.row),
        onTap: onPlay,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 10),
          child: Row(
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: ZypColors.accentSoft,
                  borderRadius: BorderRadius.circular(ZypRadius.media),
                ),
                child: const Icon(
                  PhosphorIconsFill.stack,
                  color: ZypColors.accent,
                  size: 28,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Daily Prism',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: ZypColors.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _detail,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.35,
                        color: ZypColors.text2,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Container(
                width: 44,
                height: 44,
                decoration: const BoxDecoration(
                  color: ZypColors.accent,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  PhosphorIconsFill.play,
                  color: ZypColors.onAccent,
                  size: 20,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

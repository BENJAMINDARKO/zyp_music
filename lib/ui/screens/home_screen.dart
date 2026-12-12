import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/thumbnail_url.dart';
import '../../domain/entities/album.dart';
import '../../domain/entities/video.dart';
import '../../core/services/daily_prism_builder.dart';
import '../../core/services/jump_back_in_service.dart';
import '../../presentation/providers/charts_provider.dart';
import '../../presentation/providers/daily_prism_provider.dart';
import '../../presentation/providers/home_feed_provider.dart';
import '../../presentation/providers/jump_back_in_provider.dart';
import '../../presentation/providers/player_provider.dart';
import '../../presentation/providers/playlist_provider.dart';
import '../../presentation/providers/settings_provider.dart';
import '../widgets/jump_back_in_compact.dart';
import '../widgets/jump_back_in_sheet.dart';
import '../widgets/playing_track_mask.dart';
import '../widgets/track_context_menu.dart';
import 'album_screen.dart';
import 'artist_screen.dart';
import 'playlist_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  bool _countryPickerShown = false;
  String _activeFilter = 'all'; // 'all', 'music', 'downloaded', 'afrobeats', 'forYou'

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) context.read<DailyPrismProvider>().load();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_countryPickerShown) {
      final settings = context.read<SettingsProvider>();
      if (settings.preferredGl == null) {
        _countryPickerShown = true;
        WidgetsBinding.instance.addPostFrameCallback((_) => _showCountryPicker(context));
      }
    }
  }

  Future<void> _showCountryPicker(BuildContext context) async {
    final code = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => _CountryPickerSheet(),
    );
    if (code != null && mounted) {
      final settings = context.read<SettingsProvider>();
      await settings.setPreferredGl(code);
      final feed = context.read<HomeFeedProvider>();
      feed.setGl(code);
      feed.refreshYTMusicHome();
    }
  }

  static const List<({String id, String label})> _filters = [
    (id: 'all', label: 'All'),
    (id: 'music', label: 'Music'),
    (id: 'downloaded', label: 'Downloaded'),
    (id: 'afrobeats', label: 'Afrobeats'),
    (id: 'forYou', label: 'For you'),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildFilterChips(),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              switchInCurve: Curves.easeOutCubic,
              // Keep a short feed at the top instead of centring it.
              layoutBuilder: (current, previous) => Stack(
                alignment: Alignment.topCenter,
                children: [...previous, if (current != null) current],
              ),
              child: SingleChildScrollView(
                key: ValueKey(_activeFilter),
                // Room for the mini player and the bottom bar.
                padding: EdgeInsets.only(
                    bottom: MediaQuery.paddingOf(context).bottom + 16),
                child: _buildActiveFeed(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterChips() {
    return SizedBox(
      height: 52,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: _filters.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final filter = _filters[index];
          final selected = _activeFilter == filter.id;
          return Semantics(
            button: true,
            selected: selected,
            label: filter.label,
            excludeSemantics: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                setState(() => _activeFilter = filter.id);
                if (filter.id == 'downloaded') {
                  context.read<HomeFeedProvider>().loadAllDownloadedTracks();
                }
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
            ),
          );
        },
      ),
    );
  }

  Widget _buildActiveFeed() {
    final sections = switch (_activeFilter) {
      'music' => [
          _buildFeedIntro('Music', 'What is popular in your region right now.'),
          _buildSuggestedSongsSection(),
          _buildFeaturedAlbumsSection(),
          _buildArtistsSection(),
        ],
      'downloaded' => [_buildDownloadedFeed()],
      'afrobeats' => [
          _buildFeedIntro('Afrobeats', 'Songs and albums from the charts.'),
          _buildSuggestedSongsSection(),
          _buildFeaturedAlbumsSection(),
          _buildArtistsSection(),
        ],
      'forYou' => [
          _buildFeedIntro(
              'For you', 'Suggestions, and the songs you have liked.'),
          _buildSuggestedSongsSection(),
          _buildLikedSongsSection(),
        ],
      _ => [
          _buildDailyPrism(),
          _buildJumpBackIn(),
          _buildSuggestedSongsSection(),
          _buildFeaturedAlbumsSection(),
          _buildArtistsSection(),
          _buildLikedSongsSection(),
        ],
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: sections,
    );
  }

  Widget _buildDailyPrism() {
    return Consumer3<DailyPrismProvider, PlaylistProvider, ChartsProvider>(
      builder: (context, prism, playlists, charts, _) {
        final mix = prism.mixFor(
          liked: playlists.favoriteTracks,
          suggestions: charts.regionTopSongs,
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

  Widget _buildDownloadedFeed() {
    return Consumer<HomeFeedProvider>(
      builder: (context, feed, _) {
        final tracks = feed.allDownloadedTracks;
        final count = tracks?.length ?? 0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildFeedIntro(
              'Downloaded',
              tracks == null
                  ? 'Checking this phone for saved music.'
                  : count == 0
                      ? 'Nothing is saved on this phone yet.'
                      : '$count ${count == 1 ? 'track' : 'tracks'} saved on this phone. They play without a connection.',
            ),
            if (tracks == null)
              const _SectionLoading()
            else if (tracks.isEmpty)
              const _EmptyNote(
                'Use the download button on a track or an album to keep it here.',
              )
            else ...[
              const _SectionHeader('Recently downloaded'),
              _TrackColumns(tracks: tracks),
            ],
            _buildPlaylistsSection(),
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

  Widget _buildSuggestedSongsSection() {
    if (!context.watch<SettingsProvider>().showRecommendedSongs) return const SizedBox.shrink();
    return Consumer<ChartsProvider>(
      builder: (context, charts, _) {
        final songs = charts.regionTopSongs;
        if (songs.isEmpty && !charts.isLoadingRegion) {
          return const SizedBox.shrink();
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _SectionHeader('Suggested songs'),
            if (songs.isEmpty)
              const _SectionLoading()
            else
              _TrackColumns(tracks: songs),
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
            const _SectionHeader('Albums from artists you play'),
            if (albums.isEmpty)
              const _SectionLoading()
            else
              SizedBox(
                height: _AlbumTile.height,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: albums.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (_, index) => _AlbumTile(album: albums[index]),
                ),
              ),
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
            const _SectionHeader('Artists you like'),
            SizedBox(
              height: 112,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: artists.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, index) {
                  final artist = artists[index];
                  final hasImage = artist.thumbnailUrl?.isNotEmpty ?? false;
                  return Semantics(
                    button: true,
                    label: artist.name,
                    excludeSemantics: true,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(ZypRadius.row),
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => ArtistScreen(artistId: artist.id),
                        ),
                      ),
                      child: SizedBox(
                        width: 84,
                        child: Column(
                          children: [
                            const SizedBox(height: 4),
                            CircleAvatar(
                              radius: 36,
                              backgroundColor: ZypColors.raised2,
                              backgroundImage: hasImage
                                  ? CachedNetworkImageProvider(
                                      rewriteThumbnailSize(artist.thumbnailUrl),
                                    )
                                  : null,
                              child: hasImage
                                  ? null
                                  : const Icon(
                                      PhosphorIconsRegular.user,
                                      color: ZypColors.text3,
                                      size: 28,
                                    ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              artist.name,
                              style: const TextStyle(
                                fontSize: 13,
                                color: ZypColors.text2,
                              ),
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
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
            const _SectionHeader('Songs you like'),
            for (final track in tracks.take(5))
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: _TrackRow(track: track, showMenu: true),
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
            const _SectionHeader('Your playlists'),
            for (final playlist in playlists)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: _MediaRow(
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

/// A section title. More space above than below, so it reads as belonging
/// to what follows.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader(this.title);
  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 28, 16, 8),
      child: Semantics(
        header: true,
        child: Text(
          title,
          style: const TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.w600,
            color: ZypColors.text,
          ),
        ),
      ),
    );
  }
}

class _SectionLoading extends StatelessWidget {
  const _SectionLoading();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      height: 96,
      child: Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      ),
    );
  }
}

class _EmptyNote extends StatelessWidget {
  const _EmptyNote(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 15,
          height: 1.4,
          color: ZypColors.text3,
        ),
      ),
    );
  }
}

/// Tracks laid out three to a column, scrolling sideways.
class _TrackColumns extends StatelessWidget {
  const _TrackColumns({required this.tracks});
  final List<Track> tracks;

  @override
  Widget build(BuildContext context) {
    final rows = tracks.length < 3 ? tracks.length : 3;
    final columnWidth = MediaQuery.sizeOf(context).width * 0.82;
    return SizedBox(
      height: rows * _MediaRow.height,
      child: GridView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: rows,
          mainAxisExtent: columnWidth,
        ),
        itemCount: tracks.length,
        itemBuilder: (_, index) => _TrackRow(track: tracks[index]),
      ),
    );
  }
}

class _TrackRow extends StatelessWidget {
  const _TrackRow({required this.track, this.showMenu = false});
  final Track track;
  final bool showMenu;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(ZypRadius.row),
      child: PlayingTrackMask(
        track: track,
        child: _MediaRow(
          title: track.title,
          subtitle: track.author ?? 'Unknown artist',
          imageUrl: track.thumbnailUrl,
          fallbackIcon: PhosphorIconsRegular.musicNote,
          onTap: () =>
              context.read<PlayerProvider>().playTrackWithNewSession(track),
          onLongPress: () => TrackContextMenu.show(context, track),
          trailing: showMenu
              ? IconButton(
                  tooltip: 'More options',
                  icon: const Icon(
                    PhosphorIconsRegular.dotsThreeVertical,
                    color: ZypColors.text3,
                    size: 20,
                  ),
                  onPressed: () => TrackContextMenu.show(context, track),
                )
              : null,
        ),
      ),
    );
  }
}

/// One line of the feed: artwork, a title, a line of detail.
class _MediaRow extends StatelessWidget {
  const _MediaRow({
    required this.title,
    required this.subtitle,
    required this.fallbackIcon,
    required this.onTap,
    this.imageUrl,
    this.onLongPress,
    this.trailing,
  });

  static const double height = 64;

  final String title;
  final String subtitle;
  final String? imageUrl;
  final IconData fallbackIcon;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      width: 48,
      height: 48,
      color: ZypColors.raised2,
      child: Icon(fallbackIcon, color: ZypColors.text3, size: 22),
    );
    return Semantics(
      button: true,
      label: '$title, $subtitle',
      child: InkWell(
        borderRadius: BorderRadius.circular(ZypRadius.row),
        onTap: onTap,
        onLongPress: onLongPress,
        child: SizedBox(
          height: height,
          child: Padding(
            padding: const EdgeInsets.only(left: 8),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(ZypRadius.control),
                  child: (imageUrl?.isNotEmpty ?? false)
                      ? CachedNetworkImage(
                          imageUrl: rewriteThumbnailSize(imageUrl, 120),
                          width: 48,
                          height: 48,
                          fit: BoxFit.cover,
                          placeholder: (_, _) => fallback,
                          errorWidget: (_, _, _) => fallback,
                        )
                      : fallback,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ExcludeSemantics(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: ZypColors.text,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitle,
                          style: const TextStyle(
                            fontSize: 13,
                            color: ZypColors.text2,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ),
                if (trailing != null) trailing! else const SizedBox(width: 8),
                if (trailing is Icon) const SizedBox(width: 12),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AlbumTile extends StatelessWidget {
  const _AlbumTile({required this.album});
  final Album album;

  static const double _cover = 148;
  static const double height = _cover + 52;

  @override
  Widget build(BuildContext context) {
    final artist = album.artistName ?? 'Unknown artist';
    final fallback = Container(
      width: _cover,
      height: _cover,
      color: ZypColors.raised2,
      child: const Icon(
        PhosphorIconsRegular.vinylRecord,
        color: ZypColors.text3,
        size: 32,
      ),
    );
    return Semantics(
      button: true,
      label: '${album.title}, $artist',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(ZypRadius.media),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => AlbumScreen(albumId: album.id)),
        ),
        child: SizedBox(
          width: _cover,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(ZypRadius.media),
                child: (album.thumbnailUrl?.isNotEmpty ?? false)
                    ? CachedNetworkImage(
                        imageUrl: rewriteThumbnailSize(album.thumbnailUrl, 400),
                        width: _cover,
                        height: _cover,
                        fit: BoxFit.cover,
                        placeholder: (_, _) => fallback,
                        errorWidget: (_, _, _) => fallback,
                      )
                    : fallback,
              ),
              const SizedBox(height: 8),
              Text(
                album.title,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: ZypColors.text,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              Text(
                artist,
                style: const TextStyle(fontSize: 13, color: ZypColors.text2),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CountryPickerSheet extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(ZypRadius.sheet)),
      child: SizedBox(
 child: Container(
          decoration: BoxDecoration(
            color: ZypColors.panel,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(ZypRadius.sheet)),
          ),
          child: SingleChildScrollView(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(context).padding.bottom + 16,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 12),
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: ZypColors.line,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Select your region',
                        style: TextStyle(
                          color: ZypColors.text,
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Personalised recommendations for your region',
                        style: TextStyle(color: ZypColors.text2, fontSize: 14),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                ...SettingsProvider.countryOptions.map((c) => ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                  leading: const Icon(PhosphorIconsRegular.globeHemisphereWest, color: ZypColors.text2),
                  title: Text(c['name']!, style: const TextStyle(color: ZypColors.text)),
                  trailing: Text(c['code']!, style: const TextStyle(color: ZypColors.text2, fontSize: 12)),
                  onTap: () => Navigator.pop(context, c['code']),
                )),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

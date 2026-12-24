import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/services/genre_families.dart';
import '../../core/services/song_list_catalogue.dart';
import '../../core/theme/app_theme.dart';
import '../../presentation/providers/charts_provider.dart';
import '../../presentation/providers/discovery_provider.dart';
import '../../presentation/providers/settings_provider.dart';
import '../widgets/feed_sections.dart';
import 'genre_screen.dart';

/// The Music tab: what is new. Releases by the listener's artists, playlists
/// in their genres, their country's chart, and every mood and genre to look through. What they
/// already play and like is on Home.
class MusicNowScreen extends StatefulWidget {
  const MusicNowScreen({super.key});

  @override
  State<MusicNowScreen> createState() => _MusicNowScreenState();
}

class _MusicNowScreenState extends State<MusicNowScreen> {
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The tab is built along with Home. Its releases take a request per
    // artist, so they wait until someone opens it.
    if (Visibility.of(context)) {
      final discovery = context.read<DiscoveryProvider>();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        discovery.loadReleases();
        discovery.load(DiscoveryProvider.genrePlaylists);
      });
    }
  }

  Future<void> _refresh() => Future.wait([
        context.read<DiscoveryProvider>().loadReleases(again: true),
        context
            .read<DiscoveryProvider>()
            .load(DiscoveryProvider.genrePlaylists, again: true),
        context.read<ChartsProvider>().fetchRegionTopSongs(forceRefresh: true),
      ]);

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          // Room for the mini player and the bottom bar.
          padding: EdgeInsets.only(
              bottom: MediaQuery.paddingOf(context).bottom + 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (settings.showNewReleases) _newReleases(),
              _playlists(),
              if (settings.showTrendingNow) _chart(),
              if (settings.showStartListening) _moodsAndGenres(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _newReleases() {
    return Consumer<DiscoveryProvider>(
      builder: (context, discovery, _) {
        final releases = discovery.newReleases;
        final loading = discovery.isLoading(DiscoveryProvider.releases);
        if (releases.isEmpty && !loading) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const FeedHeader('New from your artists'),
            if (releases.isEmpty)
              const FeedLoading()
            else
              AlbumRail(
                albums: [for (final r in releases) r.album],
                detailOf: (i) => '${releases[i].single ? 'Single' : 'Album'}'
                    ' · ${releases[i].album.artistName}',
              ),
          ],
        );
      },
    );
  }

  Widget _playlists() {
    return Consumer<DiscoveryProvider>(
      builder: (context, discovery, _) {
        final playlists = discovery
                .feedOf(DiscoveryProvider.genrePlaylists)
                ?.playlists ??
            const [];
        if (playlists.isEmpty) return const SizedBox.shrink();
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const FeedHeader('Playlists in your genres'),
            PlaylistRail(playlists: playlists),
          ],
        );
      },
    );
  }

  Widget _chart() {
    return Consumer<ChartsProvider>(
      builder: (context, charts, _) {
        final songs = charts.regionTopSongs;
        if (songs.isEmpty && !charts.isLoadingRegion) {
          return const SizedBox.shrink();
        }
        final country = SettingsProvider.countryOptions
            .where((c) => c['code'] == charts.region)
            .firstOrNull?['name'];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FeedHeader(country == null ? 'Chart' : 'Popular in $country'),
            if (songs.isEmpty)
              const FeedLoading()
            else
              TrackColumns(tracks: songs, onNearEnd: charts.showMoreOfChart),
          ],
        );
      },
    );
  }

  Widget _moodsAndGenres() {
    return Consumer<DiscoveryProvider>(
      builder: (context, discovery, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const FeedHeader('Moods'),
          _Choices([for (final m in moods) (id: m.id, label: m.label)]),
          const FeedHeader('Genres'),
          // The listener's own first.
          _Choices([
            for (final g in {...discovery.genres, ...genreFamilies})
              (id: g.id, label: g.label),
          ]),
        ],
      ),
    );
  }
}

/// Two columns of buttons, each opening a genre or a mood.
class _Choices extends StatelessWidget {
  const _Choices(this.items);
  final List<({String id, String label})> items;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 16),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 240,
        mainAxisExtent: 52,
        crossAxisSpacing: 8,
        mainAxisSpacing: 8,
      ),
      itemCount: items.length,
      itemBuilder: (context, i) => Material(
        color: ZypColors.raised,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ZypRadius.row),
          side: const BorderSide(color: ZypColors.line),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) =>
                  GenreScreen(id: items[i].id, label: items[i].label),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                items[i].label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: ZypColors.text,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

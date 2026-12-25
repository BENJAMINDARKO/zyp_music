import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/thumbnail_url.dart';
import '../../domain/entities/album.dart';
import '../../domain/entities/artist.dart';
import '../../domain/entities/playlist.dart';
import '../../domain/entities/video.dart';
import '../../presentation/providers/discovery_provider.dart';
import '../../presentation/providers/player_provider.dart';
import '../screens/album_screen.dart';
import '../screens/artist_screen.dart';
import '../screens/playlist_screen.dart';
import 'playing_track_mask.dart';
import 'track_context_menu.dart';
import 'network_cover.dart';

/// A section title. More space above than below, so it reads as belonging
/// to what follows.
class FeedHeader extends StatelessWidget {
  const FeedHeader(this.title, {super.key, this.action, this.onAction});
  final String title;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final heading = Semantics(
      header: true,
      child: Text(
        title,
        style: const TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          color: ZypColors.text,
        ),
      ),
    );
    if (action == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 28, 16, 8),
        child: heading,
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 4, 0),
      child: Row(
        children: [
          Expanded(child: heading),
          TextButton(onPressed: onAction, child: Text(action!)),
        ],
      ),
    );
  }
}

class FeedLoading extends StatelessWidget {
  const FeedLoading({super.key});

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

class FeedNote extends StatelessWidget {
  const FeedNote(this.text, {super.key});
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

/// Tracks down the page, as a sliver: for a page that is about its songs.
class TrackList extends StatelessWidget {
  const TrackList({super.key, required this.tracks});
  final List<Track> tracks;

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      sliver: SliverFixedExtentList.builder(
        itemExtent: MediaRow.height,
        itemCount: tracks.length,
        itemBuilder: (_, index) =>
            TrackRow(track: tracks[index], showMenu: true),
      ),
    );
  }
}

/// Starts [tracks] from the first.
class PlayAllButton extends StatelessWidget {
  const PlayAllButton({super.key, required this.tracks});
  final List<Track> tracks;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Align(
        alignment: Alignment.centerLeft,
        child: FilledButton.icon(
          onPressed: () =>
              context.read<PlayerProvider>().playQueueWithNewSession(tracks),
          icon: const Icon(PhosphorIconsFill.play, size: 18),
          label: Text(
              'Play ${tracks.length} ${tracks.length == 1 ? 'song' : 'songs'}'),
        ),
      ),
    );
  }
}

/// Tracks laid out three to a column, scrolling sideways: for one section
/// among others, never for a page of its own.
class TrackColumns extends StatelessWidget {
  const TrackColumns({super.key, required this.tracks, this.onNearEnd});
  final List<Track> tracks;

  /// Called when the last songs are about to come into view.
  final VoidCallback? onNearEnd;

  @override
  Widget build(BuildContext context) {
    final rows = tracks.length < 3 ? tracks.length : 3;
    final columnWidth = MediaQuery.sizeOf(context).width * 0.82;
    return SizedBox(
      height: rows * MediaRow.height,
      child: GridView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: rows,
          mainAxisExtent: columnWidth,
        ),
        itemCount: tracks.length,
        itemBuilder: (_, index) {
          final more = onNearEnd;
          if (more != null && index == tracks.length - 1) {
            WidgetsBinding.instance.addPostFrameCallback((_) => more());
          }
          return TrackRow(track: tracks[index]);
        },
      ),
    );
  }
}

class TrackRow extends StatelessWidget {
  const TrackRow({super.key, required this.track, this.showMenu = false});
  final Track track;
  final bool showMenu;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(ZypRadius.row),
      child: PlayingTrackMask(
        track: track,
        child: MediaRow(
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
class MediaRow extends StatelessWidget {
  const MediaRow({
    super.key,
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
                      ? Transform.scale(
                          // YouTube puts black bars above and below its video
                          // covers: an eighth of the height each.
                          scale: imageUrl!.contains('i.ytimg.com') ? 4 / 3 : 1,
                          child: NetworkCover(
                            imageUrl: rewriteThumbnailSize(imageUrl, 120),
                            width: 48,
                            height: 48,
                            fit: BoxFit.cover,
                            placeholder: (_, _) => fallback,
                            errorWidget: (_, _, _) => fallback,
                          ),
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

class AlbumTile extends StatelessWidget {
  const AlbumTile({super.key, required this.album, this.detail});
  final Album album;

  /// The second line, when it should say more than the artist.
  final String? detail;

  @override
  Widget build(BuildContext context) => CoverTile(
        title: album.title,
        detail: detail ?? album.artistName ?? 'Unknown artist',
        imageUrl: album.thumbnailUrl,
        fallbackIcon: PhosphorIconsRegular.vinylRecord,
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => AlbumScreen(albumId: album.id)),
        ),
      );
}

/// A cover with a title and a line of detail under it.
class CoverTile extends StatelessWidget {
  const CoverTile({
    super.key,
    required this.title,
    required this.detail,
    required this.imageUrl,
    required this.fallbackIcon,
    required this.onTap,
  });
  final String title;
  final String detail;
  final String? imageUrl;
  final IconData fallbackIcon;
  final VoidCallback onTap;

  static const double _cover = 148;
  static const double height = _cover + 52;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      width: _cover,
      height: _cover,
      color: ZypColors.raised2,
      child: Icon(fallbackIcon, color: ZypColors.text3, size: 32),
    );
    return Semantics(
      button: true,
      label: '$title, $detail',
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(ZypRadius.media),
        onTap: onTap,
        child: SizedBox(
          width: _cover,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(ZypRadius.media),
                child: (imageUrl?.isNotEmpty ?? false)
                    ? NetworkCover(
                        imageUrl: rewriteThumbnailSize(imageUrl, 400),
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
                title,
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
                detail,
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

/// Playlists side by side, scrolling sideways.
class PlaylistRail extends StatelessWidget {
  const PlaylistRail({super.key, required this.playlists});
  final List<Playlist> playlists;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: CoverTile.height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: playlists.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, index) {
          final list = playlists[index];
          return CoverTile(
            title: list.title,
            detail: list.author ?? 'Playlist',
            imageUrl: list.thumbnailUrl,
            fallbackIcon: PhosphorIconsRegular.playlist,
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (_) => PlaylistScreen(playlistId: list.id)),
            ),
          );
        },
      ),
    );
  }
}

/// Albums side by side, scrolling sideways.
class AlbumRail extends StatelessWidget {
  const AlbumRail({super.key, required this.albums, this.detailOf});
  final List<Album> albums;
  final String Function(int index)? detailOf;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: CoverTile.height,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: albums.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, index) => AlbumTile(
            album: albums[index], detail: detailOf?.call(index)),
      ),
    );
  }
}

/// Round artist pictures, scrolling sideways.
class ArtistRail extends StatelessWidget {
  const ArtistRail({super.key, required this.artists});
  final List<Artist> artists;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
              height: 112,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                itemCount: artists.length,
                separatorBuilder: (_, _) => const SizedBox(width: 12),
                itemBuilder: (context, index) {
                  final artist = artists[index];
                  final hasImage = artist.thumbnailUrl?.isNotEmpty ?? false;
                  final noPicture = Container(
                    width: 72,
                    height: 72,
                    color: ZypColors.raised2,
                    child: const Icon(
                      PhosphorIconsRegular.user,
                      color: ZypColors.text3,
                      size: 28,
                    ),
                  );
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
                            ClipOval(
                              child: hasImage
                                  ? NetworkCover(
                                      imageUrl: rewriteThumbnailSize(
                                          artist.thumbnailUrl),
                                      width: 72,
                                      height: 72,
                                      fit: BoxFit.cover,
                                      placeholder: (_, _) => noPicture,
                                      errorWidget: (_, _, _) => noPicture,
                                    )
                                  : noPicture,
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
            );
  }
}

/// A play button, songs, artists and albums for a genre, a mood or "For you",
/// as a sliver. The artists and albums come after the first songs, where they
/// are still found, and the rest of the songs fill the page below them.
class FeedSections extends StatelessWidget {
  const FeedSections({super.key, required this.id, required this.label});

  /// What [DiscoveryProvider.load] calls it.
  final String id;

  /// The genre or mood by name; null for "For you".
  final String? label;

  static const _songsFirst = 10;

  @override
  Widget build(BuildContext context) {
    final discovery = context.watch<DiscoveryProvider>();
    final feed = discovery.feedOf(id);
    if (feed == null) {
      if (discovery.hasFailed(id)) {
        return SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const FeedNote('Nothing loaded. Check your connection.'),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: TextButton(
                  onPressed: () => discovery.load(id),
                  child: const Text('Try again'),
                ),
              ),
            ],
          ),
        );
      }
      return const SliverToBoxAdapter(child: FeedLoading());
    }
    final mine = label == null;
    final songs = feed.songs;
    final rest = songs.skip(_songsFirst).toList();
    return SliverMainAxisGroup(
      slivers: [
        if (songs.isNotEmpty) ...[
          SliverToBoxAdapter(child: PlayAllButton(tracks: songs)),
          _header(mine ? 'New to you' : '$label songs'),
          TrackList(tracks: songs.take(_songsFirst).toList()),
        ],
        if (feed.fromPicks.isNotEmpty) ...[
          _header('From artists you like'),
          SliverToBoxAdapter(child: TrackColumns(tracks: feed.fromPicks)),
        ],
        if (feed.artists.isNotEmpty) ...[
          _header(mine ? 'Artists to try' : '$label artists'),
          SliverToBoxAdapter(child: ArtistRail(artists: feed.artists)),
        ],
        if (feed.albums.isNotEmpty) ...[
          _header(mine ? 'Their latest albums' : '$label albums'),
          SliverToBoxAdapter(child: AlbumRail(albums: feed.albums)),
        ],
        if (feed.playlists.isNotEmpty) ...[
          _header(mine ? 'Playlists for you' : '$label playlists'),
          SliverToBoxAdapter(child: PlaylistRail(playlists: feed.playlists)),
        ],
        if (rest.isNotEmpty) ...[
          if (feed.artists.isNotEmpty ||
              feed.albums.isNotEmpty ||
              feed.playlists.isNotEmpty)
            _header('More songs'),
          TrackList(tracks: rest),
        ],
      ],
    );
  }

  static Widget _header(String title) =>
      SliverToBoxAdapter(child: FeedHeader(title));
}

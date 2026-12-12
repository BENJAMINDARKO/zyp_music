import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/app_logger.dart';
import '../../domain/entities/album.dart';
import '../../domain/entities/artist.dart';
import '../../presentation/providers/player_provider.dart';
import '../../presentation/providers/playlist_provider.dart';
import '../widgets/library/detail_page.dart';
import '../widgets/library/song_row.dart';
import 'album_screen.dart';

enum _View { overview, songs, albums }

class ArtistScreen extends StatefulWidget {
  final String artistId;

  const ArtistScreen({super.key, required this.artistId});

  @override
  State<ArtistScreen> createState() => _ArtistScreenState();
}

class _ArtistScreenState extends State<ArtistScreen> {
  static const _songsShown = 5;

  Artist? _artist;
  bool _failed = false;
  _View _view = _View.overview;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_failed) setState(() => _failed = false);
    try {
      final artist =
          await context.read<PlaylistProvider>().getArtist(widget.artistId);
      if (mounted) setState(() => _artist = artist);
    } catch (e) {
      AppLogger.warning('Could not load artist ${widget.artistId}: $e',
          name: 'Artist');
      if (mounted) setState(() => _failed = true);
    }
  }

  void _show(_View view) => setState(() => _view = view);

  void _openAlbum(Album album) => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => AlbumScreen(albumId: album.id)),
      );

  @override
  Widget build(BuildContext context) {
    final artist = _artist;
    if (artist == null) {
      return DetailStatus(
        error: _failed
            ? 'Couldn\'t load this artist. Check your connection.'
            : null,
        onRetry: _load,
      );
    }
    return PopScope(
      canPop: _view == _View.overview,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _show(_View.overview);
      },
      child: switch (_view) {
        _View.overview => _overview(artist),
        _View.songs => DetailPage(
            key: const ValueKey('songs'),
            title: 'Songs by ${artist.name}',
            onBack: () => _show(_View.overview),
            slivers: [_songList(artist, artist.topTracks.length)],
          ),
        _View.albums => DetailPage(
            key: const ValueKey('albums'),
            title: 'Albums by ${artist.name}',
            onBack: () => _show(_View.overview),
            slivers: [_albumList(artist.albums)],
          ),
      },
    );
  }

  Widget _overview(Artist artist) {
    final following = context
        .select<PlaylistProvider, bool>((p) => p.isArtistFavorite(artist.id));
    final songs = artist.topTracks;
    final albums = artist.albums;
    void follow() =>
        context.read<PlaylistProvider>().toggleFavoriteArtist(artist);

    return DetailPage(
      key: const ValueKey('overview'),
      title: artist.name,
      header: DetailHeader(
        round: true,
        fallbackIcon: PhosphorIconsRegular.user,
        imageUrl: artist.thumbnailUrl,
        title: artist.name,
        details: const SizedBox.shrink(),
        actions: [
          FilledButton.icon(
            onPressed: songs.isEmpty
                ? null
                : () => context.read<PlayerProvider>().playQueueWithNewSession(
                      songs,
                      startIndex: 0,
                      playlistId: artist.id,
                    ),
            icon: const Icon(PhosphorIconsFill.play, size: 18),
            label: const Text('Play top songs'),
          ),
          OutlinedButton.icon(
            onPressed: follow,
            icon: Icon(
              following ? PhosphorIconsBold.check : PhosphorIconsRegular.plus,
              size: 18,
            ),
            label: Text(following ? 'Following' : 'Follow'),
          ),
        ],
      ),
      slivers: [
        if (songs.isNotEmpty) ...[
          _heading('Top songs',
              songs.length > _songsShown ? () => _show(_View.songs) : null),
          _songList(artist, songs.length.clamp(0, _songsShown)),
        ],
        if (albums.isNotEmpty) ...[
          _heading('Albums',
              albums.length > 2 ? () => _show(_View.albums) : null),
          _albumRail(albums),
        ],
        if (songs.isEmpty && albums.isEmpty)
          const SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                'YouTube Music has no songs or albums for this artist.',
                style: TextStyle(fontSize: 15, color: ZypColors.text2),
              ),
            ),
          ),
      ],
    );
  }

  Widget _heading(String text, VoidCallback? onSeeAll) => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 4, 0),
          child: SizedBox(
            height: 48,
            child: Row(
              children: [
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      text,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: ZypColors.text,
                      ),
                    ),
                  ),
                ),
                if (onSeeAll != null)
                  TextButton(
                    onPressed: onSeeAll,
                    child: Text('See all',
                        semanticsLabel: 'See all ${text.toLowerCase()}'),
                  ),
              ],
            ),
          ),
        ),
      );

  Widget _songList(Artist artist, int count) => SliverList.builder(
        itemCount: count,
        itemBuilder: (context, i) {
          final track = artist.topTracks[i];
          return SongRow(
            track: track,
            showCover: true,
            subtitle: track.album,
            onTap: () =>
                context.read<PlayerProvider>().playTrackWithNewSession(track),
          );
        },
      );

  Widget _albumRail(List<Album> albums) => SliverToBoxAdapter(
        // As tall as its tallest card, whatever the text size.
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final album in albums)
                InkWell(
                  onTap: () => _openAlbum(album),
                  borderRadius: BorderRadius.circular(ZypRadius.media),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: SizedBox(
                      width: 140,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          CoverImage(url: album.thumbnailUrl, size: 140),
                          const SizedBox(height: 8),
                          _albumTitle(album),
                          if (album.year?.isNotEmpty ?? false)
                            _albumYear(album),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );

  Widget _albumList(List<Album> albums) => SliverList.builder(
        itemCount: albums.length,
        itemBuilder: (context, i) {
          final album = albums[i];
          return InkWell(
            onTap: () => _openAlbum(album),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  CoverImage(url: album.thumbnailUrl, size: 64),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _albumTitle(album),
                        if (album.year?.isNotEmpty ?? false) _albumYear(album),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );

  Widget _albumTitle(Album album) => Text(
        album.title,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w500,
          color: ZypColors.text,
        ),
      );

  Widget _albumYear(Album album) => Text(
        album.year!,
        style: const TextStyle(fontSize: 13, color: ZypColors.text2),
      );
}

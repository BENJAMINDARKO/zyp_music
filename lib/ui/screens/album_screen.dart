import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/utils/app_logger.dart';
import '../../domain/entities/album.dart';
import '../../presentation/providers/download_provider.dart';
import '../../presentation/providers/player_provider.dart';
import '../../presentation/providers/playlist_provider.dart';
import '../widgets/album_download_icon.dart';
import '../widgets/export_actions.dart';
import '../widgets/library/detail_page.dart';
import '../widgets/library/song_row.dart';
import '../widgets/play_choice_sheet.dart';

class AlbumScreen extends StatefulWidget {
  final String albumId;

  const AlbumScreen({super.key, required this.albumId});

  @override
  State<AlbumScreen> createState() => _AlbumScreenState();
}

class _AlbumScreenState extends State<AlbumScreen> {
  Album? _album;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (_failed) setState(() => _failed = false);
    try {
      final album =
          await context.read<PlaylistProvider>().getAlbum(widget.albumId);
      if (mounted) setState(() => _album = album);
    } catch (e) {
      AppLogger.warning('Could not load album ${widget.albumId}: $e',
          name: 'Album');
      if (mounted) setState(() => _failed = true);
    }
  }

  void _say(String text) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(text)));

  void _showOptions(Album album) {
    Widget option(IconData icon, String text, VoidCallback onTap) => ListTile(
          leading: Icon(icon, color: ZypColors.text2),
          title: Text(text,
              style: const TextStyle(fontSize: 15, color: ZypColors.text)),
          onTap: () {
            Navigator.of(context, rootNavigator: true).pop();
            onTap();
          },
        );
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: ZypColors.panel,
      shape: const RoundedRectangleBorder(
        borderRadius:
            BorderRadius.vertical(top: Radius.circular(ZypRadius.sheet)),
      ),
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              option(PhosphorIconsRegular.queue, 'Add to queue', () {
                context.read<PlayerProvider>().appendToQueue(album.tracks);
                _say('Added ${_songs(album.tracks.length)} to the queue');
              }),
              option(PhosphorIconsRegular.downloadSimple, 'Download', () {
                context
                    .read<DownloadProvider>()
                    .downloadAlbum(album, context.read<PlaylistProvider>());
                _say('Downloading ${album.title}');
              }),
              option(PhosphorIconsRegular.folderSimple, 'Export to folder',
                  () => ExportActions.album(context, album)),
            ],
          ),
        ),
      ),
    );
  }

  static String _songs(int n) => n == 1 ? '1 song' : '$n songs';

  static String? _length(Album album) {
    var total = Duration.zero;
    for (final t in album.tracks) {
      if (t.duration == null) return null;
      total += t.duration!;
    }
    final minutes = (total.inSeconds / 60).round();
    if (minutes == 0) return null;
    return minutes < 60
        ? '$minutes min'
        : '${minutes ~/ 60} hr ${minutes % 60} min';
  }

  @override
  Widget build(BuildContext context) {
    final album = _album;
    if (album == null) {
      return DetailStatus(
        error: _failed
            ? 'Couldn\'t load this album. Check your connection.'
            : null,
        onRetry: _load,
      );
    }
    final liked = context
        .select<PlaylistProvider, bool>((p) => p.isAlbumFavorite(album.id));
    final artist = album.artistName ?? '';
    final length = _length(album);
    return DetailPage(
      title: album.title,
      actions: [
        IconButton(
          tooltip: 'More',
          icon: const Icon(PhosphorIconsRegular.dotsThreeVertical),
          onPressed: () => _showOptions(album),
        ),
      ],
      header: DetailHeader(
        imageUrl: album.thumbnailUrl,
        title: album.title,
        details: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (artist.isNotEmpty)
              Text(artist,
                  style: const TextStyle(fontSize: 16, color: ZypColors.text)),
            const SizedBox(height: 2),
            Text(
              [
                if (album.year?.isNotEmpty ?? false) album.year!,
                _songs(album.tracks.length),
                ?length,
              ].join(' · '),
              style: const TextStyle(fontSize: 14, color: ZypColors.text2),
            ),
          ],
        ),
        actions: [
          FilledButton.icon(
            onPressed: album.tracks.isEmpty
                ? null
                : () => context.read<PlayerProvider>().playQueueWithNewSession(
                      album.tracks,
                      startIndex: 0,
                      playlistId: album.id,
                    ),
            icon: const Icon(PhosphorIconsFill.play, size: 18),
            label: const Text('Play'),
          ),
          IconButton(
            tooltip: liked ? 'Unlike album' : 'Like album',
            icon: Icon(
              liked ? PhosphorIconsFill.heart : PhosphorIconsRegular.heart,
              color: liked ? ZypColors.accent : ZypColors.text2,
            ),
            onPressed: () =>
                context.read<PlaylistProvider>().toggleFavoriteAlbum(
                      album,
                      downloadProvider: context.read<DownloadProvider>(),
                    ),
          ),
          SizedBox.square(
            dimension: 48,
            child: Center(child: AlbumDownloadIcon(album: album, size: 24)),
          ),
        ],
      ),
      slivers: [
        SliverList.builder(
          itemCount: album.tracks.length,
          itemBuilder: (context, i) {
            final track = album.tracks[i];
            return SongRow(
              number: i + 1,
              track: track,
              // The album's artist is in the header; guests are worth naming.
              subtitle: track.author == artist ? null : track.author,
              // YouTube Music often has the length of only a few songs.
              showLength: length != null,
              onTap: () => PlayChoiceSheet.show(
                context,
                tracks: album.tracks,
                index: i,
                listId: album.id,
                listKind: 'album',
              ),
            );
          },
        ),
      ],
    );
  }
}

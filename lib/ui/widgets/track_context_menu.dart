import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/thumbnail_url.dart';
import '../../domain/entities/video.dart';
import '../../presentation/providers/playlist_provider.dart';
import '../../presentation/providers/player_provider.dart';
import '../../presentation/providers/download_provider.dart';
import '../../core/services/hybrid_cache_service.dart';
import '../../presentation/widgets/genre_correction_modal.dart';
import '../screens/album_screen.dart';
import '../screens/artist_screen.dart';
import 'auto_dj_mode_picker.dart';
import 'add_to_playlist_modal.dart';
import 'suggest_less_sheet.dart';

class TrackContextMenu {
  static void show(BuildContext context, Track track) {
    final showMore = ValueNotifier<bool>(false);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      builder: (sheetContext) {
        final playlistProvider = sheetContext.watch<PlaylistProvider>();
        final playerProvider = sheetContext.watch<PlayerProvider>();
        final downloadProvider = sheetContext.watch<DownloadProvider>();
        final hybridCache = sheetContext.watch<HybridCacheService>();

        final isDownloaded = downloadProvider.downloadedTrackIds.contains(track.id);
        final isExported = downloadProvider.exportedTrackIds.contains(track.id);
        final isExporting = downloadProvider.activeExports.containsKey(track.id);
        final isCached = hybridCache.isCached(track.id) ||
            hybridCache.isDownloadedInSqlite(track.id) ||
            isDownloaded;

        final isFavorite = playlistProvider.isFavorite(track.id);
        return Padding(
          padding: EdgeInsets.only(
            top: 56 + MediaQuery.of(sheetContext).padding.top,
          ),
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              decoration: const BoxDecoration(
                color: ZypColors.panel,
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(ZypRadius.sheet),
                ),
                border: Border(top: BorderSide(color: ZypColors.line)),
              ),
              child: SafeArea(
                top: false,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                  Container(
                    width: 36,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 12, right: 8),
                    decoration: BoxDecoration(
                      color: ZypColors.lineStrong,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  // Header: artwork | title/artist/album | close
                  Row(
                    children: [
                      Container(
                        width: 56,
                        height: 56,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(ZypRadius.media),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(ZypRadius.media),
                          child: (track.thumbnailUrl?.isNotEmpty ?? false)
                              ? Image.network(
                                  rewriteThumbnailSize(track.thumbnailUrl),
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => _fallbackCover(56),
                                )
                              : _fallbackCover(56),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              track.title,
                              style: const TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                                color: ZypColors.text,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              track.author ?? 'Unknown Artist',
                              style: const TextStyle(
                                color: ZypColors.text2,
                                fontSize: 13,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (track.album?.isNotEmpty ?? false) ...[
                              const SizedBox(height: 2),
                              Text(
                                track.album!,
                                style: const TextStyle(
                                  color: ZypColors.text3,
                                  fontSize: 13,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        tooltip: 'Close',
                        onPressed: () => Navigator.pop(sheetContext),
                        icon: const Icon(
                          PhosphorIconsRegular.caretDown,
                          color: ZypColors.text2,
                          size: 22,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () {
                              playerProvider.appendToQueue([track]);
                              Navigator.pop(sheetContext);
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(content: Text('Added to queue')),
                              );
                            },
                            icon: const Icon(PhosphorIconsRegular.listPlus, size: 20),
                            label: const Text('Add to queue'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              playlistProvider.toggleFavorite(
                                track,
                                downloadProvider: downloadProvider,
                              );
                              Navigator.pop(sheetContext);
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(isFavorite
                                      ? 'Removed from liked songs'
                                      : 'Added to liked songs'),
                                ),
                              );
                            },
                            icon: Icon(
                              isFavorite
                                  ? PhosphorIconsFill.heart
                                  : PhosphorIconsRegular.heart,
                              color: isFavorite ? ZypColors.accent : null,
                              size: 20,
                            ),
                            label: Text(isFavorite ? 'Liked' : 'Like'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),

                  // Option Groups
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      physics: const ClampingScrollPhysics(),
                      children: [
                        // Group 1: Playlist & Station
                        Container(
                          decoration: const BoxDecoration(
                            border: Border(top: BorderSide(color: ZypColors.line)),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Column(
                            children: [
                              _buildOptionRow(
                                title: 'Add to playlist',
                                subtitle: 'Save this song to one of your playlists',
                                icon: PhosphorIconsRegular.playlist,
                                showBorder: true,
                                onTap: () {
                                  Navigator.pop(sheetContext);
                                  AddToPlaylistModal.show(context, track);
                                },
                              ),
                              _buildOptionRow(
                                title: 'Start a station',
                                subtitle: 'Auto DJ plays songs like this one',
                                icon: PhosphorIconsRegular.broadcast,
                                showBorder: false,
                                onTap: () {
                                  Navigator.pop(sheetContext);
                                  AutoDJModePicker.show(context, seedTrack: track);
                                },
                              ),
                            ],
                          ),
                        ),

                        // Group 2: Navigation
                        Container(
                          decoration: const BoxDecoration(
                            border: Border(top: BorderSide(color: ZypColors.line)),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Column(
                            children: [
                              _buildOptionRow(
                                title: 'Go to album',
                                subtitle: (track.album != null && track.album!.isNotEmpty)
                                    ? track.album!
                                    : 'Search Album',
                                icon: PhosphorIconsRegular.disc,
                                showBorder: track.author != null && track.author!.isNotEmpty,
                                onTap: () async {
                                  Navigator.pop(sheetContext);
                                  final albumTitle = (track.album != null && track.album!.isNotEmpty)
                                      ? track.album!
                                      : track.title;
                                  final artistName = (track.author ?? '').trim();
                                  final query = artistName.isNotEmpty
                                      ? '$albumTitle $artistName'
                                      : albumTitle;

                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Searching for album...'),
                                      duration: Duration(seconds: 2),
                                    ),
                                  );

                                  final res = await playlistProvider.searchAlbums(query);
                                  if (res.isNotEmpty && context.mounted) {
                                    final normalizedArtist = artistName.toLowerCase();
                                    final match = normalizedArtist.isNotEmpty
                                        ? res.cast<dynamic>().firstWhere(
                                              (a) {
                                                final albumArtist = (a.author ?? a.artist ?? '').toString().toLowerCase();
                                                return albumArtist.contains(normalizedArtist) ||
                                                    normalizedArtist.contains(albumArtist);
                                              },
                                              orElse: () => res.first,
                                            )
                                        : res.first;
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => AlbumScreen(albumId: match.id),
                                      ),
                                    );
                                  } else if (context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('Album details not found')),
                                    );
                                  }
                                },
                              ),
                              if (track.author != null && track.author!.isNotEmpty)
                                _buildOptionRow(
                                  title: 'Go to artist',
                                  subtitle: track.author!,
                                  icon: PhosphorIconsRegular.microphone,
                                    showBorder: false,
                                  onTap: () async {
                                    Navigator.pop(sheetContext);
                                    final artist = await playlistProvider.findCorrectArtist(
                                      track.author!,
                                      track.album,
                                    );
                                    if (artist != null && context.mounted) {
                                      Navigator.push(
                                        context,
                                        MaterialPageRoute(
                                          builder: (_) => ArtistScreen(artistId: artist.id),
                                        ),
                                      );
                                    } else if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        const SnackBar(content: Text('Artist details not found')),
                                      );
                                    }
                                  },
                                ),
                            ],
                          ),
                        ),

                        // Group 3: Storage
                        Container(
                          decoration: const BoxDecoration(
                            border: Border(top: BorderSide(color: ZypColors.line)),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Column(
                            children: [
                              _buildOptionRow(
                                title: 'Download',
                                subtitle: isDownloaded
                                    ? 'Available offline on this device'
                                    : 'Download to play offline',
                                icon: isDownloaded
                                    ? PhosphorIconsFill.checkCircle
                                    : PhosphorIconsRegular.downloadSimple,
                                iconColor: isDownloaded ? ZypColors.accent : null,
                                showBorder: true,
                                onTap: () {
                                  if (!isDownloaded) {
                                    downloadProvider.downloadTrack(track, 'downloads');
                                    Navigator.pop(sheetContext);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('Download started')),
                                    );
                                  } else {
                                    Navigator.pop(sheetContext);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('Already downloaded')),
                                    );
                                  }
                                },
                              ),
                            ],
                          ),
                        ),

                        // Group 4: Danger zone (Remove from cache & Suggest less)
                        Container(
                          decoration: const BoxDecoration(
                            border: Border(top: BorderSide(color: ZypColors.line)),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Column(
                            children: [
                              _buildOptionRow(
                                title: 'Suggest less',
                                subtitle: 'Keep this song or artist out of Auto DJ',
                                icon: PhosphorIconsRegular.thumbsDown,
                                showBorder: false,
                                onTap: () {
                                  // Defer the sub-sheet open so the
                                  // parent sheet stays mounted; the
                                  // sub-sheet dismisses both itself
                                  // and the parent on a tap.
                                  SuggestLessSheet.show(sheetContext, track);
                                },
                              ),
                            ],
                          ),
                        ),
                        // Less common actions stay folded away until asked for.
                        Container(
                          decoration: const BoxDecoration(
                            border: Border(top: BorderSide(color: ZypColors.line)),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: ValueListenableBuilder<bool>(
                            valueListenable: showMore,
                            builder: (_, expanded, __) => Column(
                              children: [
                                if (!expanded)
                                  _buildOptionRow(
                                    title: 'More',
                                    subtitle: 'Export, remove from cache, correct the genre',
                                    icon: PhosphorIconsRegular.dotsThreeOutline,
                                    showBorder: false,
                                    onTap: () => showMore.value = true,
                                  )
                                else ...[
                              _buildOptionRow(
                                title: 'Export to folder',
                                subtitle: isExported
                                    ? 'Saved offline to external storage'
                                    : isExporting
                                        ? 'Exporting in progress...'
                                        : 'Save as .m4a with album art to external folder',
                                icon: isExported
                                    ? PhosphorIconsFill.checkCircle
                                    : PhosphorIconsRegular.download,
                                iconColor: isExported ? ZypColors.accent : null,
                                showBorder: true,
                                onTap: () {
                                  if (isExported) {
                                    downloadProvider.unexportTrack(track);
                                    Navigator.pop(sheetContext);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('Removed from exports')),
                                    );
                                  } else if (!isExporting) {
                                    downloadProvider.exportTrack(track);
                                    Navigator.pop(sheetContext);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('Exporting to folder...')),
                                    );
                                  } else {
                                    Navigator.pop(sheetContext);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(content: Text('Currently exporting')),
                                    );
                                  }
                                },
                              ),
                              if (isCached)
                                _buildOptionRow(
                                  title: 'Remove from cache',
                                  subtitle: 'Frees space. It downloads again next time you play it',
                                  icon: PhosphorIconsRegular.trash,
                                  isDanger: true,
                                  showBorder: true,
                                  onTap: () async {
                                    Navigator.pop(sheetContext);
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(content: Text('Removing "${track.title}" from cache…')),
                                    );
                                    await downloadProvider.removeTrackFromCache(track);
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text('Removed "${track.title}" from cache')),
                                      );
                                    }
                                  },
                                ),
                              _buildOptionRow(
                                title: 'Correct the genre',
                                subtitle: 'Helps Auto DJ pick better songs',
                                icon: PhosphorIconsRegular.musicNote,
                                isDanger: false,
                                showBorder: false,
                                onTap: () {
                                  Navigator.pop(sheetContext);
                                  showGenreCorrectionModal(context, track);
                                },
                              ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
      },
    );
  }

  static Widget _fallbackCover(double size) {
    return Container(
      color: ZypColors.raised2,
      child: Center(
        child: Icon(PhosphorIconsRegular.musicNote, color: ZypColors.text3, size: size * 0.4),
      ),
    );
  }

  static Widget _buildOptionRow({
    required String title,
    required String subtitle,
    required IconData icon,
    Color? iconColor,
    required VoidCallback onTap,
    bool isDanger = false,
    bool showBorder = true,
  }) {
    final tone = isDanger ? ZypColors.live : null;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(ZypRadius.row),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Row(
              children: [
                Icon(icon, color: tone ?? iconColor ?? ZypColors.text2, size: 22),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: tone ?? ZypColors.text,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 13,
                          color: tone ?? ZypColors.text2,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

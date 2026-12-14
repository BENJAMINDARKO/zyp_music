import 'dart:io';
import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';
import 'package:cached_network_image/cached_network_image.dart';

import '../../presentation/providers/playlist_provider.dart';
import '../../presentation/providers/player_provider.dart';
import '../../presentation/providers/download_provider.dart';
import '../../domain/entities/playlist.dart';
import '../../core/utils/format_duration.dart';
import '../../core/utils/thumbnail_url.dart';
import '../../core/theme/app_theme.dart';

import '../widgets/play_choice_sheet.dart';
import '../widgets/global_background.dart';
import '../widgets/aurora_glass.dart';
import '../widgets/prism_loader.dart';
import '../widgets/library/detail_track_row.dart';
import '../widgets/library/playlist_hero.dart';
import '../widgets/track_context_menu.dart';
import '../widgets/track_download_icon.dart';
import '../widgets/track_export_icon.dart';
import '../widgets/export_actions.dart';
import '../widgets/playing_track_mask.dart';
import '../widgets/explicit_icon.dart';

class PlaylistScreen extends StatefulWidget {
  final String playlistId;

  const PlaylistScreen({super.key, required this.playlistId});

  @override
  State<PlaylistScreen> createState() => _PlaylistScreenState();
}

class _PlaylistScreenState extends State<PlaylistScreen> {
  Playlist? _playlist;
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadPlaylist();
  }

  Future<void> _loadPlaylist() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final provider = context.read<PlaylistProvider>();
      void show(Playlist playlist) {
        if (!mounted) return;
        setState(() {
          _playlist = playlist;
          _isLoading = false;
        });
      }

      show(await provider.getPlaylistFull(widget.playlistId, soFar: show));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = "Failed to load playlist: $e";
        _isLoading = false;
      });
    }
  }

  void _playTrack(int index) {
    if (_playlist == null) return;
    PlayChoiceSheet.show(
      context,
      tracks: _playlist!.tracks,
      index: index,
      listId: _playlist!.id,
      listKind: 'playlist',
    );
  }

  void _playAll() {
    if (_playlist == null || _playlist!.tracks.isEmpty) return;
    context.read<PlayerProvider>().playQueueWithNewSession(
        _playlist!.tracks, startIndex: 0, playlistId: _playlist!.id);
  }

  void _showPlaylistOptions(BuildContext context) {
    showModalBottomSheet(
      context: context,
      useRootNavigator: true,
      backgroundColor: ZypColors.panel,
      barrierColor: Colors.black26,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(ZypRadius.sheet)),
      ),
      builder: (sheetContext) => AuroraGlass(
        borderRadius: ZypRadius.surface,
        padding: const EdgeInsets.all(16),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(PhosphorIconsRegular.textT, color: ZypColors.text),
                title: const Text('Rename Playlist', style: TextStyle(color: ZypColors.text)),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  final controller = TextEditingController(text: _playlist!.title);
                  final newName = await showDialog<String>(
                    context: context,
                    builder: (c) => AlertDialog(
                      backgroundColor: ZypColors.panel,
                      title: const Text('Rename Playlist', style: TextStyle(color: ZypColors.text)),
                      content: TextField(
                        controller: controller,
                        style: const TextStyle(color: ZypColors.text),
                        autofocus: true,
                        decoration: const InputDecoration(
                          hintText: 'Playlist Name',
                          hintStyle: TextStyle(color: ZypColors.text2),
                        ),
                      ),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel', style: TextStyle(color: ZypColors.text2))),
                        TextButton(onPressed: () => Navigator.pop(c, controller.text), child: const Text('Save', style: TextStyle(color: ZypColors.accent))),
                      ],
                    ),
                  );
                  if (newName != null && newName.isNotEmpty && mounted) {
                    await context.read<PlaylistProvider>().renamePlaylist(_playlist!.id, newName);
                    _loadPlaylist();
                  }
                },
              ),
              ListTile(
                leading: const Icon(PhosphorIconsRegular.copy, color: ZypColors.text),
                title: const Text('Duplicate Playlist', style: TextStyle(color: ZypColors.text)),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  final newPlaylist = await context.read<PlaylistProvider>().duplicatePlaylist(_playlist!.id);
                  if (newPlaylist != null && mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Duplicated to ${newPlaylist.title}')));
                  }
                },
              ),
              ListTile(
                leading: const Icon(PhosphorIconsRegular.queue, color: ZypColors.text),
                title: const Text('Add to Queue', style: TextStyle(color: ZypColors.text)),
                onTap: () {
                  Navigator.pop(sheetContext);
                  context.read<PlayerProvider>().appendToQueue(_playlist!.tracks);
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Added ${_playlist!.tracks.length} tracks to queue')));
                },
              ),
              ListTile(
                leading: const Icon(PhosphorIconsRegular.folderSimple, color: ZypColors.text),
                title: const Text('Export to Folder', style: TextStyle(color: ZypColors.text)),
                onTap: () {
                  Navigator.pop(sheetContext);
                  ExportActions.playlist(context, _playlist!);
                },
              ),
              ListTile(
                leading: const Icon(PhosphorIconsRegular.trash, color: ZypColors.liveText),
                title: const Text('Delete Playlist', style: TextStyle(color: ZypColors.liveText)),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  await context.read<PlaylistProvider>().deletePlaylist(_playlist!.id);
                  if (mounted) Navigator.pop(context);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        backgroundColor: ZypColors.ground,
        body: Stack(
          children: [
            GlobalBackground(),
            PrismLoader(
              title: 'Syncing Playlist',
              subtitle: 'Fetching tracks, album covers, and local files...',
            ),
          ],
        ),
      );
    }

    if (_error != null || _playlist == null) {
      return Scaffold(
        backgroundColor: ZypColors.ground,
        body: Stack(
          children: [
            const GlobalBackground(),
            SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  IconButton(
                    icon: const Icon(PhosphorIconsRegular.caretLeft, color: ZypColors.text),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  Expanded(
                    child: Center(
                      child: Text(
                        _error ?? "Playlist not found.",
                        style: const TextStyle(color: ZypColors.liveText, fontSize: 16),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Global Background
          const GlobalBackground(),
          
          // Main Scrollable Area
          SafeArea(
            bottom: false,
            child: CustomScrollView(
              slivers: [
                // Playlist Header Hero Card
                SliverToBoxAdapter(
                  child: PlaylistHero(
                    playlist: _playlist!,
                    onPlayAll: _playAll,
                    onBack: () => Navigator.of(context).pop(),
                    onMore: () => _showPlaylistOptions(context),
                  ),
                ),
                
                // Tracks list
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                      16, 8, 16, MediaQuery.paddingOf(context).bottom + 16),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final track = _playlist!.tracks[index];
                        final displayIndex = index + 1;
                        
                        return PlayingTrackMask(
                          track: track,
                          child: Dismissible(
                            key: ValueKey('${track.id}_$index'),
                            direction: DismissDirection.endToStart,
                            background: Container(
                              alignment: Alignment.centerRight,
                              padding: const EdgeInsets.only(right: 20),
                              decoration: BoxDecoration(
                                color: ZypColors.live,
                                borderRadius: BorderRadius.circular(24),
                              ),
                              child: const Icon(PhosphorIconsRegular.trash, color: ZypColors.text),
                            ),
                            onDismissed: (_) async {
                              await context.read<PlaylistProvider>().removeTrackFromPlaylist(_playlist!.id, track.id);
                              _loadPlaylist();
                            },
                            child: DetailTrackRow(
                              index: displayIndex,
                              track: track,
                              onTap: () => _playTrack(index),
                              trailingActions: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Consumer<PlaylistProvider>(
                                    builder: (context, playlistProvider, _) {
                                      final isFav = playlistProvider.isFavorite(track.id);
                                      return IconButton(
                                        icon: Icon(
                                          isFav ? PhosphorIconsFill.heart : PhosphorIconsRegular.heart,
                                          color: isFav ? ZypColors.accent : ZypColors.text2,
                                          size: 20,
                                        ),
                                        onPressed: () {
                                          playlistProvider.toggleFavorite(
                                            track,
                                            downloadProvider: context.read<DownloadProvider>(),
                                          );
                                        },
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(),
                                      );
                                    },
                                  ),
                                  const SizedBox(width: 8),
                                  TrackExportIcon(track: track, size: 20),
                                  const SizedBox(width: 8),
                                  TrackDownloadIcon(track: track, size: 20),
                                  const SizedBox(width: 8),
                                  Text(
                                    formatDuration(track.duration),
                                    style: TextStyle(
                                      color: ZypColors.text3,
                                      fontSize: 12,
                                    ),
                                  ),
                                  PopupMenuButton<String>(
                                    icon: Icon(PhosphorIconsRegular.dotsThreeVertical, color: ZypColors.text2),
                                    color: ZypColors.panel,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                    onSelected: (value) async {
                                      if (value == 'remove') {
                                        await context.read<PlaylistProvider>().removeTrackFromPlaylist(_playlist!.id, track.id);
                                        _loadPlaylist();
                                      }
                                    },
                                    itemBuilder: (context) => [
                                      const PopupMenuItem(
                                        value: 'remove',
                                        child: Text('Remove from playlist', style: TextStyle(color: ZypColors.liveText)),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                      childCount: _playlist!.tracks.length,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

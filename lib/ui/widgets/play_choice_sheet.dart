import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';
import 'package:zyp_music/core/theme/app_theme.dart';

import '../../domain/entities/video.dart';
import '../../presentation/providers/player_provider.dart';
import 'aurora_glass.dart';

/// Asked when a song in a playlist or album is tapped: carry on through
/// the list, or start from this song with similar songs after it.
class PlayChoiceSheet {
  /// [listKind] names the list in the buttons: "playlist" or "album".
  static Future<void> show(
    BuildContext context, {
    required List<Track> tracks,
    required int index,
    required String listId,
    String listKind = 'playlist',
  }) async {
    if (index < 0 || index >= tracks.length) return;
    final track = tracks[index];
    final player = context.read<PlayerProvider>();
    final choice = await showModalBottomSheet<_Choice>(
      context: context,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black54,
      builder: (sheet) {
        final width = MediaQuery.of(sheet).size.width;
        return Padding(
          padding: EdgeInsets.only(
            bottom: 12 + MediaQuery.of(sheet).padding.bottom,
          ),
          child: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: (width > 430 ? 430.0 : width) * 0.9,
              child: AuroraGlass(
                borderRadius: ZypRadius.surface,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 5,
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: ZypColors.lineStrong,
                            borderRadius: BorderRadius.circular(999),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 0, 8, 10),
                        child: Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: ZypColors.text,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      _Row(
                        icon: PhosphorIconsRegular.queue,
                        title: 'Play the $listKind',
                        subtitle: 'Carry on from this song, in order',
                        onTap: () => Navigator.of(sheet).pop(_Choice.list),
                      ),
                      _Row(
                        icon: PhosphorIconsRegular.sparkle,
                        title: 'Play similar songs',
                        subtitle: 'Start here, then songs like it',
                        onTap: () => Navigator.of(sheet).pop(_Choice.similar),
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
    switch (choice) {
      case _Choice.list:
        await player.playQueueWithNewSession(tracks,
            startIndex: index, playlistId: listId);
      case _Choice.similar:
        await player.playTrackWithNewSession(track);
      case null:
        break; // dismissed: nothing plays
    }
  }
}

enum _Choice { list, similar }

class _Row extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _Row({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(ZypRadius.row),
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            children: [
              Icon(icon, size: 22, color: ZypColors.text),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            color: ZypColors.text,
                            fontSize: 15,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(subtitle,
                        style: const TextStyle(
                            color: ZypColors.text2, fontSize: 13)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

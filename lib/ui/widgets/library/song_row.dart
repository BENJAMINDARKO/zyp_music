import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/format_duration.dart';
import '../../../domain/entities/video.dart';
import '../../../presentation/providers/download_provider.dart';
import '../../../presentation/providers/player_provider.dart';
import '../../../presentation/providers/playlist_provider.dart';
import '../explicit_icon.dart';
import '../playing_track_mask.dart';
import '../track_context_menu.dart';
import 'detail_page.dart';

/// A song on an album or artist page. Downloading is in its menu.
class SongRow extends StatelessWidget {
  const SongRow({
    super.key,
    required this.track,
    required this.onTap,
    this.number,
    this.showCover = false,
    this.subtitle,
    this.showLength = true,
  });

  final Track track;
  final VoidCallback onTap;
  final int? number;
  final bool showCover;
  final String? subtitle;
  final bool showLength;

  @override
  Widget build(BuildContext context) {
    final playing = context
        .select<PlayerProvider, bool>((p) => p.currentTrack?.id == track.id);
    final liked =
        context.select<PlaylistProvider, bool>((p) => p.isFavorite(track.id));
    final downloaded =
        context.select<DownloadProvider, bool>((d) => d.isDownloaded(track.id));
    final downloading =
        context.select<DownloadProvider, bool>((d) => d.isDownloading(track.id));
    final details = [
      if (subtitle?.isNotEmpty ?? false) subtitle!,
      if (showLength && track.duration != null) formatDuration(track.duration),
    ].join(' · ');

    return PlayingTrackMask(
      track: track,
      child: InkWell(
        onTap: onTap,
        onLongPress: () => TrackContextMenu.show(context, track),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 64),
          child: Padding(
            padding: const EdgeInsets.only(left: 16, right: 4),
            child: Row(
              children: [
                if (number != null)
                  SizedBox(
                    width: 32,
                    child: Text(
                      '$number',
                      style: TextStyle(
                        fontSize: 15,
                        color: playing ? ZypColors.accent : ZypColors.text3,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                if (showCover) ...[
                  CoverImage(
                    url: track.thumbnailUrl,
                    size: 48,
                    icon: PhosphorIconsRegular.musicNote,
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: playing ? ZypColors.accent : ZypColors.text,
                        ),
                      ),
                      if (details.isNotEmpty ||
                          downloaded ||
                          downloading ||
                          track.isExplicit) ...[
                        const SizedBox(height: 2),
                        Row(
                          children: [
                            if (downloading)
                              const Padding(
                                padding: EdgeInsets.only(right: 6),
                                child: SizedBox.square(
                                  dimension: 12,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    semanticsLabel: 'Downloading',
                                  ),
                                ),
                              )
                            else if (downloaded)
                              const Padding(
                                padding: EdgeInsets.only(right: 4),
                                child: Icon(
                                  PhosphorIconsFill.checkCircle,
                                  size: 14,
                                  color: ZypColors.ok,
                                  semanticLabel: 'Downloaded',
                                ),
                              ),
                            Flexible(
                              child: Text(
                                details,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 13, color: ZypColors.text2),
                              ),
                            ),
                            if (track.isExplicit) const ExplicitIcon(),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                IconButton(
                  tooltip: liked ? 'Unlike' : 'Like',
                  icon: Icon(
                    liked
                        ? PhosphorIconsFill.heart
                        : PhosphorIconsRegular.heart,
                    size: 20,
                    color: liked ? ZypColors.accent : ZypColors.text2,
                  ),
                  onPressed: () => context.read<PlaylistProvider>().toggleFavorite(
                        track,
                        downloadProvider: context.read<DownloadProvider>(),
                      ),
                ),
                IconButton(
                  tooltip: 'More for ${track.title}',
                  icon: const Icon(PhosphorIconsRegular.dotsThreeVertical,
                      size: 20, color: ZypColors.text2),
                  onPressed: () => TrackContextMenu.show(context, track),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

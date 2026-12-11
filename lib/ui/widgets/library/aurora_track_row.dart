import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import '../../../domain/entities/video.dart';
import '../../../presentation/providers/player_provider.dart';
import '../../../presentation/providers/playlist_provider.dart';
import '../../../presentation/providers/download_provider.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/thumbnail_url.dart';
import '../playing_track_mask.dart';
import '../explicit_icon.dart';
import '../track_context_menu.dart';
import '../cover_fallback.dart';

class AuroraTrackRow extends StatelessWidget {
  final Track track;
  final VoidCallback? onTap;

  const AuroraTrackRow({
    super.key,
    required this.track,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerProvider>();
    final playlists = context.watch<PlaylistProvider>();
    final downloads = context.watch<DownloadProvider>();

    final isPlaying = player.currentTrack?.id == track.id;
    final isLiked = playlists.isFavorite(track.id);
    final isDownloaded = downloads.isDownloaded(track.id);

    // Liking, downloading and exporting live in the options menu; the row
    // only says which of them already apply.
    return PlayingTrackMask(
      track: track,
      child: InkWell(
        borderRadius: BorderRadius.circular(ZypRadius.row),
        onTap: onTap ?? () => player.playTrackWithNewSession(track),
        onLongPress: () => TrackContextMenu.show(context, track),
        child: SizedBox(
          height: 64,
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(ZypRadius.media),
                child: (track.thumbnailUrl?.isNotEmpty ?? false)
                    ? CachedNetworkImage(
                        imageUrl: rewriteThumbnailSize(track.thumbnailUrl, 150),
                        width: 48,
                        height: 48,
                        fit: BoxFit.cover,
                        errorWidget: (_, url, __) => CoverFallback(trackId: track.id, failedUrl: url, width: 48, height: 48, placeholder: _fallbackArt()),
                      )
                    : _fallbackArt(),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            track.title,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                              color: isPlaying ? ZypColors.accent : ZypColors.text,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (track.isExplicit) const ExplicitIcon(),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        if (isLiked) ...[
                          const Icon(PhosphorIconsFill.heart,
                              size: 13,
                              color: ZypColors.accent,
                              semanticLabel: 'Liked'),
                          const SizedBox(width: 4),
                        ],
                        if (isDownloaded) ...[
                          const Icon(PhosphorIconsFill.arrowCircleDown,
                              size: 13,
                              color: ZypColors.text2,
                              semanticLabel: 'Downloaded'),
                          const SizedBox(width: 4),
                        ],
                        Expanded(
                          child: Text(
                            track.author ?? 'Unknown artist',
                            style: const TextStyle(
                                fontSize: 13, color: ZypColors.text2),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'More options',
                icon: const Icon(PhosphorIconsRegular.dotsThreeVertical,
                    color: ZypColors.text2, size: 20),
                onPressed: () => TrackContextMenu.show(context, track),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fallbackArt() {
    return Container(
      width: 48,
      height: 48,
      color: ZypColors.raised,
      child: const Icon(PhosphorIconsRegular.musicNote, color: ZypColors.text3, size: 22),
    );
  }
}

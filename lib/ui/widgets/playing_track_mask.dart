import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../presentation/providers/player_provider.dart';
import '../../domain/entities/video.dart';

/// Marks the row of the song that is playing with a thin progress line along
/// its bottom edge. The line sits under the row's content, so it never covers
/// the artwork or text. When the song's length is unknown no line is drawn.
class PlayingTrackMask extends StatelessWidget {
  final Track track;
  final Widget child;

  const PlayingTrackMask({super.key, required this.track, required this.child});

  @override
  Widget build(BuildContext context) {
    return Consumer<PlayerProvider>(
      builder: (context, player, _) {
        final current = player.currentTrack;
        if (current?.id != track.id) return child;

        final duration = current?.duration;
        if (duration == null || duration.inMilliseconds <= 0) return child;

        return Stack(
          children: [
            child,
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 2,
              child: IgnorePointer(
                child: ValueListenableBuilder<Duration>(
                  valueListenable: player.positionNotifier,
                  builder: (context, position, _) {
                    final progress =
                        position.inMilliseconds / duration.inMilliseconds;
                    return Align(
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: progress.clamp(0.0, 1.0),
                        heightFactor: 1,
                        child: const DecoratedBox(
                          decoration: BoxDecoration(
                            color: ZypColors.accent,
                            borderRadius: BorderRadius.all(Radius.circular(1)),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

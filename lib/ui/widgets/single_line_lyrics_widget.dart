import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/utils/lyrics_match.dart';
import '../../core/utils/lyrics_parser.dart';
import '../../domain/entities/lyric_line.dart';
import '../../presentation/providers/player_provider.dart';

class SingleLineLyricsWidget extends StatelessWidget {
  const SingleLineLyricsWidget({super.key});

  LyricLine? _findActiveLine(List<LyricLine> lyrics, Duration position) {
    LyricLine? active;
    for (final line in lyrics) {
      if (line.background) continue;
      if (position >= line.time) {
        active = line;
      } else {
        break;
      }
    }
    return active;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Consumer<PlayerProvider>(
      builder: (context, player, _) {
        final lyricsText = player.lyrics;
        // Plain lyrics don't say which line is being sung.
        if (!isSyncedLyrics(lyricsText)) {
          return const SizedBox.shrink();
        }

        final lyrics = parseLyrics(lyricsText!);
        if (lyrics.isEmpty) {
          return const SizedBox.shrink();
        }

        // Subscribe to position updates so the active line advances
        // during playback without requiring a full Consumer rebuild.
        return ValueListenableBuilder<Duration>(
          valueListenable: player.positionNotifier,
          builder: (context, position, _) {
            final activeLine = _findActiveLine(lyrics,
                position + Duration(milliseconds: player.lyricsSyncOffsetMs));

            if (activeLine == null) {
              return const SizedBox.shrink();
            }

            final screenHeight = MediaQuery.of(context).size.height;
            final bool isSmallScreen = screenHeight < 680;
            final double lyricFontSize = isSmallScreen ? 15.0 : 20.0;

            return AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              switchInCurve: Curves.easeIn,
              switchOutCurve: Curves.easeOut,
              layoutBuilder: (currentChild, previousChildren) {
                return currentChild ?? const SizedBox.shrink();
              },
              transitionBuilder: (child, animation) {
                return FadeTransition(opacity: animation, child: child);
              },
              child: Container(
                key: ValueKey('single-lyric-${activeLine.words}'),
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  activeLine.words,
                  key: ValueKey('lyric-text-${activeLine.time.inMilliseconds}'),
                  textAlign: TextAlign.left,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w400,
                    color: theme.colorScheme.onSurface,
                    fontSize: lyricFontSize,
                    height: 1.3,
                  ),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            );
          },
        );
      },
    );
  }
}

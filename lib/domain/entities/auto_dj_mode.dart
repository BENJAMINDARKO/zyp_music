import 'package:flutter/widgets.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import '../../ui/widgets/custom_svg_icon.dart';

/// The set of Auto DJ engine modes surfaced through the in-app mode picker.
///
/// Each mode corresponds to a distinct recommendation / queue-extension
/// strategy. The implementations live in `PlayerProvider` (and a future
/// `DJPredictiveEngine`) and are filled in during Phase 1 — for now the
/// mode picker is wired up to set the mode field on [PlayerProvider] but
/// the actual per-mode engine behaviour is a no-op.
///
/// **Phase 0 contract:** setting a non-off mode flips the
/// `QueueManager._isAutoDJEnabled` flag so the miniplayer / fullscreen
/// AUTODJ icon lights up exactly as it did before the refactor. The
/// per-mode engine (the next-track picker) is wired in Phase 1.
enum AutoDJMode {
  /// Engine disengaged. Playback stops when the manual queue ends.
  off(
    label: 'Off',
    description: 'Playback stops when queue ends',
  ),

  /// Add random songs from the library. Routes through the existing
  /// offline Hive-shuffle pool (so the function works online AND offline
  /// — the offline database is always consulted).
  shuffleLibrary(
    label: 'Shuffle Library',
    description: 'Add random songs from your library',
  ),

  /// Add songs similar to what is playing. Phase 1 will swap the
  /// random-shuffle picker for a similarity-scored picker, and chain
  /// into the `SimilarAutoNext` online service for continued similar
  /// songs.
  similarSongs(
    label: 'Similar Songs',
    description: 'Add songs similar to what is playing',
  ),

  /// Add songs from the same genre as the currently playing track.
  sameGenre(
    label: 'Same Genre',
    description: 'Add songs from the same genre',
  ),

  /// Add more songs by the same artist as the currently playing track.
  sameArtist(
    label: 'Same Artist',
    description: 'Add more songs by the same artist',
  ),

  /// Auto mix tracks. Phase 1 will implement a heuristic that blends
  /// similarity + library shuffle + tempo / mood matching.
  smartDj(
    label: 'Smart DJ',
    description: 'Auto mixes tracks from across your library',
  ),

  /// Play tracks from the same era (year ±5) as the seed, across
  /// any genre. Uses [Track.year] which is populated by the
  /// enrichment pipeline.
  timeTravel(
    label: 'Time Travel',
    description: 'Play songs from the same era across all genres',
  ),

  /// Play tracks from the seed's country, across any genre.
  /// Uses [Track.country] populated by enrichment.
  countryTour(
    label: 'Country Tour',
    description: 'Play songs from the same country across all genres',
  ),

  /// Surface long-tail artists the user hasn't heard much,
  /// sharing ≥2 genres with the seed. Inverts the liked-affinity
  /// bias to surface discovery within taste.
  deepCuts(
    label: 'Deep Cuts',
    description: 'Discover unfamiliar artists within your taste',
  );

  const AutoDJMode({
    required this.label,
    required this.description,
  });

  /// Human-readable label shown in the picker, miniplayer tooltip, and
  /// fullscreen player tooltip.
  final String label;

  /// One-line subtitle shown beneath the label in the picker. Phrased as
  /// a present-tense statement so the user can scan the menu and pick
  /// the mode they want.
  final String description;

  /// True iff this mode is one of the "engine is armed" modes (i.e. not
  /// the [off] sentinel). Used by the icon visual-state code to
  /// distinguish "disengaged" (white54 / outlined) from "engaged"
  /// (yellow / filled) regardless of which specific mode is active.
  bool get isActive => this != AutoDJMode.off;

  Widget iconBuilder({double size = 24, Color? color}) {
    return _builders[this]!(size: size, color: color);
  }
}

typedef _IconBuilder = Widget Function({double size, Color? color});

Map<AutoDJMode, _IconBuilder> _builders = {
  AutoDJMode.off: ({double size = 24, Color? color}) =>
      Icon(PhosphorIcons.power, size: size, color: color),
  AutoDJMode.shuffleLibrary: ({double size = 24, Color? color}) =>
      CustomSvgIcon(
        assetPath: CustomIconPaths.shuffleLibrary,
        size: size,
        color: color,
      ),
  AutoDJMode.similarSongs: ({double size = 24, Color? color}) =>
      CustomSvgIcon(
        assetPath: CustomIconPaths.similarSongs,
        size: size,
        color: color,
      ),
  AutoDJMode.sameGenre: ({double size = 24, Color? color}) =>
      CustomSvgIcon(
        assetPath: CustomIconPaths.sameGenre,
        size: size,
        color: color,
      ),
  AutoDJMode.sameArtist: ({double size = 24, Color? color}) =>
      Icon(PhosphorIcons.user, size: size, color: color),
  AutoDJMode.smartDj: ({double size = 24, Color? color}) =>
      Icon(PhosphorIcons.sparkle, size: size, color: color),
  AutoDJMode.timeTravel: ({double size = 24, Color? color}) =>
      Icon(PhosphorIcons.clock, size: size, color: color),
  AutoDJMode.countryTour: ({double size = 24, Color? color}) =>
      Icon(PhosphorIcons.globe, size: size, color: color),
  AutoDJMode.deepCuts: ({double size = 24, Color? color}) =>
      Icon(PhosphorIcons.shovel, size: size, color: color),

};

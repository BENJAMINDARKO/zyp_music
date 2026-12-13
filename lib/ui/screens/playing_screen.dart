import '../widgets/player_swipe_area.dart';
import '../widgets/playback_speed_sheet.dart';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/entities/auto_dj_mode.dart';
import '../../domain/entities/lyric_line.dart';
import '../../presentation/providers/miniplayer_visibility_provider.dart';
import '../../presentation/providers/player_provider.dart';
import '../../presentation/providers/playlist_provider.dart';
import '../../core/constants/repeat_mode.dart' as repeat;
import '../../domain/entities/video.dart';
import '../widgets/auto_dj_mode_picker.dart';
import '../widgets/synced_lyrics_widget.dart';
import '../widgets/vocal_remover_icon.dart';
import '../widgets/single_line_lyrics_widget.dart';
import '../widgets/lyrics_timing_slider.dart';
import '../widgets/playback_speed_selector.dart';
import '../widgets/audio_output_selector.dart';
import '../widgets/lyrics_share_bottom_sheet.dart';
import 'dart:async';
import '../../presentation/providers/settings_provider.dart';
import '../../presentation/providers/download_provider.dart';
import '../../presentation/providers/equalizer_provider.dart';
import '../widgets/track_context_menu.dart';
import '../widgets/custom_audio_seekbar.dart';
import '../widgets/seekbar_connector.dart';
import 'artist_screen.dart';
import '../widgets/miniplayer_timer_view.dart';
import '../../core/services/vocal_remover_service.dart';
import 'equalizer_screen.dart';
import '../widgets/eq_graph.dart';
import '../widgets/open_album.dart';
import "../../core/utils/thumbnail_url.dart";
import '../widgets/cover_fallback.dart';
import '../widgets/custom_svg_icon.dart';

class PlayingScreen extends StatefulWidget {
  final bool initialLyricsMode;

  const PlayingScreen({
    super.key,
    this.initialLyricsMode = false,
  });

  @override
  State<PlayingScreen> createState() => _PlayingScreenState();
}

enum _LyricsViewMode { compact, fullscreen }

class _PlayingScreenState extends State<PlayingScreen>
    with TickerProviderStateMixin {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  late AnimationController _rotationController;
  bool _wasPlaying = false;
  _LyricsViewMode _lyricsViewMode = _LyricsViewMode.compact;
  bool _showVocal = false;
  Timer? _longPressTimer;
  bool _showQueue = false;
  bool _showEq = false;


  bool _showControls = true;
  Timer? _hideControlsTimer;

  bool _lyricsExpanded = false;
  Timer? _lyricsExpansionTimer;

  void _resetLyricsExpansionTimer() {
    if (_lyricsViewMode != _LyricsViewMode.fullscreen) return;
    if (_lyricsExpanded) {
      setState(() {
        _lyricsExpanded = false;
      });
    }
    _lyricsExpansionTimer?.cancel();
    _lyricsExpansionTimer = Timer(const Duration(seconds: 7), () {
      if (mounted && _lyricsViewMode == _LyricsViewMode.fullscreen) {
        setState(() {
          _lyricsExpanded = true;
        });
      }
    });
  }

  void _resetHideControlsTimer() {
    setState(() => _showControls = true);
    _hideControlsTimer?.cancel();
    if (_lyricsViewMode == _LyricsViewMode.fullscreen) {
      _hideControlsTimer = Timer(const Duration(seconds: 5), () {
        if (mounted && _lyricsViewMode == _LyricsViewMode.fullscreen) {
          setState(() => _showControls = false);
        }
      });
    }
  }
  MiniplayerVisibilityProvider? _visibilityProvider;

  /// Karaoke lives in the player, so it stays on (and the vocal stays
  /// down) after this screen closes.
  bool get _karaokeMode => context.watch<PlayerProvider>().isKaraokeMode;

  void _toggleKaraokeMode() {
    final player = context.read<PlayerProvider>();
    player.setKaraokeMode(!player.isKaraokeMode);
  }

  bool _lyricsScrollPaused = false;
  int? _frozenPositionMs;

  // ── Lyrics selection state ───────────────────────────────────
  bool _lyricsSelectionMode = false;
  final Set<int> _selectedLyricIndices = {};
  List<LyricLine> _parsedLyricsCache = [];

  void _enterSelectionMode(int index) {
    final lyrics = context.read<PlayerProvider>().lyrics ?? '';
    setState(() {
      _parsedLyricsCache = _parseLyrics(lyrics);
      _lyricsSelectionMode = true;
      _selectedLyricIndices.add(index);
      // pause scroll so lyrics don't jump while selecting
      if (!_lyricsScrollPaused) _toggleLyricsScroll();
    });
  }

  void _toggleLyricSelection(int index) {
    setState(() {
      if (_selectedLyricIndices.contains(index)) {
        _selectedLyricIndices.remove(index);
      } else {
        if (_selectedLyricIndices.length >= 6) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('You can select a maximum of 6 lines.'),
              duration: Duration(seconds: 2),
            ),
          );
          return;
        }
        _selectedLyricIndices.add(index);
      }
    });
  }

  void _cancelSelectionMode() {
    setState(() {
      _lyricsSelectionMode = false;
      _selectedLyricIndices.clear();
    });
  }

  void _openShareSheet(PlayerProvider player) {
    if (_selectedLyricIndices.isEmpty) return;
    final sorted = _selectedLyricIndices.toList()..sort();
    final lines = sorted
        .where((i) => i < _parsedLyricsCache.length)
        .map((i) => _parsedLyricsCache[i].words)
        .where((w) => w.isNotEmpty)
        .toList();
    if (lines.isEmpty) return;
    if (lines.length > 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('You can select a maximum of 6 lines.'),
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }
    LyricsShareBottomSheet.show(
      context,
      selectedLines: lines,
      title: player.currentTrack?.title ?? '',
      artist: player.currentTrack?.author ?? '',
      thumbnailUrl: player.currentTrack?.thumbnailUrl,
      dominantColor: player.dominantColor ?? const Color(0xFF2B2B00),
    );
  }


  void _toggleLyricsScroll() {
    setState(() {
      if (_lyricsScrollPaused) {
        _lyricsScrollPaused = false;
        _frozenPositionMs = null;
      } else {
        _lyricsScrollPaused = true;
        _frozenPositionMs = context
            .read<PlayerProvider>()
            .positionNotifier
            .value
            .inMilliseconds;
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _visibilityProvider = context.read<MiniplayerVisibilityProvider>();
    if (widget.initialLyricsMode) {
      _lyricsViewMode = _LyricsViewMode.fullscreen;
      _resetLyricsExpansionTimer();
    }
    Future.microtask(() {
      if (mounted) _visibilityProvider?.hide();
    });
    _rotationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    );

    // Sync rotation with play state
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final player = context.read<PlayerProvider>();
      _wasPlaying = player.isActuallyPlaying;
      if (player.isActuallyPlaying) {
        _rotationController.repeat();
      }
    });
  }

  @override
  void dispose() {
    _hideControlsTimer?.cancel();
    _lyricsExpansionTimer?.cancel();
    _visibilityProvider?.show();
    _rotationController.dispose();
    super.dispose();
  }

  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final minutes = twoDigits(duration.inMinutes.remainder(60));
    final seconds = twoDigits(duration.inSeconds.remainder(60));
    if (duration.inHours > 0) {
      return '${duration.inHours}:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<PlayerProvider>(
      builder: (context, player, _) {
        final track = player.currentTrack;
        if (track == null) {
          return const Scaffold(
            backgroundColor: ZypColors.ground,
            body: Center(
              child: Text(
                'No track playing',
              ),
            ),
          );
        }

        // Sync rotation animation with play state
        if (player.isActuallyPlaying && !_wasPlaying) {
          _rotationController.repeat();
        } else if (!player.isActuallyPlaying && _wasPlaying) {
          _rotationController.stop();
        }
        _wasPlaying = player.isActuallyPlaying;


        final activeColor = Theme.of(context).colorScheme.onSurface;
        final settings = context.watch<SettingsProvider>();
        final seekbarColor = settings.invertSeekbarColor
            ? Colors.black
            : activeColor;

        return Scaffold(
          key: _scaffoldKey,
          backgroundColor: Colors.transparent,
          body: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _resetHideControlsTimer,
            onPanDown: (_) => _resetHideControlsTimer(),
            child: Stack(
              fit: StackFit.expand,
              children: [
              const Positioned.fill(
                child: ColoredBox(color: ZypColors.ground),
              ),
              SafeArea(
                child: Column(
                  children: [
                    // Top bar
                    if (_lyricsViewMode != _LyricsViewMode.fullscreen)
                      Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: MediaQuery.of(context).size.height < 680 ? 0.0 : 4.0,
                        ),
                        child: Row(
                          children: [
                            IconButton(
                              tooltip: 'Close player',
                              icon: const Icon(
                                PhosphorIconsRegular.caretDown,
                                color: ZypColors.text,
                                size: 24,
                              ),
                              onPressed: () => Navigator.pop(context),
                            ),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Now playing',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: ZypColors.text2,
                                    ),
                                  ),
                                  // Who picks the songs, and whether they are mixed.
                                  if (player.djLabel.isNotEmpty)
                                    Text(
                                      player.djLabel,
                                      textAlign: TextAlign.center,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: ZypColors.accent,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: player.autoDJMode == AutoDJMode.off
                                  ? Icon(
                                      PhosphorIconsBold.sparkle,
                                      color: player.isAutoDJEnabled
                                          ? ZypColors.accent
                                          : ZypColors.text3,
                                    )
                                  : player.autoDJMode.iconBuilder(
                                      color: player.isAutoDJEnabled
                                          ? ZypColors.accent
                                          : ZypColors.text3,
                                    ),
                              tooltip: player.isAutoDJEnabled
                                  ? 'Auto DJ: ${player.autoDJMode.label} — tap to change'
                                  : 'Turn on Auto DJ',
                              onPressed: () {
                                AutoDJModePicker.show(context);
                              },
                            ),
                          ],
                        ),
                      ),



                    // Expanded main body
                    Expanded(
                      child: _lyricsViewMode == _LyricsViewMode.fullscreen
                          ? _buildUnifiedLyricsCard(
                              context,
                              player,
                              track,
                              seekbarColor,
                              settings,
                            )
                          : _showQueue
                              ? _buildInlineQueueView(context, player, track)
                              : PlayerSwipeArea(
                                  onNext: player.next,
                                  onPrevious: player.previous,
                                  onClose: () => Navigator.of(context).maybePop(),
                                  child: LayoutBuilder(
                                  builder: (context, constraints) {
                                    final double maxAvailableHeight = constraints.maxHeight;
                                    final bool isSmallScreen = maxAvailableHeight < 300;
                                    final double lyricsBoxHeight = isSmallScreen ? 42.0 : 65.0;
                                    
                                    // Calculate artSize to fit exactly within constraints.maxHeight, but cap it on small screens to give lyrics breathing room!
                                    final double maxArtSize = isSmallScreen ? 140.0 : constraints.maxWidth * 0.85;
                                    final double artSize = (maxAvailableHeight - lyricsBoxHeight - (isSmallScreen ? 16.0 : 36.0))
                                        .clamp(100.0, maxArtSize);

                                    return Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                                      children: [
                                        const Spacer(),
                                        Center(
                                          child: Container(
                                            key: const Key('album-art'),
                                            width: artSize,
                                            height: artSize,
                                            child: ClipRRect(
                                              borderRadius: BorderRadius.circular(ZypRadius.surface),
                                              child: (track.thumbnailUrl?.isNotEmpty ?? false)
                                                  ? CachedNetworkImage(
                                                      imageUrl: rewriteThumbnailSize(track.thumbnailUrl, 1200),
                                                      fit: BoxFit.cover,
                                                      errorWidget: (_, __, ___) => track.thumbnailUrl?.contains('maxresdefault.jpg') == true || rewriteThumbnailSize(track.thumbnailUrl, 1200).contains('maxresdefault.jpg')
                                                          ? CachedNetworkImage(
                                                              imageUrl: rewriteThumbnailSize(track.thumbnailUrl, 1200).replaceFirst('maxresdefault.jpg', 'sddefault.jpg'),
                                                              fit: BoxFit.cover,
                                                              errorWidget: (____, _____, ______) => CachedNetworkImage(
                                                                imageUrl: rewriteThumbnailSize(track.thumbnailUrl, 1200).replaceFirst('maxresdefault.jpg', 'hqdefault.jpg'),
                                                                fit: BoxFit.cover,
                                                                errorWidget: (_______, ________, _________) => Container(
                                                                  color: ZypColors.raised,
                                                                  child: Icon(
                                                                    PhosphorIconsRegular.musicNote,
                                                                    size: artSize * 0.4,
                                                                    color: ZypColors.text3,
                                                                  ),
                                                                ),
                                                              ),
                                                            )
                                                          : Container(
                                                              color: ZypColors.ground,
                                                              child: Icon(
                                                                PhosphorIconsRegular.musicNote,
                                                                size: artSize * 0.4,
                                                                color: ZypColors.text3,
                                                              ),
                                                            ),
                                                    )
                                                  : Container(
                                                      color: ZypColors.ground,
                                                      child: Icon(
                                                        PhosphorIconsRegular.musicNote,
                                                        size: artSize * 0.4,
                                                        color: ZypColors.text3,
                                                      ),
                                                    ),
                                            ),
                                          ),
                                        ),
                                        const Spacer(),
                                        // Fixed height container for lyrics so layout never shifts!
                                        SizedBox(
                                          height: lyricsBoxHeight,
                                          child: const SingleLineLyricsWidget(),
                                        ),
                                        const Spacer(),
                                      ],
                                    );
                                  },
                                ),
                                ),
                    ),

                    // Media controls naturally laid out at the bottom
                    Builder(
                      builder: (context) {
                        final bool showBottomControls = _showControls || (_lyricsViewMode == _LyricsViewMode.fullscreen);
                        return AnimatedSize(
                          duration: const Duration(milliseconds: 300),
                          curve: Curves.easeInOut,
                          child: showBottomControls
                              ? IgnorePointer(
                                  ignoring: !showBottomControls,
                                  child: AnimatedOpacity(
                                    duration: const Duration(milliseconds: 300),
                                    opacity: showBottomControls ? 1.0 : 0.0,
                                    child: _buildMediaControls(
                                      context,
                                      player,
                                      track,
                                      seekbarColor,
                                      settings,
                                    ),
                                  ),
                                )
                              : const SizedBox.shrink(),
                        );
                      }
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

  Widget _buildPlayPauseButton(PlayerProvider player, double circleSize, double iconSize) {
    final playing = player.isActuallyPlaying;
    return Semantics(
      button: true,
      label: player.isBuffering ? 'Loading' : (playing ? 'Pause' : 'Play'),
      excludeSemantics: true,
      child: Material(
        color: ZypColors.accent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: player.togglePlayPause,
          child: SizedBox(
            width: circleSize,
            height: circleSize,
            child: player.isBuffering
                ? Center(
                    child: SizedBox(
                      width: circleSize * 0.4,
                      height: circleSize * 0.4,
                      child: const CircularProgressIndicator(
                        color: ZypColors.onAccent,
                        strokeWidth: 2.5,
                      ),
                    ),
                  )
                : Icon(
                    playing ? PhosphorIconsFill.pause : PhosphorIconsFill.play,
                    color: ZypColors.onAccent,
                    size: iconSize,
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildPlayerVocalDrawer(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: AnimatedBuilder(
        animation: VocalRemoverService(),
        builder: (context, _) {
          final reduction = VocalRemoverService().vocalReductionFactor;
          final isMono = VocalRemoverService().isMonoTrack;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Vocal remover',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: ZypColors.text,
                      ),
                    ),
                  ),
                  Text(
                    reduction == 0 ? 'Off' : '${(reduction * 100).round()}%',
                    style: const TextStyle(
                      fontSize: 13,
                      color: ZypColors.text2,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              if (isMono)
                const Padding(
                  padding: EdgeInsets.only(top: 2),
                  child: Text(
                    "This song is mono, so its voice can't be separated. "
                    'Your level applies from the next stereo song.',
                    style: TextStyle(fontSize: 13, color: ZypColors.text3),
                  ),
                ),
              Slider(
                value: reduction,
                semanticFormatterCallback: (v) =>
                    '${(v * 100).round()} percent',
                onChanged: (val) => VocalRemoverService().setVocalReduction(val),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildPlayerEqDrawer(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      child: Consumer<EqualizerProvider>(
        builder: (context, eq, _) {
          final settings = eq.settings;
          final presets = eq.allPresets;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Equalizer',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: ZypColors.text,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          settings.enabled ? eq.activeName : 'Off',
                          style: const TextStyle(
                            fontSize: 13,
                            color: ZypColors.text2,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Semantics(
                    label: 'Equalizer',
                    child: Switch(
                      value: settings.enabled,
                      onChanged: eq.setEnabled,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              SizedBox(
                height: 44,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: presets.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, index) {
                    final preset = presets[index];
                    final isActive = settings.enabled &&
                        preset.id == settings.selectedPresetId;
                    return Semantics(
                      button: true,
                      selected: isActive,
                      label: preset.name,
                      excludeSemantics: true,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => eq.selectPreset(preset.id),
                        child: Center(
                          child: Container(
                            height: 36,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              borderRadius:
                                  BorderRadius.circular(ZypRadius.control),
                              border: Border.all(
                                color: isActive
                                    ? ZypColors.accent
                                    : ZypColors.line,
                              ),
                              color: isActive
                                  ? ZypColors.accentSoft
                                  : ZypColors.raised,
                            ),
                            child: Text(
                              preset.name,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: isActive
                                    ? ZypColors.accent
                                    : ZypColors.text2,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
              EqCurve(gains: settings.bandGains, on: settings.enabled),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const EqualizerScreen()),
                  ),
                  child: const Text('Open equalizer'),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  void _showMoreTools(BuildContext context, Track track, PlayerProvider player) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      useRootNavigator: true,
      builder: (ctx) {
        Widget tool(IconData icon, String title, String detail, VoidCallback run) {
          return ListTile(
            leading: Icon(icon, color: ZypColors.text2),
            title: Text(title),
            subtitle: Text(
              detail,
              style: const TextStyle(fontSize: 13, color: ZypColors.text2),
            ),
            onTap: () {
              Navigator.pop(ctx);
              run();
            },
          );
        }

        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  'More tools',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: ZypColors.text,
                  ),
                ),
              ),
              tool(
                PhosphorIconsRegular.speakerHigh,
                'Audio output',
                'Choose where the sound plays',
                () => _showOutputSelector(context),
              ),
              tool(
                PhosphorIconsRegular.gauge,
                'Speed',
                'Change the playback speed',
                () => _showSpeedSelector(context, player),
              ),
              tool(
                PhosphorIconsRegular.moon,
                'Sleep timer',
                'Stop playing after a set time',
                () => showModalBottomSheet(
                  context: context,
                  backgroundColor: Colors.transparent,
                  builder: (_) => const MiniplayerTimerView(),
                ),
              ),
              tool(
                PhosphorIconsRegular.dotsThree,
                'Track options',
                'Add to a playlist, download, share',
                () => TrackContextMenu.show(context, track),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  void _showOutputSelector(BuildContext context) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) => const SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: AudioOutputSelector(iconColor: ZypColors.text2),
        ),
      ),
    );
  }

  void _showSpeedSelector(BuildContext context, PlayerProvider player) {
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: PlaybackSpeedSheet(),
        ),
      ),
    );
  }

  Widget _buildMediaControls(
    BuildContext context,
    PlayerProvider player,
    Track track,
    Color seekbarColor,
    SettingsProvider settings,
  ) {
    final screenHeight = MediaQuery.of(context).size.height;
    final bool isSmallScreen = screenHeight < 680;

    // Scale card dimensions dynamically to take less than 35% of the screen
    final double cardPaddingVertical = isSmallScreen ? 4.0 : 10.0;
    final double cardPaddingHorizontal = isSmallScreen ? 0.0 : 4.0;
    final double cardMarginHorizontal = isSmallScreen ? 12.0 : 16.0;
    final double cardMarginBottom = isSmallScreen ? 4.0 : 12.0;
    final double titleFontSize = isSmallScreen ? 16.0 : 20.0;
    final double authorFontSize = isSmallScreen ? 13.0 : 15.0;
    final double playButtonCircleSize = isSmallScreen ? 48.0 : 64.0;
    final double playButtonIconSize = isSmallScreen ? 22.0 : 28.0;
    final double skipButtonSize = isSmallScreen ? 24.0 : 30.0;
    final double otherControlsIconSize = isSmallScreen ? 20.0 : 22.0;
    final double internalSpacing1 = isSmallScreen ? 2.0 : 8.0;
    final double internalSpacing2 = isSmallScreen ? 1.0 : 4.0;
    final double actionIconSize = isSmallScreen ? 20.0 : 22.0;

    final bool isFullscreenLyrics = _lyricsViewMode == _LyricsViewMode.fullscreen;

    return Padding(
      padding: EdgeInsets.only(
        left: cardMarginHorizontal,
        right: cardMarginHorizontal,
        bottom: isFullscreenLyrics && _lyricsExpanded ? 4.0 : cardMarginBottom,
        top: 2.0,
      ),
      child: SizedBox(
        child: SizedBox(
          child: AnimatedSize(
            duration: const Duration(milliseconds: 400),
            curve: Curves.fastOutSlowIn,
            child: Container(
              width: double.infinity,
              padding: isFullscreenLyrics && _lyricsExpanded
                  ? EdgeInsets.zero
                  : EdgeInsets.symmetric(
                      vertical: cardPaddingVertical,
                      horizontal: cardPaddingHorizontal,
                    ),
              child: isFullscreenLyrics && _lyricsExpanded
                  ? GestureDetector(
                      onTap: () {
                        setState(() {
                          _lyricsExpanded = false;
                          _resetLyricsExpansionTimer();
                        });
                      },
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        color: Colors.transparent,
                        child: Center(
                          child: Icon(
                            PhosphorIconsRegular.caretUp,
                            color: ZypColors.text3,
                            size: 20,
                          ),
                        ),
                      ),
                    )
                  : _lyricsSelectionMode
                      ? _buildSelectionActionBar(player)
                      : _buildMediaControlsContent(
                          context,
                          player,
                          track,
                          seekbarColor,
                          settings,
                          isSmallScreen: isSmallScreen,
                          titleFontSize: titleFontSize,
                          authorFontSize: authorFontSize,
                          playButtonCircleSize: playButtonCircleSize,
                          playButtonIconSize: playButtonIconSize,
                          skipButtonSize: skipButtonSize,
                          otherControlsIconSize: otherControlsIconSize,
                          internalSpacing1: internalSpacing1,
                          internalSpacing2: internalSpacing2,
                          actionIconSize: actionIconSize,
                        ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildUnifiedLyricsCard(
    BuildContext context,
    PlayerProvider player,
    Track track,
    Color seekbarColor,
    SettingsProvider settings,
  ) {
    final screenHeight = MediaQuery.of(context).size.height;
    final bool isSmallScreen = screenHeight < 680;

    final double cardMarginHorizontal = isSmallScreen ? 12.0 : 16.0;
    final double cardMarginBottom = isSmallScreen ? 4.0 : 12.0;

    return Padding(
      padding: EdgeInsets.only(
        left: cardMarginHorizontal,
        right: cardMarginHorizontal,
        bottom: _lyricsExpanded ? cardMarginBottom : 4.0,
        top: 2.0,
      ),
      child: SizedBox(
        child: SizedBox(
          child: Container(
            decoration: BoxDecoration(
              color: ZypColors.panel,
              borderRadius: BorderRadius.circular(ZypRadius.surface),
              border: Border.all(color: ZypColors.line),
            ),
            child: Column(
              children: [
                const SizedBox(height: 8),
                // Header Row (Minimize button + Spinning CD + Info + Karaoke button)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4.0,
                    vertical: 4.0,
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(
                          PhosphorIconsRegular.caretDown,
                          color: ZypColors.text2,
                          size: 24,
                        ),
                        onPressed: () {
                          setState(() {
                            _lyricsViewMode = _LyricsViewMode.compact;
                            _lyricsExpanded = false;
                            _lyricsExpansionTimer?.cancel();
                          });
                        },
                        tooltip: 'Close lyrics',
                      ),
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(ZypRadius.control),
                          image: (track.thumbnailUrl?.isNotEmpty ?? false)
                              ? DecorationImage(
                                  image: CachedNetworkImageProvider(
                                    rewriteThumbnailSize(track.thumbnailUrl, 200),
                                  ),
                                  fit: BoxFit.cover,
                                )
                              : null,
                          color: (track.thumbnailUrl?.isNotEmpty ?? false)
                              ? null
                              : ZypColors.raised2,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              track.title,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: ZypColors.text,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Text(
                              track.author ?? 'Unknown',
                              style: const TextStyle(
                                color: ZypColors.text2,
                                fontSize: 13,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: Icon(
                          _karaokeMode
                              ? PhosphorIconsFill.microphoneStage
                              : PhosphorIconsRegular.microphoneStage,
                          color: _karaokeMode
                              ? ZypColors.accent
                              : ZypColors.text2,
                          size: 22,
                        ),
                        onPressed: _toggleKaraokeMode,
                        tooltip: _karaokeMode ? 'Turn off karaoke' : 'Turn on karaoke',
                      ),
                    ],
                  ),
                ),
                // Divider line separating header from lyrics
                const Divider(height: 9, thickness: 1, color: ZypColors.line),
                // Lyrics section
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: _resetLyricsExpansionTimer,
                    onPanDown: (_) => _resetLyricsExpansionTimer(),
                    child: (player.isLoadingLyrics || player.lyrics != null)
                        ? ValueListenableBuilder<Duration>(
                            valueListenable: player.positionNotifier,
                            builder: (_, pos, __) {
                              final effectivePos = _lyricsScrollPaused &&
                                      _frozenPositionMs != null
                                  ? Duration(milliseconds: _frozenPositionMs!)
                                  : pos;
                              return Opacity(
                                opacity: _lyricsScrollPaused ? 0.5 : 1.0,
                                child: SyncedLyricsWidget(
                                  lyricsText: player.lyrics ?? '',
                                  isLoading: player.isLoadingLyrics,
                                  position: Duration(
                                    milliseconds: effectivePos.inMilliseconds +
                                        player.lyricsSyncOffsetMs,
                                  ),
                                  karaokeMode: _karaokeMode,
                                  autoScroll: !_lyricsScrollPaused,
                                  bottomPadding: 24.0,
                                  topPadding: 24.0,
                                  selectionMode: _lyricsSelectionMode,
                                  selectedIndices: _selectedLyricIndices,
                                  onLineToggled: _toggleLyricSelection,
                                  onLineLongPressed: _enterSelectionMode,
                                  onSeek: (time) {
                                    _resetLyricsExpansionTimer();
                                    player.startSeek();
                                    player.endSeek(time);
                                  },
                                ),
                              );
                            },
                          )
                        : Center(
                                child: Text(
                                  'No lyrics for this song',
                                  style: TextStyle(
                                    color: ZypColors.text3,
                                    fontSize: 15,
                                  ),
                                ),
                              ),
                  ),
                ),
                // Divider line separating lyrics from controls
                const Divider(height: 9, thickness: 1, color: ZypColors.line),
                // Bottom controls for lyrics (Scroll Play/Pause, Sync Offset, Playback Speed)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4.0, vertical: 4.0),
                  child: Row(
                    children: [
                      IconButton(
                        icon: Icon(
                          _lyricsScrollPaused ? PhosphorIconsFill.play : PhosphorIconsFill.pause,
                          color: ZypColors.text2,
                          size: 20,
                        ),
                        onPressed: _toggleLyricsScroll,
                        tooltip: _lyricsScrollPaused ? 'Resume scrolling' : 'Pause scrolling',
                      ),
                      const Expanded(
                        child: LyricsTimingSlider(),
                      ),
                      const PlaybackSpeedSelector(iconColor: ZypColors.text2),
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

  Widget _buildMediaControlsContent(
    BuildContext context,
    PlayerProvider player,
    Track track,
    Color seekbarColor,
    SettingsProvider settings, {
    required bool isSmallScreen,
    required double titleFontSize,
    required double authorFontSize,
    required double playButtonCircleSize,
    required double playButtonIconSize,
    required double skipButtonSize,
    required double otherControlsIconSize,
    required double internalSpacing1,
    required double internalSpacing2,
    required double actionIconSize,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Track info + favorite (inline)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GestureDetector(
                      onTap: () => openAlbumOf(context, track),
                      child: Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: titleFontSize,
                          fontWeight: FontWeight.w700,
                          color: ZypColors.text,
                        ),
                      ),
                    ),
                    const SizedBox(height: 2),
                    GestureDetector(
                      onTap: () async {
                        if (track.author != null) {
                          final provider = context.read<PlaylistProvider>();
                          final artist = await provider.findCorrectArtist(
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
                          }
                        }
                      },
                      child: Text(
                        track.author ?? 'Unknown artist',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: authorFontSize,
                          fontWeight: FontWeight.normal,
                          color: ZypColors.text2,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Consumer<PlaylistProvider>(
                builder: (context, pp, _) {
                  final isFav = pp.isFavorite(track.id);
                  return IconButton(
                    tooltip: isFav ? 'Remove from liked songs' : 'Like',
                    icon: Icon(
                      isFav ? PhosphorIconsFill.heart : PhosphorIconsRegular.heart,
                      color: isFav ? ZypColors.accent : ZypColors.text2,
                      size: 24,
                    ),
                    onPressed: () => pp.toggleFavorite(
                      track,
                      downloadProvider: context.read<DownloadProvider>(),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        SizedBox(height: internalSpacing1),
        // Seek bar
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Column(
            children: [
              SeekbarConnector(
                hasTrack: true,
                activeColor: ZypColors.accent,
                inactiveColor: ZypColors.controlOff,
                style: SeekbarStyle.named(settings.seekbarStyle),
                invertColor: settings.invertSeekbarColor,
                isPlaying: player.isActuallyPlaying,
                onChangeStart: () {
                  _resetLyricsExpansionTimer();
                  player.startSeek();
                },
                onChanged: (v) {
                  _resetLyricsExpansionTimer();
                  final pos = Duration(
                    milliseconds: (v * player.duration.inMilliseconds).round(),
                  );
                  player.updateSeek(pos);
                },
                onChangeEnd: (v) {
                  _resetLyricsExpansionTimer();
                  final pos = Duration(
                    milliseconds: (v * player.duration.inMilliseconds).round(),
                  );
                  player.endSeek(pos);
                },
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    ValueListenableBuilder<Duration>(
                      valueListenable: player.positionNotifier,
                      builder: (_, pos, __) => Text(
                        _formatDuration(pos),
                        style: const TextStyle(
                          color: ZypColors.text3,
                          fontSize: 13,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                    ValueListenableBuilder<Duration>(
                      valueListenable: player.durationNotifier,
                      builder: (_, dur, __) => Text(
                        _formatDuration(dur),
                        style: const TextStyle(
                          color: ZypColors.text3,
                          fontSize: 13,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: internalSpacing2),
        // Playback controls
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton(
                tooltip: player.shuffleMode ? 'Shuffle is on' : 'Shuffle',
                icon: Icon(
                  player.shuffleMode ? PhosphorIconsFill.shuffle : PhosphorIconsBold.shuffle,
                  size: otherControlsIconSize,
                  color: player.shuffleMode ? ZypColors.accent : ZypColors.text2,
                ),
                onPressed: () {
                  _resetLyricsExpansionTimer();
                  player.toggleShuffle();
                },
              ),
              IconButton(
                tooltip: 'Previous',
                color: ZypColors.text,
                disabledColor: ZypColors.controlOff,
                icon: Icon(PhosphorIconsFill.skipBack, size: skipButtonSize),
                onPressed: player.currentIndex > 0
                    ? () {
                        _resetLyricsExpansionTimer();
                        player.previous();
                      }
                    : null,
              ),
              GestureDetector(
                onTapDown: (_) => _resetLyricsExpansionTimer(),
                child: _buildPlayPauseButton(player, playButtonCircleSize, playButtonIconSize),
              ),
              IconButton(
                tooltip: 'Next',
                color: ZypColors.text,
                disabledColor: ZypColors.controlOff,
                icon: Icon(PhosphorIconsFill.skipForward, size: skipButtonSize),
                onPressed: player.currentIndex + 1 < player.queue.length
                    ? () {
                        _resetLyricsExpansionTimer();
                        player.next();
                      }
                    : null,
              ),
              IconButton(
                tooltip: 'Repeat',
                icon: Icon(
                  player.repeatMode == repeat.PlaybackRepeatMode.one
                      ? PhosphorIconsFill.repeatOnce
                      : player.repeatMode != repeat.PlaybackRepeatMode.none
                          ? PhosphorIconsFill.repeat
                          : PhosphorIconsBold.repeat,
                  size: otherControlsIconSize,
                  color: player.repeatMode != repeat.PlaybackRepeatMode.none
                      ? ZypColors.accent
                      : ZypColors.text2,
                ),
                onPressed: () {
                  _resetLyricsExpansionTimer();
                  player.cycleRepeatMode();
                },
              ),
            ],
          ),
        ),
        SizedBox(height: internalSpacing1),
        Padding(
          padding: EdgeInsets.zero,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              IconButton(
                key: const Key('lyrics-toggle-button'),
                tooltip: 'Lyrics',
                icon: Icon(
                  PhosphorIcons.scroll,
                  color: _lyricsViewMode == _LyricsViewMode.fullscreen
                      ? ZypColors.accent
                      : ZypColors.text2,
                  size: actionIconSize,
                ),
                onPressed: () {
                  setState(() {
                    if (_lyricsViewMode == _LyricsViewMode.compact) {
                      _lyricsViewMode = _LyricsViewMode.fullscreen;
                      _lyricsExpanded = false;
                      _resetLyricsExpansionTimer();
                    } else {
                      _lyricsViewMode = _LyricsViewMode.compact;
                      _lyricsExpanded = false;
                      _lyricsExpansionTimer?.cancel();
                    }
                  });
                },
              ),
              IconButton(
                tooltip: 'Queue',
                icon: Icon(
                  _showQueue ? PhosphorIconsFill.queue : PhosphorIconsRegular.queue,
                  color: _showQueue ? ZypColors.accent : ZypColors.text2,
                  size: actionIconSize,
                ),
                onPressed: () {
                  _resetLyricsExpansionTimer();
                  setState(() {
                    _showQueue = !_showQueue;
                    if (_showQueue) {
                      _lyricsViewMode = _LyricsViewMode.compact;
                    }
                  });
                },
              ),
              IconButton(
                tooltip: 'Equalizer',
                icon: Icon(
                  _showEq ? PhosphorIconsFill.sliders : PhosphorIconsRegular.sliders,
                  color: _showEq ? ZypColors.accent : ZypColors.text2,
                  size: actionIconSize,
                ),
                onPressed: () {
                  _resetLyricsExpansionTimer();
                  setState(() {
                    _showEq = !_showEq;
                    if (_showEq) {
                      _showVocal = false;
                    }
                  });
                },
              ),
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (_) {
                  _longPressTimer?.cancel();
                  _longPressTimer = Timer(const Duration(seconds: 2), () {
                    VocalRemoverService().setVocalReduction(0.0);
                    setState(() {
                      _showVocal = false;
                    });
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Vocal remover is off'),
                        duration: Duration(seconds: 2),
                      ),
                    );
                    _longPressTimer = null;
                  });
                },
                onTapUp: (_) {
                  if (_longPressTimer != null) {
                    _longPressTimer!.cancel();
                    _longPressTimer = null;
                    _resetLyricsExpansionTimer();
                    setState(() {
                      _showVocal = !_showVocal;
                      if (_showVocal) {
                        _showEq = false;
                      }
                    });
                  }
                },
                onTapCancel: () {
                  _longPressTimer?.cancel();
                  _longPressTimer = null;
                },
                child: AnimatedBuilder(
                  animation: VocalRemoverService(),
                  builder: (context, _) {
                    final level = VocalRemoverService().vocalReductionFactor;
                    final isActive = level > 0.0;
                    return Semantics(
                      button: true,
                      label: 'Vocal remover',
                      value: isActive
                          ? 'Voice down ${(level * 100).round()} percent'
                          : 'Off',
                      hint: 'Opens the voice level. Hold to turn off.',
                      onTap: () {
                        _resetLyricsExpansionTimer();
                        setState(() {
                          _showVocal = !_showVocal;
                          if (_showVocal) _showEq = false;
                        });
                      },
                      excludeSemantics: true,
                      child: IgnorePointer(
                        child: IconButton(
                          icon: VocalRemoverIcon(
                            size: actionIconSize,
                            active: isActive,
                            color: isActive
                                ? Theme.of(context).colorScheme.primary
                                : ZypColors.text2,
                          ),
                          onPressed: () {},
                          tooltip: 'Vocal remover',
                        ),
                      ),
                    );
                  },
                ),
              ),
              IconButton(
                tooltip: 'More tools',
                icon: Icon(
                  PhosphorIconsRegular.dotsThree,
                  color: ZypColors.text2,
                  size: actionIconSize,
                ),
                onPressed: () {
                  _resetLyricsExpansionTimer();
                  _showMoreTools(context, track, player);
                },
              ),
            ],
          ),
        ),
        if (_showEq)
          _buildPlayerEqDrawer(context)
        else if (_showVocal)
          _buildPlayerVocalDrawer(context),
        const SizedBox(height: 10),
        Center(
          child: AudioOutputSelector(iconColor: ZypColors.text2),
        ),
      ],
    );
  }

  Widget _buildSelectionActionBar(PlayerProvider player) {
    final count = _selectedLyricIndices.length;
    return Padding(
      key: const ValueKey('selection_bar'),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          IconButton(
            icon: const Icon(PhosphorIconsRegular.x),
            tooltip: 'Cancel selection',
            onPressed: _cancelSelectionMode,
          ),
          Expanded(
            child: Text(
              count == 0
                  ? 'Tap lines to select'
                  : '$count line${count == 1 ? '' : 's'} selected',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurface,
                fontWeight: FontWeight.w600,
                fontSize: 15,
              ),
            ),
          ),
          if (count > 0)
            IconButton(
              icon: const Icon(PhosphorIconsRegular.shareNetwork),
              tooltip: 'Share selected lyrics',
              onPressed: () => _openShareSheet(player),
            ),
        ],
      ),
    );
  }

  List<LyricLine> _parseLyrics(String text) {
    final lines = text.split('\n');
    final regex = RegExp(r'\[(\d{2}):(\d{2})\.(\d{2,3})\](.*)');
    final result = <LyricLine>[];
    var hasSynced = false;

    for (final line in lines) {
      final match = regex.firstMatch(line);
      if (match != null) {
        final minutes = int.parse(match.group(1)!);
        final seconds = int.parse(match.group(2)!);
        var msStr = match.group(3)!;
        if (msStr.length == 2) msStr = '${msStr}0';
        final milliseconds = int.parse(msStr);
        final text = match.group(4)!.trim();
        result.add(LyricLine(
          time: Duration(minutes: minutes, seconds: seconds, milliseconds: milliseconds),
          words: text,
        ));
        hasSynced = true;
      }
    }

    if (!hasSynced) {
      for (final line in lines) {
        if (line.trim().isNotEmpty) {
          result.add(LyricLine(time: Duration.zero, words: line.trim()));
        }
      }
    }

    // Cache so the share sheet can read the lyric words by index.
    _parsedLyricsCache = result;
    return result;
  }

  Widget _buildInlineQueueView(BuildContext context, PlayerProvider player, Track currentTrack) {
    final queue = player.queue;
    final currentIndex = player.currentIndex;
    final upcoming = (currentIndex >= 0 && currentIndex + 1 < queue.length)
        ? queue.sublist(currentIndex + 1)
        : <Track>[];
    final count = upcoming.length;
    final after = player.activeAutoDJMode != AutoDJMode.off
        ? _getAutoplaySubtext(player.activeAutoDJMode)
        : 'Playback stops when the queue ends';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 4),
          Semantics(
            header: true,
            child: const Text(
              'Up next',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: ZypColors.text,
              ),
            ),
          ),
          const SizedBox(height: 2),
          Text(
            count == 0
                ? after
                : '$count ${count == 1 ? 'song' : 'songs'}. $after.',
            style: const TextStyle(fontSize: 13, color: ZypColors.text2),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 12),
          QueueModeButtons(
            player: player,
            onQueueToggle: () {
              setState(() {
                _showQueue = !_showQueue;
              });
            },
          ),
          Expanded(child: _buildQueueListView(player, upcoming)),
        ],
      ),
    );
  }

  Widget _buildQueueListView(PlayerProvider player, List<Track> upcoming) {
    final currentIndex = player.currentIndex;
    if (upcoming.isEmpty) {
      return const Center(
        child: Text(
          'Nothing else in the queue',
          style: TextStyle(fontSize: 15, color: ZypColors.text3),
        ),
      );
    }
    return Theme(
      data: Theme.of(context).copyWith(
        canvasColor: ZypColors.raised,
        shadowColor: Colors.transparent,
      ),
      child: ReorderableListView.builder(
        padding: EdgeInsets.zero,
        buildDefaultDragHandles: false,
        itemCount: upcoming.length,
        onReorder: (oldIdx, newIdx) {
          if (oldIdx < newIdx) {
            newIdx -= 1;
          }
          final oldQueueIdx = currentIndex + 1 + oldIdx;
          final newQueueIdx = currentIndex + 1 + newIdx;
          player.reorderQueue(oldQueueIdx, newQueueIdx);
        },
        itemBuilder: (context, index) {
          final track = upcoming[index];
          final queueIdx = currentIndex + 1 + index;
          // Swipe a queued song either way to remove it, with an undo.
          return Dismissible(
            key: ValueKey('redesigned_queue_${track.id}_$queueIdx'),
            background: const ColoredBox(color: ZypColors.raised2),
            onDismissed: (_) {
              player.removeFromQueue(queueIdx);
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(SnackBar(
                  content: Text('Removed "${track.title}" from the queue'),
                  action: SnackBarAction(
                    label: 'Undo',
                    onPressed: () => player.insertIntoQueue(queueIdx, track),
                  ),
                ));
            },
            child: QueueRow(
            key: ValueKey('queue_row_${track.id}_$queueIdx'),
            track: track,
            index: index,
            glowColor: _getTrackGlowColor(track),
            draggable: true,
            onTap: () {
              player.pickFromQueue(queueIdx);
            },
            onDelete: () {
              player.removeFromQueue(queueIdx);
            },
          ),
          );
        },
      ),
    );
  }

  Color _getTrackGlowColor(Track track) {
    final hash = track.id.hashCode;
    final colors = [
      ZypColors.accent,
      ZypColors.accent,
      ZypColors.accent,
      ZypColors.accent,
      ZypColors.accent,
    ];
    return colors[hash.abs() % colors.length];
  }

  String _getAutoplaySubtext(AutoDJMode mode) {
    switch (mode) {
      case AutoDJMode.shuffleLibrary:
        return 'Then Auto DJ plays from your library';
      case AutoDJMode.similarSongs:
        return 'Then Auto DJ plays similar music';
      case AutoDJMode.sameGenre:
        return 'Then Auto DJ stays in this genre';
      case AutoDJMode.sameArtist:
        return 'Then Auto DJ stays with this artist';
      case AutoDJMode.timeTravel:
        return 'Then Auto DJ plays songs from the same years';
      case AutoDJMode.countryTour:
        return 'Then Auto DJ plays songs from this country';
      case AutoDJMode.deepCuts:
        return 'Then Auto DJ plays artists new to you';
      default:
        return '';
    }
  }





}

// ==========================================
// REDESIGNED QUEUE SUPPORT WIDGETS
// ==========================================

class QueueRow extends StatelessWidget {
  final Track track;
  final int index;
  final Color glowColor;
  final VoidCallback? onTap;
  final bool draggable;
  final VoidCallback? onDelete;

  const QueueRow({
    super.key,
    required this.track,
    required this.index,
    required this.glowColor,
    this.onTap,
    this.draggable = true,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final artist = track.author ?? 'Unknown artist';
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(ZypRadius.row),
        onTap: onTap,
        child: SizedBox(
          height: 64,
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(ZypRadius.control),
                child: SizedBox(
                  width: 48,
                  height: 48,
                  child: (track.thumbnailUrl?.isNotEmpty ?? false)
                      ? CachedNetworkImage(
                          imageUrl: rewriteThumbnailSize(track.thumbnailUrl, 200),
                          fit: BoxFit.cover,
                          errorWidget: (_, url, _) => CoverFallback(trackId: track.id, failedUrl: url, placeholder: _fallbackCover()),
                        )
                      : _fallbackCover(),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Semantics(
                  button: true,
                  label: 'Play ${track.title}, $artist',
                  excludeSemantics: true,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        track.title,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: ZypColors.text,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        artist,
                        style: const TextStyle(
                          fontSize: 13,
                          color: ZypColors.text2,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ),
              if (onDelete != null)
                IconButton(
                  tooltip: 'Remove from queue',
                  icon: const Icon(
                    PhosphorIconsRegular.trash,
                    color: ZypColors.text3,
                    size: 20,
                  ),
                  onPressed: onDelete,
                ),
              if (draggable)
                ReorderableDragStartListener(
                  index: index,
                  child: Semantics(
                    label: 'Drag to reorder',
                    child: const SizedBox(
                      width: 44,
                      height: 44,
                      child: Icon(
                        PhosphorIconsRegular.dotsSixVertical,
                        color: ZypColors.text3,
                        size: 22,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _fallbackCover() {
    return Container(
      color: ZypColors.raised2,
      child: const Center(
        child: Icon(PhosphorIconsRegular.musicNote, color: ZypColors.text3, size: 22),
      ),
    );
  }
}

class QueueModeButtons extends StatelessWidget {
  final PlayerProvider player;
  final VoidCallback onQueueToggle;

  const QueueModeButtons({
    super.key,
    required this.player,
    required this.onQueueToggle,
  });

  @override
  Widget build(BuildContext context) {
    final shuffleActive = player.shuffleMode;
    final repeatActive = player.repeatMode != repeat.PlaybackRepeatMode.none;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: _modeButton(
              label: 'Shuffle',
              isActive: shuffleActive,
              icon: PhosphorIconsRegular.shuffle,
              onTap: player.toggleShuffle,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _modeButton(
              label: player.repeatMode == repeat.PlaybackRepeatMode.one
                  ? 'Repeat one song'
                  : 'Repeat',
              isActive: repeatActive,
              icon: player.repeatMode == repeat.PlaybackRepeatMode.one
                  ? PhosphorIconsRegular.repeatOnce
                  : PhosphorIconsRegular.repeat,
              onTap: player.cycleRepeatMode,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _modeButton(
              // Mixes each song into the next, whoever picked them.
              label: 'Smart DJ: mix songs together',
              text: 'DJ Mix',
              isActive: player.isSmartDjOn,
              svg: CustomIconPaths.djMix,
              onTap: () => player.setSmartDj(!player.isSmartDjOn),
            ),
          ),
        ],
      ),
    );
  }

  Widget _modeButton({
    required String label,
    required bool isActive,
    IconData? icon,
    String? svg,
    String? text,
    required VoidCallback onTap,
  }) {
    final color = isActive ? ZypColors.accent : ZypColors.text2;
    return Semantics(
      button: true,
      toggled: isActive,
      label: label,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: Material(
          color: isActive ? ZypColors.accentSoft : ZypColors.raised,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(ZypRadius.control),
            side: BorderSide(
              color: isActive ? ZypColors.accent : ZypColors.line,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              height: 44,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (svg != null)
                    CustomSvgIcon(assetPath: svg, color: color, size: 24)
                  else
                    Icon(icon, color: color, size: 22),
                  if (text != null) ...[
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: color,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}


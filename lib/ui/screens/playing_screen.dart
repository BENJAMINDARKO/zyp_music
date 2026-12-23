import '../widgets/player_swipe_area.dart';
import '../widgets/playback_speed_sheet.dart';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/lyrics_match.dart';
import '../../core/utils/lyrics_parser.dart';
import '../../domain/entities/auto_dj_mode.dart';
import '../../domain/entities/lyric_line.dart';
import '../../presentation/providers/miniplayer_visibility_provider.dart';
import '../../presentation/providers/player_provider.dart';
import '../../presentation/providers/playlist_provider.dart';
import '../../core/constants/repeat_mode.dart' as repeat;
import '../../domain/entities/video.dart';
import '../widgets/auto_dj_mode_picker.dart';
import '../widgets/guide_tour.dart';
import '../widgets/synced_lyrics_widget.dart';
import '../widgets/vocal_remover_icon.dart';
import '../widgets/single_line_lyrics_widget.dart';
import '../widgets/lyrics_timing_slider.dart';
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
import '../widgets/network_cover.dart';

class PlayingScreen extends StatefulWidget {
  final bool initialLyricsMode;

  const PlayingScreen({
    super.key,
    this.initialLyricsMode = false,
  });

  @override
  State<PlayingScreen> createState() => _PlayingScreenState();
}

class _PlayingScreenState extends State<PlayingScreen>
    with TickerProviderStateMixin {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  late AnimationController _rotationController;
  bool _wasPlaying = false;
  bool _showVocal = false;
  Timer? _longPressTimer;
  bool _showQueue = false;
  bool _showEq = false;


  /// Where the lyrics sheet is: 0 closed, 1 open over the artwork, 2 extended
  /// over the big controls too. Follows the finger in between.
  late final AnimationController _sheet = AnimationController(
    vsync: this,
    upperBound: 2,
    value: widget.initialLyricsMode ? 1 : 0,
  );
  late bool _lyricsOpen = widget.initialLyricsMode;
  final _bodyKey = GlobalKey();
  final _controlsKey = GlobalKey();

  // What the guide points at.
  final _djKey = GlobalKey();
  final _lyricsKey = GlobalKey();
  final _queueKey = GlobalKey();
  final _eqKey = GlobalKey();
  final _vocalKey = GlobalKey();
  final _moreKey = GlobalKey();
  final _outputKey = GlobalKey();
  final _karaokeKey = GlobalKey();
  final _extendKey = GlobalKey();
  final _pauseKey = GlobalKey();
  final _timingKey = GlobalKey();
  final _djMixKey = GlobalKey();
  Animation<double>? _arrival;

  void _onArrival(AnimationStatus status) {
    if (status == AnimationStatus.completed) _offerGuide();
  }

  /// Explains the tools on screen, the first time they are.
  void _offerGuide() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _sheet.isAnimating) return;
      if (!(_arrival?.isCompleted ?? true)) return;
      if (_lyricsOpen) {
        Guide.offer(context, 'lyrics', [
          GuideStep(_karaokeKey, 'Karaoke',
              'Follow each line as it is sung. Tap again to go back to plain '
                  'lyrics.'),
          GuideStep(_extendKey, 'Extend lyrics',
              'Gives the lyrics the whole screen. You can also drag the top '
                  'edge up or down.'),
          GuideStep(_pauseKey, 'Pause scrolling',
              'Stops the lyrics moving so you can read ahead.'),
          GuideStep(_timingKey, 'Lyrics timing',
              'If the words come early or late, slide this until they match.'),
        ]);
      } else if (_showQueue) {
        Guide.offer(context, 'queue', [
          GuideStep(_djMixKey, 'DJ Mix',
              'Blends the end of each song into the start of the next.'),
        ]);
      } else {
        Guide.offer(context, 'player', [
          GuideStep(_djKey, 'Auto DJ',
              'Picks what plays next when your queue runs out. Tap to choose '
                  'how it picks.'),
          GuideStep(_lyricsKey, 'Lyrics',
              'Read along as the song plays. Karaoke is in there too.'),
          GuideStep(_queueKey, 'Queue',
              'See and change what plays next. DJ Mix, which blends songs '
                  'together, is here.'),
          GuideStep(_eqKey, 'Equalizer', 'Shape the bass, mids and treble.'),
          GuideStep(_vocalKey, 'Vocal remover',
              'Turn the voice down to sing over the music. Hold the icon to '
                  'switch it off.'),
          GuideStep(_moreKey, 'More tools', 'Playback speed, a sleep timer, and options for this song.'),
          GuideStep(_outputKey, 'Sound output',
              'Shows where the sound is playing. Tap to change it.'),
        ]);
      }
    });
  }

  void _moveSheet(double target) {
    if (!mounted) return;
    setState(() => _lyricsOpen = target > 0);
    if (target > 0) context.read<PlayerProvider>().noteLyricsShown();
    if (MediaQuery.of(context).disableAnimations) {
      _sheet.value = target;
      _offerGuide();
    } else {
      _sheet
          .animateTo(target,
              duration: const Duration(milliseconds: 340),
              curve: Curves.easeOutCubic)
          .whenComplete(_offerGuide);
    }
    if (target == 0 && _lyricsSelectionMode) _cancelSelectionMode();
  }

  void _dragSheet(DragUpdateDetails d) {
    // One step up is the artwork's height, the next that of the controls.
    final key = _sheet.value > 1 || (_sheet.value == 1 && d.delta.dy < 0)
        ? _controlsKey
        : _bodyKey;
    final height = key.currentContext?.size?.height ?? 0;
    _sheet.value -= d.delta.dy / (height < 120 ? 120 : height);
  }

  void _dropSheet(DragEndDetails d) {
    final speed = d.primaryVelocity ?? 0;
    final at = _sheet.value;
    final target = speed < -500
        ? at.floor() + 1.0
        : speed > 500
            ? at.ceil() - 1.0
            : at.roundToDouble();
    _moveSheet(target.clamp(0.0, 2.0));
  }

  MiniplayerVisibilityProvider? _visibilityProvider;

  void _toggleKaraokeMode() {
    final player = context.read<PlayerProvider>();
    player.setKaraokeMode(!player.isKaraokeMode);
  }

  bool _lyricsScrollPaused = false;

  // ── Lyrics selection state ───────────────────────────────────
  bool _lyricsSelectionMode = false;
  final Set<int> _selectedLyricIndices = {};
  List<LyricLine> _parsedLyricsCache = [];

  void _enterSelectionMode(int index) {
    final lyrics = context.read<PlayerProvider>().lyrics ?? '';
    setState(() {
      _parsedLyricsCache = parseLyrics(lyrics);
      _lyricsSelectionMode = true;
      _selectedLyricIndices.add(index);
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


  void _toggleLyricsScroll() =>
      setState(() => _lyricsScrollPaused = !_lyricsScrollPaused);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_arrival != null) return;
    _arrival = ModalRoute.of(context)?.animation
      ?..addStatusListener(_onArrival);
    _offerGuide();
  }

  @override
  void initState() {
    super.initState();
    _visibilityProvider = context.read<MiniplayerVisibilityProvider>();
    Future.microtask(() {
      if (mounted) _visibilityProvider?.hide();
    });
    if (widget.initialLyricsMode) {
      context.read<PlayerProvider>().noteLyricsShown();
    }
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
    _arrival?.removeStatusListener(_onArrival);
    _sheet.dispose();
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

        return PopScope(
          // Back closes the lyrics first, then the player.
          canPop: !_lyricsOpen,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _moveSheet(0);
          },
          child: Scaffold(
            key: _scaffoldKey,
            backgroundColor: Colors.transparent,
            body: Stack(
              fit: StackFit.expand,
              children: [
              const Positioned.fill(
                child: ColoredBox(color: ZypColors.ground),
              ),
              SafeArea(
                child: Column(
                  children: [
                    // Top bar
                    _SheetPart(
                      sheet: _sheet,
                      shown: (at) => 1 - at,
                      child: Padding(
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
                              key: _djKey,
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
                    ),

                    // Expanded main body
                    Expanded(
                      key: _bodyKey,
                      child: AnimatedBuilder(
                        animation: _sheet,
                        builder: (context, art) {
                          final at = _sheet.value.clamp(0.0, 1.0);
                          return ClipRect(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                if (at < 1) Opacity(opacity: 1 - at, child: art),
                                if (at > 0 || _lyricsOpen)
                                  FractionalTranslation(
                                    translation: Offset(0, 1 - at),
                                    child: _buildLyricsSheet(
                                        context, player, track),
                                  ),
                              ],
                            ),
                          );
                        },
                        child: _showQueue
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
                                                  ? NetworkCover(
                                                      imageUrl: rewriteThumbnailSize(track.thumbnailUrl, 1200),
                                                      fit: BoxFit.cover,
                                                      errorWidget: (_, __, ___) => track.thumbnailUrl?.contains('maxresdefault.jpg') == true || rewriteThumbnailSize(track.thumbnailUrl, 1200).contains('maxresdefault.jpg')
                                                          ? NetworkCover(
                                                              imageUrl: rewriteThumbnailSize(track.thumbnailUrl, 1200).replaceFirst('maxresdefault.jpg', 'sddefault.jpg'),
                                                              fit: BoxFit.cover,
                                                              errorWidget: (____, _____, ______) => NetworkCover(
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
                    ),

                    // Media controls naturally laid out at the bottom
                    if (_lyricsSelectionMode)
                      _buildSelectionActionBar(player)
                    else ...[
                      _SheetPart(
                        sheet: _sheet,
                        shown: (at) => 2 - at,
                        child: KeyedSubtree(
                          key: _controlsKey,
                          child: _buildMediaControls(
                            context,
                            player,
                            track,
                            seekbarColor,
                            settings,
                          ),
                        ),
                      ),
                      _SheetPart(
                        sheet: _sheet,
                        shown: (at) => at - 1,
                        child: _buildSlimControls(player),
                      ),
                    ],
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

  /// What is left of the controls when the lyrics are extended.
  Widget _buildSlimControls(PlayerProvider player) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const SizedBox(width: 48),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Previous',
                color: ZypColors.text,
                disabledColor: ZypColors.controlOff,
                icon: const Icon(PhosphorIconsFill.skipBack, size: 22),
                onPressed: player.currentIndex > 0 ? player.previous : null,
              ),
              const SizedBox(width: 12),
              _buildPlayPauseButton(player, 48, 22),
              const SizedBox(width: 12),
              IconButton(
                tooltip: 'Next',
                color: ZypColors.text,
                disabledColor: ZypColors.controlOff,
                icon: const Icon(PhosphorIconsFill.skipForward, size: 22),
                onPressed: player.currentIndex + 1 < player.queue.length
                    ? player.next
                    : null,
              ),
            ],
          ),
          IconButton(
            tooltip: 'Show all controls',
            color: ZypColors.text2,
            icon: const Icon(PhosphorIconsRegular.caretUp, size: 22),
            onPressed: () => _moveSheet(1),
          ),
        ],
      ),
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
    AudioOutputSheet.show(context);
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

    return Container(
      width: double.infinity,
      margin: EdgeInsets.only(
        left: cardMarginHorizontal,
        right: cardMarginHorizontal,
        bottom: cardMarginBottom,
        top: 2.0,
      ),
      padding: EdgeInsets.symmetric(
        vertical: cardPaddingVertical,
        horizontal: cardPaddingHorizontal,
      ),
      child: AnimatedSize(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
        alignment: Alignment.topCenter,
        child: _buildMediaControlsContent(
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
    );
  }

  Widget _buildLyricsSheet(
      BuildContext context, PlayerProvider player, Track track) {
    final small = MediaQuery.of(context).size.height < 680;
    final extended = _sheet.value > 1.5;
    final karaoke = player.isKaraokeMode;
    return Container(
      margin: EdgeInsets.fromLTRB(small ? 12 : 16, 4, small ? 12 : 16, 4),
      decoration: BoxDecoration(
        color: ZypColors.panel,
        borderRadius: BorderRadius.circular(ZypRadius.surface),
        border: Border.all(color: ZypColors.line),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          GestureDetector(
            key: const Key('lyrics-sheet-handle'),
            behavior: HitTestBehavior.opaque,
            onVerticalDragUpdate: _dragSheet,
            onVerticalDragEnd: _dropSheet,
            child: Column(
              children: [
                const SizedBox(height: 8),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: ZypColors.lineStrong,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(PhosphorIconsRegular.caretDown,
                            color: ZypColors.text2, size: 22),
                        onPressed: () => _moveSheet(0),
                        tooltip: 'Close lyrics',
                      ),
                      Expanded(
                        // The controls already name the song while they show.
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          child: Text(
                            extended
                                ? '${track.title} · ${track.author ?? 'Unknown artist'}'
                                : karaoke
                                    ? 'Karaoke'
                                    : 'Lyrics',
                            key: ValueKey(extended),
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: ZypColors.text,
                            ),
                          ),
                        ),
                      ),
                      IconButton(
                        key: _karaokeKey,
                        icon: Icon(
                          karaoke
                              ? PhosphorIconsFill.microphoneStage
                              : PhosphorIconsRegular.microphoneStage,
                          color: karaoke ? ZypColors.accent : ZypColors.text2,
                          size: 22,
                        ),
                        onPressed: _toggleKaraokeMode,
                        tooltip:
                            karaoke ? 'Turn off karaoke' : 'Turn on karaoke',
                      ),
                      IconButton(
                        key: _extendKey,
                        icon: Icon(
                          extended
                              ? PhosphorIconsRegular.arrowsInSimple
                              : PhosphorIconsRegular.arrowsOutSimple,
                          color: ZypColors.text2,
                          size: 22,
                        ),
                        onPressed: () => _moveSheet(extended ? 1 : 2),
                        tooltip: extended ? 'Shrink lyrics' : 'Extend lyrics',
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (box) {
                final edge = box.height < 80 ? 0.0 : 28 / box.height;
                return LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: const [
                    Colors.transparent,
                    Colors.white,
                    Colors.white,
                    Colors.transparent,
                  ],
                  stops: [0, edge, 1 - edge, 1],
                ).createShader(box);
              },
              child: ValueListenableBuilder<Duration>(
                valueListenable: player.positionNotifier,
                builder: (_, pos, __) => SyncedLyricsWidget(
                  lyricsText: player.lyrics ?? '',
                  isLoading: player.isLoadingLyrics,
                  position:
                      pos + Duration(milliseconds: player.lyricsSyncOffsetMs),
                  playing: player.isActuallyPlaying,
                  speed: player.heardSpeed,
                  karaokeMode: karaoke,
                  autoScroll: !_lyricsScrollPaused && !_lyricsSelectionMode,
                  bottomPadding: 160,
                  topPadding: 28,
                  selectionMode: _lyricsSelectionMode,
                  selectedIndices: _selectedLyricIndices,
                  onLineToggled: _toggleLyricSelection,
                  onLineLongPressed: _enterSelectionMode,
                  onSeek: isSyncedLyrics(player.lyrics)
                      ? (time) {
                          // The line starts at its time less the offset.
                          final to = time -
                              Duration(milliseconds: player.lyricsSyncOffsetMs);
                          player.startSeek();
                          player.endSeek(to.isNegative ? Duration.zero : to);
                        }
                      : null,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Row(
              children: [
                if (!karaoke)
                  IconButton(
                    key: _pauseKey,
                    icon: Icon(
                      _lyricsScrollPaused
                          ? PhosphorIconsFill.play
                          : PhosphorIconsFill.pause,
                      color: ZypColors.text2,
                      size: 20,
                    ),
                    onPressed: _toggleLyricsScroll,
                    tooltip: _lyricsScrollPaused
                        ? 'Resume scrolling'
                        : 'Pause scrolling',
                  ),
                Expanded(child: LyricsTimingSlider(key: _timingKey)),
              ],
            ),
          ),
        ],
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
                  player.startSeek();
                },
                onChanged: (v) {
                  final pos = Duration(
                    milliseconds: (v * player.duration.inMilliseconds).round(),
                  );
                  player.updateSeek(pos);
                },
                onChangeEnd: (v) {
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
                        player.previous();
                      }
                    : null,
              ),
              _buildPlayPauseButton(player, playButtonCircleSize, playButtonIconSize),
              IconButton(
                tooltip: 'Next',
                color: ZypColors.text,
                disabledColor: ZypColors.controlOff,
                icon: Icon(PhosphorIconsFill.skipForward, size: skipButtonSize),
                onPressed: player.currentIndex + 1 < player.queue.length
                    ? () {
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
              KeyedSubtree(
                key: _lyricsKey,
                child: IconButton(
                  key: const Key('lyrics-toggle-button'),
                  tooltip: 'Lyrics',
                  icon: Icon(
                    PhosphorIcons.scroll,
                    color: _lyricsOpen
                        ? ZypColors.accent
                        : ZypColors.text2,
                    size: actionIconSize,
                  ),
                  onPressed: () {
                    _moveSheet(_lyricsOpen ? 0 : 1);
                  },
                ),
              ),
              IconButton(
                key: _queueKey,
                tooltip: 'Queue',
                icon: Icon(
                  _showQueue ? PhosphorIconsFill.queue : PhosphorIconsRegular.queue,
                  color: _showQueue ? ZypColors.accent : ZypColors.text2,
                  size: actionIconSize,
                ),
                onPressed: () {
                  setState(() {
                    _showQueue = !_showQueue;
                  });
                  if (_showQueue && _lyricsOpen) {
                    _moveSheet(0);
                  } else {
                    _offerGuide();
                  }
                },
              ),
              IconButton(
                key: _eqKey,
                tooltip: 'Equalizer',
                icon: Icon(
                  _showEq ? PhosphorIconsFill.sliders : PhosphorIconsRegular.sliders,
                  color: _showEq ? ZypColors.accent : ZypColors.text2,
                  size: actionIconSize,
                ),
                onPressed: () {
                  setState(() {
                    _showEq = !_showEq;
                    if (_showEq) {
                      _showVocal = false;
                    }
                  });
                },
              ),
              GestureDetector(
                key: _vocalKey,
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
                key: _moreKey,
                tooltip: 'More tools',
                icon: Icon(
                  PhosphorIconsRegular.dotsThree,
                  color: ZypColors.text2,
                  size: actionIconSize,
                ),
                onPressed: () {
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
          child: AudioOutputSelector(key: _outputKey, iconColor: ZypColors.text2),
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
            djMixKey: _djMixKey,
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
                      ? NetworkCover(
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
  final Key? djMixKey;

  const QueueModeButtons({
    super.key,
    required this.player,
    required this.onQueueToggle,
    this.djMixKey,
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
            key: djMixKey,
            child: _modeButton(
              // Mixes each song into the next, whoever picked them.
              label: 'DJ Mix: mix songs together',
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

/// A part of the player that grows and shrinks with the lyrics sheet.
class _SheetPart extends StatelessWidget {
  final Animation<double> sheet;

  /// How much of the part shows, from where the sheet is.
  final double Function(double at) shown;
  final Widget child;

  const _SheetPart(
      {required this.sheet, required this.shown, required this.child});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: sheet,
      builder: (context, child) {
        final part = shown(sheet.value).clamp(0.0, 1.0);
        if (part == 0) return const SizedBox.shrink();
        return ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: part,
            child: IgnorePointer(
              ignoring: part < 0.5,
              child: ExcludeSemantics(
                excluding: part < 0.5,
                child: Opacity(opacity: part, child: child),
              ),
            ),
          ),
        );
      },
      child: child,
    );
  }
}

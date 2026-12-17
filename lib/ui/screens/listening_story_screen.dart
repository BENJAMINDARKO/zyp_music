import 'dart:async';
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/services/listening_story.dart';
import '../../core/services/story_export.dart';
import '../../core/services/story_script.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/app_logger.dart';
import '../../core/utils/thumbnail_url.dart';
import '../../domain/entities/video.dart';
import '../../presentation/providers/player_provider.dart';
import '../motion/story_films.dart';
import '../motion/thread_film.dart';
import '../widgets/story_video_sheet.dart';

/// The Stats story, full screen: one thread through every slide, with the
/// listener's top songs playing behind it, each to its end. Slides lead on by
/// themselves until that is paused. Tap the sides to step, hold to stay.
class ListeningStoryScreen extends StatefulWidget {
  final ListeningStory story;
  const ListeningStoryScreen({super.key, required this.story});

  static Future<void> open(BuildContext context,
      {required ListeningStory story}) {
    final still = MediaQuery.of(context).disableAnimations;
    return Navigator.of(context, rootNavigator: true).push(PageRouteBuilder(
      opaque: true,
      transitionDuration:
          still ? Duration.zero : const Duration(milliseconds: 320),
      pageBuilder: (_, _, _) => ListeningStoryScreen(story: story),
      transitionsBuilder: (_, anim, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut),
        child: child,
      ),
    ));
  }

  @override
  State<ListeningStoryScreen> createState() => _ListeningStoryScreenState();
}

class _ListeningStoryScreenState extends State<ListeningStoryScreen>
    with SingleTickerProviderStateMixin {
  static const _ink = Color(0xFFFFF6E3);

  ListeningStory get s => widget.story;
  late final StoryScript _script = StoryScript.of(s);
  late final StoryClock _clock =
      StoryClock(_script.beats.length, beat: _beatOf(s.topSongs.firstOrNull));
  late final PlayerProvider _player = context.read<PlayerProvider>();
  late final Ticker _ticker = createTicker(_tick);
  final _frame = ValueNotifier<int>(0);
  final _covers = <String, ui.Image>{};

  StoryFilm? _film;
  Duration _last = Duration.zero;
  int _shown = 0;
  bool _paused = false; // the listener stopped the slides leading on
  bool _held = false; // a finger is holding this slide
  bool _busy = false; // a share sheet or an export is open
  bool _sound = true;

  bool get _still => MediaQuery.of(context).disableAnimations;

  double _beatOf(StorySong? song) =>
      (song?.bpm ?? s.mood.bpm ?? 104).clamp(60, 180) / 60;

  @override
  void initState() {
    super.initState();
    _player.beginStory();
    unawaited(StoryExport.keepAwake(true));
    _loadCovers();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_still) _clock.jump(0);
      _ticker.start();
      unawaited(_player.playStoryMusic(_topTracks));
    });
  }

  @override
  void dispose() {
    _ticker.dispose();
    _frame.dispose();
    unawaited(StoryExport.keepAwake(false));
    unawaited(_player.endStory());
    super.dispose();
  }

  void _loadCovers() {
    final songs = [
      for (final b in _script.beats)
        switch (b.figure) {
          PluckFigure(:final song) => song,
          PetalsFigure(:final song) => song,
          _ => null,
        },
    ];
    for (final song in songs) {
      final url = song?.thumbnailUrl;
      if (song == null || url == null || url.isEmpty) continue;
      void load(String from, {VoidCallback? orElse}) {
        final stream =
            CachedNetworkImageProvider(from).resolve(ImageConfiguration.empty);
        late final ImageStreamListener l;
        l = ImageStreamListener((info, _) {
          stream.removeListener(l);
          if (!mounted) return info.dispose();
          _covers[song.id] = info.image;
        }, onError: (_, _) {
          stream.removeListener(l);
          orElse?.call();
        });
        stream.addListener(l);
      }

      // The film reads the covers as it draws, so a late one just appears.
      load(rewriteThumbnailSize(url), orElse: () => load(url));
    }
  }

  // ── Time ───────────────────────────────────────────────────────────────

  void _tick(Duration at) {
    // A long gap is the app having been away, not time spent on the slide.
    final dt = ((at - _last).inMicroseconds / 1e6).clamp(0.0, 0.1);
    _last = at;
    if (_busy) return; // a sheet or an export is over the film
    _clock.autoPlay = !_paused && !_held;
    if (_still) {
      if (_clock.autoPlay && _clock.index < _clock.rooms) {
        _clock.held += dt;
        if (_clock.held >= _clock.dwell) _clock.jump(_clock.index + 1);
      }
    } else {
      _clock.advance(dt);
    }
    _frame.value++;
    if (_clock.index != _shown) setState(() => _shown = _clock.index);
  }

  void _step(int by) {
    if (_still) {
      _clock.jump(_clock.index + by);
    } else {
      by > 0 ? _clock.next() : _clock.back();
    }
  }

  // ── Music ──────────────────────────────────────────────────────────────

  Track _track(StorySong song) => Track(
        id: song.id,
        title: song.title,
        author: song.artist,
        thumbnailUrl: song.thumbnailUrl,
        duration: song.durationSeconds > 0
            ? Duration(seconds: song.durationSeconds)
            : null,
      );

  List<Track> get _topTracks => [
        for (final t in s.topSongs)
          if (t.id.isNotEmpty) _track(t),
      ];

  void _toggleSound() {
    setState(() => _sound = !_sound);
    if (_sound != _player.isPlaying) unawaited(_player.togglePlayPause());
  }

  Future<void> _playTopAndLeave() async {
    final nav = Navigator.of(context);
    await _player.endStory(restore: false);
    unawaited(_player.playQueueWithNewSession(_topTracks));
    if (mounted) nav.pop();
  }

  // ── Sharing ────────────────────────────────────────────────────────────

  StoryExport get _export => StoryExport(_script, Map.of(_covers), s.seed);

  String get _caption => 'My ${_script.title} on ZYP Music';

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _share() async {
    final at = _clock.index;
    setState(() => _busy = true);
    try {
      final pick = await showModalBottomSheet<String>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(PhosphorIconsRegular.image),
                title: const Text('Share this slide'),
                subtitle: const Text('One picture'),
                onTap: () => Navigator.pop(context, 'one'),
              ),
              ListTile(
                leading: const Icon(PhosphorIconsRegular.images),
                title: const Text('Share every slide'),
                subtitle: Text('${_script.beats.length + 1} pictures'),
                onTap: () => Navigator.pop(context, 'all'),
              ),
              ListTile(
                leading: const Icon(PhosphorIconsRegular.filmStrip),
                title: const Text('Make a video'),
                subtitle: const Text(
                    '360p to 4K, with the song that is playing'),
                onTap: () => Navigator.pop(context, 'video'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      );
      if (pick == null || !mounted) return;
      if (pick == 'video') {
        await _makeVideo();
      } else {
        final paths = await _export.pictures(pick == 'one'
            ? [at]
            : [for (var i = 0; i <= _script.beats.length; i++) i]);
        await SharePlus.instance.share(ShareParams(
          files: [for (final p in paths) XFile(p, mimeType: 'image/png')],
          text: _caption,
        ));
      }
    } catch (e) {
      AppLogger.log('story share failed: $e', name: 'ListeningStory');
      _say("Couldn't make that. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _makeVideo() async {
    final export = _export;
    final sizes = await StoryExport.sizes();
    final last = await StoryVideoChoice.last();
    if (!mounted) return;
    if (sizes.isEmpty) return _say("This phone can't make videos.");
    final choice = await showModalBottomSheet<StoryVideoChoice>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => StoryVideoSheet(
        sizes: sizes,
        first: last,
        export: export,
        song: _player.currentTrack?.title,
      ),
    );
    if (choice == null || !mounted) return;
    unawaited(choice.remember());
    // The song as it is now: the one playing, from where it has got to.
    final track = _player.currentTrack;
    final from = _player.position;
    const noSound = "Couldn't read the song that's playing, so no video was "
        'made. Play another song and try again.';
    if (track == null) return _say(noSound);

    final started = Stopwatch();
    final progress = ValueNotifier<double>(0);
    var cancelled = false;
    var open = true;
    final nav = Navigator.of(context);
    unawaited(showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('Making your video'),
          content: ValueListenableBuilder(
            valueListenable: progress,
            builder: (_, v, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LinearProgressIndicator(value: v == 0 ? null : v),
                const SizedBox(height: 12),
                Text(v == 0
                    ? 'Getting ${StoryScript.shortTitle(track.title)} ready'
                    : '${(v * 100).floor()}% done${_timeLeft(started.elapsed, v)}. '
                        'Keep ZYP Music open.'),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => cancelled = true,
              child: const Text('Cancel'),
            ),
          ],
        ),
      ),
    ).whenComplete(() => open = false));
    List<String>? paths;
    try {
      final audio = await _player.soundOf(track);
      if (audio == null) throw const StorySoundMissing();
      paths = await export.video(
        choice: choice,
        beat: _beatOf(s.topSongs.where((t) => t.id == track.id).firstOrNull),
        audio: audio,
        audioFrom: from.inMilliseconds / 1000,
        onProgress: (v) {
          // Counted from the first frame: getting the song ready is not one.
          started.start();
          progress.value = v;
        },
        cancelled: () => cancelled || !mounted,
      );
    } on StorySoundMissing {
      _say(noSound);
    } finally {
      if (open && nav.mounted) nav.pop();
    }
    if (paths == null || !mounted) return;
    final done = paths;
    final many = done.length > 1;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(PhosphorIconsRegular.shareNetwork),
              title: Text(many ? 'Share the ${done.length} parts' : 'Share the video'),
              subtitle: const Text('WhatsApp, Instagram and others'),
              onTap: () => SharePlus.instance.share(ShareParams(
                files: [for (final p in done) XFile(p, mimeType: 'video/mp4')],
                text: _caption,
              )),
            ),
            ListTile(
              leading: const Icon(PhosphorIconsRegular.downloadSimple),
              title: const Text('Save to this phone'),
              subtitle: const Text('Movies, ZYP Music'),
              onTap: () async {
                Navigator.pop(context);
                var saved = true;
                final stamp = DateTime.now().millisecondsSinceEpoch;
                try {
                  for (var i = 0; i < done.length && saved; i++) {
                    saved = await StoryExport.saveToGallery(done[i],
                        'ZYP ${_script.title} $stamp${many ? ' part ${i + 1}' : ''}.mp4');
                  }
                } catch (e) {
                  saved = false;
                  AppLogger.log('story save failed: $e', name: 'ListeningStory');
                }
                _say(saved
                    ? 'Saved to Movies, ZYP Music.'
                    : "Couldn't save it. Share it to Files instead.");
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  static String _timeLeft(Duration spent, double done) {
    if (spent.inSeconds < 3 || done <= 0) return '';
    final left = spent.inSeconds * (1 - done) / done;
    return left < 60
        ? ', under a minute left'
        : ', about ${StoryScript.count((left / 60).round(), 'minute')} left';
  }

  // ── Screen ─────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final beat =
        _shown < _script.beats.length ? _script.beats[_shown] : _script.ending;
    return Scaffold(
      backgroundColor: ZypColors.ground,
      body: LayoutBuilder(builder: (context, box) {
        final size = box.biggest;
        final pad = MediaQuery.paddingOf(context);
        if (_film?.size != size) {
          _film = storyFilmFor(
            script: _script,
            size: size,
            top: pad.top + 72,
            bottom: pad.bottom + 60,
            covers: _covers,
            seed: s.seed,
          );
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            Semantics(
              liveRegion: true,
              label: '${beat.lead} ${beat.key}. ${beat.tail}',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (d) =>
                    _step(d.localPosition.dx < size.width * 0.3 ? -1 : 1),
                onLongPressStart: (_) => _held = true,
                onLongPressEnd: (_) => _held = false,
                onLongPressCancel: () => _held = false,
                child: RepaintBoundary(
                  child: CustomPaint(
                      painter: ThreadFilmPainter(_film!, _clock, _frame)),
                ),
              ),
            ),
            SafeArea(
              child: Column(
                children: [
                  const SizedBox(height: 8),
                  _progress(),
                  _controls(),
                  const Spacer(),
                  _foot(),
                ],
              ),
            ),
          ],
        );
      }),
    );
  }

  Widget _progress() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: RepaintBoundary(
          child: CustomPaint(
            size: const Size(double.infinity, 3),
            painter: _ProgressPainter(_clock, _frame),
          ),
        ),
      );

  Widget _controls() => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(
          children: [
            IconButton(
              tooltip: 'Close',
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(PhosphorIconsRegular.x, color: _ink),
            ),
            const Spacer(),
            if (_shown < _script.beats.length)
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: _ink),
                onPressed: () => setState(() => _paused = !_paused),
                icon: Icon(
                    _paused ? PhosphorIconsFill.play : PhosphorIconsFill.pause,
                    size: 18),
                label: Text(_paused ? 'Auto-play' : 'Pause'),
              ),
            IconButton(
              tooltip: _sound ? 'Mute the music' : 'Play the music',
              onPressed: _toggleSound,
              icon: Icon(
                  _sound
                      ? PhosphorIconsRegular.speakerHigh
                      : PhosphorIconsRegular.speakerSlash,
                  color: _ink),
            ),
            IconButton(
              tooltip: 'Share',
              onPressed: _busy ? null : _share,
              icon: const Icon(PhosphorIconsRegular.shareNetwork, color: _ink),
            ),
          ],
        ),
      );

  Widget _foot() {
    if (_shown == _script.beats.length) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _topTracks.isEmpty ? null : _playTopAndLeave,
            icon: const Icon(PhosphorIconsFill.play, size: 18),
            label: const Text('Play your top songs'),
          ),
        ),
      );
    }
    return Selector<PlayerProvider, Track?>(
      selector: (_, p) => p.isStoryMode ? p.currentTrack : null,
      builder: (_, track, _) => IgnorePointer(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 0, 28, 16),
          child: Row(
            children: [
              const Icon(PhosphorIconsRegular.musicNotes, size: 16, color: _ink),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  track == null || !_sound
                      ? 'Music off'
                      : '${track.title}, ${track.author ?? ''}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, color: _ink),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProgressPainter extends CustomPainter {
  final StoryClock clock;
  _ProgressPainter(this.clock, Listenable repaint) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final n = clock.rooms + 1;
    const gap = 4.0;
    final w = (size.width - gap * (n - 1)) / n;
    for (var i = 0; i < n; i++) {
      final box = Rect.fromLTWH(i * (w + gap), 0, w, size.height);
      final round = Radius.circular(size.height / 2);
      canvas.drawRRect(RRect.fromRectAndRadius(box, round),
          Paint()..color = const Color(0x55FFF6E3));
      final done = i < clock.index
          ? 1.0
          : i > clock.index
              ? 0.0
              : i == clock.rooms
                  ? 1.0
                  : clock.progress;
      if (done > 0) {
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                Rect.fromLTWH(box.left, 0, w * done, size.height), round),
            Paint()..color = const Color(0xFFFFF6E3));
      }
    }
  }

  @override
  bool shouldRepaint(_ProgressPainter old) => old.clock != clock;
}

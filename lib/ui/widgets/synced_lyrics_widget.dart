import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/lyrics_match.dart';
import '../../core/utils/lyrics_parser.dart';
import '../../domain/entities/lyric_line.dart';

/// The lyrics of the song. Synced ones follow it, each word filling as it is
/// sung, with two singers facing each other where the lyrics name them.
class SyncedLyricsWidget extends StatefulWidget {
  final String lyricsText;

  /// Where the song is. Between two updates the widget runs on by itself.
  final Duration position;
  final bool playing;
  final double speed;
  final bool karaokeMode;
  final bool autoScroll;
  final bool isLoading;
  final double bottomPadding;
  final double topPadding;
  final ValueChanged<Duration>? onSeek;

  /// When true a tap selects a line instead of seeking to it.
  final bool selectionMode;
  final Set<int> selectedIndices;
  final ValueChanged<int>? onLineToggled;

  /// Called when any line is long-pressed (used to *enter* selection mode).
  final ValueChanged<int>? onLineLongPressed;

  const SyncedLyricsWidget({
    super.key,
    required this.lyricsText,
    required this.position,
    this.playing = false,
    this.speed = 1,
    this.karaokeMode = false,
    this.autoScroll = true,
    this.isLoading = false,
    this.bottomPadding = 350.0,
    this.topPadding = 8.0,
    this.onSeek,
    this.selectionMode = false,
    this.selectedIndices = const {},
    this.onLineToggled,
    this.onLineLongPressed,
  });

  @override
  State<SyncedLyricsWidget> createState() => _SyncedLyricsWidgetState();
}

class _SyncedLyricsWidgetState extends State<SyncedLyricsWidget>
    with SingleTickerProviderStateMixin {
  final _scroll = ItemScrollController();
  final _clock = ValueNotifier(Duration.zero);
  late final Ticker _ticker = createTicker(_tick);
  Duration _lastTick = Duration.zero;

  /// The clock got ahead of the song: it runs slower until they meet.
  bool _ahead = false;

  List<LyricLine> _lyrics = [];
  Map<String, LyricSide> _sides = {};
  bool _isSynced = false;

  /// The lead line being sung, or -1 before the first.
  int _current = -1;

  /// Lines lit up: the lead one, and any other still being sung.
  Set<int> _active = {};

  /// Until when the list is left where a finger put it.
  DateTime _handsOff = DateTime(0);

  static const _restAfterDrag = Duration(seconds: 4);

  /// A gap this long without singing shows the countdown in karaoke.
  static const _longGap = Duration(seconds: 4);

  @override
  void initState() {
    super.initState();
    _clock.value = widget.position;
    _read();
    _follow();
    _runTicker();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant SyncedLyricsWidget old) {
    super.didUpdateWidget(old);
    final changed = old.lyricsText != widget.lyricsText;
    if (changed) _read();
    if (changed || old.position != widget.position || !widget.playing) {
      // Small differences are only the updates arriving late; following them
      // would make the fill twitch backwards.
      final off = (widget.position - _clock.value).inMilliseconds;
      _ahead = off < -40 && off >= -250;
      if (changed || !widget.playing || off.abs() > 250) {
        _clock.value = widget.position;
      } else if (off > 0) {
        _clock.value += Duration(milliseconds: off ~/ 4);
      }
      _follow();
    }
    if (changed ||
        (widget.autoScroll && !old.autoScroll) ||
        (!widget.karaokeMode && old.karaokeMode)) {
      _handsOff = DateTime(0);
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent());
    }
    _runTicker();
  }

  void _runTicker() {
    final run = widget.playing && _isSynced && !widget.isLoading;
    if (run && !_ticker.isActive) {
      _lastTick = Duration.zero;
      _ticker.start();
    } else if (!run && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _tick(Duration elapsed) {
    final step = elapsed - _lastTick;
    _lastTick = elapsed;
    // Never run far past what the player last said.
    if (_clock.value - widget.position > const Duration(milliseconds: 600)) {
      return;
    }
    _clock.value += step * (_ahead ? widget.speed * 0.8 : widget.speed);
    if (_follow()) setState(() {});
  }

  void _read() {
    _isSynced = isSyncedLyrics(widget.lyricsText);
    _lyrics = parseLyrics(widget.lyricsText);
    _sides = singerSides(_lyrics);
    _current = -1;
    _active = {};
    _handsOff = DateTime(0);
  }

  /// Finds the lines being sung now. True when they changed.
  bool _follow() {
    if (!_isSynced) return false;
    final now = _clock.value;
    var current = -1;
    final active = <int>{};
    for (var i = 0; i < _lyrics.length && _lyrics[i].time <= now; i++) {
      if (!_lyrics[i].background) current = i;
      if (_lyrics[i].end > now) active.add(i);
    }
    if (current >= 0) active.add(current);
    if (current == _current &&
        active.length == _active.length &&
        active.containsAll(_active)) {
      return false;
    }
    final moved = current != _current;
    _current = current;
    _active = active;
    if (moved) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent());
    }
    return true;
  }

  void _scrollToCurrent() {
    if (!mounted ||
        !widget.autoScroll ||
        !_scroll.isAttached ||
        DateTime.now().isBefore(_handsOff)) {
      return;
    }
    final index = _current < 0 ? 0 : _current;
    final alignment = _current <= 0 ? 0.0 : 0.25;
    if (MediaQuery.of(context).disableAnimations) {
      _scroll.jumpTo(index: index, alignment: alignment);
    } else {
      _scroll.scrollTo(
        index: index,
        alignment: alignment,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeOutCubic,
      );
    }
  }

  LyricSide _side(LyricLine line) =>
      line.background ? LyricSide.left : _sides[line.singer] ?? LyricSide.left;

  bool get _isDuet => _sides.values.contains(LyricSide.right);

  @override
  Widget build(BuildContext context) {
    final Widget child;
    if (widget.isLoading) {
      child = const Center(
        key: ValueKey('loading'),
        child: SizedBox.square(
          dimension: 24,
          child: CircularProgressIndicator(
            strokeWidth: 2.5,
            color: ZypColors.text3,
            semanticsLabel: 'Loading lyrics',
          ),
        ),
      );
    } else if (_lyrics.isEmpty) {
      child = const Center(
        key: ValueKey('none'),
        child: Text(
          'No lyrics for this song',
          style: TextStyle(color: ZypColors.text3, fontSize: 15),
        ),
      );
    } else if (!_isSynced) {
      child = SingleChildScrollView(
        key: const ValueKey('plain'),
        padding: EdgeInsets.fromLTRB(
            16, widget.topPadding, 16, widget.bottomPadding),
        child: Text(
          widget.lyricsText,
          style: const TextStyle(
              fontSize: 17, height: 1.6, color: ZypColors.text2),
        ),
      );
    } else if (widget.karaokeMode && !widget.selectionMode) {
      child = _buildKaraoke();
    } else {
      child = _buildList();
    }
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 250),
      // Only the new one: two lists cannot share the scroll controller.
      layoutBuilder: (current, _) => current ?? const SizedBox.shrink(),
      child: child,
    );
  }

  Widget _buildList() {
    return NotificationListener<ScrollUpdateNotification>(
      key: const ValueKey('list'),
      onNotification: (n) {
        if (n.dragDetails != null) {
          _handsOff = DateTime.now().add(_restAfterDrag);
        }
        return false;
      },
      child: ScrollablePositionedList.builder(
        itemCount: _lyrics.length,
        itemScrollController: _scroll,
        initialScrollIndex: _current < 0 ? 0 : _current,
        initialAlignment: _current <= 0 ? 0.0 : 0.25,
        padding: EdgeInsets.only(
            bottom: widget.bottomPadding, top: widget.topPadding),
        itemBuilder: (context, index) => _buildLine(index),
      ),
    );
  }

  Widget _buildLine(int index) {
    final line = _lyrics[index];
    if (line.words.isEmpty) return const SizedBox(height: 24);
    final selected = widget.selectedIndices.contains(index);
    final side = _side(line);
    final style = TextStyle(
      fontSize: line.background ? 17 : 24,
      fontWeight: line.background ? FontWeight.w600 : FontWeight.w700,
      height: 1.25,
    );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (widget.selectionMode) {
          widget.onLineToggled?.call(index);
        } else {
          _handsOff = DateTime(0);
          widget.onSeek?.call(line.time);
        }
      },
      onLongPress: () => widget.onLineLongPressed?.call(index),
      child: Align(
        alignment: _alignment(side),
        child: FractionallySizedBox(
          widthFactor: _isDuet ? 0.84 : 1,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            margin: EdgeInsets.only(
                left: 8, right: 8, top: line.background ? 0 : 2, bottom: 2),
            padding: EdgeInsets.symmetric(
                horizontal: 8, vertical: line.background ? 2 : 6),
            decoration: BoxDecoration(
              color: selected ? ZypColors.raised2 : Colors.transparent,
              borderRadius: BorderRadius.circular(ZypRadius.control),
            ),
            child: widget.selectionMode
                ? Text(
                    line.words,
                    textAlign: _textAlign(side),
                    style: style.copyWith(
                        color: selected ? ZypColors.text : ZypColors.text3),
                  )
                : _FillingLine(
                    line: line,
                    clock: _clock,
                    lit: _active.contains(index),
                    style: style,
                    textAlign: _textAlign(side),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _buildKaraoke() {
    LyricLine? lead(int from, int step) {
      for (var i = from; i >= 0 && i < _lyrics.length; i += step) {
        if (!_lyrics[i].background && _lyrics[i].words.isNotEmpty) {
          return _lyrics[i];
        }
      }
      return null;
    }

    final line = _current < 0 || _lyrics[_current].words.isEmpty
        ? null
        : _lyrics[_current];
    final previous = lead(_current - 1, -1);
    final next = lead(_current + 1, 1);
    final echoes = [
      for (var i = _current + 1;
          _current >= 0 && i < _lyrics.length && _lyrics[i].background;
          i++)
        i,
    ];
    LyricSide side(LyricLine l) => _isDuet ? _side(l) : LyricSide.center;
    Widget quiet(LyricLine l) => Align(
          alignment: _alignment(side(l)),
          child: Text(
            l.words,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: _textAlign(side(l)),
            style: const TextStyle(
              color: ZypColors.text3,
              fontSize: 20,
              height: 1.25,
              fontWeight: FontWeight.w600,
            ),
          ),
        );
    final waitFrom = line?.end ?? (_current < 0 ? Duration.zero : _lyrics[_current].time);
    final wait = next != null && next.time - waitFrom >= _longGap;

    return LayoutBuilder(
      key: const ValueKey('karaoke'),
      builder: (context, box) {
        final width = box.maxWidth - 40;
        final size = line == null
            ? 36.0
            : _karaokeSize(context, line.words, width, box.maxHeight * 0.45);
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 260),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween(begin: const Offset(0, 0.06), end: Offset.zero)
                  .animate(animation),
              child: child,
            ),
          ),
          child: Center(
            key: ValueKey(_current),
            // Very short windows (split screen) scroll instead of overflowing.
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (previous != null) ...[
                    quiet(previous),
                    const SizedBox(height: 28),
                  ],
                  if (line != null)
                    Align(
                      alignment: _alignment(side(line)),
                      child: _FillingLine(
                        line: line,
                        clock: _clock,
                        lit: true,
                        style: TextStyle(
                          fontSize: size,
                          height: 1.2,
                          fontWeight: FontWeight.w700,
                        ),
                        textAlign: _textAlign(side(line)),
                      ),
                    ),
                  for (final i in echoes)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Align(
                        alignment: _alignment(
                            _isDuet ? LyricSide.left : LyricSide.center),
                        child: _FillingLine(
                          line: _lyrics[i],
                          clock: _clock,
                          lit: true,
                          style: const TextStyle(
                            fontSize: 20,
                            height: 1.25,
                            fontWeight: FontWeight.w600,
                          ),
                          textAlign:
                              _isDuet ? TextAlign.left : TextAlign.center,
                        ),
                      ),
                    ),
                  if (wait)
                    Padding(
                      padding: EdgeInsets.only(top: line == null ? 0 : 20),
                      child: _Countdown(
                          clock: _clock, from: waitFrom, until: next.time),
                    ),
                  if (next != null) ...[
                    const SizedBox(height: 28),
                    quiet(next),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// The largest size at which [text] fits in [height].
  double _karaokeSize(
      BuildContext context, String text, double width, double height) {
    const sizes = [38.0, 34.0, 30.0, 26.0];
    for (final size in sizes) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(TextStyle(
              fontSize: size, height: 1.2, fontWeight: FontWeight.w700)),
        ),
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
      )..layout(maxWidth: width);
      final fits = painter.height <= height;
      painter.dispose();
      if (fits) return size;
    }
    return 22;
  }
}

Alignment _alignment(LyricSide side) => switch (side) {
      LyricSide.left => Alignment.centerLeft,
      LyricSide.center => Alignment.center,
      LyricSide.right => Alignment.centerRight,
    };

TextAlign _textAlign(LyricSide side) => switch (side) {
      LyricSide.left => TextAlign.left,
      LyricSide.center => TextAlign.center,
      LyricSide.right => TextAlign.right,
    };

/// A quiet line whose words brighten from left to right as they are sung.
class _FillingLine extends StatelessWidget {
  final LyricLine line;
  final ValueNotifier<Duration> clock;
  final bool lit;
  final TextStyle style;
  final TextAlign textAlign;

  const _FillingLine({
    required this.line,
    required this.clock,
    required this.lit,
    required this.style,
    required this.textAlign,
  });

  @override
  Widget build(BuildContext context) {
    final full = DefaultTextStyle.of(context).style.merge(style);
    final scaler = MediaQuery.textScalerOf(context);
    return TweenAnimationBuilder<double>(
      tween: Tween(end: lit ? 1 : 0),
      duration: const Duration(milliseconds: 300),
      builder: (context, shown, child) => CustomPaint(
        foregroundPainter: shown == 0
            ? null
            : _FillPainter(
                line: line,
                clock: clock,
                style: full.copyWith(
                    color: ZypColors.text.withValues(alpha: shown)),
                textAlign: textAlign,
                scaler: scaler,
              ),
        child: child,
      ),
      child: Text(
        line.words,
        textAlign: textAlign,
        style: style.copyWith(color: ZypColors.text3),
      ),
    );
  }
}

class _FillPainter extends CustomPainter {
  final LyricLine line;
  final ValueNotifier<Duration> clock;
  final TextStyle style;
  final TextAlign textAlign;
  final TextScaler scaler;

  _FillPainter({
    required this.line,
    required this.clock,
    required this.style,
    required this.textAlign,
    required this.scaler,
  }) : super(repaint: clock);

  @override
  void paint(Canvas canvas, Size size) {
    final now = clock.value;
    final painter = TextPainter(
      text: TextSpan(text: line.words, style: style),
      textAlign: textAlign,
      textDirection: TextDirection.ltr,
      textScaler: scaler,
    )..layout(minWidth: size.width, maxWidth: size.width);

    final sung = Path();
    var at = 0;
    for (final word in line.timed) {
      if (word.start > now) break;
      final end = (at + word.text.length).clamp(0, line.words.length);
      final length = (word.end - word.start).inMicroseconds;
      final part = length <= 0
          ? 1.0
          : ((now - word.start).inMicroseconds / length).clamp(0.0, 1.0);
      final boxes = painter.getBoxesForSelection(
          TextSelection(baseOffset: at, extentOffset: end));
      var left = boxes.fold(0.0, (w, b) => w + b.right - b.left) * part;
      for (final b in boxes) {
        final width = left.clamp(0.0, b.right - b.left);
        // A little over the top and bottom, for accents and tails.
        sung.addRect(
            Rect.fromLTRB(b.left, b.top - 4, b.left + width, b.bottom + 4));
        left -= width;
      }
      at = end;
    }
    canvas.save();
    canvas.clipPath(sung);
    painter.paint(canvas, Offset.zero);
    canvas.restore();
    painter.dispose();
  }

  @override
  bool shouldRepaint(_FillPainter old) =>
      old.line != line || old.style != style || old.textAlign != textAlign;
}

/// Three dots that go out one by one until the singing starts.
class _Countdown extends StatelessWidget {
  final ValueNotifier<Duration> clock;
  final Duration from;
  final Duration until;

  const _Countdown(
      {required this.clock, required this.from, required this.until});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Duration>(
      valueListenable: clock,
      builder: (context, now, _) {
        final left = (until - now).inMilliseconds;
        return Opacity(
          opacity: now < from || left <= 0 ? 0 : 1,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 3; i > 0; i--)
                Container(
                  width: 10,
                  height: 10,
                  margin: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: left > (i - 1) * 1000
                        ? ZypColors.text2
                        : ZypColors.controlOff,
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

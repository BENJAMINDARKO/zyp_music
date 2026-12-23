import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/services/story_script.dart';
import 'thread_look.dart';
import 'zyp_mark.dart';

/// The Stats story as a film: every slide is a room, and one gold thread runs
/// through all of them. It stitches through each slide's main word, draws that
/// slide's figure, then leads the camera into the next room. At the end the
/// camera pulls back and the whole thread is in view at once. The styles of
/// other weeks, months and years are a [ThreadLook] over the same film.
///
/// A frame depends only on a [StoryClock], so the screen, the shared pictures
/// and the exported video all draw exactly the same thing.

const storyThread = Color(0xFFFFC233);
const _cream = Color(0xFFFFF6E3);

/// Design units are [_w] wide; the height follows the screen.
const double _w = 360;
const double _edge = 28;
const double _rail = 14; // where the thread climbs beside the text

double _ease(double x) => Curves.easeInOutCubic.transform(x.clamp(0.0, 1.0));
double _out(double x) => Curves.easeOutCubic.transform(x.clamp(0.0, 1.0));

// ── Clock ─────────────────────────────────────────────────────────────────

/// Where the film is. Moves only when [advance] is called, so it can follow
/// the screen's frames or be stepped one video frame at a time.
class StoryClock {
  /// Slides, not counting the ending.
  final int rooms;
  double dwell;

  /// Beats a second of the song playing; the thread quivers to it.
  double beat;

  /// Whether a slide leads into the next by itself.
  bool autoPlay = true;

  StoryClock(this.rooms, {this.dwell = 12, this.beat = 104 / 60})
      : _on = List.filled(rooms + 1, 0),
        _exit = List.filled(rooms + 1, 0);

  static const _leave = 2.6, _pullBack = 4.2, _back = 1.1;

  /// How fast a slide draws itself: below 1 is slower, leaving time to read.
  static const _pace = 0.6;

  /// Seconds from slide [i] arriving to the one after it arriving, when it
  /// plays by itself; the last one takes in the ending, held for [endHold].
  double span(int i, double endHold) =>
      dwell + (i < rooms - 1 ? _leave : _pullBack + endHold);

  final List<double> _on; // seconds each slide has been drawing
  final List<double> _exit; // 0..1, how far the thread has run out of it
  int index = 0;
  double now = 0;
  double held = 0;
  double _cam = 0;
  int _going = 0;
  double _move = 0;

  bool get moving => _going != 0;

  /// Seconds slide [i] has been drawing itself, at its own pace.
  double shownFor(int i) => i >= 0 && i < _on.length ? _on[i] : 0;

  /// Where the camera is between slides: 2.5 is halfway from the third to
  /// the fourth. The ending is at [rooms].
  double get camera => _cam;
  bool get atEnd => index == rooms && !moving;

  /// How much of the current slide's time is used up.
  double get progress => _going > 0 ? 1 : (held / dwell).clamp(0.0, 1.0);

  /// A slide at rest, everything on it drawn.
  factory StoryClock.still(int rooms, int at) {
    final c = StoryClock(rooms)
      ..index = at
      .._cam = at.toDouble()
      ..held = 0
      ..now = 0.3;
    for (var i = 0; i <= at; i++) {
      c._on[i] = 60;
      c._exit[i] = i < at || at < rooms ? 1 : 0;
    }
    return c;
  }

  /// The whole film's length when it plays by itself, with the ending held
  /// for [endHold] seconds.
  double length(double endHold) =>
      rooms * dwell + (rooms - 1) * _leave + _pullBack + endHold;

  void next() {
    if (_going > 0) {
      // Tapped again on the way: arrive now and carry on.
      _exit[index] = 1;
      _arrive(index + 1);
    }
    if (index >= rooms) return;
    if (_going < 0) {
      // Was stepping back: arrive there first.
      index--;
      _cam = index.toDouble();
    }
    if (index == rooms - 1) _finishPassed();
    _going = 1;
    _move = 0;
    _on[index + 1] = 0;
    _exit[index + 1] = 0;
  }

  void back() {
    if (_going > 0) {
      _going = 0;
      index++;
    }
    if (_going < 0 || index == 0) return;
    _going = -1;
    _move = 0;
  }

  /// Straight to a slide with nothing moving, for reduced motion.
  void jump(int to) {
    index = to.clamp(0, rooms);
    _going = 0;
    _cam = index.toDouble();
    held = 0;
    for (var i = 0; i <= index; i++) {
      _on[i] = 60;
      _exit[i] = i < index ? 1 : 0;
    }
  }

  void advance(double dt) {
    now += dt;
    if (rooms > 0 && (index == rooms || index == rooms - 1 && _going > 0)) {
      _on[rooms - 1] += dt * _pace * 2;
    }
    if (_going > 0) {
      _move += dt;
      final last = index == rooms - 1;
      final total = last ? _pullBack : _leave;
      _exit[index] = max(_exit[index], _ease(_move / (total * 0.52)));
      _cam = index + _ease((_move - 0.3) / (total - 0.5));
      if (_move > total * (last ? 0.62 : 0.5)) _on[index + 1] += dt * _pace;
      if (_move >= total) _arrive(index + 1);
    } else if (_going < 0) {
      _move += dt;
      _cam = index - _ease(_move / _back);
      if (_move >= _back) _arrive(index - 1);
    } else {
      _on[index] += dt * _pace;
      if (autoPlay && index < rooms) {
        held += dt;
        if (held >= dwell) next();
      }
    }
  }

  /// The last sheet shows every slide, so those tapped past are drawn too.
  /// The last one is still on screen then: it draws itself out.
  void _finishPassed() {
    for (var i = 0; i < rooms - 1; i++) {
      _on[i] = max(_on[i], 60);
      _exit[i] = 1;
    }
  }

  void _arrive(int i) {
    index = i;
    _cam = i.toDouble();
    _going = 0;
    _move = 0;
    held = 0;
  }
}

// ── Film ──────────────────────────────────────────────────────────────────

/// Draws a story frame by frame from a [StoryClock].
abstract interface class StoryFilm {
  Size get size;
  void paint(Canvas canvas, StoryClock c);

  /// One frame as an image of [size].
  Future<ui.Image> render(StoryClock c);
}

class _Point {
  final Offset at;
  final Offset swing; // how far it moves with the beat
  const _Point(this.at, [this.swing = Offset.zero]);
}

class _Drawn {
  final List<_Point> points;
  final List<({int at, TextPainter text, Offset pos})> labels;
  final Rect? cover;
  final String? coverId;
  const _Drawn(this.points, this.labels, [this.cover, this.coverId]);
}

class _Word {
  final TextPainter painter;
  final Offset pos;
  const _Word(this.painter, this.pos);
}

class _Room {
  final Color color;
  final List<_Word> lead;
  final List<_Word> letters;
  final List<_Word> tail;
  final List<_Word> notes;
  final _Drawn figure;
  final List<_Point> line;
  final List<Offset> normals;
  final int stitchFrom, stitchTo, figureFrom, figureTo;

  /// Where a dashed thread shows, for each point of [line].
  late final List<bool> dashes = _dashesOf(line);
  _Room({
    required this.color,
    required this.lead,
    required this.letters,
    required this.tail,
    required this.notes,
    required this.figure,
    required this.line,
    required this.normals,
    required this.stitchFrom,
    required this.stitchTo,
    required this.figureFrom,
    required this.figureTo,
  });
}

/// 12 on, 9 off, measured along the line so its dashes stay where they are.
List<bool> _dashesOf(List<_Point> line) {
  var along = 0.0;
  return [
    for (var i = 0; i < line.length; i++)
      () {
        if (i > 0) along += (line[i].at - line[i - 1].at).distance;
        return along % 21 < 12;
      }(),
  ];
}

class ThreadFilm implements StoryFilm {
  /// Tests set a real font here; the app uses the phone's own.
  @visibleForTesting
  static String? fontFamily;

  /// The font every film draws in.
  static String? get font => fontFamily;

  final StoryScript script;
  late final ThreadLook look = ThreadLook.of(script.style);

  /// Pixels.
  @override
  final Size size;

  /// Covers by song id; drawn when there.
  final Map<String, ui.Image> covers;
  final int seed;

  /// Names the app at the foot of the frame, for pictures that leave it.
  final bool signed;

  late final double _h = _w * size.height / size.width;
  late final double _scale = size.width / _w;
  final double _top, _bottom;
  late final List<_Room> _cells;
  late final _Room _end;
  late final Rect _map; // where the pulled-back view sits

  /// Where each slide sits once the camera has pulled back, and how small.
  late final List<({Offset at, double scale})> _places;

  @visibleForTesting
  List<Rect> get places =>
      [for (final p in _places) p.at & Size(_w, _h) * p.scale];
  late final double _keyY;

  /// Laid out for a picture or a video to send, with the app's name on it.
  factory ThreadFilm.forFile({
    required StoryScript script,
    required Size size,
    required Map<String, ui.Image> covers,
    required int seed,
  }) =>
      ThreadFilm(
        script: script,
        size: size,
        top: size.width * 0.09,
        bottom: size.width * 0.1,
        covers: covers,
        seed: seed,
        signed: true,
      );

  /// [top] and [bottom] are kept clear, in pixels.
  ThreadFilm({
    required this.script,
    required this.size,
    double top = 0,
    double bottom = 0,
    this.covers = const {},
    this.seed = 0,
    this.signed = false,
  })  : _top = top * _w / size.width,
        _bottom = bottom * _w / size.width {
    final n = script.beats.length;
    // The ending's text takes the foot of the screen; the map the rest.
    final endKeyY = _h - _bottom - 92;
    _map = Rect.fromLTRB(24, _top + 8, _w - 24, endKeyY - 136);
    _places = _layOut(n, _map);
    // The main words of all slides share a height, under the longest lead.
    final tallest = [
      0.0,
      for (final b in script.beats)
        _flow(b.lead, 22, FontWeight.w500, Offset.zero, _w - _edge * 2).$2,
    ].reduce(max);
    _keyY = _top + tallest + 50;
    _cells = [for (var i = 0; i < n; i++) _room(i)];
    _end = _ending(endKeyY);
  }

  /// [n] slides as a full block in reading order. Rows hold as even a number
  /// as they can and each fills the width, so no corner stays empty.
  List<({Offset at, double scale})> _layOut(int n, Rect box) {
    if (n == 0) return const [];
    var best = <int>[];
    var bestWidth = 0.0, bestSmallest = 0.0;
    for (var rows = 1; rows <= n; rows++) {
      // The fuller rows come first.
      final counts = [
        for (var k = 0; k < rows; k++) n ~/ rows + (k < n % rows ? 1 : 0),
      ];
      final tall = counts.fold<double>(0, (h, c) => h + _h / _w / c);
      final width = min(box.width, box.height / tall);
      if (width / counts.first > bestSmallest) {
        bestSmallest = width / counts.first;
        bestWidth = width;
        best = counts;
      }
    }
    final height =
        best.fold<double>(0, (h, c) => h + bestWidth / c * _h / _w);
    final left = box.center.dx - bestWidth / 2;
    var y = box.center.dy - height / 2;
    final out = <({Offset at, double scale})>[];
    for (final c in best) {
      final w = bestWidth / c;
      for (var k = 0; k < c; k++) {
        out.add((at: Offset(left + k * w, y), scale: w / _w));
      }
      y += w * _h / _w;
    }
    return out;
  }

  double get _low => _h - _bottom - 14;

  // ── Text ───────────────────────────────────────────────────────────────

  static TextPainter _text(String t, double size, FontWeight weight,
          {double width = double.infinity,
          Color color = _cream,
          TextAlign align = TextAlign.left,
          int? lines}) =>
      TextPainter(
        text: TextSpan(
            text: t,
            style: TextStyle(
                fontFamily: fontFamily,
                fontSize: size, fontWeight: weight, color: color, height: 1.25)),
        textDirection: TextDirection.ltr,
        textAlign: align,
        maxLines: lines,
        ellipsis: lines == null ? null : '…',
      )..layout(maxWidth: width);

  /// [t] cut to one line of [width], so a count below it keeps its place.
  static String _fit(String t, double size, double width) {
    bool fits(String x) => _text(x, size, FontWeight.w700).width <= width;
    if (fits(t)) return t;
    var n = t.length - 1;
    while (n > 1 && !fits('${t.substring(0, n).trimRight()}…')) {
      n--;
    }
    return '${t.substring(0, n).trimRight()}…';
  }

  /// Sets [t] word by word, so words can arrive one after another.
  static (List<_Word>, double) _flow(
      String t, double size, FontWeight weight, Offset at, double width,
      {bool fromBottom = false}) {
    final space = size * 0.26;
    final line = size * 1.28;
    final words = <_Word>[];
    var x = 0.0, y = 0.0;
    for (final w in t.split(' ').where((w) => w.isNotEmpty)) {
      final p = _text(w, size, weight, width: width, lines: 1);
      if (x > 0 && x + p.width > width) {
        x = 0;
        y += line;
      }
      words.add(_Word(p, at + Offset(x, y)));
      x += p.width + space;
    }
    final height = y + line;
    if (!fromBottom) return (words, height);
    return ([
      for (final w in words) _Word(w.painter, w.pos - Offset(0, height)),
    ], height);
  }

  /// The main word, letter by letter, as large as fits on one line.
  static (List<_Word>, double, double) _keyed(String t, double centreY) {
    var size = 66.0;
    var p = _text(t, size, FontWeight.w800);
    const room = _w - _edge * 2;
    if (p.width > room) size = max(26, size * room / p.width);
    var s = t;
    p = _text(s, size, FontWeight.w800);
    while (p.width > room + 1 && s.characters.length > 2) {
      s = '${s.characters.skipLast(s.endsWith('…') ? 2 : 1)}…';
      p = _text(s, size, FontWeight.w800);
    }
    final letters = <_Word>[];
    var at = 0;
    for (final c in s.characters) {
      final boxes = p.getBoxesForSelection(
          TextSelection(baseOffset: at, extentOffset: at + c.length));
      at += c.length;
      if (boxes.isEmpty || c.trim().isEmpty) continue;
      letters.add(_Word(_text(c, size, FontWeight.w800),
          Offset(_edge + boxes.first.left, centreY - p.height / 2)));
    }
    return (letters, size, p.width);
  }

  // ── Rooms ──────────────────────────────────────────────────────────────

  _Room _room(int i) {
    final b = script.beats[i];
    final keyY = _keyY;
    final (lead, _) = _flow(b.lead, 22, FontWeight.w500,
        Offset(_edge, keyY - 38), _w - _edge * 2,
        fromBottom: true);
    final (letters, keySize, keyW) = _keyed(b.key, keyY);
    final (tail, tailH) = _flow(b.tail, 17, FontWeight.w400,
        Offset(_edge, keyY + keySize * 0.5 + 12), _w - _edge * 2);
    final tailEnd = keyY + keySize * 0.5 + 12 + tailH;

    final notes = <_Word>[];
    final notesH = b.notes.length * 22.0;
    for (var k = 0; k < b.notes.length; k++) {
      notes.add(_Word(
          _text(b.notes[k], 15, k == 0 ? FontWeight.w700 : FontWeight.w400,
              width: _w - _edge * 2, lines: 1),
          Offset(_edge, _low - 16 - notesH + k * 22)));
    }
    final box = Rect.fromLTRB(_edge + 6, tailEnd + 38, _w - _edge - 6,
        _low - 24 - (notesH == 0 ? 0 : notesH + 8));
    final figure = _draw(b.figure, box);

    // The way through the room, left to right.
    const keyL = _edge - 10;
    final keyR = _edge + keyW + 10;
    const near = _rail, far = _w - _rail;
    final path = figure.points;

    final line = <_Point>[];
    if (i == 0) {
      _curve(line, [Offset(0, keyY), Offset(keyL, keyY)]);
    } else {
      _curve(line, [
        Offset(0, _low),
        Offset(near - 2, _low - 16),
        Offset(near, _low - 60),
        Offset(near, keyY + 60),
        Offset(near - 2, keyY + 18),
        Offset(keyL, keyY),
      ]);
    }
    final stitchFrom = line.length;
    final stitches = max(2, (keyW / (keySize * 0.95)).round());
    for (var k = 1; k <= stitches * 14; k++) {
      final u = k / (stitches * 14);
      line.add(_Point(Offset(keyL + (keyR - keyL) * u,
          keyY + sin(u * stitches * pi) * keySize * 0.24)));
    }
    final stitchTo = line.length;
    final start = path.first.at;
    final gap = tailEnd + 16;
    _curve(line, [
      Offset(keyR, keyY),
      Offset(far, min(keyY + 44, gap - 30)),
      Offset(far - 4, gap - 14),
      Offset(far - 40, gap + 4),
      Offset(_w / 2, gap + 4),
      Offset(near + 50, gap + 6),
      Offset(near + 10, min(gap + 30, (gap + start.dy) / 2)),
      start,
    ]);
    final figureFrom = line.length;
    line.addAll(path);
    final figureTo = line.length;
    final end = path.last.at;
    final crosses = (end.dx - far).abs() > _w * 0.6;
    // Notes stand in the way: keep to the edge until below them.
    final under = notes.isEmpty
        ? [Offset(near + 8, (end.dy + _low) / 2)]
        : [
            Offset(near + 6, _low - notesH - 20),
            Offset(near + 6, _low - 22),
          ];
    if (crosses) {
      // The figure ended on the side it began: cross under it.
      _curve(line, [
        end,
        ...under,
        Offset(near + 46, _low),
        Offset(_w / 2, _low + 4),
        Offset(_w, _low),
      ]);
    } else {
      _curve(line, [
        end,
        Offset(far - 8, (end.dy + _low) / 2),
        Offset(_w, _low),
      ]);
    }
    return _Room(
      color: look.rooms[(i + seed) % look.rooms.length],
      lead: lead,
      letters: letters,
      tail: tail,
      notes: notes,
      figure: figure,
      line: line,
      normals: _normals(line),
      stitchFrom: stitchFrom,
      stitchTo: stitchTo,
      figureFrom: figureFrom,
      figureTo: figureTo,
    );
  }

  _Room _ending(double keyY) {
    final b = script.ending;
    final (lead, _) = _flow(b.lead, 20, FontWeight.w500,
        Offset(_edge, keyY - 30), _w - _edge * 2,
        fromBottom: true);
    final (letters, keySize, keyW) = _keyed(b.key, keyY);
    final (tail, _) = _flow(b.tail, 16, FontWeight.w400,
        Offset(_edge, keyY + keySize * 0.5 + 10), _w - _edge * 2);
    final line = <_Point>[];
    var from = Offset(_w / 2, _top);
    if (_cells.isNotEmpty) {
      final last = _cells.last;
      from = _places.last.at + last.line.last.at * _places.last.scale;
    }
    _curve(line, [
      from,
      if (from.dx > _w / 2) ...[
        Offset(from.dx, _map.bottom + 4),
        Offset(from.dx - 30, _map.bottom + 24),
        Offset(_w / 2, _map.bottom + 28),
        Offset(50, _map.bottom + 30),
      ],
      Offset(_rail, _map.bottom + 60),
      Offset(_rail - 2, keyY - 24),
      Offset(_edge - 10, keyY),
    ]);
    final stitchFrom = line.length;
    final stitches = max(2, (keyW / (keySize * 0.95)).round());
    for (var k = 1; k <= stitches * 14; k++) {
      final u = k / (stitches * 14);
      line.add(_Point(Offset(_edge - 10 + (keyW + 20) * u,
          keyY + sin(u * stitches * pi) * keySize * 0.24)));
    }
    final to = line.length;
    return _Room(
      color: look.night,
      lead: lead,
      letters: letters,
      tail: tail,
      notes: const [],
      figure: const _Drawn([], []),
      line: line,
      normals: _normals(line),
      stitchFrom: stitchFrom,
      stitchTo: to,
      figureFrom: to,
      figureTo: to,
    );
  }

  /// Adds a smooth curve through [p], skipping its first point when the line
  /// is already there.
  static void _curve(List<_Point> line, List<Offset> p, {double step = 4}) {
    if (line.isEmpty) line.add(_Point(p.first));
    for (var i = 0; i < p.length - 1; i++) {
      final a = i == 0 ? p[0] : p[i - 1];
      final b = p[i], c = p[i + 1];
      final d = i + 2 < p.length ? p[i + 2] : c;
      final len = (c - b).distance;
      if (len < 0.01) continue;
      // Handles no longer than a third of the span, so tight corners next to
      // long runs don't loop over themselves.
      Offset handle(Offset v) {
        final t = v / 6;
        final most = len / 3;
        return t.distance > most ? t / t.distance * most : t;
      }

      final h1 = b + handle(c - a), h2 = c - handle(d - b);
      final n = max(3, (len / step).ceil());
      for (var k = 1; k <= n; k++) {
        final t = k / n, u = 1 - t;
        line.add(_Point(b * (u * u * u) +
            h1 * (3 * u * u * t) +
            h2 * (3 * u * t * t) +
            c * (t * t * t)));
      }
    }
  }

  static List<Offset> _normals(List<_Point> l) => [
        for (var i = 0; i < l.length; i++)
          () {
            final d = l[min(i + 1, l.length - 1)].at - l[max(i - 1, 0)].at;
            final len = d.distance;
            return len == 0 ? Offset.zero : Offset(-d.dy, d.dx) / len;
          }(),
      ];

  // ── Figures ────────────────────────────────────────────────────────────

  static ({int at, TextPainter text, Offset pos}) _label(
      int at, String t, Offset anchor,
      {double size = 14,
      double width = 96,
      FontWeight weight = FontWeight.w600,
      Alignment align = Alignment.bottomCenter}) {
    final p = _text(t, size, weight,
        width: width, align: TextAlign.center, lines: 2);
    final x = anchor.dx - p.width * (align.x + 1) / 2;
    return (
      at: at,
      text: p,
      pos: Offset(x.clamp(_edge - 6, _w - _edge + 6 - p.width).toDouble(),
          anchor.dy - p.height * (align.y + 1) / 2),
    );
  }

  static _Drawn _draw(StoryFigure? f, Rect r) => switch (f) {
        PluckFigure() => _pluck(f, r),
        PetalsFigure() => _petals(f, r),
        DayRingFigure() => _ring(f, r),
        DaysFigure() => _days(f, r),
        RouteFigure() => _route(f, r),
        StemsFigure() => _stems(f, r),
        LanesFigure() => _lanes(f, r),
        LoopsFigure() => _loops(f, r),
        StrokesFigure() => _strokes(f, r),
        StepFigure() => _steps(f, r),
        BarsFigure() => _bars(f, r),
        HeartbeatFigure() => _heart(f, r),
        CalmToWildFigure() => _calmToWild(f, r),
        ArcFigure() => _arc(f, r),
        SpiralFigure() => _spiral(f, r),
        LinksFigure() => _links(f, r),
        MeanderFigure() => _meander(f, r),
        RaysFigure() => _rays(f, r),
        null => _Drawn([_Point(r.centerLeft), _Point(r.centerRight)], const []),
      };

  static _Drawn _pluck(PluckFigure f, Rect r) {
    final side = min(min(r.width * 0.62, r.height * 0.8), 210.0);
    final cover = Rect.fromCenter(center: r.center, width: side, height: side);
    final amp = min(r.height * 0.42, side * 0.56);
    final p = <_Point>[];
    for (var k = 0; k <= 320; k++) {
      final u = k / 320;
      final env = pow(sin(pi * u), 2) * exp(-2.2 * (u - 0.32).abs());
      final y = sin(u * pi * 2 * 8) * env * amp;
      p.add(_Point(Offset(r.left + r.width * u, r.center.dy + y * 0.72),
          Offset(0, y * 0.28)));
    }
    return _Drawn(p, const [], cover, f.song.id);
  }

  static _Drawn _petals(PetalsFigure f, Rect r) {
    final n = f.petals.clamp(2, 14);
    final c = r.center;
    final rad = min(r.width, r.height) / 2;
    final p = <_Point>[];
    final line = <_Point>[];
    _curve(line, [r.centerLeft, Offset((r.left + c.dx) / 2, c.dy + 4), c]);
    p.addAll(line);
    final half = min(pi / n * 0.86, 0.62);
    for (var i = 0; i < n; i++) {
      // Start between the way in and the way out.
      final a = pi + (i + 0.5) * 2 * pi / n;
      for (var k = 1; k <= 48; k++) {
        final u = k / 48;
        final len = sin(pi * u);
        final ang = a + (u - 0.5) * 2 * half;
        final d = Offset(cos(ang), sin(ang)) * rad * pow(len, 0.8).toDouble();
        p.add(_Point(c + d * 0.95, d * 0.05));
      }
    }
    final out = <_Point>[_Point(c)];
    _curve(out, [c, Offset((r.right + c.dx) / 2, c.dy + 4), r.centerRight]);
    p.addAll(out.skip(1));
    return _Drawn(p, const [],
        Rect.fromCircle(center: c, radius: rad * 0.30), f.song.id);
  }

  static _Drawn _ring(DayRingFigure f, Rect r) {
    final c = r.center;
    final outer = min(r.width, r.height) / 2 - 2;
    final base = outer * 0.5;
    final top = max(1, f.plays.reduce(max));
    final p = <_Point>[];
    const per = 16;
    // From 6 pm, on the left, once round the clock.
    for (var k = 0; k <= 24 * per; k++) {
      final pos = 18 + k / per;
      final h = pos.round() % 24;
      final off = (pos - pos.round()).abs() * 2; // 0 on the hour, 1 between
      final spike = (outer - base) * f.plays[h] / top * pow(1 - off, 1.6);
      final a = pos / 24 * 2 * pi - pi / 2;
      final d = Offset(cos(a), sin(a));
      p.add(_Point(c + d * (base + spike * 0.9), d * (spike * 0.1 + 1)));
    }
    final labels = [
      for (final (h, t) in const [(0, '12 am'), (6, '6 am'), (12, '12 pm'), (18, '6 pm')])
        _label(
            ((h - 18) % 24) * per,
            t,
            c +
                Offset(cos(h / 24 * 2 * pi - pi / 2), sin(h / 24 * 2 * pi - pi / 2)) *
                    base *
                    0.64,
            size: 12,
            align: Alignment.center),
    ];
    return _Drawn(p, labels);
  }

  static _Drawn _days(DaysFigure f, Rect r) {
    final n = f.days.length;
    final top = max(1, f.days.map((d) => d.plays).reduce(max));
    final w = r.width / n;
    final y0 = r.center.dy - 8;
    final amp = min(r.height / 2 - 24, 150.0);
    final p = <_Point>[];
    final labels = <({int at, TextPainter text, Offset pos})>[];
    final waves = n <= 4 ? 5 : n <= 8 ? 3 : n <= 14 ? 2 : 1;
    for (var i = 0; i < n; i++) {
      final x = r.left + i * w;
      final per = max(24, 160 ~/ n + waves * 10);
      for (var k = 0; k < per; k++) {
        final u = k / per;
        final y = sin(u * 2 * pi * waves) * sin(pi * u) * amp * f.days[i].plays / top;
        p.add(_Point(Offset(x + w * u, y0 + y * 0.8), Offset(0, y * 0.2)));
      }
      if (n <= 8 || i % (n / 7).ceil() == 0) {
        labels.add(_label(
            p.length - per ~/ 2,
            n <= 8 ? '${f.days[i].label}\n${f.days[i].plays}' : f.days[i].label,
            Offset(x + w / 2, r.bottom),
            size: 13,
            width: max(w * 1.6, 34)));
      }
    }
    p.add(_Point(Offset(r.right, y0)));
    return _Drawn(p, labels);
  }

  static _Drawn _route(RouteFigure f, Rect r) {
    final n = f.places.length;
    final p = <_Point>[];
    final labels = <({int at, TextPainter text, Offset pos})>[];
    final stops = [
      for (var i = 0; i < n; i++)
        Offset(
            r.left + 14 + (r.width - 28) * (i.isEven ? 0.14 : 0.8) +
                sin(i * 2.4) * 18,
            r.top + 34 + (r.height - 52) * i / max(1, n - 1)),
    ];
    _curve(p, [Offset(r.left - 6, stops.first.dy + 6), stops.first]);
    for (var i = 0; i < n; i++) {
      final c = stops[i];
      // A small knot marks the stop.
      for (var k = 1; k <= 20; k++) {
        final a = k / 20 * 2 * pi;
        p.add(_Point(c + Offset(sin(a), cos(a) - 1) * 6));
      }
      labels.add(_label(p.length - 1, f.places[i],
          // With only two stops the thread falls past the last one's name.
          c + (n == 2 && i == 1 ? const Offset(8, 10) : Offset(i.isEven ? -2 : 2, -18)),
          size: 16,
          width: 150,
          align: n == 2 && i == 1 ? Alignment.topRight : Alignment.bottomCenter));
      if (i < n - 1) {
        final d = stops[i + 1] - c;
        for (var k = 1; k <= 40; k++) {
          final u = k / 40;
          final lift = sin(pi * u) * min(42.0, d.distance * 0.2);
          p.add(_Point(c + d * u + Offset(0, lift * 0.85), Offset(0, lift * 0.15)));
        }
      }
    }
    final out = <_Point>[p.last];
    _curve(out, [stops.last, r.bottomRight]);
    p.addAll(out.skip(1));
    return _Drawn(p, labels);
  }

  static _Drawn _stems(StemsFigure f, Rect r) {
    // Tallest second, so tall and short take turns and names have room.
    final s = [...f.stems];
    if (s.length > 2) s.insert(1, s.removeAt(0));
    if (s.length > 3) s.add(s.removeAt(2));
    final top = max(1, s.map((x) => x.plays).reduce(max));
    final n = s.length;
    final w = r.width / n;
    final ground = r.bottom - 4;
    final tallest = r.height - 78;
    final p = <_Point>[_Point(Offset(r.left, ground))];
    final labels = <({int at, TextPainter text, Offset pos})>[];
    for (var i = 0; i < n; i++) {
      final x = r.left + w * (i + 0.5);
      final rank = f.stems.indexOf(s[i]);
      final h = tallest *
          (0.22 + 0.78 * s[i].plays / top) *
          (1 - rank * 0.07);
      final sway = (i.isEven ? 1 : -1) * 9.0;
      final bloom = 18.0 - rank * 1.5;
      final head = Offset(x + sway, ground - h);
      _curve(p, [
        p.last.at,
        Offset(x - w * 0.3, ground),
        Offset(x - 3, ground - 14),
        Offset(x - sway * 0.6, ground - h * 0.55),
        head + Offset(0, bloom),
      ]);
      // The flower: five small petals without lifting the thread.
      for (var k = 1; k <= 90; k++) {
        final a = k / 90 * 2 * pi;
        final rr = bloom * (0.62 + 0.38 * cos(5 * a));
        final d = Offset(sin(a), cos(a)) * rr;
        p.add(_Point(head + d, d * 0.12 + Offset(sway * 0.12, 0)));
      }
      labels.add(_label(
          p.length - 60,
          '${_fit(s[i].label, 14, w + 4)}\n${s[i].plays}',
          head - Offset(0, bloom + 7),
          size: 14,
          width: w + 14));
      _curve(p, [
        head + Offset(0, bloom),
        Offset(x - sway * 0.6 + 4, ground - h * 0.55),
        Offset(x + 4, ground - 14),
        Offset(x + w * 0.3, ground),
      ]);
    }
    _curve(p, [p.last.at, Offset(r.right, ground)]);
    return _Drawn(p, labels);
  }

  static _Drawn _lanes(LanesFigure f, Rect r) {
    final hi = r.top + r.height * 0.28, lo = r.top + r.height * 0.78;
    final share = f.topShare.clamp(0.0, 1.0);
    final p = <_Point>[];
    for (var k = 0; k <= 360; k++) {
      final u = k / 360;
      final phase = u * 5 % 1;
      // Up for [share] of every turn, with soft corners.
      double soft(double x) => 1 / (1 + exp(-x * 26));
      final up = share >= 0.999
          ? 1.0
          : share <= 0.001
              ? 0.0
              : soft(phase - 0.0) * soft(share - phase) + soft(phase - 1.0);
      final ripple = sin(u * 2 * pi * 20) * 5;
      p.add(_Point(
          Offset(r.left + r.width * u, lo + (hi - lo) * up + ripple * 0.5),
          Offset(0, ripple * 0.5)));
    }
    return _Drawn(p, [
      _label(50, f.top, Offset(r.center.dx, hi - 18), size: 20, width: 200),
      _label(110, f.bottom, Offset(r.center.dx, lo + 18),
          size: 20, width: 200, align: Alignment.topCenter),
    ]);
  }

  static _Drawn _loops(LoopsFigure f, Rect r) {
    final n = f.loops.clamp(2, 8);
    final rad = min(r.width / (n + 1) * 0.72, r.height * 0.3);
    final p = <_Point>[];
    final total = n * 60;
    for (var k = 0; k <= total; k++) {
      final u = k / total;
      final a = u * n * 2 * pi - pi / 2;
      final env = min(1.0, min(u, 1 - u) * n * 1.6);
      p.add(_Point(
          Offset(r.left + r.width * u + cos(a) * rad * env,
              r.center.dy + rad * 0.9 - (sin(a) + 1) * rad * 1.3 * env),
          Offset(0, -(sin(a) + 1) * 3)));
    }
    return _Drawn(p, [
      for (var i = 0; i < n; i++)
        _label((i + 1) * 60 - 1, '${i + 1}',
            Offset(r.left + r.width * (i + 0.5) / n, r.center.dy + rad + 14),
            size: 15, align: Alignment.topCenter),
    ]);
  }

  static _Drawn _strokes(StrokesFigure f, Rect r) {
    const n = 10;
    final done = (f.finished.clamp(0.0, 1.0) * n).round();
    final ground = r.bottom - 10;
    final tall = min(r.height - 30, 230.0);
    final w = r.width / n;
    final p = <_Point>[];
    for (var i = 0; i < n; i++) {
      // Spread the short ones through the row.
      final full = ((i + 1) * done ~/ n) > (i * done ~/ n);
      final h = full ? tall : tall * 0.28;
      for (var k = 0; k < 28; k++) {
        final u = k / 28;
        final y = pow(sin(pi * u), 0.7).toDouble() * h;
        p.add(_Point(Offset(r.left + (i + u) * w, ground - y * 0.96),
            Offset(0, -y * 0.04)));
      }
    }
    p.add(_Point(Offset(r.right, ground)));
    return _Drawn(p, const []);
  }

  static _Drawn _steps(StepFigure f, Rect r) {
    final top = max(1.0, max(f.then, f.now));
    double y(double v) => r.bottom - 40 - (r.height - 110) * v / top;
    final a = Offset(r.left + r.width * 0.22, y(f.then));
    final b = Offset(r.left + r.width * 0.78, y(f.now));
    final p = <_Point>[];
    _curve(p, [
      Offset(r.left, a.dy),
      a,
      Offset(r.center.dx - 12, a.dy + (b.dy - a.dy) * 0.12),
      Offset(r.center.dx + 12, a.dy + (b.dy - a.dy) * 0.88),
      b,
      Offset(r.right, b.dy),
    ]);
    return _Drawn(p, [
      _label((p.length * 0.15).round(), '${f.then.round()}${f.unit}\n${f.thenLabel}',
          a - const Offset(0, 14), size: 18, width: 120),
      _label((p.length * 0.85).round(), '${f.now.round()}${f.unit}\n${f.nowLabel}',
          b - const Offset(0, 14), size: 18, width: 120),
    ]);
  }

  /// Out and back once a row, as far as the number behind it.
  static _Drawn _bars(BarsFigure f, Rect r) {
    final n = f.bars.length;
    final top = max(1, f.bars.map((b) => b.plays).reduce(max));
    final row = min((r.height - 14) / n, 74.0);
    final y0 = r.center.dy - 7 - row * n / 2;
    final p = <_Point>[_Point(Offset(r.left, y0 + 30))];
    final labels = <({int at, TextPainter text, Offset pos})>[];
    for (var i = 0; i < n; i++) {
      final y = y0 + i * row + 30;
      final x = r.left + max(26.0, r.width * f.bars[i].plays / top);
      labels.add(_label(p.length + 8, '${f.bars[i].label}, ${f.bars[i].plays}',
          Offset(r.left + 10, y - 8),
          size: 15, width: r.width - 10, align: Alignment.bottomLeft));
      _curve(p, [
        p.last.at,
        Offset(r.left + 6, y),
        Offset(x - 8, y),
        Offset(x, y + 6),
        Offset(x - 8, y + 12),
        Offset(r.left + 8, y + 12),
        Offset(r.left, y + 22),
      ]);
    }
    // Off along the foot of the page, clear of the names.
    final foot = min(y0 + n * row + 24, r.bottom + 10);
    _curve(p, [
      p.last.at,
      Offset(r.left + 14, foot),
      Offset(r.center.dx, foot + 3),
      Offset(r.right, foot - 2),
    ]);
    return _Drawn(p, labels);
  }

  /// A heart trace with one peak a beat.
  static _Drawn _heart(HeartbeatFigure f, Rect r) {
    final n = f.beats.clamp(3, 16);
    final amp = min(r.height * 0.36, 120.0);
    final p = <_Point>[];
    const shape = [
      (0.0, 0.0), (0.22, 0.0), (0.3, 0.12), (0.38, 0.0), (0.44, -0.16),
      (0.52, 1.0), (0.6, -0.42), (0.67, 0.0), (0.8, 0.16), (0.92, 0.0),
    ];
    for (var i = 0; i < n; i++) {
      for (var k = 0; k < shape.length; k++) {
        final a = shape[k];
        final b = k + 1 < shape.length ? shape[k + 1] : (1.0, 0.0);
        for (var j = 0; j < 5; j++) {
          final u = j / 5;
          final y = -(a.$2 + (b.$2 - a.$2) * u) * amp;
          p.add(_Point(
              Offset(r.left + r.width * (i + a.$1 + (b.$1 - a.$1) * u) / n,
                  r.center.dy + y * 0.8),
              Offset(0, y * 0.2)));
        }
      }
    }
    p.add(_Point(r.centerRight));
    return _Drawn(p, const []);
  }

  /// Still water on the left, a storm on the right.
  static _Drawn _calmToWild(CalmToWildFigure f, Rect r) {
    final amp = min(r.height * 0.36, 130.0);
    final y0 = r.center.dy - 24;
    final p = <_Point>[];
    for (var k = 0; k <= 420; k++) {
      final u = k / 420;
      final force = f.calm + (f.wild - f.calm) * u * u;
      final y = sin(2 * pi * (2 * u + 9 * u * u * u)) *
          amp * force * min(1.0, min(u, 1 - u) * 14);
      p.add(_Point(Offset(r.left + r.width * u, y0 + y * 0.8), Offset(0, y * 0.2)));
    }
    return _Drawn(p, [
      _label(60, f.calmLabel, Offset(r.left, r.bottom),
          size: 14, width: 124, align: Alignment.bottomLeft),
      _label(390, f.wildLabel, Offset(r.right, r.bottom),
          size: 14, width: 124, align: Alignment.bottomRight),
    ]);
  }

  /// The sun's way across the day, with a knot at each part of it.
  static _Drawn _arc(ArcFigure f, Rect r) {
    final n = f.stops.length;
    final rx = r.width / 2 - 34, ry = min(r.height * 0.56, 190.0);
    final c = Offset(r.center.dx, r.center.dy + ry * 0.42);
    Offset on(double u) =>
        c - Offset(cos(pi * u) * rx, sin(pi * u) * ry);
    final p = <_Point>[];
    final labels = <({int at, TextPainter text, Offset pos})>[];
    _curve(p, [Offset(r.left - 4, c.dy + 8), on(0)]);
    for (var i = 0; i < n; i++) {
      final at = on(n == 1 ? 0.5 : i / (n - 1));
      for (var k = 1; k <= 24; k++) {
        final a = k / 24 * 2 * pi;
        p.add(_Point(at + Offset(sin(a), cos(a) - 1) * 7));
      }
      final low = i == 0 || i == n - 1;
      labels.add(_label(p.length - 1, f.stops[i],
          at + Offset(0, low ? 16 : -24),
          size: 14,
          width: 116,
          align: low ? Alignment.topCenter : Alignment.bottomCenter));
      if (i < n - 1) {
        for (var k = 1; k <= 50; k++) {
          p.add(_Point(on((i + k / 50) / (n - 1))));
        }
      }
    }
    final out = <_Point>[p.last];
    _curve(out, [p.last.at, Offset(r.right + 4, c.dy + 8)]);
    p.addAll(out.skip(1));
    return _Drawn(p, labels);
  }

  /// Wound up from the middle, one turn for each.
  static _Drawn _spiral(SpiralFigure f, Rect r) {
    final n = f.turns.clamp(2, 16);
    final rad = min(r.width, r.height) / 2 - 4;
    final c = r.center;
    final p = <_Point>[];
    for (var k = 0; k <= n * 44; k++) {
      final u = k / (n * 44);
      final a = u * n * 2 * pi;
      final d = Offset(cos(a), sin(a)) * (6 + (rad - 6) * u);
      p.add(_Point(c + d * 0.97, d * 0.03));
    }
    _curve(p, [p.last.at, r.centerRight]);
    return _Drawn(p, const []);
  }

  /// A chain, one link a day.
  static _Drawn _links(LinksFigure f, Rect r) {
    final n = f.links.clamp(2, 31);
    final perRow = n <= 8 ? n : (n / (n / 7).ceil()).ceil();
    final rows = (n / perRow).ceil();
    final rad = min(r.width / (perRow * 1.5 + 0.5), min(r.height / rows * 0.8, 90.0)) / 2;
    final p = <_Point>[];
    for (var i = 0; i < n; i++) {
      final row = i ~/ perRow, k = i % perRow;
      final rtl = row.isOdd;
      final slot = r.width / perRow;
      final x = r.left + slot * ((rtl ? perRow - 1 - k : k) + 0.5);
      final y = r.center.dy + (row - (rows - 1) / 2) * rad * 3 +
          sin((k + 0.5) / perRow * pi) * rad * 0.5;
      final from = rtl ? 0.0 : pi; // the side the thread comes in on
      final side = Offset(x, y) + Offset(cos(from), sin(from)) * rad * 1.25;
      p.isEmpty ? p.add(_Point(side)) : _curve(p, [p.last.at, side]);
      // Once and a half round: in on one side, out on the other.
      for (var j = 1; j <= 54; j++) {
        final a = from + j / 36 * 2 * pi;
        final d = Offset(cos(a) * 1.25, sin(a)) * rad;
        p.add(_Point(Offset(x, y) + d * 0.97, d * 0.03));
      }
    }
    return _Drawn(p, const []);
  }

  /// A long river down the page with a ripple for every song.
  static _Drawn _meander(MeanderFigure f, Rect r) {
    final n = f.ripples.clamp(3, 105);
    final rows = n <= 12 ? 1 : n <= 45 ? 3 : n <= 75 ? 5 : 7;
    final gap = min(r.height / rows, 72.0);
    final amp = min(gap * 0.3, 20.0);
    final p = <_Point>[];
    var done = 0;
    for (var i = 0; i < rows; i++) {
      final here = (n * (i + 1) / rows).round() - done;
      done += here;
      final y = r.center.dy + (i - (rows - 1) / 2) * gap;
      for (var k = 0; k <= here * 14; k++) {
        final u = k / (here * 14);
        final w = sin(u * here * 2 * pi) * amp * min(1.0, min(u, 1 - u) * here * 2);
        final x = i.isOdd ? r.right - 12 - (r.width - 24) * u : r.left + 12 + (r.width - 24) * u;
        p.add(_Point(Offset(x, y + w * 0.8), Offset(0, w * 0.2)));
      }
      if (i < rows - 1) {
        final side = i.isOdd ? -1.0 : 1.0;
        final from = p.last.at;
        for (var k = 1; k <= 20; k++) {
          final a = k / 20 * pi;
          p.add(_Point(Offset(from.dx + side * sin(a) * 16, y + gap * (1 - cos(a)) / 2)));
        }
      }
    }
    return _Drawn(p, const []);
  }

  /// A spark in every direction, one for each.
  static _Drawn _rays(RaysFigure f, Rect r) {
    final n = f.rays.clamp(3, 48);
    final c = r.center;
    final rad = min(r.width, r.height) / 2 - 8;
    final p = <_Point>[];
    _curve(p, [r.centerLeft, c - Offset(rad * 0.22, 0)]);
    for (var i = 0; i < n; i++) {
      final a = pi + (i + 0.5) * 2 * pi / n;
      final d = Offset(cos(a), sin(a));
      final far = rad * (0.66 + 0.34 * ((i * 37 % 11) / 10));
      for (var k = 1; k <= 24; k++) {
        final u = k / 24;
        final reach = rad * 0.22 + (far - rad * 0.22) * sin(pi * u);
        final turn = a + (u - 0.5) * 2 * pi / n;
        final at = Offset(cos(turn), sin(turn)) * reach;
        p.add(_Point(c + at, d * reach * 0.05));
      }
    }
    _curve(p, [p.last.at, r.centerRight]);
    return _Drawn(p, const []);
  }

  // ── Painting ───────────────────────────────────────────────────────────

  @override
  void paint(Canvas canvas, StoryClock c) {
    canvas.save();
    canvas.scale(_scale);
    canvas.clipRect(Rect.fromLTWH(0, 0, _w, _h));
    canvas.drawColor(look.night, BlendMode.src);
    final n = _cells.length;
    final cam = c._cam.clamp(0.0, n.toDouble());

    // Camera: between rooms it slides along the row they make. After the last
    // one it pulls back; only that one is in view then, so the others can take
    // their places on the map around it.
    final back = n > 0 && cam > n - 1;
    final last = back ? _places.last : null;
    final zoom = back ? exp(log(last!.scale) * (cam - (n - 1))) : 1.0;
    // The last room's corner goes straight to its place, in step with the
    // scale, so it reads as one pull back.
    final corner =
        back ? last!.at * ((1 - zoom) / (1 - last.scale)) : Offset.zero;
    for (var i = 0; i < n; i++) {
      final room = _cells[i];
      final at = back
          ? corner + (_places[i].at - last!.at) * (zoom / last.scale)
          : Offset((i - cam) * _w, 0);
      final scale = back ? _places[i].scale * zoom / last!.scale : 1.0;
      if (!(at & Size(_w, _h) * scale).overlaps(Offset.zero & Size(_w, _h))) {
        continue;
      }
      canvas.save();
      canvas.translate(at.dx, at.dy);
      canvas.scale(scale);
      canvas.clipRect(Rect.fromLTWH(0, 0, _w, _h), doAntiAlias: false);
      canvas.drawRect(Rect.fromLTWH(-1, -1, _w + 2, _h + 2),
          Paint()..color = room.color);
      look.pattern?.call(canvas, Size(_w, _h), i, room.color, look.night);
      // A little heavier when small, but never over the words.
      _paintRoom(canvas, room, c._on[i], c._exit[i], c, 1 / pow(scale, 0.25));
      canvas.restore();
    }
    if (cam > n - 1 && c._on[n] > 0) {
      _paintRoom(canvas, _end, c._on[n], 0, c, 1);
    }
    if (signed) {
      const mh = 16.0;
      paintZypMark(canvas, Offset(_w / 2 - zypMarkWidth(mh) / 2, _h - 12 - mh), mh);
    }
    canvas.restore();
  }

  /// How far along the line the needle is after [t] seconds in the room.
  static double _needle(_Room r, double t, double exit) {
    const enter = 0.45, stitch = 1.5, swoop = 2.1, draw = 4.4;
    double leg(double a, double b, num from, num to, [bool soft = false]) {
      final u = ((t - a) / (b - a)).clamp(0.0, 1.0);
      return from + (to - from) * (soft ? Curves.easeInOutSine.transform(u) : u);
    }

    final at = t < enter
        ? leg(0, enter, 0, r.stitchFrom)
        : t < stitch
            ? leg(enter, stitch, r.stitchFrom, r.stitchTo)
            : t < swoop
                ? leg(stitch, swoop, r.stitchTo, r.figureFrom)
                : leg(swoop, draw, r.figureFrom, r.figureTo, true);
    return at + (r.line.length - 1 - at) * exit;
  }

  void _paintRoom(Canvas canvas, _Room r, double t, double exit, StoryClock c,
      double thick) {
    if (t <= 0) return;
    final needle = _needle(r, t, exit).clamp(0.0, r.line.length - 1.0);
    final beats = c.now * c.beat;
    final pulse = exp(-(beats % 1) * 4);
    final swing = cos(beats * pi) * 0.5 + pulse * 0.5;

    // Where the thread is now: its shape, swaying with the beat, and a
    // shiver that runs along it.
    final shown = needle.floor() + 1;
    final pts = List<Offset>.generate(shown, (i) {
      final p = r.line[i];
      final inWord = i >= r.stitchFrom && i < r.stitchTo;
      final shiver =
          inWord ? 0.0 : sin(i * 0.16 - c.now * 9) * (0.5 + pulse * 1.3);
      return p.at + p.swing * swing + r.normals[i] * shiver;
    });
    if (shown < r.line.length) {
      pts.add(Offset.lerp(
          pts.last, r.line[shown].at + r.line[shown].swing * swing, needle - shown + 1)!);
    }

    const full = 4.2;
    final width = full * thick;
    // Between the word and the figure the thread only leads the eye, so it
    // is finer there; where the needle just was it is still taut and bright.
    final quiet = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2 * thick
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = Color.lerp(r.color, look.thread, 0.62)!;
    // The stitch is as fine as the letters it runs through.
    final wordSize = r.letters.isEmpty ? 66.0 : r.letters.first.painter.height / 1.25;
    final stitch = full * thick * (wordSize / 66).clamp(0.6, 1.0);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = look.thread;

    final fig = r.figure;
    final image = fig.coverId == null ? null : covers[fig.coverId];
    final cover = fig.cover;
    if (image != null && cover != null) {
      final a = _out((t - 1.7) / 0.7);
      if (a > 0) {
        final box = Rect.fromCenter(
            center: cover.center,
            width: cover.width * (0.9 + 0.1 * a),
            height: cover.height * (0.9 + 0.1 * a));
        canvas.save();
        canvas.clipRRect(RRect.fromRectAndRadius(
            box, Radius.circular(box.width > 120 ? 8 : box.width / 2)));
        final s = min(image.width, image.height).toDouble();
        canvas.drawImageRect(
            image,
            Rect.fromCenter(
                center: Offset(image.width / 2, image.height / 2),
                width: s,
                height: s),
            box,
            Paint()
              ..filterQuality = FilterQuality.medium
              ..color = Colors.white.withValues(alpha: a));
        canvas.restore();
      }
    }

    // The whole thread goes under the words.
    void run(int from, int to, Paint paint) {
      final end = min(to, pts.length);
      if (end - from <= 1) return;
      final path = look.finish == ThreadFinish.dashed && identical(paint, quiet)
          ? _dashed(pts, r.dashes, from, end)
          : _path(pts, from, end);
      if (look.finish == ThreadFinish.glowing) _glow(canvas, path, paint);
      canvas.drawPath(path, paint);
    }

    final sewn = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stitch
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..color = look.thread;
    run(0, r.stitchFrom + 1, quiet);
    run(max(0, r.stitchTo - 1), r.figureFrom + 1, quiet);
    run(max(0, r.figureTo - 1), r.line.length, quiet);
    run(r.stitchFrom, r.stitchTo, sewn);
    run(r.figureFrom, r.figureTo, line);
    if (needle < r.line.length - 1 && t < 4.4 || exit > 0 && exit < 1) {
      final from = max(0, pts.length - 46);
      final word = pts.length > r.stitchFrom && from < r.stitchTo;
      if (!word) run(from, pts.length, line);
    }

    _words(canvas, r.lead, t - 0.05, 0.07);
    _letters(canvas, r, pts, t);
    _words(canvas, r.tail, t - 1.3, 0.05);
    _words(canvas, r.notes, t - 3.0, 0.14);

    // Every other stitch comes back over the letters, with a gap cut around
    // it so it reads as passing on top.
    const stitchLen = 14;
    for (var a = r.stitchFrom; a < min(r.stitchTo, pts.length - 1);
        a += stitchLen * 2) {
      final from = max(a - 1, 0), to = min(a + stitchLen, pts.length);
      if (to - from < 2) continue;
      final p = _path(pts, from, to);
      canvas.drawPath(
          p,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = stitch + 2.6 * thick
            ..strokeCap = StrokeCap.butt
            ..strokeJoin = StrokeJoin.round
            ..color = r.color);
      canvas.drawPath(p, sewn);
    }

    for (final l in fig.labels) {
      final since = needle - (r.figureFrom + l.at);
      if (since <= 0 && exit <= 0) continue;
      final a = exit > 0 && since <= 0 ? exit : _out(since / 26);
      _drawText(canvas, l.text, l.pos + Offset(0, (1 - a) * 8), a);
    }

    // The needle.
    if (exit < 1 && pts.isNotEmpty && (r != _end || t < 2.2)) {
      canvas.drawCircle(pts.last, (4.4 + pulse * 1.4) * thick, Paint()..color = _cream);
    }
  }

  static Path _dashed(List<Offset> pts, List<bool> on, int from, int to) {
    final p = Path();
    var down = false;
    for (var i = from; i < to; i++) {
      final show = on[min(i, on.length - 1)];
      if (show) down ? p.lineTo(pts[i].dx, pts[i].dy) : p.moveTo(pts[i].dx, pts[i].dy);
      down = show;
    }
    return p;
  }

  /// Light around the thread, in rings rather than a blur, which is slow to
  /// draw every frame.
  static void _glow(Canvas canvas, Path path, Paint thread) {
    for (final (wider, a) in const [(4.2, 0.08), (2.8, 0.12), (1.9, 0.18)]) {
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = thread.strokeWidth * wider
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..color = thread.color.withValues(alpha: a));
    }
  }

  static Path _path(List<Offset> pts, int from, int to) {
    final p = Path()..moveTo(pts[from].dx, pts[from].dy);
    for (var i = from + 1; i < to; i++) {
      p.lineTo(pts[i].dx, pts[i].dy);
    }
    return p;
  }

  static void _words(Canvas canvas, List<_Word> ws, double t, double gap) {
    for (var i = 0; i < ws.length; i++) {
      final a = _out((t - i * gap) / 0.45);
      if (a <= 0) return;
      _drawText(canvas, ws[i].painter, ws[i].pos + Offset(0, (1 - a) * 12), a);
    }
  }

  /// Letters rise out of the thread as the needle reaches them.
  static void _letters(Canvas canvas, _Room r, List<Offset> pts, double t) {
    if (r.letters.isEmpty) return;
    final rtl = r.line[r.stitchTo - 1].at.dx < r.line[r.stitchFrom].at.dx;
    final passed = pts.length > r.stitchFrom;
    final x = passed ? pts[min(pts.length, r.stitchTo) - 1].dx : 0.0;
    final size = r.letters.first.painter.height;
    for (final l in r.letters) {
      final mid = l.pos.dx + l.painter.width / 2;
      // How far the needle is past this letter.
      final d = passed ? (rtl ? mid - x : x - mid) : -999.0;
      final a = pts.length >= r.stitchTo && t > 2.4
          ? 1.0
          : ((d + size * 0.5) / (size * 0.6)).clamp(0.0, 1.0);
      if (a <= 0) continue;
      final hop = (pts.length >= r.stitchTo ? 0.0 : 1.0) * exp(-pow((d - size * 0.15) / (size * 0.4), 2).toDouble());
      _drawText(canvas, l.painter,
          l.pos + Offset(0, (1 - _out(a)) * size * 0.35 - hop * size * 0.12), _out(a));
    }
  }

  static void _drawText(Canvas canvas, TextPainter p, Offset at, double a) {
    if (a >= 0.999) {
      p.paint(canvas, at);
      return;
    }
    canvas.saveLayer((at & p.size).inflate(4),
        Paint()..color = Colors.white.withValues(alpha: a.clamp(0.0, 1.0)));
    p.paint(canvas, at);
    canvas.restore();
  }

  @override
  Future<ui.Image> render(StoryClock c) {
    final rec = ui.PictureRecorder();
    paint(Canvas(rec), c);
    final pic = rec.endRecording();
    return pic
        .toImage(size.width.round(), size.height.round())
        .whenComplete(pic.dispose);
  }
}

class ThreadFilmPainter extends CustomPainter {
  final StoryFilm film;
  final StoryClock clock;
  ThreadFilmPainter(this.film, this.clock, Listenable repaint)
      : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) => film.paint(canvas, clock);

  @override
  bool shouldRepaint(ThreadFilmPainter old) =>
      old.film != film || old.clock != clock;
}

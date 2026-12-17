import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/services/story_script.dart';
import 'genre_color.dart';
import 'thread_film.dart';
import 'zyp_mark.dart';

/// The other looks a story can take besides the thread ([ThreadFilm]). Like
/// the thread, each shows one big thing a slide, with the slide's words
/// beneath it, and the camera moves on to the next; the ending shows them
/// all together.

/// The film for [script]'s style. [top] and [bottom] are kept clear, in
/// pixels.
StoryFilm storyFilmFor({
  required StoryScript script,
  required Size size,
  double top = 0,
  double bottom = 0,
  Map<String, ui.Image> covers = const {},
  int seed = 0,
  bool signed = false,
}) {
  final a = (
    script: script,
    size: size,
    top: top,
    bottom: bottom,
    covers: covers,
    seed: seed,
    signed: signed,
  );
  return switch (script.style) {
    StoryStyle.thread => ThreadFilm(
        script: script,
        size: size,
        top: top,
        bottom: bottom,
        covers: covers,
        seed: seed,
        signed: signed),
    StoryStyle.crate => CrateFilm(a),
    StoryStyle.posters => PosterFilm(a),
    StoryStyle.tickets => TicketFilm(a),
    StoryStyle.blocks => BlocksFilm(a),
    StoryStyle.flaps => FlapFilm(a),
    StoryStyle.filmStrip => FilmStripFilm(a),
    StoryStyle.spotlight => SpotlightFilm(a),
    StoryStyle.neon => NeonFilm(a),
  };
}

/// Laid out for a picture or a video to send, with the app's name on it.
StoryFilm storyFilmForFile({
  required StoryScript script,
  required Size size,
  required Map<String, ui.Image> covers,
  required int seed,
}) =>
    storyFilmFor(
      script: script,
      size: size,
      top: size.width * 0.09,
      bottom: size.width * 0.1,
      covers: covers,
      seed: seed,
      signed: true,
    );

typedef FilmArgs = ({
  StoryScript script,
  Size size,
  double top,
  double bottom,
  Map<String, ui.Image> covers,
  int seed,
  bool signed,
});

double _clamp(double x) => x.clamp(0.0, 1.0);
double _out(double x) => Curves.easeOutCubic.transform(_clamp(x));
double _ease(double x) => Curves.easeInOutCubic.transform(_clamp(x));

/// Where the film is, in the terms a scene needs.
class SceneTime {
  /// Seconds since the film started.
  final double now;

  /// Beats a second.
  final double beat;

  /// 0..1: how much of the scene has filled in.
  final double built;

  /// 0..1: how far into the ending.
  final double end;

  /// Where the camera is: 2.5 is halfway from the third slide to the fourth.
  final double cam;

  /// How many slides there are before the ending.
  final int rooms;

  /// 0..1: how long the slide on screen has been there, eased.
  final double appear;

  const SceneTime(this.now, this.beat, this.built, this.end,
      {this.cam = 0, this.rooms = 1, this.appear = 1});

  /// The slide on screen, or [rooms] for the ending.
  int get at => cam.floor().clamp(0, rooms);

  /// 0..1 from leaving slide [at] to reaching the next.
  double get move => cam - cam.floor();

  /// 0..1 for the [i]th of [n] things, each taking about [span] of them to
  /// arrive.
  double item(int i, int n, {double span = 1.4}) =>
      _clamp((built * (n + span) - i) / span);
}

/// A scene above, the slide's words below.
abstract class SceneFilm implements StoryFilm {
  static const double _w = 360;

  final StoryScript script;
  @override
  final Size size;
  final Map<String, ui.Image> covers;
  final int seed;
  final bool signed;
  final double _top, _bottom;
  late final double h = _w * size.height / size.width;
  late final double _scale = size.width / _w;
  final _texts = <int, _Words>{};

  SceneFilm(FilmArgs a)
      : script = a.script,
        size = a.size,
        covers = a.covers,
        seed = a.seed,
        signed = a.signed,
        _top = a.top * _w / a.size.width,
        _bottom = a.bottom * _w / a.size.width;

  // What each look sets.
  Color get ground;
  Color get ink;
  Color get soft => ink.withValues(alpha: 0.78);
  Color get accent;

  /// The scene's own size, fitted into the space above the words.
  Size get natural;
  void background(Canvas c, Rect all, SceneTime t) =>
      c.drawRect(all, Paint()..color = ground);
  void scene(Canvas c, SceneTime t);

  List<StoryDay> get days => script.days;
  double get tempo => (script.tempo ?? 104).clamp(60, 180).toDouble();
  int get busiest {
    var b = 0;
    for (var i = 1; i < days.length; i++) {
      if (days[i].plays > days[b].plays) b = i;
    }
    return b;
  }

  int get most => days.isEmpty ? 1 : max(1, days.map((d) => d.plays).reduce(max));
  int get total => days.fold(0, (a, d) => a + d.plays);
  Color genreColor(String? g, [Color orElse = const Color(0xFF8C93A3)]) =>
      g == null ? orElse : colorOfGenre(g, seed: seed);

  Rect get stage => Rect.fromLTRB(20, _top + 10, _w - 20, h * 0.56);

  static TextPainter text(String t, double size,
          {FontWeight weight = FontWeight.w500,
          required Color color,
          double width = double.infinity,
          int? lines,
          FontStyle style = FontStyle.normal,
          TextAlign align = TextAlign.left,
          double height = 1.25}) =>
      TextPainter(
        text: TextSpan(
          text: t,
          style: TextStyle(
            fontFamily: ThreadFilm.font,
            fontSize: size,
            fontWeight: weight,
            fontStyle: style,
            color: color,
            height: height,
          ),
        ),
        textDirection: TextDirection.ltr,
        textAlign: align,
        maxLines: lines,
        ellipsis: lines == null ? null : '…',
      )..layout(maxWidth: width);

  static void drawFaded(Canvas c, TextPainter p, Offset at, double a) {
    if (a <= 0.001) return;
    if (a >= 0.999) return p.paint(c, at);
    c.saveLayer((at & p.size).inflate(4),
        Paint()..color = Colors.white.withValues(alpha: _clamp(a)));
    p.paint(c, at);
    c.restore();
  }

  _Words _words(int i) => _texts.putIfAbsent(i, () {
        final b = i < script.beats.length ? script.beats[i] : script.ending;
        final room = Rect.fromLTRB(24, stage.bottom + 16, _w - 24,
            h - _bottom - (signed ? 26 : 12));
        for (var k = 36.0;; k -= 3) {
          final w = _Words.lay(b, room, k, ink, soft);
          if (w.height <= room.height || k <= 18) return w;
        }
      });

  @override
  void paint(Canvas canvas, StoryClock c) {
    final rooms = c.rooms;
    final cam = c.camera;
    final at = c.index.clamp(0, rooms);
    final appear = _out(c.shownFor(at) / 2.5);
    final built = rooms <= 1
        ? 1.0
        : _clamp((min(cam, rooms - 1.0) + appear) / max(1.0, rooms - 1.0));
    final end = _clamp(cam - (rooms - 1)) * 0.6 + (at == rooms ? appear * 0.4 : 0);
    final t = SceneTime(c.now, c.beat, built, end,
        cam: cam, rooms: rooms, appear: appear);

    canvas.save();
    canvas.scale(_scale);
    final all = Rect.fromLTWH(0, 0, _w, h);
    background(canvas, all, t);

    final st = stage;
    final n = natural;
    final k = min(st.width / n.width, st.height / n.height);
    canvas.save();
    canvas.translate(st.center.dx - n.width * k / 2, st.center.dy - n.height * k / 2);
    canvas.scale(k);
    scene(canvas, t);
    canvas.restore();

    // Words: the slide going out fades in its first half, the next one in
    // its second.
    final from = cam.floor().clamp(0, rooms);
    final frac = cam - cam.floor();
    final fade = frac == 0 ? 1.0 : _ease(1 - frac * 2);
    if (fade > 0) {
      _words(from).paint(canvas, fade * (from == at ? _out(c.shownFor(at) / 0.8) : 1));
    }
    if (frac > 0 && from + 1 <= rooms) {
      _words(from + 1).paint(canvas, _ease(frac * 2 - 1));
    }

    if (signed) {
      const mh = 16.0;
      // White on dark grounds, the words' own ink on light ones.
      paintZypMark(canvas, Offset(_w - 24 - zypMarkWidth(mh), h - _bottom - mh - 4), mh,
          ink: ink.computeLuminance() > 0.5 ? const Color(0xFFF5F7FA) : ink);
    }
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

class _Words {
  final List<(TextPainter, Offset)> parts;
  final double height;
  _Words(this.parts, this.height);

  static _Words lay(StoryBeat b, Rect room, double key, Color ink, Color soft) {
    final w = room.width;
    final parts = <(TextPainter, Offset)>[];
    var y = room.top;
    void add(TextPainter p, double gap) {
      parts.add((p, Offset(room.left, y)));
      y += p.height + gap;
    }

    if (b.lead.isNotEmpty) {
      add(SceneFilm.text(b.lead, key * 0.47, color: soft, width: w), 4);
    }
    add(
        SceneFilm.text(b.key, key,
            weight: FontWeight.w800, color: ink, width: w, lines: 3, height: 1.1),
        8);
    if (b.tail.isNotEmpty) {
      add(SceneFilm.text(b.tail, key * 0.42, color: soft, width: w), 6);
    }
    if (b.notes.length > 1) {
      add(
          SceneFilm.text('${b.notes.first}: ${b.notes.skip(1).join(' · ')}',
              key * 0.36,
              color: soft, width: w, lines: 2),
          0);
    }
    return _Words(parts, y - room.top);
  }

  void paint(Canvas c, double a) {
    for (final (p, at) in parts) {
      SceneFilm.drawFaded(c, p, at, a);
    }
  }
}

String _short(String t, [int most = 26]) {
  final s = StoryScript.shortTitle(t);
  return s.length <= most ? s : '${s.substring(0, most - 1)}…';
}

Random _rand(int seed, int salt) => Random(seed * 31 + salt);

/// Fill and ink for a slide's subject, taken in turn.
const _swatches = [
  (Color(0xFFFF5A36), Color(0xFFFFFFFF)),
  (Color(0xFF2D5BFF), Color(0xFFFFFFFF)),
  (Color(0xFFFFC21A), Color(0xFF1A1A1A)),
  (Color(0xFF00A676), Color(0xFFFFFFFF)),
  (Color(0xFFFF8CC6), Color(0xFF1A1A1A)),
  (Color(0xFF7A4DFF), Color(0xFFFFFFFF)),
  (Color(0xFF16C2D5), Color(0xFF0E1A1F)),
  (Color(0xFFF4EDE1), Color(0xFF1A1A1A)),
];

/// A look that shows one subject a slide: the slide's cover, or its word,
/// large. Subclasses decide what the subject is drawn on and how the camera
/// moves from one to the next.
abstract class SlideFilm extends SceneFilm {
  SlideFilm(super.a);

  @override
  Size get natural => const Size(320, 380);

  int get n => script.beats.length;
  StoryBeat beat(int j) => script.beats[j];

  /// The slide's word, short enough to set large.
  String label(int j, [int most = 22]) => _short(beat(j).key, most);
  String caption(int j) => beat(j).name;

  ui.Image? cover(int j) => switch (beat(j).figure) {
        PluckFigure(:final song) => covers[song.id],
        PetalsFigure(:final song) => covers[song.id],
        _ => null,
      };

  (Color, Color) swatch(int j) => _swatches[(j + seed).abs() % _swatches.length];

  /// 0..1: slide [j] coming in. The first one comes in as the film starts.
  double arrive(SceneTime t, int j) =>
      j == 0 ? (t.cam > 0 ? 1 : t.appear) : _clamp(t.cam - (j - 1));

  /// 0..1: slide [j] going, as the camera moves to the next.
  double leave(SceneTime t, int j) => _clamp(t.cam - j);

  final _fits = <String, TextPainter>{};

  /// [s] as large as fits in [w] by [h], on at most [lines] lines.
  TextPainter fit(String s, double w, double h, Color color,
      {FontWeight weight = FontWeight.w800,
      int lines = 2,
      TextAlign align = TextAlign.center}) {
    final key = '$s|${w.round()}|${h.round()}|${color.toARGB32()}|${weight.value}|$lines|$align';
    return _fits.putIfAbsent(key, () {
      final longest = s.split(' ').reduce((a, b) => a.length >= b.length ? a : b);
      (TextPainter, double) largest(int most) {
        for (var k = min(h, 110.0);; k *= 0.92) {
          final p = SceneFilm.text(s, k,
              weight: weight, color: color, width: w, lines: most, align: align, height: 1.05);
          final word = SceneFilm.text(longest, k, weight: weight, color: color, height: 1.05);
          if ((!p.didExceedMaxLines && p.height <= h && word.width <= w) || k < 9) return (p, k);
        }
      }

      // One line unless that would make it much smaller.
      final (many, k) = largest(lines);
      if (lines == 1 || !s.contains(' ')) return many;
      final (one, k1) = largest(1);
      return k1 >= k * 0.8 ? one : many;
    });
  }

  /// [p] centred on [at].
  static void centre(Canvas c, TextPainter p, Offset at, [double a = 1]) =>
      SceneFilm.drawFaded(c, p, at - Offset(p.width / 2, p.height / 2), a);

  /// The subject of slide [j] filling [r]: its cover, or its word on its
  /// colour.
  void face(Canvas c, Rect r, int j, {double radius = 0, bool round = false}) {
    final (fill, on) = swatch(j);
    c.save();
    if (round) {
      c.clipPath(Path()..addOval(r));
    } else {
      c.clipRRect(RRect.fromRectAndRadius(r, Radius.circular(radius)));
    }
    c.drawRect(r, Paint()..color = fill);
    final img = cover(j);
    if (img != null) {
      paintImage(canvas: c, rect: r, image: img, fit: BoxFit.cover, filterQuality: FilterQuality.medium);
    } else {
      final inner = r.deflate(r.shortestSide * (round ? 0.15 : 0.1));
      centre(c, fit(label(j), inner.width, inner.height * (round ? 0.72 : 0.8), on, lines: 3), r.center);
    }
    c.restore();
  }

  /// Where the [j]th of [count] sits in a grid filling [area], and the scale
  /// that fits a [w] by [h] thing in its cell.
  static (Offset, double) cell(int j, int count, Rect area, double w, double h) {
    final cols = count <= 4 ? 2 : (count <= 9 ? 3 : 4);
    final rows = (count / cols).ceil();
    final cw = area.width / cols, ch = area.height / rows;
    final k = min((cw - 8) / w, (ch - 8) / h);
    final row = j ~/ cols, col = j % cols;
    final inRow = row == rows - 1 ? count - row * cols : cols;
    final left = area.left + (area.width - inRow * cw) / 2;
    return (Offset(left + (col + 0.5) * cw, area.top + (row + 0.5) * ch), k);
  }

  /// Draws [draw] around [at], turned by [turn] and scaled by [k].
  static void placed(Canvas c, Offset at, double turn, double k, void Function() draw) {
    c.save();
    c.translate(at.dx, at.dy);
    if (turn != 0) c.rotate(turn);
    if (k != 1) c.scale(k);
    draw();
    c.restore();
  }
}

// ── Week: Record crate ────────────────────────────────────────────────────

/// One record a slide: its sleeve large, the disc sliding out and spinning.
/// When the slide ends it drops into the crate below, and the ending fans
/// every record out of the crate.
class CrateFilm extends SlideFilm {
  CrateFilm(super.a);

  @override
  Color get ground => const Color(0xFF1C1A17);
  @override
  Color get ink => const Color(0xFFF6EFE4);
  @override
  Color get accent => const Color(0xFFF08A3E);

  static const _sleeve = 188.0;
  static const _home = Offset(150, 128);
  static const _crate = Rect.fromLTWH(34, 316, 252, 64);

  Offset _spine(int j) {
    final step = min(22.0, (_crate.width - 24) / max(1, n));
    return Offset(_crate.left + 14 + j * step + step / 2, _crate.top - 4);
  }

  void _record(Canvas c, int j, double out, double spin) {
    // The disc behind its sleeve.
    if (out > 0) {
      final o = Offset(out * 74, 0);
      c.drawCircle(o, _sleeve * 0.47, Paint()..color = const Color(0xFF0B0B0B));
      for (var g = 0.2; g < 0.46; g += 0.045) {
        c.drawCircle(o, _sleeve * g,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 0.7
              ..color = const Color(0x22FFFFFF));
      }
      final (fill, _) = swatch(j);
      c.drawCircle(o, _sleeve * 0.15, Paint()..color = fill);
      c.save();
      c.translate(o.dx, o.dy);
      c.rotate(spin);
      c.drawLine(Offset(_sleeve * 0.05, 0), Offset(_sleeve * 0.13, 0),
          Paint()
            ..strokeWidth = 2
            ..color = const Color(0x88FFFFFF));
      c.restore();
      c.drawCircle(o, 3, Paint()..color = ground);
    }
    final r = Rect.fromCenter(center: Offset.zero, width: _sleeve, height: _sleeve);
    c.drawRect(r.shift(const Offset(3, 5)), Paint()..color = const Color(0x55000000));
    face(c, r, j, radius: 3);
  }

  @override
  void scene(Canvas c, SceneTime t) {
    final e = _ease(t.end * 1.4);
    final spin = t.now * 2 * pi * 33.3 / 60;

    // Records already in the crate, edge on (fanned out at the end).
    for (var j = 0; j < n && e == 0; j++) {
      if (leave(t, j) < 1) continue;
      final p = _spine(j);
      final (fill, _) = swatch(j);
      c.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(p.dx - 7, p.dy - 26, 14, 40), const Radius.circular(2)),
          Paint()..color = fill);
    }
    // The crate.
    final crateA = 1 - e;
    if (crateA > 0) {
      c.drawRRect(RRect.fromRectAndRadius(_crate, const Radius.circular(6)),
          Paint()..color = const Color(0xFF7A4E2D).withValues(alpha: crateA));
      c.drawRect(Rect.fromLTWH(_crate.left, _crate.top, _crate.width, 6),
          Paint()..color = const Color(0xFF9C6A40).withValues(alpha: crateA));
    }

    // The record on show, and the one coming up from the crate.
    for (var j = max(0, t.at - 1); j <= min(n - 1, t.at + 1); j++) {
      final a = arrive(t, j), l = leave(t, j);
      if (a <= 0 || l >= 1) continue;
      final down = _ease(l), up = 1 - _ease(a);
      final sink = max(down, up);
      final at = Offset.lerp(_home, _spine(j), sink)!;
      final k = 1 - 0.8 * sink;
      final out = j == t.at && t.move == 0 ? _out(t.appear * 1.6) : (1 - _ease(l * 3)) * (j == t.at ? 1 : 0);
      SlideFilm.placed(c, at, 0, k, () => _record(c, j, out, spin));
      final cap = SceneFilm.text('${j + 1}. ${caption(j)}', 15,
          weight: FontWeight.w700, color: accent, width: 280, lines: 1, align: TextAlign.center);
      SlideFilm.centre(c, cap, Offset(160, _home.dy + _sleeve / 2 + 22), (1 - sink) * a);
    }

    // The ending: every record fanned out.
    if (e > 0) {
      for (var j = 0; j < n; j++) {
        final u = n == 1 ? 0.5 : j / (n - 1);
        final turn = (u - 0.5) * min(0.8, 0.14 * n);
        final fan = const Offset(160, 450) + Offset(sin(turn), -cos(turn)) * 240;
        final at = Offset.lerp(_spine(j), fan, e)!;
        SlideFilm.placed(c, at, turn * e, 0.2 + 0.2 * e, () {
          final r = Rect.fromCenter(center: Offset.zero, width: _sleeve, height: _sleeve);
          c.drawRect(r.shift(const Offset(3, 6)), Paint()..color = const Color(0x55000000));
          face(c, r, j, radius: 3);
        });
      }
    }
  }
}

// ── Week: Poster wall ─────────────────────────────────────────────────────

/// One poster a slide, pasted over the last, with the slide's cover or word
/// set large. The ending pulls back to the whole wall.
class PosterFilm extends SlideFilm {
  PosterFilm(super.a);

  @override
  Color get ground => const Color(0xFFE7E1D6);
  @override
  Color get ink => const Color(0xFF1B1B1B);
  @override
  Color get accent => const Color(0xFFE63B2E);

  static const _w = 230.0, _h = 310.0;
  static const _home = Offset(160, 188);

  late final List<(double, Offset)> _tilt = () {
    final r = _rand(seed, 41);
    return [
      for (var j = 0; j < n; j++)
        ((r.nextDouble() - 0.5) * 0.14, Offset((r.nextDouble() - 0.5) * 18, (r.nextDouble() - 0.5) * 10)),
    ];
  }();

  @override
  void background(Canvas c, Rect all, SceneTime t) {
    super.background(c, all, t);
    final r = _rand(seed, 43);
    for (var i = 0; i < 260; i++) {
      c.drawCircle(Offset(r.nextDouble() * all.width, r.nextDouble() * all.height), 0.6,
          Paint()..color = const Color(0x14000000));
    }
  }

  void _poster(Canvas c, int j) {
    final r = Rect.fromCenter(center: Offset.zero, width: _w, height: _h);
    c.drawRect(r.shift(const Offset(4, 6)), Paint()..color = const Color(0x2E000000));
    final (fill, on) = swatch(j);
    c.drawRect(r, Paint()..color = fill);
    final no = SceneFilm.text((j + 1).toString().padLeft(2, '0'), 18, weight: FontWeight.w800, color: on);
    no.paint(c, r.topLeft + const Offset(16, 12));
    final cap = SceneFilm.text(caption(j), 16, weight: FontWeight.w700, color: on, width: _w - 32, lines: 2);
    cap.paint(c, Offset(r.left + 16, r.bottom - 14 - cap.height));
    final body = Rect.fromLTRB(r.left + 16, r.top + 46, r.right - 16, r.bottom - 24 - cap.height);
    if (cover(j) != null) {
      final side = min(body.width, body.height);
      face(c, Rect.fromCenter(center: body.center, width: side, height: side), j);
    } else {
      SlideFilm.centre(c, fit(label(j), body.width, body.height, on, lines: 3), body.center);
    }
  }

  @override
  void scene(Canvas c, SceneTime t) {
    final e = _ease(t.end * 1.4);
    final from = e > 0 ? 0 : max(0, t.at - 3);
    for (var j = from; j <= min(n - 1, t.at + 1); j++) {
      final a = _out(arrive(t, j));
      if (a <= 0) continue;
      final (turn, shift) = _tilt[j];
      var at = _home + shift + Offset(0, -440 * (1 - a));
      var k = 1 + 0.12 * (1 - a);
      var tt = turn;
      if (e > 0) {
        final (cellAt, ck) = SlideFilm.cell(j, n, const Rect.fromLTWH(0, 0, 320, 380), _w, _h);
        at = Offset.lerp(at, cellAt, e)!;
        k = ui.lerpDouble(k, ck, e)!;
        tt = turn * (1 - e);
      }
      SlideFilm.placed(c, at, tt, k, () => _poster(c, j));
    }
  }
}

// ── Week: Ticket stubs ────────────────────────────────────────────────────

/// One ticket a slide, dropped in large with the slide's cover or word; when
/// the slide ends it goes on the pile. The ending fans the pile out.
class TicketFilm extends SlideFilm {
  TicketFilm(super.a);

  @override
  Color get ground => const Color(0xFF14324A);
  @override
  Color get ink => const Color(0xFFFFFFFF);
  @override
  Color get accent => const Color(0xFFFFD166);

  static const _w = 290.0, _h = 160.0, _stub = 70.0;
  static const _home = Offset(160, 140);

  late final List<(double, Offset)> _pile = () {
    final r = _rand(seed, 51);
    return [
      for (var j = 0; j < n; j++)
        ((r.nextDouble() - 0.5) * 0.5, Offset(160 + (r.nextDouble() - 0.5) * 90, 322 + (r.nextDouble() - 0.5) * 24)),
    ];
  }();

  void _ticket(Canvas c, int j) {
    final r = Rect.fromCenter(center: Offset.zero, width: _w, height: _h);
    final (fill, on) = swatch(j);
    final shape = Path()..addRRect(RRect.fromRectAndRadius(r, const Radius.circular(10)));
    final cut = r.right - _stub;
    final notches = Path()
      ..addOval(Rect.fromCircle(center: Offset(cut, r.top), radius: 10))
      ..addOval(Rect.fromCircle(center: Offset(cut, r.bottom), radius: 10));
    final body = Path.combine(PathOperation.difference, shape, notches);
    c.drawPath(body.shift(const Offset(3, 5)), Paint()..color = const Color(0x40000000));
    c.drawPath(body, Paint()..color = fill);
    // Perforation.
    for (var y = r.top + 16; y < r.bottom - 12; y += 9) {
      c.drawLine(Offset(cut, y), Offset(cut, y + 4),
          Paint()
            ..strokeWidth = 1.6
            ..color = on.withValues(alpha: 0.5));
    }
    final no = SceneFilm.text('No. ${j + 1}', 12, weight: FontWeight.w700, color: on.withValues(alpha: 0.8));
    final main = Rect.fromLTRB(r.left + 14, r.top + 12, cut - 12, r.bottom - 12);
    var words = main;
    if (cover(j) != null) {
      final img = Rect.fromLTWH(main.left, main.top, main.height, main.height);
      face(c, img, j, radius: 6);
      words = Rect.fromLTRB(img.right + 12, main.top, main.right, main.bottom);
    }
    no.paint(c, words.topLeft);
    final cap = SceneFilm.text(caption(j), 13, weight: FontWeight.w600, color: on, width: words.width, lines: 2);
    cap.paint(c, Offset(words.left, words.bottom - cap.height));
    final big = Rect.fromLTRB(words.left, words.top + no.height + 4, words.right, words.bottom - cap.height - 4);
    final p = fit(label(j), big.width, big.height, on, align: TextAlign.left, lines: 2);
    p.paint(c, Offset(big.left, big.center.dy - p.height / 2));
    // The stub.
    c.save();
    c.translate(cut + _stub / 2, 0);
    c.rotate(-pi / 2);
    SlideFilm.centre(c, SceneFilm.text('Seat ${j + 1}', 14, weight: FontWeight.w800, color: on), Offset.zero);
    c.restore();
  }

  @override
  void scene(Canvas c, SceneTime t) {
    final e = _ease(t.end * 1.4);
    for (var j = 0; j <= min(n - 1, t.at + 1); j++) {
      final a = _out(arrive(t, j));
      if (a <= 0) continue;
      final l = _ease(leave(t, j));
      final (turn, pile) = _pile[j];
      var at = Offset.lerp(_home + Offset(0, -300 * (1 - a)), pile, l)!;
      var k = 1 - 0.55 * l;
      var tt = turn * l;
      if (e > 0) {
        final u = n == 1 ? 0.5 : j / (n - 1);
        final fanTurn = (u - 0.5) * min(0.6, 0.1 * n);
        final fan = const Offset(160, 440) + Offset(sin(fanTurn), -cos(fanTurn)) * 260;
        at = Offset.lerp(at, fan, e)!;
        tt = ui.lerpDouble(tt, fanTurn, e)!;
        k = ui.lerpDouble(k, 0.5, e)!;
      }
      SlideFilm.placed(c, at, tt, k, () => _ticket(c, j));
    }
  }
}

// ── Month: Stacking blocks ────────────────────────────────────────────────

/// One block a slide, dropped onto a tower, with the slide's cover or word
/// on it; the camera rises with the tower. The ending shows it whole.
class BlocksFilm extends SlideFilm {
  BlocksFilm(super.a);

  @override
  Color get ground => const Color(0xFFDCEAF7);
  @override
  Color get ink => const Color(0xFF14213D);
  @override
  Color get accent => const Color(0xFFFF6B35);

  static const _bh = 66.0;

  late final List<(double, double)> _shape = () {
    final r = _rand(seed, 61);
    return [
      for (var j = 0; j < n; j++) (210 + r.nextDouble() * 80, (r.nextDouble() - 0.5) * 34),
    ];
  }();

  void _block(Canvas c, int j) {
    final (w, dx) = _shape[j];
    final r = Rect.fromLTWH(160 + dx - w / 2, -_bh, w, _bh);
    final (fill, on) = swatch(j);
    final rr = RRect.fromRectAndRadius(r, const Radius.circular(8));
    c.drawRRect(rr.shift(const Offset(0, 3)), Paint()..color = const Color(0x33000000));
    c.drawRRect(rr, Paint()..color = fill);
    var words = r.deflate(10);
    if (cover(j) != null) {
      final img = Rect.fromLTWH(words.left, words.top, words.height, words.height);
      face(c, img, j, radius: 5);
      words = Rect.fromLTRB(img.right + 10, words.top, words.right, words.bottom);
    }
    final capW = words.width * 0.36;
    final cap = SceneFilm.text(caption(j), 11.5, weight: FontWeight.w700, color: on.withValues(alpha: 0.85), width: capW, lines: 3, align: TextAlign.right);
    cap.paint(c, Offset(words.right - cap.width, words.center.dy - cap.height / 2));
    final big = fit(label(j), words.width - capW - 8, words.height, on, align: TextAlign.left);
    big.paint(c, Offset(words.left, words.center.dy - big.height / 2));
  }

  @override
  void scene(Canvas c, SceneTime t) {
    final e = _ease(t.end * 1.4);
    final rise = min(t.cam, n - 1.0) * _bh;
    final whole = min(1.0, 330 / (n * _bh + 20));
    final groundY = ui.lerpDouble(300 + rise, 360, e)!;
    final k = ui.lerpDouble(1, whole, e)!;
    c.save();
    c.clipRect(const Rect.fromLTWH(-40, -60, 400, 440));
    c.translate(160, groundY);
    c.scale(k);
    c.translate(-160, 0);
    c.drawRect(Rect.fromLTWH(-400, 0, 1120, 800), Paint()..color = const Color(0xFF9DB4C0));
    for (var j = 0; j < n; j++) {
      final a = arrive(t, j);
      if (a <= 0) continue;
      final drop = (1 - Curves.bounceOut.transform(a)) * 320;
      c.save();
      c.translate(0, -j * _bh - drop);
      _block(c, j);
      c.restore();
    }
    c.restore();
  }
}

// ── Month: Split-flap board ───────────────────────────────────────────────

/// A departures board. Each slide its tiles spin and settle on the slide's
/// word; the ending lists every slide, a row each.
class FlapFilm extends SlideFilm {
  FlapFilm(super.a);

  @override
  Color get ground => const Color(0xFF111214);
  @override
  Color get ink => const Color(0xFFF2F2F2);
  @override
  Color get accent => const Color(0xFFFFC83D);

  static const _letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
  String _word(int j) => label(j, 14).toUpperCase();

  void _tile(Canvas c, Rect r, String ch, double size) {
    final rr = RRect.fromRectAndRadius(r, Radius.circular(r.width * 0.12));
    c.drawRRect(rr, Paint()..color = const Color(0xFF26282C));
    c.drawRect(Rect.fromLTRB(r.left, r.top, r.right, r.center.dy),
        Paint()..color = const Color(0x14FFFFFF));
    if (ch.trim().isNotEmpty) {
      SlideFilm.centre(c, SceneFilm.text(ch, size, weight: FontWeight.w800, color: ink, height: 1), r.center);
    }
    c.drawLine(Offset(r.left, r.center.dy), Offset(r.right, r.center.dy),
        Paint()
          ..strokeWidth = 1.2
          ..color = const Color(0xFF0A0A0B));
  }

  /// The tiles for slide [j]: spinning until [settled] reaches each one.
  void _row(Canvas c, String word, Offset centre, double maxW, double settled, double now, double a) {
    final count = max(word.length, 4);
    final tw = min(40.0, (maxW - (count - 1) * 3) / count);
    final th = tw * 1.45;
    final left = centre.dx - (count * tw + (count - 1) * 3) / 2;
    c.saveLayer(Rect.fromLTWH(left - 4, centre.dy - th / 2 - 4, count * (tw + 3) + 8, th + 8),
        Paint()..color = Colors.white.withValues(alpha: _clamp(a)));
    for (var k = 0; k < count; k++) {
      final ch = k < word.length ? word[k] : ' ';
      final done = settled * (count + 4) - k >= 1;
      final shown = done || ch == ' '
          ? ch
          : _letters[((now * 22).floor() + k * 7) % _letters.length];
      _tile(c, Rect.fromLTWH(left + k * (tw + 3), centre.dy - th / 2, tw, th), shown, tw * 0.72);
    }
    c.restore();
  }

  @override
  void scene(Canvas c, SceneTime t) {
    final e = _ease(t.end * 1.4);
    final j = min(t.at, n - 1);
    if (e < 1 && n > 0) {
      final a = 1 - e;
      // While moving on, the next slide's tiles start spinning.
      final showing = t.move > 0 && j + 1 < n ? j + 1 : j;
      final settled = t.move > 0 ? 0.0 : t.appear;
      final word = _word(showing);
      final cap = SceneFilm.text(caption(showing), 17, weight: FontWeight.w700, color: accent, width: 300, lines: 1, align: TextAlign.center);
      SlideFilm.centre(c, cap, const Offset(160, 96), a);
      final no = SceneFilm.text('Slide ${showing + 1} of $n', 12, weight: FontWeight.w600, color: ink.withValues(alpha: 0.6));
      SlideFilm.centre(c, no, const Offset(160, 264), a);
      final rows = word.length > 9 && word.contains(' ') ? _split(word) : [word];
      for (final (i, w) in rows.indexed) {
        final y = 180.0 + (i - (rows.length - 1) / 2) * 76;
        _row(c, w, Offset(160, y), 304, settled, t.now, a);
      }
    }
    if (e > 0) {
      // The whole board: a line for every slide.
      final rowH = min(46.0, 360 / n);
      for (var k = 0; k < n; k++) {
        final a = _clamp(e * (n + 3) - k);
        if (a <= 0) continue;
        final r = Rect.fromLTWH(0, 10 + k * rowH, 320, rowH - 6);
        c.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(5)),
            Paint()..color = const Color(0xFF26282C).withValues(alpha: a));
        final cap = SceneFilm.text(caption(k), min(12.5, rowH * 0.32), weight: FontWeight.w700, color: accent, width: 96, lines: 2);
        SceneFilm.drawFaded(c, cap, Offset(r.left + 10, r.center.dy - cap.height / 2), a);
        final word = fit(_word(k), r.width - 122, r.height * 0.62, ink, align: TextAlign.left, lines: 1);
        SceneFilm.drawFaded(c, word, Offset(r.left + 112, r.center.dy - word.height / 2), a);
      }
    }
  }

  static List<String> _split(String w) {
    final mid = w.length ~/ 2;
    var cut = w.lastIndexOf(' ', mid);
    if (cut < 0) cut = w.indexOf(' ');
    return [w.substring(0, cut).trim(), w.substring(cut + 1).trim()];
  }
}

// ── Month: Film strip ─────────────────────────────────────────────────────

/// A strip of film moving through the gate, one frame a slide, each frame
/// the slide's cover or word. The ending lays the strip out as a contact
/// sheet.
class FilmStripFilm extends SlideFilm {
  FilmStripFilm(super.a);

  @override
  Color get ground => const Color(0xFF0D0D0D);
  @override
  Color get ink => const Color(0xFFFFFFFF);
  @override
  Color get accent => const Color(0xFFE8B04B);

  static const _fw = 250.0, _fh = 190.0, _gap = 22.0;
  static const _home = Offset(160, 160);

  void _frame(Canvas c, int j, double dim) {
    final r = Rect.fromCenter(center: Offset.zero, width: _fw, height: _fh);
    face(c, r, j, radius: 4);
    if (dim > 0) {
      c.drawRect(r, Paint()..color = Colors.black.withValues(alpha: dim));
    }
  }

  @override
  void scene(Canvas c, SceneTime t) {
    final e = _ease(t.end * 1.4);
    final pos = min(t.cam, n - 1.0);
    final stripA = 1 - e;
    if (stripA > 0) {
      // The strip and its sprocket holes, moving with the film.
      final band = Rect.fromLTWH(-40, _home.dy - _fh / 2 - 30, 400, _fh + 60);
      c.drawRect(band, Paint()..color = const Color(0xFF2A2420).withValues(alpha: stripA));
      final shift = (pos * (_fw + _gap)) % 22;
      for (var x = -40 - shift; x < 360; x += 22) {
        for (final y in [band.top + 9, band.bottom - 21]) {
          c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x, y, 12, 12), const Radius.circular(2)),
              Paint()..color = const Color(0xFFE9E2D4).withValues(alpha: 0.85 * stripA));
        }
      }
    }
    for (var j = 0; j < n; j++) {
      final off = j - pos;
      var at = _home + Offset(off * (_fw + _gap), 0);
      var k = 1.0;
      if (e > 0) {
        final (cellAt, ck) = SlideFilm.cell(j, n, const Rect.fromLTWH(0, 10, 320, 360), _fw, _fh);
        at = Offset.lerp(at, cellAt, e)!;
        k = ui.lerpDouble(1, ck, e)!;
      } else if (off.abs() > 1.6) {
        continue;
      }
      final first = j == 0 ? t.appear : 1.0;
      final dim = (1 - e) * _clamp(off.abs() * 0.85) + (1 - first) * 0.8;
      SlideFilm.placed(c, at, 0, k, () => _frame(c, j, dim.clamp(0.0, 0.9)));
    }
    if (stripA > 0 && n > 0) {
      final j = pos.round().clamp(0, n - 1);
      final a = (1 - _clamp((pos - j).abs() * 2.5)) * stripA;
      final cap = SceneFilm.text('Frame ${j + 1} · ${caption(j)}', 15, weight: FontWeight.w700, color: accent, width: 300, lines: 1, align: TextAlign.center);
      SlideFilm.centre(c, cap, Offset(160, _home.dy + _fh / 2 + 56), a);
    }
  }
}

// ── Year: Spotlight stage ─────────────────────────────────────────────────

/// A dark stage and one spotlight. Each slide the light lands on a new
/// subject, its cover or word in a large disc; the ending brings the house
/// lights up on all of them.
class SpotlightFilm extends SlideFilm {
  SpotlightFilm(super.a);

  @override
  Color get ground => const Color(0xFF0B0B10);
  @override
  Color get ink => const Color(0xFFFFFFFF);
  @override
  Color get accent => const Color(0xFFFFE3A3);

  static const _r = 84.0, _y = 158.0, _floor = 262.0;

  @override
  void background(Canvas c, Rect all, SceneTime t) {
    final e = _ease(t.end * 1.4);
    c.drawRect(all, Paint()..color = Color.lerp(ground, const Color(0xFF2A2633), e)!);
  }

  void _light(Canvas c, double x, double a) {
    if (a <= 0) return;
    final top = Offset(160 + (x - 160) * 0.35, -40);
    final cone = Path()
      ..moveTo(top.dx - 8, top.dy)
      ..lineTo(top.dx + 8, top.dy)
      ..lineTo(x + 112, _floor)
      ..lineTo(x - 112, _floor)
      ..close();
    c.drawPath(
        cone,
        Paint()
          ..shader = ui.Gradient.linear(top, Offset(x, _floor), [
            accent.withValues(alpha: 0.02 * a),
            accent.withValues(alpha: 0.2 * a),
          ]));
    c.drawOval(Rect.fromCenter(center: Offset(x, _floor), width: 228, height: 40),
        Paint()
          ..shader = ui.Gradient.radial(Offset(x, _floor), 114, [
            accent.withValues(alpha: 0.42 * a),
            accent.withValues(alpha: 0),
          ]));
  }

  @override
  void scene(Canvas c, SceneTime t) {
    final e = _ease(t.end * 1.4);
    // The stage floor.
    c.drawRect(Rect.fromLTWH(-40, _floor - 14, 400, 160),
        Paint()..color = Color.lerp(const Color(0xFF17161C), const Color(0xFF3A3442), e)!);

    if (e < 1) {
      final j = min(t.at, n - 1);
      final next = j + 1;
      final f = _ease(t.move);
      final xNow = 160 - 300 * f;
      final xNext = 160 + 300 * (1 - f);
      final first = j == 0 && t.move == 0 ? t.appear : 1.0;
      _light(c, ui.lerpDouble(xNow, xNext, next < n ? f : 0)!, (1 - e) * first);
      for (final (k, x) in [(j, xNow), (next, xNext)]) {
        if (k < 0 || k >= n || (k == next && t.move == 0)) continue;
        final a = (1 - e) * (k == j ? first : 1);
        final r = Rect.fromCircle(center: Offset(x, _y), radius: _r);
        c.saveLayer(r.inflate(4), Paint()..color = Colors.white.withValues(alpha: a));
        face(c, r, k, round: true);
        c.restore();
        final cap = SceneFilm.text(caption(k), 17, weight: FontWeight.w700, color: accent, width: 280, lines: 1, align: TextAlign.center);
        SlideFilm.centre(c, cap, Offset(x, _floor + 40), a);
      }
    }
    if (e > 0) {
      // House lights up: everything on stage at once.
      final cols = n <= 4 ? n : (n <= 6 ? 3 : 4);
      final rows = (n / cols).ceil();
      final rr = min(48.0, min(300 / cols, 240 / rows) / 2 - 6);
      for (var k = 0; k < n; k++) {
        final a = _clamp(e * (n + 3) - k);
        if (a <= 0) continue;
        final row = k ~/ cols, col = k % cols;
        final inRow = row == rows - 1 ? n - row * cols : cols;
        final cw = 300 / cols;
        final x = 10 + (300 - inRow * cw) / 2 + (col + 0.5) * cw;
        final y = 60 + (row + 0.5) * (240 / rows);
        c.drawCircle(Offset(x, y), rr + 10,
            Paint()
              ..shader = ui.Gradient.radial(Offset(x, y), rr + 10, [
                accent.withValues(alpha: 0.35 * a),
                accent.withValues(alpha: 0),
              ]));
        final r = Rect.fromCircle(center: Offset(x, y), radius: rr * (0.6 + 0.4 * a));
        c.saveLayer(r.inflate(2), Paint()..color = Colors.white.withValues(alpha: a));
        face(c, r, k, round: true);
        c.restore();
      }
    }
  }
}

// ── Year: Neon signs ──────────────────────────────────────────────────────

/// A brick wall of neon signs, one a slide. Each flickers on with the
/// slide's word as the camera reaches it; the ending pulls back with every
/// sign lit.
class NeonFilm extends SlideFilm {
  NeonFilm(super.a);

  @override
  Color get ground => const Color(0xFF221413);
  @override
  Color get ink => const Color(0xFFFFFFFF);
  @override
  Color get accent => const Color(0xFFFF4FA3);

  static const _gapY = 210.0;
  static const _hues = [
    Color(0xFFFF4FA3),
    Color(0xFF3DE7FF),
    Color(0xFFB6FF4A),
    Color(0xFFFFA43D),
    Color(0xFFB98CFF),
    Color(0xFFFFF15C),
  ];
  Color _hue(int j) => _hues[(j + seed).abs() % _hues.length];

  @override
  void background(Canvas c, Rect all, SceneTime t) {
    super.background(c, all, t);
    final line = Paint()
      ..color = const Color(0x16000000)
      ..strokeWidth = 1.4;
    for (var y = 0.0, row = 0; y < all.height; y += 18, row++) {
      c.drawLine(Offset(0, y), Offset(all.width, y), line);
      for (var x = (row.isEven ? 0.0 : 20.0); x < all.width; x += 40) {
        c.drawLine(Offset(x, y), Offset(x, y + 18), line);
      }
    }
  }

  /// How lit sign [j] is: off, flickering on, then steady.
  double _lit(SceneTime t, int j, double e) {
    // Lit while its slide is on, dimming as the camera leaves it.
    final on = j != t.at ? 0.0 : (t.move == 0 ? t.appear : 1 - t.move * 2);
    final end = _clamp(e * (n + 3) - j);
    final u = max(on, end);
    if (u >= 0.6) return 1;
    if (u <= 0) return 0;
    // A few quick flickers before it holds.
    return sin(t.now * 70 + j) > 0.2 ? 0.9 : 0.15;
  }

  void _sign(Canvas c, int j, double lit) {
    final hue = _hue(j);
    final box = Rect.fromCenter(center: Offset.zero, width: 286, height: 150);
    final tube = Color.lerp(const Color(0xFF3A2826), hue, lit)!;
    final p = fit(label(j, 18), box.width - 40, box.height - 58, tube, weight: FontWeight.w600);
    final cap = SceneFilm.text(caption(j), 13, weight: FontWeight.w600, color: tube.withValues(alpha: 0.9), width: box.width - 40, lines: 1, align: TextAlign.center);
    final frame = RRect.fromRectAndRadius(box, const Radius.circular(22));
    void draw() {
      c.drawRRect(frame,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..color = tube);
      SlideFilm.centre(c, p, const Offset(0, -6));
      SlideFilm.centre(c, cap, Offset(0, box.bottom - 20));
    }

    if (lit > 0) {
      c.saveLayer(box.inflate(40),
          Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: 9, sigmaY: 9));
      draw();
      c.restore();
    }
    draw();
  }

  @override
  void scene(Canvas c, SceneTime t) {
    final e = _ease(t.end * 1.4);
    final pos = min(t.cam, n - 1.0);
    final whole = min(1.0, 370 / (n * _gapY));
    final k = ui.lerpDouble(1, whole, e)!;
    final focus = ui.lerpDouble(pos * _gapY, (n - 1) * _gapY / 2, e)!;
    c.save();
    c.clipRect(const Rect.fromLTWH(-40, -40, 400, 420));
    c.translate(160, 175);
    c.scale(k);
    c.translate(0, -focus);
    for (var j = 0; j < n; j++) {
      final y = j * _gapY;
      if (e == 0 && (y - focus).abs() > _gapY * 1.5) continue;
      c.save();
      c.translate(0, y);
      _sign(c, j, _lit(t, j, e));
      c.restore();
    }
    c.restore();
  }
}

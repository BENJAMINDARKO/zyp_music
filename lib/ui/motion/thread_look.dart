import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/services/story_script.dart';

/// How the thread itself is drawn.
enum ThreadFinish {
  solid,

  /// Dashed between a slide's word and its figure, which stay whole.
  dashed,
  glowing,
}

/// What tells one story style from another. The film is always the thread's:
/// a look only changes its colours, its thread and a faint pattern on the
/// walls of its rooms.
class ThreadLook {
  final Color thread;
  final List<Color> rooms;

  /// Behind the pulled-back view at the end.
  final Color night;
  final ThreadFinish finish;

  /// Draws the pattern of room [i] on a room of [size], under everything.
  final void Function(Canvas c, Size size, int i, Color room, Color night)?
      pattern;

  const ThreadLook({
    required this.thread,
    required this.rooms,
    this.night = const Color(0xFF0B0E13),
    this.finish = ThreadFinish.solid,
    this.pattern,
  });

  static ThreadLook of(StoryStyle style) => switch (style) {
        StoryStyle.thread => thread_,
        StoryStyle.crate => _crate,
        StoryStyle.posters => _posters,
        StoryStyle.tickets => _tickets,
        StoryStyle.blocks => _blocks,
        StoryStyle.flaps => _flaps,
        StoryStyle.filmStrip => _filmStrip,
        StoryStyle.spotlight => _spotlight,
        StoryStyle.neon => _neon,
      };

  static const thread_ = ThreadLook(
    thread: Color(0xFFFFC233),
    rooms: [
      Color(0xFF10357A), // blue
      Color(0xFF7C2314), // brick
      Color(0xFF0C4D3C), // green
      Color(0xFF23262E), // slate
      Color(0xFF0A4C5E), // teal
      Color(0xFF5E3A06), // ochre
      Color(0xFF731B3A), // wine
    ],
  );

  /// Record crate: worn sleeves, the grooves of a record on the wall.
  static const _crate = ThreadLook(
    thread: Color(0xFFFFA654),
    rooms: [
      Color(0xFF5A2A16),
      Color(0xFF1F4A48),
      Color(0xFF6B1F2A),
      Color(0xFF3A3420),
      Color(0xFF2B2F4F),
      Color(0xFF2F4426),
      Color(0xFF4A2440),
    ],
    night: Color(0xFF14100C),
    pattern: _grooves,
  );

  /// Poster wall: louder inks, printed in dots.
  static const _posters = ThreadLook(
    thread: Color(0xFFFFD84A),
    rooms: [
      Color(0xFFA8231B),
      Color(0xFF1B3FA6),
      Color(0xFF0B6148),
      Color(0xFF6A1F8C),
      Color(0xFF1F1F24),
      Color(0xFF9A2257),
      Color(0xFF0B5A78),
    ],
    pattern: _dots,
  );

  /// Ticket stubs: punched edges and a perforated thread.
  static const _tickets = ThreadLook(
    thread: Color(0xFFFFE08A),
    rooms: [
      Color(0xFF14425F),
      Color(0xFF7A2B2B),
      Color(0xFF1F5145),
      Color(0xFF5B3A1E),
      Color(0xFF3B2F63),
      Color(0xFF26505C),
      Color(0xFF6C2748),
    ],
    finish: ThreadFinish.dashed,
    pattern: _punched,
  );

  /// Stacking blocks: one more block against the wall on every slide.
  static const _blocks = ThreadLook(
    thread: Color(0xFFFFB38A),
    rooms: [
      Color(0xFF1D4E89),
      Color(0xFF8A3324),
      Color(0xFF2C5E3F),
      Color(0xFF52357B),
      Color(0xFF0F5C63),
      Color(0xFF6B4410),
      Color(0xFF7B2650),
    ],
    pattern: _stack,
  );

  /// Split-flap board: dark tiles, each with its fold.
  static const _flaps = ThreadLook(
    thread: Color(0xFFFFC83D),
    rooms: [
      Color(0xFF24272D),
      Color(0xFF1C3140),
      Color(0xFF38252A),
      Color(0xFF22352D),
      Color(0xFF2B2A3D),
      Color(0xFF3A3020),
    ],
    night: Color(0xFF0D0E10),
    pattern: _tiles,
  );

  /// Film strip: sprocket holes above and below.
  static const _filmStrip = ThreadLook(
    thread: Color(0xFFF0BC5E),
    rooms: [
      Color(0xFF3B2A20),
      Color(0xFF1E3A44),
      Color(0xFF4E211F),
      Color(0xFF2B3A26),
      Color(0xFF34284A),
      Color(0xFF4B3913),
    ],
    night: Color(0xFF0B0908),
    pattern: _sprockets,
  );

  /// Spotlight stage: dark rooms with one light falling on the figure.
  static const _spotlight = ThreadLook(
    thread: Color(0xFFFFE3A3),
    rooms: [
      Color(0xFF15233F),
      Color(0xFF3B1520),
      Color(0xFF14302A),
      Color(0xFF2B1B40),
      Color(0xFF33240F),
      Color(0xFF122F3B),
    ],
    night: Color(0xFF07070B),
    pattern: _beam,
  );

  /// Neon signs: brick walls at night and a thread that glows.
  static const _neon = ThreadLook(
    thread: Color(0xFFFF6FB5),
    rooms: [
      Color(0xFF1A1436),
      Color(0xFF331322),
      Color(0xFF0E2A33),
      Color(0xFF2A1A12),
      Color(0xFF12261E),
      Color(0xFF2B1038),
    ],
    night: Color(0xFF08060D),
    finish: ThreadFinish.glowing,
    pattern: _bricks,
  );
}

Color _lighter(Color room, double by) => Color.lerp(room, Colors.white, by)!;

void _grooves(Canvas c, Size s, int i, Color room, Color night) {
  final at = Offset(s.width * (i.isEven ? 0.86 : 0.14), s.height * 0.7);
  final p = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.2
    ..color = _lighter(room, 0.07);
  for (var r = 46.0; r < 250; r += 11) {
    c.drawCircle(at, r, p);
  }
}

void _dots(Canvas c, Size s, int i, Color room, Color night) {
  final p = Paint()..color = _lighter(room, 0.08);
  const gap = 15.0;
  // Largest in one bottom corner, gone by the middle of the wall.
  for (var y = s.height, row = 0; y > s.height * 0.45; y -= gap, row++) {
    for (var x = row.isEven ? 0.0 : gap / 2; x <= s.width; x += gap) {
      final far = i.isEven ? s.width - x : x;
      final u = 1 - (s.height - y) / (s.height * 0.55) - far / s.width * 0.45;
      if (u > 0.08) c.drawCircle(Offset(x, y), u * 6, p);
    }
  }
}

void _punched(Canvas c, Size s, int i, Color room, Color night) {
  final p = Paint()..color = night;
  final n = (s.height / 22).round();
  for (var k = 0; k <= n; k++) {
    final y = s.height * k / n;
    c.drawCircle(Offset(0, y), 6, p);
    c.drawCircle(Offset(s.width, y), 6, p);
  }
}

void _stack(Canvas c, Size s, int i, Color room, Color night) {
  final r = Random(i * 7 + 3);
  const h = 34.0;
  final n = min(i + 1, (s.height * 0.6 / h).floor());
  for (var k = 0; k < n; k++) {
    final w = 120 + r.nextDouble() * 110;
    final x = s.width / 2 + (r.nextDouble() - 0.5) * 50;
    c.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(x - w / 2, s.height - (k + 1) * h, w, h - 3),
            const Radius.circular(6)),
        Paint()..color = _lighter(room, k.isEven ? 0.06 : 0.09));
  }
}

void _tiles(Canvas c, Size s, int i, Color room, Color night) {
  const cols = 6;
  final w = s.width / cols, h = w * 1.45;
  final fill = Paint()..color = _lighter(room, 0.035);
  final fold = Paint()
    ..strokeWidth = 1.4
    ..color = Color.lerp(room, night, 0.5)!;
  for (var y = 0.0; y < s.height; y += h) {
    for (var k = 0; k < cols; k++) {
      final tile = Rect.fromLTWH(k * w, y, w, h).deflate(2.5);
      c.drawRRect(RRect.fromRectAndRadius(tile, const Radius.circular(5)), fill);
      c.drawLine(tile.centerLeft, tile.centerRight, fold);
    }
  }
}

void _sprockets(Canvas c, Size s, int i, Color room, Color night) {
  final p = Paint()..color = _lighter(room, 0.3);
  const n = 18;
  for (var k = 0; k < n; k++) {
    final x = (k + 0.5) * s.width / n;
    for (final y in [8.0, s.height - 7]) {
      c.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromCenter(center: Offset(x, y), width: 9, height: 6),
              const Radius.circular(1.5)),
          p);
    }
  }
}

void _beam(Canvas c, Size s, int i, Color room, Color night) {
  final from = Offset(s.width * (i.isEven ? 0.2 : 0.8), -20);
  final to = Offset(s.width / 2, s.height * 0.72);
  final light = _lighter(room, 0.5);
  c.drawPath(
      Path()
        ..moveTo(from.dx - 6, from.dy)
        ..lineTo(from.dx + 6, from.dy)
        ..lineTo(to.dx + 150, to.dy)
        ..lineTo(to.dx - 150, to.dy)
        ..close(),
      Paint()
        ..shader = ui.Gradient.linear(from, to,
            [light.withValues(alpha: 0.22), light.withValues(alpha: 0.05)]));
  c.drawOval(
      Rect.fromCenter(center: to, width: 300, height: 70),
      Paint()..color = light.withValues(alpha: 0.1));
}

void _bricks(Canvas c, Size s, int i, Color room, Color night) {
  final p = Paint()
    ..strokeWidth = 1.2
    ..color = _lighter(room, 0.06);
  for (var y = 0.0, row = 0; y < s.height; y += 20, row++) {
    c.drawLine(Offset(0, y), Offset(s.width, y), p);
    for (var x = row.isEven ? 0.0 : 22.5; x < s.width; x += 45) {
      c.drawLine(Offset(x, y), Offset(x, y + 20), p);
    }
  }
}

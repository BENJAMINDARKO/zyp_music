import 'dart:math';

import 'package:flutter/material.dart';

import '../widgets/zyp_logo.dart';

/// The ZYP Music mark (assets/branding/zyp-music-mark.svg), drawn straight
/// onto a canvas so pictures and videos made off screen carry it too.
/// [ink] takes the place of its white, for light grounds. In December it
/// wears a Santa hat, which rises above [at] without changing its size.
void paintZypMark(
  Canvas c,
  Offset at,
  double height, {
  Color ink = const Color(0xFFF5F7FA),
  bool? christmas,
}) {
  // The SVG's view box: 180 316 770 392.
  final k = height / 392;
  c.save();
  c.translate(at.dx, at.dy);
  c.scale(k);
  c.translate(-180, -316);

  final z = Path()
    ..moveTo(196, 336)
    ..lineTo(496, 336)
    ..lineTo(496, 404)
    ..lineTo(300, 620)
    ..lineTo(496, 620)
    ..lineTo(496, 688)
    ..lineTo(196, 688)
    ..lineTo(196, 620)
    ..lineTo(392, 404)
    ..lineTo(196, 404)
    ..close();
  c.drawPath(z, Paint()..color = ink);
  c.drawPath(
    z,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 16
      ..strokeJoin = StrokeJoin.round
      ..color = ink,
  );

  final play = Path()
    ..moveTo(560, 420)
    ..lineTo(560, 604)
    ..lineTo(716, 512)
    ..close();
  const blue = Color(0xFF19B5F5);
  c.drawPath(play, Paint()..color = blue);
  c.drawPath(
    play,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 22
      ..strokeJoin = StrokeJoin.round
      ..color = blue,
  );

  final line = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 44
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  c.drawPath(
    Path()
      ..moveTo(838, 366)
      ..cubicTo(838, 430, 906, 438, 906, 512),
    line..color = ink.withValues(alpha: ink.a * 0.5),
  );
  c.drawLine(const Offset(838, 632), const Offset(838, 366), line..color = ink);

  c.save();
  c.translate(794, 640);
  c.rotate(-20 * pi / 180);
  c.drawOval(
    Rect.fromCenter(center: Offset.zero, width: 120, height: 92),
    Paint()..color = ink,
  );
  c.restore();
  if (christmas ?? ZypBrand.isChristmas) _paintHat(c);
  c.restore();
}

/// The hat of assets/branding/zyp-music-mark-xmas.svg, the one ZYP TV wears,
/// on the Z's top-left corner.
void _paintHat(Canvas c) {
  c.save();
  c.translate(188, 328);
  c.scale(.617);
  final edge = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 8
    ..strokeJoin = StrokeJoin.round
    ..color = const Color(0xFF0B0E14);
  void both(Path p, Color fill) {
    c.drawPath(p, Paint()..color = fill);
    c.drawPath(p, edge);
  }

  both(
    Path()
      ..moveTo(8, 66)
      ..cubicTo(16, 8, 58, -68, 122, -72)
      ..cubicTo(184, -76, 226, -36, 240, 8)
      ..cubicTo(216, -8, 196, -12, 176, -8)
      ..cubicTo(190, 14, 196, 40, 197, 60)
      ..close(),
    const Color(0xFFE3262E),
  );
  c.drawPath(
    Path()
      ..moveTo(176, -8)
      ..cubicTo(190, 14, 196, 40, 197, 60)
      ..lineTo(160, 60)
      ..cubicTo(164, 28, 154, -6, 126, -28)
      ..cubicTo(146, -24, 162, -16, 176, -8)
      ..close(),
    Paint()..color = const Color(0xFFB3161F),
  );
  both(
    Path()..addOval(Rect.fromCircle(center: const Offset(241, 18), radius: 27)),
    const Color(0xFFFFFFFF),
  );
  both(
    Path()
      ..moveTo(12, 54)
      ..lineTo(188, 46)
      ..arcToPoint(const Offset(190, 92), radius: const Radius.circular(23))
      ..lineTo(14, 100)
      ..arcToPoint(const Offset(12, 54), radius: const Radius.circular(23))
      ..close(),
    const Color(0xFFFFFFFF),
  );
  c.restore();
}

/// How wide the mark is at [height].
double zypMarkWidth(double height) => height * 770 / 392;

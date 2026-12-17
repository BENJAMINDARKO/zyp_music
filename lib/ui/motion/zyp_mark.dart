import 'dart:math';

import 'package:flutter/material.dart';

/// The ZYP Music mark (assets/branding/zyp-music-mark.svg), drawn straight
/// onto a canvas so pictures and videos made off screen carry it too.
/// [ink] takes the place of its white, for light grounds.
void paintZypMark(Canvas c, Offset at, double height,
    {Color ink = const Color(0xFFF5F7FA)}) {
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
        ..color = ink);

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
        ..color = blue);

  final line = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 44
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  c.drawPath(
      Path()
        ..moveTo(838, 366)
        ..cubicTo(838, 430, 906, 438, 906, 512),
      line..color = ink.withValues(alpha: ink.a * 0.5));
  c.drawLine(const Offset(838, 632), const Offset(838, 366), line..color = ink);

  c.save();
  c.translate(794, 640);
  c.rotate(-20 * pi / 180);
  c.drawOval(Rect.fromCenter(center: Offset.zero, width: 120, height: 92),
      Paint()..color = ink);
  c.restore();
  c.restore();
}

/// How wide the mark is at [height].
double zypMarkWidth(double height) => height * 770 / 392;

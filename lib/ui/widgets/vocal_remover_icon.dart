import 'package:flutter/material.dart';

/// The vocal remover's icon: a head singing, its voice struck through.
/// Outlined when off; the head fills in when the remover is on. Drawn on
/// the same 24-unit grid and stroke weight as the Phosphor icons beside it.
class VocalRemoverIcon extends StatelessWidget {
  final double size;
  final Color color;
  final bool active;

  const VocalRemoverIcon({
    super.key,
    this.size = 24,
    required this.color,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _VocalRemoverPainter(color, active)),
    );
  }
}

class _VocalRemoverPainter extends CustomPainter {
  final Color color;
  final bool active;

  _VocalRemoverPainter(this.color, this.active);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    canvas.scale(s, s);
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    // Head in profile, facing right, mouth open; drawn at 82% so the
    // voice has room in front of it.
    canvas.save();
    canvas.translate(1 - 1.8 * 0.82, 21 - 21 * 0.82);
    canvas.scale(0.82);
    final head = Path()
      ..moveTo(5, 21)
      ..lineTo(5, 17.6)
      ..cubicTo(2.9, 16.1, 1.8, 13.8, 1.8, 11.2)
      ..cubicTo(1.8, 6.8, 5.3, 3.2, 9.7, 3.2)
      ..cubicTo(13.3, 3.2, 15.9, 5.6, 16.4, 8.8)
      ..lineTo(17.9, 11.6)
      ..lineTo(16.4, 12.1)
      ..lineTo(15.2, 12.6) // open mouth
      ..lineTo(16.4, 13.4)
      ..lineTo(16.4, 15.1)
      ..cubicTo(16.4, 16.2, 15.5, 17.1, 14.4, 17.1)
      ..lineTo(12, 17.1)
      ..lineTo(12, 21);
    final headStroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6 / 0.82
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (active) {
      final closed = Path.from(head)..close();
      canvas.drawPath(closed, Paint()..color = color);
      canvas.drawPath(closed, headStroke..strokeCap = StrokeCap.butt);
    } else {
      canvas.drawPath(head, headStroke);
    }
    canvas.restore();

    // The voice: two arcs leaving the mouth, struck through. The slash
    // cuts a small gap so the strike reads at 20 px.
    canvas.saveLayer(const Rect.fromLTWH(0, 0, 24, 24), Paint());
    const c = Offset(13.0, 13.6);
    for (final r in [3.4, 6.8]) {
      canvas.drawArc(
          Rect.fromCircle(center: c, radius: r), -0.8, 1.6, false, stroke);
    }
    const a = Offset(14.6, 21.0);
    const b = Offset(22.4, 6.6);
    canvas.drawLine(
      a,
      b,
      Paint()
        ..blendMode = BlendMode.clear
        ..strokeWidth = 3.4
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(a, b, stroke);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_VocalRemoverPainter old) =>
      old.color != color || old.active != active;
}

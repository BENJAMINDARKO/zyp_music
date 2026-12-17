import 'dart:math';

import 'package:flutter/material.dart';

import 'thread_film.dart';

/// The story's thread stretched across a card and plucked once a bar, at the
/// listener's own tempo. Flat and still when the system asks for less motion.
class ThreadPulse extends StatefulWidget {
  /// Beats a second.
  final double beat;
  const ThreadPulse({super.key, required this.beat});

  @override
  State<ThreadPulse> createState() => _ThreadPulseState();
}

class _ThreadPulseState extends State<ThreadPulse>
    with SingleTickerProviderStateMixin {
  late final _bar = AnimationController(vsync: this);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _run();
  }

  @override
  void didUpdateWidget(ThreadPulse old) {
    super.didUpdateWidget(old);
    if (old.beat != widget.beat) _run();
  }

  void _run() {
    _bar.stop();
    if (MediaQuery.of(context).disableAnimations) return;
    _bar.repeat(period: Duration(milliseconds: (4000 / widget.beat).round()));
  }

  @override
  void dispose() {
    _bar.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: RepaintBoundary(
          child: CustomPaint(
            size: const Size(double.infinity, 32),
            painter: _PulsePainter(_bar),
          ),
        ),
      );
}

class _PulsePainter extends CustomPainter {
  final Animation<double> bar;
  _PulsePainter(this.bar) : super(repaint: bar);

  @override
  void paint(Canvas canvas, Size size) {
    final t = bar.value;
    // Struck near the left; the wave runs right and dies away.
    final front = t * 1.5 - 0.1;
    final path = Path();
    for (var x = 0.0; x <= size.width; x += 2) {
      final u = x / size.width;
      final near = exp(-pow((u - front) / 0.16, 2).toDouble());
      final ends = min(1.0, min(u, 1 - u) * 8);
      final y = size.height / 2 +
          sin((u - front) * 70) * near * ends * size.height * 0.44 * (1 - t * 0.6);
      x == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = storyThread);
  }

  @override
  bool shouldRepaint(_PulsePainter old) => old.bar != bar;
}

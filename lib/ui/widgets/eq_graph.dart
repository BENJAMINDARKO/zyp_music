import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';
import '../../presentation/providers/equalizer_provider.dart';

const eqBandNames = [
  '31', '45', '63', '90', '125', '180', '250', '355', //
  '500', '710', '1k', '1.4k', '2k', '4k', '8k', '16k',
];

/// "+3 dB", "−4.5 dB" or "0 dB".
String eqDecibels(double v) {
  final n = (v * 2).round() / 2;
  final text = n.abs().toStringAsFixed(n == n.roundToDouble() ? 0 : 1);
  return '${n > 0 ? '+' : n < 0 ? '−' : ''}$text dB';
}

/// A still picture of an equalizer curve.
class EqCurve extends StatelessWidget {
  const EqCurve({super.key, required this.gains, this.on = true, this.height = 56});

  final List<double> gains;
  final bool on;
  final double height;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox(
          height: height,
          width: double.infinity,
          child: CustomPaint(painter: _CurvePainter(gains: gains, on: on)),
        ),
      );
}

/// The 16 bands side by side. Dragging up or down anywhere in a band's column
/// moves that band only, by as much as the finger moves; a tap picks the band
/// for the buttons below the graph.
class EqGraph extends StatefulWidget {
  const EqGraph({
    super.key,
    required this.gains,
    required this.on,
    required this.selected,
    required this.onSelect,
    required this.onChanged,
  });

  final List<double> gains;
  final bool on;
  final int selected;
  final ValueChanged<int> onSelect;
  final void Function(int band, double gain) onChanged;

  @override
  State<EqGraph> createState() => _EqGraphState();
}

class _EqGraphState extends State<EqGraph> {
  static const _labelHeight = 22.0;
  static const _max = EqualizerSettings.maxGain;
  double _raw = 0;

  /// The band being dragged. Moves can arrive before the new selection does.
  int _dragged = 0;

  int _bandAt(double x, double width) =>
      (x / (width / eqBandNames.length)).floor().clamp(0, eqBandNames.length - 1);

  void _step(int band, double by) {
    widget.onSelect(band);
    widget.onChanged(band, (widget.gains[band] + by).clamp(-_max, _max));
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final plot = box.maxHeight - _labelHeight;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onTapUp: (d) => widget.onSelect(_bandAt(d.localPosition.dx, box.maxWidth)),
        onVerticalDragStart: (d) {
          final band = _bandAt(d.localPosition.dx, box.maxWidth);
          _raw = widget.gains[band];
          _dragged = band;
          widget.onSelect(band);
        },
        onVerticalDragUpdate: (d) {
          final before = widget.gains[_dragged];
          final travel = plot - _CurvePainter.inset * 2;
          _raw = (_raw - d.delta.dy / travel * _max * 2).clamp(-_max, _max);
          final next = (_raw * 2).round() / 2;
          if (next == before) return;
          if (next == 0) HapticFeedback.selectionClick();
          widget.onChanged(_dragged, next);
        },
        child: Column(
          children: [
            SizedBox(
              height: plot,
              width: double.infinity,
              child: CustomPaint(
                painter: _CurvePainter(
                  gains: widget.gains,
                  on: widget.on,
                  selected: widget.selected,
                  grid: true,
                ),
                child: Row(
                  children: [
                    for (var i = 0; i < eqBandNames.length; i++)
                      Expanded(
                        child: Semantics(
                          container: true,
                          slider: true,
                          selected: i == widget.selected,
                          label: '${eqBandNames[i]} hertz',
                          value: eqDecibels(widget.gains[i]),
                          increasedValue: eqDecibels(min(_max, widget.gains[i] + 1)),
                          decreasedValue: eqDecibels(max(-_max, widget.gains[i] - 1)),
                          onIncrease: () => _step(i, 1),
                          onDecrease: () => _step(i, -1),
                          child: const SizedBox.expand(),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            ExcludeSemantics(
              child: SizedBox(
                height: _labelHeight,
                child: Row(
                  children: [
                    for (var i = 0; i < eqBandNames.length; i++)
                      Expanded(
                        // Every other name: 16 would run into each other.
                        child: i.isEven
                            ? OverflowBox(
                                maxWidth: 48,
                                alignment: Alignment.bottomCenter,
                                child: Text(
                                  eqBandNames[i],
                                  textScaler: TextScaler.noScaling,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: i == widget.selected
                                        ? ZypColors.text
                                        : ZypColors.text3,
                                  ),
                                ),
                              )
                            : const SizedBox(),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    });
  }
}

class _CurvePainter extends CustomPainter {
  _CurvePainter({
    required this.gains,
    required this.on,
    this.selected,
    this.grid = false,
  });

  /// Room above +12 and below −12 for the dots.
  static const inset = 10.0;

  final List<double> gains;
  final bool on;
  final int? selected;
  final bool grid;

  @override
  void paint(Canvas canvas, Size size) {
    if (gains.isEmpty) return;
    final edge = grid ? inset : 3.0;
    final step = size.width / gains.length;
    double y(double db) =>
        size.height / 2 -
        db / EqualizerSettings.maxGain * (size.height / 2 - edge);
    final points = [
      for (var i = 0; i < gains.length; i++) Offset(step * (i + 0.5), y(gains[i])),
    ];

    final line = Paint()
      ..color = ZypColors.line
      ..strokeWidth = 1;
    if (grid) {
      for (final db in const [12.0, 6.0, -6.0, -12.0]) {
        canvas.drawLine(Offset(0, y(db)), Offset(size.width, y(db)), line);
      }
      final s = selected;
      if (s != null) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(step * s, 0, step, size.height),
            const Radius.circular(ZypRadius.control),
          ),
          Paint()..color = ZypColors.raised2,
        );
      }
    }
    canvas.drawLine(Offset(0, y(0)), Offset(size.width, y(0)),
        Paint()..color = ZypColors.lineStrong);

    final curve = Path()..moveTo(0, points.first.dy);
    curve.lineTo(points.first.dx, points.first.dy);
    for (var i = 0; i < points.length - 1; i++) {
      // Flat at each dot, so the curve never passes a band's value.
      final a = points[i], b = points[i + 1];
      final mid = (a.dx + b.dx) / 2;
      curve.cubicTo(mid, a.dy, mid, b.dy, b.dx, b.dy);
    }
    curve.lineTo(size.width, points.last.dy);

    final color = on ? ZypColors.accent : ZypColors.text3;
    final fill = Path.from(curve)
      ..lineTo(size.width, y(0))
      ..lineTo(0, y(0))
      ..close();
    canvas.drawPath(fill, Paint()..color = color.withValues(alpha: 0.14));
    canvas.drawPath(
      curve,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = color,
    );
    if (!grid) return;
    for (var i = 0; i < points.length; i++) {
      final picked = i == selected;
      canvas.drawCircle(points[i], picked ? 8 : 4.5, Paint()..color = color);
      if (picked) canvas.drawCircle(points[i], 4, Paint()..color = ZypColors.ground);
    }
  }

  @override
  bool shouldRepaint(_CurvePainter old) =>
      old.gains != gains || old.on != on || old.selected != selected;
}

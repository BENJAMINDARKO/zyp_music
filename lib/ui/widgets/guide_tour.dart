import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/theme/app_theme.dart';

/// One stop of the guide: what [target] is and what it does.
class GuideStep {
  const GuideStep(this.target, this.title, this.text);

  final GlobalKey target;
  final String title;
  final String text;

  /// Where the target is on screen, or null when it isn't shown.
  Rect? get rect {
    final box = target.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return null;
    if (box.size.isEmpty) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }
}

/// The first-run guide. It comes in parts, each shown once, the first time the
/// listener opens the place it explains.
abstract final class Guide {
  static const doneKey = 'guideDone';
  static const offKey = 'guideOff';

  /// Parts left with the back button. They are offered again next launch.
  static final Set<String> _later = {};

  @visibleForTesting
  static void forgetLeft() => _later.clear();

  /// Shows [part] over the page of [context] unless it was finished before or
  /// the guide was turned off.
  static Future<void> offer(
      BuildContext context, String part, List<GuideStep> steps) async {
    if (_later.contains(part)) return;
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(offKey) ?? false) return;
    final done = prefs.getStringList(doneKey) ?? const [];
    if (done.contains(part) || !context.mounted) return;
    // Something else is on top, like a dialog.
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    final shown = [
      for (final s in steps)
        if (s.rect != null) s
    ];
    if (shown.isEmpty) return;

    final still = MediaQuery.of(context).disableAnimations;
    final end = await Navigator.of(context, rootNavigator: true)
        .push<_GuideEnd>(PageRouteBuilder(
      opaque: false,
      transitionDuration: Duration(milliseconds: still ? 0 : 200),
      reverseTransitionDuration: Duration(milliseconds: still ? 0 : 150),
      pageBuilder: (_, _, _) => _GuidePage(steps: shown),
      transitionsBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    ));
    switch (end) {
      case _GuideEnd.finished:
        await prefs.setStringList(
            doneKey, [...?prefs.getStringList(doneKey), part]);
      case _GuideEnd.skipped:
        await prefs.setBool(offKey, true);
      case null:
        _later.add(part);
    }
  }
}

enum _GuideEnd { finished, skipped }

class _GuidePage extends StatefulWidget {
  const _GuidePage({required this.steps});

  final List<GuideStep> steps;

  @override
  State<_GuidePage> createState() => _GuidePageState();
}

class _GuidePageState extends State<_GuidePage> {
  static const _arrow = 40.0;

  int _at = 0;
  late Rect _rect = widget.steps.first.rect!;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The screen may have been turned, which moves everything.
    MediaQuery.sizeOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final rect = mounted ? widget.steps[_at].rect : null;
      if (rect != null && rect != _rect) setState(() => _rect = rect);
    });
  }

  void _go(int by) {
    var to = _at + by;
    while (to >= 0 && to < widget.steps.length) {
      final rect = widget.steps[to].rect;
      if (rect != null) {
        setState(() {
          _at = to;
          _rect = rect;
        });
        return;
      }
      to += by;
    }
    if (by > 0) Navigator.of(context).pop(_GuideEnd.finished);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final size = media.size;
    final hole = _rect.inflate(4);
    final below = hole.center.dy < size.height / 2;
    final width = (size.width - 32).clamp(0.0, 340.0);
    final left =
        (hole.center.dx - width / 2).clamp(16.0, size.width - 16 - width);
    final room = below
        ? size.height - hole.bottom - _arrow - media.padding.bottom - 16
        : hole.top - _arrow - media.padding.top - 16;

    return PopScope(
      canPop: _at == 0,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _go(-1);
      },
      child: Material(
        type: MaterialType.transparency,
        child: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: () {},
                child: CustomPaint(
                  painter: _PointerPainter(hole, below, _arrow),
                ),
              ),
            ),
            Positioned(
              left: left,
              width: width,
              top: below ? hole.bottom + _arrow : null,
              bottom: below ? null : size.height - hole.top + _arrow,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: room.clamp(120.0, 900.0)),
                child: _card(widget.steps[_at]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card(GuideStep step) {
    final last = _at == widget.steps.length - 1;
    return Semantics(
      container: true,
      liveRegion: true,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: ZypColors.raised,
          borderRadius: BorderRadius.circular(ZypRadius.surface),
          border: Border.all(color: ZypColors.lineStrong),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(right: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        step.title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: ZypColors.text,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        step.text,
                        style: const TextStyle(
                          fontSize: 14,
                          height: 1.4,
                          color: ZypColors.text2,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              // Large text puts the buttons on a line of their own.
              OverflowBar(
                alignment: MainAxisAlignment.end,
                overflowAlignment: OverflowBarAlignment.end,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: Text(
                      '${_at + 1} of ${widget.steps.length}',
                      style: const TextStyle(
                          fontSize: 13, color: ZypColors.text2),
                    ),
                  ),
                  if (!last)
                    TextButton(
                      onPressed: () =>
                          Navigator.of(context).pop(_GuideEnd.skipped),
                      style: TextButton.styleFrom(
                          foregroundColor: ZypColors.text2),
                      child: const Text('Skip guide'),
                    ),
                  TextButton(
                    onPressed: () => _go(1),
                    child: Text(last ? 'Got it' : 'Next'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Darkens the page around [hole] and points an arrow at it from the card.
class _PointerPainter extends CustomPainter {
  const _PointerPainter(this.hole, this.below, this.length);

  final Rect hole;
  final bool below;
  final double length;

  @override
  void paint(Canvas canvas, Size size) {
    final gap = RRect.fromRectAndRadius(
        hole, Radius.circular(hole.shortestSide.clamp(0.0, 32.0) / 2));
    canvas.drawPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(Offset.zero & size)
        ..addRRect(gap),
      Paint()..color = const Color(0xC7000000),
    );
    final line = Paint()
      ..color = ZypColors.accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawRRect(gap, line);

    final way = below ? 1.0 : -1.0;
    final x = hole.center.dx;
    final edge = below ? hole.bottom : hole.top;
    final tip = edge + 7 * way;
    canvas.drawPath(
      Path()
        ..moveTo(x, edge + (length - 2) * way)
        ..lineTo(x, tip)
        ..moveTo(x - 7, tip + 8 * way)
        ..lineTo(x, tip)
        ..lineTo(x + 7, tip + 8 * way),
      line,
    );
  }

  @override
  bool shouldRepaint(_PointerPainter old) =>
      old.hole != hole || old.below != below;
}

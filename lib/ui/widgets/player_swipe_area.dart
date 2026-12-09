import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Wraps the full player's artwork: drag sideways to change song (the area
/// follows the finger), drag down to close the player.
class PlayerSwipeArea extends StatefulWidget {
  final Widget child;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final VoidCallback onClose;

  const PlayerSwipeArea({
    super.key,
    required this.child,
    required this.onNext,
    required this.onPrevious,
    required this.onClose,
  });

  @override
  State<PlayerSwipeArea> createState() => _PlayerSwipeAreaState();
}

class _PlayerSwipeAreaState extends State<PlayerSwipeArea> {
  Offset _drag = Offset.zero;
  bool _dragging = false;
  Axis? _axis;

  static const _distance = 90.0;
  static const _speed = 600.0;

  void _start(DragStartDetails _) => setState(() {
        _dragging = true;
        _axis = null;
        _drag = Offset.zero;
      });

  void _update(DragUpdateDetails d) {
    setState(() {
      _drag += d.delta;
      _axis ??= _drag.distance > 8
          ? (_drag.dx.abs() > _drag.dy.abs() ? Axis.horizontal : Axis.vertical)
          : null;
    });
  }

  void _end(DragEndDetails d) {
    final v = d.velocity.pixelsPerSecond;
    if (_axis == Axis.horizontal &&
        (_drag.dx.abs() > _distance || v.dx.abs() > _speed)) {
      HapticFeedback.selectionClick();
      (_drag.dx < 0 || v.dx < -_speed) ? widget.onNext() : widget.onPrevious();
    } else if (_axis == Axis.vertical &&
        (_drag.dy > _distance || v.dy > _speed)) {
      widget.onClose();
    }
    setState(() {
      _dragging = false;
      _drag = Offset.zero;
    });
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.of(context).disableAnimations;
    final offset = reduceMotion
        ? Offset.zero
        : switch (_axis) {
            Axis.horizontal => Offset(_drag.dx * 0.5, 0),
            Axis.vertical => Offset(0, _drag.dy.clamp(0, 400) * 0.5),
            null => Offset.zero,
          };
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onPanStart: _start,
      onPanUpdate: _update,
      onPanEnd: _end,
      child: AnimatedContainer(
        duration: _dragging ? Duration.zero : const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        transform: Matrix4.translationValues(offset.dx, offset.dy, 0),
        child: widget.child,
      ),
    );
  }
}

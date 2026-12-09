import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

/// A flat panel: one step above the ground, set apart by a 1px line.
/// [blur] is accepted for call-site compatibility and has no effect.
class AuroraGlass extends StatelessWidget {
  const AuroraGlass({
    super.key,
    required this.child,
    this.borderRadius = ZypRadius.surface,
    this.padding,
    this.margin,
    this.blur = 0,
  });

  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double blur;

  @override
  Widget build(BuildContext context) {
    final radius = borderRadius > ZypRadius.sheet ? ZypRadius.sheet : borderRadius;
    return Container(
      margin: margin,
      padding: padding,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: ZypColors.panel,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: ZypColors.line),
      ),
      child: child,
    );
  }
}

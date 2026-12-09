import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

/// The window ground. Sits behind every route.
class GlobalBackground extends StatelessWidget {
  const GlobalBackground({super.key});

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(color: ZypColors.ground);
  }
}

import 'package:flutter/material.dart';

import '../screens/playing_screen.dart';

/// Opens the full player sliding up from the mini player, so swiping it back
/// down feels like the reverse of opening it.
Route<void> playerRoute() {
  return PageRouteBuilder<void>(
    transitionDuration: const Duration(milliseconds: 280),
    reverseTransitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (_, __, ___) => const PlayingScreen(),
    transitionsBuilder: (context, animation, _, child) {
      if (MediaQuery.of(context).disableAnimations) return child;
      final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic);
      return SlideTransition(
        position: Tween(begin: const Offset(0, 1), end: Offset.zero)
            .animate(curved),
        child: child,
      );
    },
  );
}

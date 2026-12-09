import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import 'aurora_glass.dart';

class PrismLoader extends StatefulWidget {
  final String title;
  final String subtitle;

  const PrismLoader({
    super.key,
    this.title = 'Getting your music ready',
    this.subtitle = 'Loading tracks, artwork and lyrics.',
  });

  @override
  State<PrismLoader> createState() => _PrismLoaderState();
}

class _PrismLoaderState extends State<PrismLoader> with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24.0),
        child: AuroraGlass(
          borderRadius: ZypRadius.surface,
          padding: const EdgeInsets.all(28.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 40,
                height: 40,
                child: CircularProgressIndicator(strokeWidth: 3),
              ),
              const SizedBox(height: 28),
              // Status text
              Text(
                widget.title,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: ZypColors.text,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                widget.subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: ZypColors.text3,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

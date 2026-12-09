import 'package:zyp_music/core/theme/app_theme.dart';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import '../screens/settings_screen.dart';

class GlassSidebar extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onItemSelected;
  final VoidCallback onSettingsTap;

  const GlassSidebar({
    super.key,
    required this.selectedIndex,
    required this.onItemSelected,
    required this.onSettingsTap,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 240,
      decoration: BoxDecoration(
        color: ZypColors.panel,
        border: const Border(
          right: BorderSide(color: ZypColors.line, width: 1),
        ),
      ),
      child: ClipRRect(
        child: SizedBox(
 child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.all(24.0),
                child: Row(
                  children: [
                    SvgPicture.asset(
                      'assets/branding/zyp-music-mark.svg',
                      height: 20,
                      semanticsLabel: 'ZYP Music',
                    ),
                    const SizedBox(width: 12),
                    Text(
                      'ZYP Music',
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              _buildMenuItem(context, PhosphorIconsRegular.house, 'Home', 0),
              _buildMenuItem(context, PhosphorIconsRegular.musicNotesSimple, 'Music Now', 1),
              _buildMenuItem(context, PhosphorIconsRegular.bookOpen, 'Library', 2),
              const Spacer(),
              InkWell(
                onTap: onSettingsTap,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                  child: Row(
                    children: [
                      Icon(PhosphorIconsRegular.gear, color: Theme.of(context).colorScheme.onSurface.withOpacity(0.54), size: 24),
                      const SizedBox(width: 16),
                      Text(
                        'Settings',
                        style: TextStyle(color: Theme.of(context).colorScheme.onSurface.withOpacity(0.54), fontSize: 16),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMenuItem(BuildContext context, IconData icon, String title, int index) {
    final isSelected = selectedIndex == index;
    return InkWell(
      onTap: () => onItemSelected(index),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        decoration: BoxDecoration(
          border: Border(
            left: BorderSide(
              color: isSelected ? Theme.of(context).colorScheme.onSurface : Colors.transparent,
              width: 0,
            ),
          ),
          color: isSelected ? ZypColors.accentSoft : Colors.transparent,
        ),
        child: Row(
          children: [
            Icon(
              icon,
              color: isSelected ? Theme.of(context).colorScheme.onSurface : Theme.of(context).colorScheme.onSurface.withOpacity(0.54),
              size: 24,
            ),
            const SizedBox(width: 16),
            Text(
              title,
              style: TextStyle(
                color: isSelected ? Theme.of(context).colorScheme.onSurface : Theme.of(context).colorScheme.onSurface.withOpacity(0.54),
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                fontSize: 16,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

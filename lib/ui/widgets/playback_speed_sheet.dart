import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../presentation/providers/player_provider.dart';
import '../../presentation/providers/settings_provider.dart';

/// The player's speed sheet: a slider, common speeds, and whether the speed
/// carries over to the next song.
class PlaybackSpeedSheet extends StatelessWidget {
  const PlaybackSpeedSheet({super.key});

  static const _presets = [0.75, 1.0, 1.25, 1.5];

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerProvider>();
    final settings = context.watch<SettingsProvider>();
    final speed = player.playbackSpeed;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text('Speed',
                  style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: ZypColors.text)),
            ),
            Text('${speed.toStringAsFixed(2)}x',
                style: const TextStyle(
                    fontSize: 15,
                    color: ZypColors.text2,
                    fontFeatures: [FontFeature.tabularFigures()])),
          ],
        ),
        Slider(
          value: speed.clamp(0.5, 2.0),
          min: 0.5,
          max: 2.0,
          divisions: 30,
          label: '${speed.toStringAsFixed(2)}x',
          semanticFormatterCallback: (v) => '${v.toStringAsFixed(2)} times',
          onChanged: player.setPlaybackSpeed,
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final p in _presets)
              ChoiceChip(
                label: Text(p == 1.0 ? 'Normal' : '${p}x'),
                selected: (speed - p).abs() < 0.005,
                onSelected: (_) => player.setPlaybackSpeed(p),
              ),
          ],
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Keep this speed for every song'),
          subtitle: const Text('When off, each new song starts at normal speed.'),
          value: settings.keepPlaybackSpeed,
          onChanged: (v) =>
              settings.setBoolSetting(SettingsProvider.keyKeepPlaybackSpeed, v),
        ),
      ],
    );
  }
}

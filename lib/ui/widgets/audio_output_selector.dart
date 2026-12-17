import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

import '../../core/services/audio_output.dart';
import '../../core/theme/app_theme.dart';

IconData _iconFor(String kind) {
  switch (kind) {
    case 'bluetooth':
      return PhosphorIconsRegular.bluetoothConnected;
    case 'wired':
      return PhosphorIconsRegular.headphones;
    case 'usb':
      return PhosphorIconsRegular.usb;
    case 'hdmi':
      return PhosphorIconsRegular.monitor;
    case 'line':
      return PhosphorIconsRegular.plugs;
    default:
      return PhosphorIconsRegular.speakerHigh;
  }
}

/// The pill under the player that names where the sound is playing.
/// Tapping it opens [AudioOutputSheet].
class AudioOutputSelector extends StatefulWidget {
  final Color iconColor;
  const AudioOutputSelector({super.key, required this.iconColor});

  @override
  State<AudioOutputSelector> createState() => _AudioOutputSelectorState();
}

class _AudioOutputSelectorState extends State<AudioOutputSelector> {
  @override
  void initState() {
    super.initState();
    AudioOutputService.instance.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final small = MediaQuery.of(context).size.height < 680;
    return ValueListenableBuilder<AudioOutputs>(
      valueListenable: AudioOutputService.instance.state,
      builder: (context, outputs, _) {
        final playing = outputs.playing;
        return Semantics(
          button: true,
          label: 'Audio output: ${playing?.label ?? 'Phone speaker'}',
          child: Material(
            color: widget.iconColor.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(16),
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => AudioOutputSheet.show(context),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: small ? 10 : 12,
                  vertical: small ? 6 : 8,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(_iconFor(playing?.kind ?? 'speaker'),
                        color: widget.iconColor, size: small ? 14 : 18),
                    SizedBox(width: small ? 4 : 6),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: small ? 90 : 140),
                      child: Text(
                        playing?.label ?? 'Phone speaker',
                        style: TextStyle(
                          color: widget.iconColor,
                          fontSize: small ? 10 : 12,
                          fontWeight: FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Lists the outputs the phone has and plays through the one tapped.
class AudioOutputSheet extends StatefulWidget {
  const AudioOutputSheet({super.key});

  static Future<void> show(BuildContext context) => showModalBottomSheet(
        context: context,
        showDragHandle: true,
        backgroundColor: ZypColors.panel,
        builder: (_) => const SafeArea(child: AudioOutputSheet()),
      );

  @override
  State<AudioOutputSheet> createState() => _AudioOutputSheetState();
}

class _AudioOutputSheetState extends State<AudioOutputSheet> {
  final _service = AudioOutputService.instance;

  @override
  void initState() {
    super.initState();
    _service.refresh();
  }

  Future<void> _choose(AudioOutput? output) async {
    final ok = await _service.choose(output);
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('That output is no longer connected')),
      );
    }
  }

  Widget _row({
    required IconData icon,
    required String title,
    String? subtitle,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final color = selected ? ZypColors.accent : ZypColors.text;
    return ListTile(
      leading: Icon(icon, color: color),
      title: Text(title,
          style: TextStyle(color: color, fontWeight: FontWeight.w500)),
      subtitle: subtitle == null
          ? null
          : Text(subtitle, style: const TextStyle(color: ZypColors.text3)),
      trailing: selected
          ? const Icon(PhosphorIconsBold.check, color: ZypColors.accent)
          : null,
      selected: selected,
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AudioOutputs>(
      valueListenable: _service.state,
      builder: (context, outputs, _) {
        final playing = outputs.playing;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'Play on',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: ZypColors.text,
                ),
              ),
            ),
            _row(
              icon: PhosphorIconsRegular.magicWand,
              title: 'Automatic',
              subtitle: outputs.chosenId == null && playing != null
                  ? 'Playing on ${playing.label}'
                  : 'Let Android pick the newest connected output',
              selected: outputs.chosenId == null,
              onTap: () => _choose(null),
            ),
            for (final o in outputs.all)
              _row(
                icon: _iconFor(o.kind),
                title: o.label,
                selected: outputs.chosenId == o.id,
                onTap: () => _choose(o),
              ),
            const Divider(color: ZypColors.line, height: 16),
            _row(
              icon: PhosphorIconsRegular.devices,
              title: 'More outputs',
              subtitle: 'Connect Bluetooth or other devices',
              selected: false,
              onTap: () async {
                Navigator.of(context).pop();
                await _service.openSystemSwitcher();
              },
            ),
            const SizedBox(height: 8),
          ],
        );
      },
    );
  }
}

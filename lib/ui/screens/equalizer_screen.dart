import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../presentation/providers/equalizer_provider.dart';
import '../widgets/eq_graph.dart';

class EqualizerScreen extends StatefulWidget {
  const EqualizerScreen({super.key});

  @override
  State<EqualizerScreen> createState() => _EqualizerScreenState();
}

class _EqualizerScreenState extends State<EqualizerScreen> {
  int _band = 2;

  @override
  Widget build(BuildContext context) {
    final eq = context.watch<EqualizerProvider>();
    final size = MediaQuery.sizeOf(context);
    final landscape = size.width > size.height;

    // The graph stays put while the rest scrolls, so a drag on it is always
    // meant for a band.
    final graph = Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        children: [
          Expanded(
            child: EqGraph(
              gains: eq.settings.bandGains,
              on: eq.settings.enabled,
              selected: _band,
              onSelect: (b) => setState(() => _band = b),
              onChanged: eq.setBandGain,
            ),
          ),
          _bandRow(eq),
        ],
      ),
    );
    final controls = ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        12,
        16,
        24 + MediaQuery.viewPaddingOf(context).bottom,
      ),
      children: [
        _presets(eq),
        const SizedBox(height: 24),
        ..._tone(eq),
        const SizedBox(height: 12),
        const Divider(height: 1),
        _toggle(
          title: 'Limiter',
          subtitle: 'Turns loud peaks down so boosts don\'t distort.',
          value: eq.settings.limiterEnabled,
          onChanged: eq.setLimiterEnabled,
        ),
        _toggle(
          title: 'Remember for each device',
          subtitle: eq.settings.perDeviceEnabled
              ? 'These settings are for: ${eq.deviceName}.'
              : 'The same settings are used everywhere.',
          value: eq.settings.perDeviceEnabled,
          onChanged: eq.setPerDeviceEnabled,
        ),
      ],
    );

    // Nothing on this page animates: no ripples, halos or gliding thumbs.
    final theme = Theme.of(context);
    return Theme(
      data: theme.copyWith(
        splashFactory: NoSplash.splashFactory,
        highlightColor: Colors.transparent,
        sliderTheme: theme.sliderTheme.copyWith(
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 0),
        ),
      ),
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(PhosphorIconsRegular.caretLeft),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: const Text('Equalizer'),
          actions: [
            Semantics(
              label: 'Equalizer',
              child: Switch(
                value: eq.settings.enabled,
                onChanged: eq.setEnabled,
              ),
            ),
            const SizedBox(width: 12),
          ],
        ),
        body: SafeArea(
          top: false,
          bottom: false,
          child: landscape
              ? Row(
                  children: [
                    Expanded(child: graph),
                    const VerticalDivider(width: 1),
                    Expanded(child: controls),
                  ],
                )
              : Column(
                  children: [
                    SizedBox(
                      height: (size.height * 0.38).clamp(220.0, 360.0),
                      child: graph,
                    ),
                    const Divider(height: 1),
                    Expanded(child: controls),
                  ],
                ),
        ),
      ),
    );
  }

  /// The picked band with buttons for exact steps.
  Widget _bandRow(EqualizerProvider eq) {
    final gain = eq.settings.bandGains[_band];
    const max = EqualizerSettings.maxGain;
    return Row(
      children: [
        Expanded(
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '${eqBandNames[_band]} Hz  '),
                TextSpan(
                  text: eqDecibels(gain),
                  style: const TextStyle(
                    color: ZypColors.text,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            style: const TextStyle(
              fontSize: 15,
              color: ZypColors.text2,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
        IconButton(
          tooltip: 'Lower this band',
          icon: const Icon(PhosphorIconsRegular.minus),
          onPressed: gain <= -max
              ? null
              : () => eq.setBandGain(_band, gain - 0.5),
        ),
        IconButton(
          tooltip: 'Raise this band',
          icon: const Icon(PhosphorIconsRegular.plus),
          onPressed: gain >= max
              ? null
              : () => eq.setBandGain(_band, gain + 0.5),
        ),
      ],
    );
  }

  Widget _presets(EqualizerProvider eq) {
    final active = eq.activePreset;
    final isSaved = active != null && eq.savedPresets.contains(active);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: const Text('Presets', style: _heading),
              ),
            ),
            if (active == null)
              TextButton(
                onPressed: () => _save(eq),
                child: const Text('Save as preset'),
              )
            else if (isSaved)
              TextButton(
                onPressed: () => _delete(eq, active),
                style: TextButton.styleFrom(
                  foregroundColor: ZypColors.liveText,
                ),
                child: const Text('Delete preset'),
              )
            else
              // Keeps the row from moving when the button comes and goes.
              const SizedBox(height: 48),
          ],
        ),
        Wrap(
          spacing: 8,
          children: [
            for (final p in eq.allPresets)
              _PresetChip(
                name: p.name,
                selected: p.id == active?.id,
                onTap: () => eq.selectPreset(p.id),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          !eq.settings.enabled
              ? 'The equalizer is off. Choosing a preset turns it on.'
              : active?.description ??
                    'Custom: your own changes, not saved as a preset.',
          style: const TextStyle(fontSize: 13, color: ZypColors.text2),
        ),
      ],
    );
  }

  List<Widget> _tone(EqualizerProvider eq) {
    final s = eq.settings;
    return [
      Semantics(header: true, child: const Text('Tone', style: _heading)),
      const SizedBox(height: 8),
      _slider(
        label: 'Bass boost',
        value: s.bassBoost,
        max: 100,
        step: 5,
        text: (v) => '${v.round()}%',
        onChanged: eq.setBassBoost,
      ),
      _slider(
        label: 'Stereo width',
        value: s.virtualizer,
        max: 100,
        step: 5,
        text: (v) => '${v.round()}%',
        onChanged: eq.setVirtualizer,
      ),
      _slider(
        label: 'Volume',
        value: s.preamp,
        min: -EqualizerSettings.maxGain,
        max: EqualizerSettings.maxGain,
        step: 0.5,
        text: eqDecibels,
        onChanged: eq.setPreamp,
      ),
    ];
  }

  static const _heading = TextStyle(
    fontSize: 18,
    fontWeight: FontWeight.w600,
    color: ZypColors.text,
  );

  Widget _slider({
    required String label,
    required double value,
    double min = 0,
    required double max,
    required double step,
    required String Function(double) text,
    required ValueChanged<double> onChanged,
  }) {
    return SizedBox(
      height: 48,
      child: Row(
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: const TextStyle(fontSize: 15, color: ZypColors.text),
            ),
          ),
          Expanded(
            child: Slider(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              value: value.clamp(min, max),
              min: min,
              max: max,
              semanticFormatterCallback: (v) => '$label ${text(v)}',
              // Stepped here: with `divisions` the thumb glides between steps.
              onChanged: (v) => onChanged((v / step).round() * step),
            ),
          ),
          SizedBox(
            width: 64,
            child: Text(
              text(value),
              textAlign: TextAlign.right,
              style: const TextStyle(
                fontSize: 13,
                color: ZypColors.text2,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _toggle({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      value: value,
      onChanged: onChanged,
      title: Text(
        title,
        style: const TextStyle(fontSize: 15, color: ZypColors.text),
      ),
      subtitle: Text(
        subtitle,
        style: const TextStyle(fontSize: 13, color: ZypColors.text2),
      ),
    );
  }

  Future<void> _save(EqualizerProvider eq) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const _NameDialog(),
    );
    if (name != null) await eq.savePreset(name);
  }

  Future<void> _delete(EqualizerProvider eq, EqualizerPreset preset) async {
    await eq.deletePreset(preset.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text('Deleted ${preset.name}'),
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () => eq.restorePreset(preset),
          ),
        ),
      );
  }
}

class _PresetChip extends StatelessWidget {
  const _PresetChip({
    required this.name,
    required this.selected,
    required this.onTap,
  });

  final String name;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      label: name,
      excludeSemantics: true,
      onTap: onTap,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Container(
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            decoration: BoxDecoration(
              color: selected ? ZypColors.accentSoft : ZypColors.raised,
              borderRadius: BorderRadius.circular(ZypRadius.control),
              border: Border.all(
                color: selected ? ZypColors.accent : ZypColors.line,
              ),
            ),
            child: Text(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: selected ? ZypColors.accent : ZypColors.text,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NameDialog extends StatefulWidget {
  const _NameDialog();

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final _name = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _done() {
    if (_name.text.trim().isNotEmpty) Navigator.pop(context, _name.text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Save as preset'),
      content: TextField(
        controller: _name,
        autofocus: true,
        maxLength: 24,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(labelText: 'Name', counterText: ''),
        onSubmitted: (_) => _done(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        ValueListenableBuilder(
          valueListenable: _name,
          builder: (_, value, _) => FilledButton(
            onPressed: value.text.trim().isEmpty ? null : _done,
            child: const Text('Save'),
          ),
        ),
      ],
    );
  }
}

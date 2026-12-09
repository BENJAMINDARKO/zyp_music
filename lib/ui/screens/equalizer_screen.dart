import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';
import '../../core/theme/app_theme.dart';
import '../../presentation/providers/equalizer_provider.dart';
import '../widgets/animated_eq_mini_curve.dart';

class EqualizerScreen extends StatefulWidget {
  const EqualizerScreen({super.key});

  @override
  State<EqualizerScreen> createState() => _EqualizerScreenState();
}

class _EqualizerScreenState extends State<EqualizerScreen> {
  static const List<String> _freqLabels = [
    '31', '45', '63', '90', '125', '180', '250', '355',
    '500', '710', '1k', '1.4k', '2k', '4k', '8k', '16k'
  ];

  static const _tabular = [FontFeature.tabularFigures()];

  @override
  Widget build(BuildContext context) {
    return Consumer<EqualizerProvider>(
      builder: (context, provider, child) {
        final settings = provider.settings;
        final activePreset = provider.presets.firstWhere(
          (p) => p.id == settings.selectedPresetId,
          orElse: () => provider.presets.first,
        );
        final isCustom = settings.selectedPresetId == 'custom';
        final presetName = isCustom ? 'Custom' : activePreset.name;
        final presetDesc =
            isCustom ? 'Your own settings' : activePreset.description;

        return Scaffold(
          appBar: AppBar(
            leading: IconButton(
              tooltip: 'Back',
              icon: const Icon(PhosphorIconsRegular.caretLeft),
              onPressed: () => Navigator.of(context).pop(),
            ),
            title: const Text('Equalizer'),
          ),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
            children: [
              _buildEnabledRow(provider),
              if (settings.enabled) ...[
                _sectionHeader('Presets'),
                _buildPresetsRail(provider),
                _sectionHeader(
                  'Bands',
                  action: TextButton(
                    onPressed: () => provider.selectPreset('prism'),
                    child: const Text('Reset'),
                  ),
                ),
                _buildEqualizerPanel(provider, presetName, presetDesc),
                _sectionHeader('Output'),
                _buildPreampPanel(provider),
                const SizedBox(height: 16),
                _buildToggle(
                  title: 'Limiter',
                  subtitle: 'Stops boosted bands from distorting.',
                  value: settings.limiterEnabled,
                  onChanged: provider.setLimiterEnabled,
                ),
                _buildToggle(
                  title: 'Per-device settings',
                  subtitle:
                      'Remembers separate settings for each speaker or headphones.',
                  value: settings.perDeviceEnabled,
                  onChanged: provider.setPerDeviceEnabled,
                ),
              ] else
                const Padding(
                  padding: EdgeInsets.only(top: 24),
                  child: Text(
                    'Turn the equalizer on to choose a preset or adjust the bands.',
                    style: TextStyle(fontSize: 15, color: ZypColors.text3),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildEnabledRow(EqualizerProvider provider) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      value: provider.settings.enabled,
      onChanged: provider.setEnabled,
      title: const Text(
        'Equalizer',
        style: TextStyle(
          fontSize: 17,
          fontWeight: FontWeight.w600,
          color: ZypColors.text,
        ),
      ),
      subtitle: const Text(
        'Applies to everything you play, including downloads and Auto DJ.',
        style: TextStyle(fontSize: 13, height: 1.35, color: ZypColors.text2),
      ),
    );
  }

  Widget _sectionHeader(String title, {Widget? action}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 24, 0, 8),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: ZypColors.text,
                ),
              ),
            ),
          ),
          if (action != null) action,
        ],
      ),
    );
  }

  Widget _buildPresetsRail(EqualizerProvider provider) {
    final activeId = provider.settings.selectedPresetId;
    final presets = [
      ...provider.presets,
      const EqualizerPreset(
        id: 'custom',
        name: 'Custom',
        description: 'Your own settings',
        bandGains: [],
        preamp: 0,
        bassBoost: 0,
        virtualizer: 0,
      ),
    ];
    return SizedBox(
      height: 72,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: presets.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final p = presets[index];
          final isSelected = activeId == p.id;
          return Semantics(
            button: true,
            selected: isSelected,
            label: '${p.name}. ${p.description}',
            excludeSemantics: true,
            child: Material(
              color: isSelected ? ZypColors.accentSoft : ZypColors.raised,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(ZypRadius.row),
                side: BorderSide(
                  color: isSelected ? ZypColors.accent : ZypColors.line,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => provider.selectPreset(p.id),
                child: SizedBox(
                  width: 140,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          p.name,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: isSelected ? ZypColors.accent : ZypColors.text,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          p.description,
                          style: const TextStyle(
                            fontSize: 13,
                            color: ZypColors.text2,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildEqualizerPanel(
    EqualizerProvider provider,
    String presetName,
    String presetDesc,
  ) {
    final gains = provider.settings.bandGains;
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(ZypRadius.surface),
        border: Border.all(color: ZypColors.line),
        color: ZypColors.panel,
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      presetName,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: ZypColors.text,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      presetDesc,
                      style: const TextStyle(
                        fontSize: 13,
                        color: ZypColors.text2,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: () => provider.selectPreset('flat'),
                child: const Text('Flat'),
              ),
              const SizedBox(width: 4),
              FilledButton(
                onPressed: () {
                  provider.saveCustomCurve();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Saved as your custom setting'),
                      duration: Duration(seconds: 2),
                    ),
                  );
                },
                child: const Text('Save'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          AnimatedEqMiniCurve(values: gains, height: 48),
          const SizedBox(height: 8),
          SizedBox(
            height: 232,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: 16,
              itemBuilder: (context, index) {
                final gain = gains[index];
                final freq = _freqLabels[index];
                final gainText = '${gain > 0 ? '+' : ''}${gain.round()}';
                return SizedBox(
                  width: 48,
                  child: Column(
                    children: [
                      Text(
                        gainText,
                        style: const TextStyle(
                          fontSize: 13,
                          color: ZypColors.text2,
                          fontFeatures: _tabular,
                        ),
                      ),
                      Expanded(
                        child: RotatedBox(
                          quarterTurns: -1,
                          child: Slider(
                            value: gain,
                            min: -12,
                            max: 12,
                            divisions: 24,
                            semanticFormatterCallback: (v) =>
                                '$freq hertz, ${v.round()} decibels',
                            onChanged: (v) => provider.setBandGain(index, v),
                          ),
                        ),
                      ),
                      Text(
                        freq,
                        style: const TextStyle(
                          fontSize: 13,
                          color: ZypColors.text3,
                          fontFeatures: _tabular,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Hz along the bottom, dB above each slider (−12 to +12). Scroll sideways for all 16 bands.',
            style: TextStyle(fontSize: 13, color: ZypColors.text3),
          ),
        ],
      ),
    );
  }

  Widget _buildPreampPanel(EqualizerProvider provider) {
    final settings = provider.settings;
    return Column(
      children: [
        _sliderRow(
          label: 'Preamp',
          value: settings.preamp,
          min: -12,
          max: 12,
          divisions: 24,
          suffix: ' dB',
          onChanged: provider.setPreamp,
        ),
        _sliderRow(
          label: 'Bass boost',
          value: settings.bassBoost,
          min: 0,
          max: 100,
          divisions: 100,
          suffix: '%',
          onChanged: provider.setBassBoost,
        ),
        _sliderRow(
          label: 'Virtualizer',
          value: settings.virtualizer,
          min: 0,
          max: 100,
          divisions: 100,
          suffix: '%',
          onChanged: provider.setVirtualizer,
        ),
      ],
    );
  }

  Widget _sliderRow({
    required String label,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required String suffix,
    required ValueChanged<double> onChanged,
  }) {
    final sign = value > 0 && suffix == ' dB' ? '+' : '';
    final valueText = '$sign${value.round()}$suffix';
    return Row(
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
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            semanticFormatterCallback: (v) => '$label ${v.round()}$suffix',
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 56,
          child: Text(
            valueText,
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontSize: 13,
              color: ZypColors.text2,
              fontFeatures: _tabular,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildToggle({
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
}

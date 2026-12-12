import 'dart:async';
import 'dart:convert';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zyp_music/core/utils/app_logger.dart';

import '../../core/services/equalizer_service.dart';

List<double> _gains(Object? value) {
  final list = value is List ? value : const [];
  return List.generate(
    EqualizerSettings.bandCount,
    (i) => i < list.length && list[i] is num
        ? (list[i] as num)
            .toDouble()
            .clamp(-EqualizerSettings.maxGain, EqualizerSettings.maxGain)
        : 0,
  );
}

double _number(Object? value) => value is num ? value.toDouble() : 0;

class EqualizerPreset {
  final String id;
  final String name;
  final String description;

  /// Gain of each band in dB, lowest first.
  final List<double> bandGains;

  /// Level before the bands, in dB. The built-in presets turn down here what
  /// they turn up in the bands, so loud songs don't lean on the limiter.
  final double preamp;

  /// 0 to 100.
  final double bassBoost;

  /// Stereo width, 0 to 100.
  final double virtualizer;

  const EqualizerPreset({
    required this.id,
    required this.name,
    required this.description,
    required this.bandGains,
    this.preamp = 0,
    this.bassBoost = 0,
    this.virtualizer = 0,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'bandGains': bandGains,
        'preamp': preamp,
        'bassBoost': bassBoost,
        'virtualizer': virtualizer,
      };

  factory EqualizerPreset.fromMap(Map<String, dynamic> m) => EqualizerPreset(
        id: m['id'] as String,
        name: m['name'] as String,
        description: 'Saved by you',
        bandGains: _gains(m['bandGains']),
        preamp: _number(m['preamp']),
        bassBoost: _number(m['bassBoost']),
        virtualizer: _number(m['virtualizer']),
      );
}

class EqualizerSettings {
  static const bandCount = 16;
  static const maxGain = 12.0;

  final bool enabled;

  /// A preset's id, or [EqualizerProvider.customId] for unsaved changes.
  final String selectedPresetId;
  final List<double> bandGains;
  final double preamp;
  final double bassBoost;
  final double virtualizer;
  final bool limiterEnabled;
  final bool perDeviceEnabled;

  const EqualizerSettings({
    required this.enabled,
    required this.selectedPresetId,
    required this.bandGains,
    required this.preamp,
    required this.bassBoost,
    required this.virtualizer,
    required this.limiterEnabled,
    required this.perDeviceEnabled,
  });

  factory EqualizerSettings.defaults() {
    final p = EqualizerProvider.builtIn('prism')!;
    return EqualizerSettings(
      enabled: true,
      selectedPresetId: p.id,
      bandGains: p.bandGains,
      preamp: p.preamp,
      bassBoost: p.bassBoost,
      virtualizer: p.virtualizer,
      limiterEnabled: true,
      perDeviceEnabled: true,
    );
  }

  EqualizerSettings copyWith({
    bool? enabled,
    String? selectedPresetId,
    List<double>? bandGains,
    double? preamp,
    double? bassBoost,
    double? virtualizer,
    bool? limiterEnabled,
    bool? perDeviceEnabled,
  }) =>
      EqualizerSettings(
        enabled: enabled ?? this.enabled,
        selectedPresetId: selectedPresetId ?? this.selectedPresetId,
        bandGains: bandGains ?? this.bandGains,
        preamp: preamp ?? this.preamp,
        bassBoost: bassBoost ?? this.bassBoost,
        virtualizer: virtualizer ?? this.virtualizer,
        limiterEnabled: limiterEnabled ?? this.limiterEnabled,
        perDeviceEnabled: perDeviceEnabled ?? this.perDeviceEnabled,
      );

  EqualizerSettings withPreset(EqualizerPreset p) => copyWith(
        selectedPresetId: p.id,
        bandGains: p.bandGains,
        preamp: p.preamp,
        bassBoost: p.bassBoost,
        virtualizer: p.virtualizer,
      );

  Map<String, dynamic> toMap() => {
        'enabled': enabled,
        'preset': selectedPresetId,
        'bandGains': bandGains,
        'preamp': preamp,
        'bassBoost': bassBoost,
        'virtualizer': virtualizer,
        'limiter': limiterEnabled,
      };
}

class EqualizerProvider extends ChangeNotifier {
  static const customId = 'custom';

  static const _keyPerDevice = 'equalizer.perDeviceEnabled';
  static const _keySaved = 'equalizer.savedPresets';

  /// What is in use now. Each device also keeps its own under
  /// `equalizer.state.<device>`.
  static const _keyState = 'equalizer.state';

  static const presets = [
    EqualizerPreset(
      id: 'flat',
      name: 'Flat',
      description: 'The song as it was made',
      bandGains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    ),
    EqualizerPreset(
      id: 'prism',
      name: 'ZYP Prism',
      description: 'A little more bass and sparkle',
      bandGains: [2, 2, 1.5, 1, 0.5, 0, 0, -0.5, -0.5, 0, 0, 0.5, 1, 1.5, 2, 2],
      preamp: -1.5,
      bassBoost: 10,
      virtualizer: 10,
    ),
    EqualizerPreset(
      id: 'afrobeats',
      name: 'Afrobeats',
      description: 'Warm log drums, crisp percussion',
      bandGains: [3, 3.5, 3.5, 3, 2, 0.5, -1, -1, 0, 0.5, 1, 1.5, 2, 2, 1.5, 1],
      preamp: -3.5,
      bassBoost: 15,
      virtualizer: 15,
    ),
    EqualizerPreset(
      id: 'bass',
      name: 'Bass',
      description: 'Heavy low end, everything else left alone',
      bandGains: [5, 5, 4.5, 4, 3, 1.5, 0, -1, -1, 0, 0, 0, 0, 0.5, 1, 1],
      preamp: -5,
      bassBoost: 20,
    ),
    EqualizerPreset(
      id: 'night',
      name: 'Club',
      description: 'Big bass and bright highs',
      bandGains: [4.5, 4.5, 4, 3, 1, -1, -2, -2.5, -2, -1, 0, 1, 2, 3, 3.5, 3],
      preamp: -4.5,
      bassBoost: 15,
      virtualizer: 10,
    ),
    EqualizerPreset(
      id: 'vocal',
      name: 'Vocals',
      description: 'Brings singers forward',
      bandGains: [-3, -2.5, -2, -1.5, -1, -1, -1, 0, 1, 1.5, 2.5, 3, 3.5, 3, 1, 0],
      preamp: -2.5,
    ),
    EqualizerPreset(
      id: 'acoustic',
      name: 'Acoustic',
      description: 'Clear strings and airy highs',
      bandGains: [-1, 0, 0.5, 1, 1.5, 1, 0, 0, 0, 0.5, 1, 1.5, 1.5, 2, 2.5, 2],
      preamp: -1.5,
      virtualizer: 10,
    ),
    EqualizerPreset(
      id: 'ambient',
      name: 'Wide',
      description: 'A wider stereo picture',
      bandGains: [1, 1, 1, 0.5, 0.5, 0, 0, -0.5, -0.5, 0, 0, 0, 0.5, 1, 1.5, 2],
      preamp: -2,
      bassBoost: 5,
      virtualizer: 50,
    ),
    EqualizerPreset(
      id: 'podcast',
      name: 'Speech',
      description: 'Cuts rumble and hiss around a voice',
      bandGains: [-10, -8, -6, -4, -2, -1, 0, 0, 1, 1.5, 2, 3, 3.5, 3, 0, -4],
      preamp: -2.5,
    ),
  ];

  /// Preamp, bass and width the presets had before they were retuned. A stored
  /// value that differs was set by the listener.
  static const _before = {
    'prism': (0.0, 15.0, 15.0),
    'bass': (-2.0, 60.0, 0.0),
    'acoustic': (0.0, 5.0, 10.0),
    'afrobeats': (-1.0, 35.0, 20.0),
    'night': (-1.0, 45.0, 12.0),
    'ambient': (-1.0, 20.0, 55.0),
    'vocal': (-1.0, 8.0, 30.0),
    'podcast': (1.0, 0.0, 0.0),
  };

  static EqualizerPreset? builtIn(String id) {
    for (final p in presets) {
      if (p.id == id) return p;
    }
    return null;
  }

  EqualizerProvider({Future<String> Function()? activeDevice})
      : _activeDevice = activeDevice ?? _findActiveDevice {
    _listenForDevices();
  }

  final Future<String> Function() _activeDevice;
  StreamSubscription? _deviceChangeSub;
  Timer? _saveTimer;
  bool _disposed = false;
  String _device = 'speaker';

  EqualizerSettings _settings = EqualizerSettings.defaults();
  EqualizerSettings get settings => _settings;

  List<EqualizerPreset> _saved = const [];

  /// Presets the listener saved.
  List<EqualizerPreset> get savedPresets => _saved;

  List<EqualizerPreset> get allPresets => [...presets, ..._saved];

  /// The preset in use, or null when it has been changed since.
  EqualizerPreset? get activePreset {
    for (final p in allPresets) {
      if (p.id == _settings.selectedPresetId) return p;
    }
    return null;
  }

  String get activeName => activePreset?.name ?? 'Custom';

  /// What the sound is coming out of, in plain words.
  String get deviceName {
    if (_device == 'speaker') return 'Phone speaker';
    if (_device == 'wired') return 'Wired headphones';
    final name = _device
        .replaceFirst('bluetooth_', '')
        .replaceAll(RegExp('_+'), ' ')
        .trim();
    return name.isEmpty || name == 'device' ? 'Bluetooth device' : name;
  }

  Future<void> _listenForDevices() async {
    try {
      final session = await AudioSession.instance;
      if (_disposed) return;
      _deviceChangeSub =
          session.devicesChangedEventStream.listen((_) => deviceChanged());
    } catch (e) {
      AppLogger.log('No device changes for the equalizer: $e', name: 'Equalizer');
    }
  }

  /// Loads the settings of a speaker or headphones that was just connected.
  @visibleForTesting
  Future<void> deviceChanged() async {
    final device = await _activeDevice();
    if (_disposed || device == _device) return;
    if (_saveTimer?.isActive ?? false) await _saveNow();
    _device = device;
    if (_settings.perDeviceEnabled) {
      await _restore(await SharedPreferences.getInstance());
    }
    if (!_disposed) notifyListeners();
  }

  static Future<String> _findActiveDevice() async {
    try {
      final session = await AudioSession.instance;
      final outputs =
          (await session.getDevices()).where((d) => d.isOutput).toList();
      for (final d in outputs) {
        if (d.type == AudioDeviceType.bluetoothA2dp ||
            d.type == AudioDeviceType.bluetoothLe ||
            d.type == AudioDeviceType.bluetoothSco) {
          final name = d.name.trim().replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');
          return 'bluetooth_${name.isNotEmpty ? name : "device"}';
        }
      }
      for (final d in outputs) {
        if (d.type == AudioDeviceType.wiredHeadset ||
            d.type == AudioDeviceType.wiredHeadphones ||
            d.type == AudioDeviceType.usbAudio) {
          return 'wired';
        }
      }
    } catch (_) {
      // No audio session: treat it as the speaker.
    }
    return 'speaker';
  }

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _device = await _activeDevice();
    _settings = _settings.copyWith(
      perDeviceEnabled: prefs.getBool(_keyPerDevice) ?? true,
    );
    try {
      _saved = [
        for (final m in jsonDecode(prefs.getString(_keySaved) ?? '[]') as List)
          EqualizerPreset.fromMap(Map<String, dynamic>.from(m as Map)),
      ];
    } catch (e) {
      AppLogger.log('Could not read saved presets: $e', name: 'Equalizer');
    }
    await _restore(prefs);
    if (!_disposed) notifyListeners();
  }

  Future<void> _restore(SharedPreferences prefs) async {
    // A device seen for the first time starts with what is in use now.
    _settings = (_settings.perDeviceEnabled
            ? _read(prefs, '$_keyState.$_device') ?? _readOld(prefs, '.$_device')
            : null) ??
        _read(prefs, _keyState) ??
        _readOld(prefs, '') ??
        _settings;
    await EqualizerService.update(_settings);
  }

  EqualizerSettings? _read(SharedPreferences prefs, String key) {
    final raw = prefs.getString(key);
    if (raw == null) return null;
    try {
      final m = jsonDecode(raw) as Map;
      final id = m['preset'] as String? ?? customId;
      final s = _settings.copyWith(
        enabled: m['enabled'] as bool? ?? true,
        limiterEnabled: m['limiter'] as bool? ?? true,
        selectedPresetId: customId,
        bandGains: _gains(m['bandGains']),
        preamp: _number(m['preamp']),
        bassBoost: _number(m['bassBoost']),
        virtualizer: _number(m['virtualizer']),
      );
      for (final p in allPresets) {
        if (p.id == id) return s.withPreset(p);
      }
      return s;
    } catch (e) {
      AppLogger.log('Could not read $key: $e', name: 'Equalizer');
      return null;
    }
  }

  /// Settings saved before each device's were kept in one place.
  EqualizerSettings? _readOld(SharedPreferences prefs, String suffix) {
    final id = prefs.getString('equalizer.selectedPresetId$suffix');
    final enabled = prefs.getBool('equalizer.enabled$suffix');
    final preamp = prefs.getDouble('equalizer.preamp$suffix');
    final bass = prefs.getDouble('equalizer.bassBoost$suffix');
    final width = prefs.getDouble('equalizer.virtualizer$suffix');
    final limiter = prefs.getBool('equalizer.limiterEnabled$suffix');
    if ([id, enabled, preamp, bass, width, limiter].every((v) => v == null)) {
      return null;
    }
    // "Flat" used to play ZYP Prism; it now is what it says.
    final preset = id == customId ? null : builtIn(id ?? 'prism') ?? presets[1];
    var s = _settings.copyWith(
      enabled: enabled ?? true,
      limiterEnabled: limiter ?? true,
    );
    final was = _before[preset?.id];
    final changed = was != null &&
        ((preamp ?? was.$1) != was.$1 ||
            (bass ?? was.$2) != was.$2 ||
            (width ?? was.$3) != was.$3);
    if (preset != null) s = s.withPreset(preset);
    if (preset != null && !changed) return s;
    var gains = s.bandGains;
    if (preset == null) {
      try {
        gains = _gains(jsonDecode(
            prefs.getString('equalizer.customBandGains$suffix') ?? '[]'));
      } catch (_) {
        gains = _gains(null);
      }
    }
    return s.copyWith(
      selectedPresetId: customId,
      bandGains: gains,
      preamp: preamp ?? s.preamp,
      bassBoost: bass ?? s.bassBoost,
      virtualizer: width ?? s.virtualizer,
    );
  }

  /// Plays [next] at once and saves it when the sliders rest.
  void _apply(EqualizerSettings next) {
    _settings = next;
    EqualizerService.update(next);
    notifyListeners();
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 300), _saveNow);
  }

  Future<void> _saveNow() async {
    _saveTimer?.cancel();
    final state = jsonEncode(_settings.toMap());
    final perDevice = _settings.perDeviceEnabled;
    final device = _device;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyState, state);
    if (perDevice) await prefs.setString('$_keyState.$device', state);
  }

  void setEnabled(bool enabled) => _apply(_settings.copyWith(enabled: enabled));

  /// Choosing a preset turns the equalizer on.
  void selectPreset(String id) {
    for (final p in allPresets) {
      if (p.id == id) {
        _apply(_settings.withPreset(p).copyWith(enabled: true));
        return;
      }
    }
  }

  void _change(EqualizerSettings next) =>
      _apply(next.copyWith(selectedPresetId: customId, enabled: true));

  void setBandGain(int index, double gain) {
    final gains = List.of(_settings.bandGains);
    gains[index] =
        gain.clamp(-EqualizerSettings.maxGain, EqualizerSettings.maxGain);
    if (gains[index] == _settings.bandGains[index]) return;
    _change(_settings.copyWith(bandGains: gains));
  }

  void setPreamp(double preamp) => _change(_settings.copyWith(preamp: preamp));

  void setBassBoost(double boost) =>
      _change(_settings.copyWith(bassBoost: boost));

  void setVirtualizer(double width) =>
      _change(_settings.copyWith(virtualizer: width));

  void setLimiterEnabled(bool enabled) =>
      _apply(_settings.copyWith(limiterEnabled: enabled));

  /// Keeps what is playing now as a preset. A saved preset with the same name
  /// is replaced.
  Future<void> savePreset(String name) async {
    final clean = name.trim();
    if (clean.isEmpty) return;
    final at = _saved
        .indexWhere((p) => p.name.toLowerCase() == clean.toLowerCase());
    final preset = EqualizerPreset(
      id: at >= 0
          ? _saved[at].id
          : 'saved_${DateTime.now().microsecondsSinceEpoch}',
      name: clean,
      description: 'Saved by you',
      bandGains: _settings.bandGains,
      preamp: _settings.preamp,
      bassBoost: _settings.bassBoost,
      virtualizer: _settings.virtualizer,
    );
    _saved = at >= 0 ? (List.of(_saved)..[at] = preset) : [..._saved, preset];
    _apply(_settings.copyWith(selectedPresetId: preset.id));
    await _storeSaved();
  }

  /// The sound stays as it is; only the saved preset goes.
  Future<void> deletePreset(String id) async {
    _saved = _saved.where((p) => p.id != id).toList();
    if (_settings.selectedPresetId == id) {
      _apply(_settings.copyWith(selectedPresetId: customId));
    } else {
      notifyListeners();
    }
    await _storeSaved();
  }

  /// Puts a deleted preset back.
  Future<void> restorePreset(EqualizerPreset preset) async {
    if (_saved.any((p) => p.id == preset.id)) return;
    _saved = [..._saved, preset];
    notifyListeners();
    await _storeSaved();
  }

  Future<void> _storeSaved() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        _keySaved, jsonEncode([for (final p in _saved) p.toMap()]));
  }

  /// Turning this on starts the current device with what is playing now.
  Future<void> setPerDeviceEnabled(bool enabled) async {
    _apply(_settings.copyWith(perDeviceEnabled: enabled));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyPerDevice, enabled);
  }

  @override
  void dispose() {
    if (_saveTimer?.isActive ?? false) _saveNow();
    _disposed = true;
    _deviceChangeSub?.cancel();
    super.dispose();
  }
}

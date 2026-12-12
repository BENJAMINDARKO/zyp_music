import 'package:flutter/services.dart';
import '../../presentation/providers/equalizer_provider.dart';
import '../utils/app_logger.dart';

class EqualizerService {
  static const MethodChannel _channel = MethodChannel('com.benjamindarko.monochrome/equalizer_control');
  static EqualizerSettings _currentSettings = EqualizerSettings.defaults();

  static Future<void> update(EqualizerSettings settings) async {
    _currentSettings = settings;
    await applyToNative();
  }

  static Future<void> applyToNative() async {
    try {
      await _channel.invokeMethod('setEqualizerConfig', {
        'enabled': _currentSettings.enabled,
        'bandGains': _currentSettings.bandGains,
        'preamp': _currentSettings.preamp,
        'bassBoost': _currentSettings.bassBoost,
        'virtualizer': _currentSettings.virtualizer,
        'limiterEnabled': _currentSettings.limiterEnabled,
      });
    } catch (e) {
      AppLogger.warning('Could not reach the sound engine: $e', name: 'Equalizer');
    }
  }
}

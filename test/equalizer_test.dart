import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zyp_music/presentation/providers/equalizer_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var device = 'speaker';
  Map? sent;

  setUp(() {
    device = 'speaker';
    sent = null;
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('com.benjamindarko.monochrome/equalizer_control'),
            (call) async {
      sent = call.arguments as Map;
      return null;
    });
  });

  Future<EqualizerProvider> start() async {
    final eq = EqualizerProvider(activeDevice: () async => device);
    addTearDown(eq.dispose);
    await eq.load();
    return eq;
  }

  Future<void> saved() => Future.delayed(const Duration(milliseconds: 350));

  test('every preset is complete and leaves room for what it boosts', () {
    final ids = <String>{};
    for (final p in EqualizerProvider.presets) {
      expect(ids.add(p.id), isTrue);
      expect(p.bandGains, hasLength(16), reason: p.name);
      final lows = p.bandGains.take(3).reduce(max) + p.bassBoost * 0.09;
      final loudest = max(lows, p.bandGains.reduce(max));
      expect(p.preamp + loudest, lessThanOrEqualTo(2), reason: p.name);
    }
  });

  test('Flat sends nothing but zeros', () async {
    final eq = await start();
    eq.selectPreset('flat');
    expect(eq.activeName, 'Flat');
    expect(sent!['bandGains'], everyElement(0));
    expect([sent!['preamp'], sent!['bassBoost'], sent!['virtualizer']], [0, 0, 0]);
  });

  test('changing a preset makes it custom and all of it is remembered', () async {
    final eq = await start();
    eq.selectPreset('bass');
    eq.setBandGain(3, -4.5);
    eq.setPreamp(-6);
    eq.setBassBoost(70);
    expect(eq.activeName, 'Custom');
    await saved();
    final again = await start();
    expect(again.activeName, 'Custom');
    expect(again.settings.bandGains[3], -4.5);
    expect(again.settings.preamp, -6);
    expect(again.settings.bassBoost, 70);
    expect(sent!['bassBoost'], 70);
  });

  test('saved presets can be chosen, replaced and deleted', () async {
    final eq = await start();
    eq.setBandGain(0, 7);
    await eq.savePreset(' Car ');
    expect(eq.activeName, 'Car');
    eq.selectPreset('flat');
    await saved();
    final again = await start();
    again.selectPreset(again.savedPresets.single.id);
    expect(again.settings.bandGains[0], 7);
    again.setBandGain(0, 3);
    await again.savePreset('car');
    expect(again.savedPresets.single.bandGains[0], 3);
    await again.deletePreset(again.savedPresets.single.id);
    expect(again.savedPresets, isEmpty);
    expect(again.activeName, 'Custom');
    expect(again.settings.bandGains[0], 3);
  });

  test('each device keeps its own sound', () async {
    final eq = await start();
    eq.selectPreset('vocal');
    device = 'bluetooth_JBL_Go';
    await eq.deviceChanged();
    expect(eq.deviceName, 'JBL Go');
    expect(eq.activeName, 'Vocals', reason: 'a new device keeps the current sound');
    eq.selectPreset('bass');
    device = 'speaker';
    await eq.deviceChanged();
    expect(eq.activeName, 'Vocals');
    expect(sent!['preamp'], -2.5);
    await eq.setPerDeviceEnabled(false);
    expect(eq.activeName, 'Vocals', reason: 'switching it off changes nothing');
    device = 'bluetooth_JBL_Go';
    await eq.deviceChanged();
    expect(eq.activeName, 'Vocals');
  });

  test('settings from older versions carry over', () async {
    SharedPreferences.setMockInitialValues({
      'equalizer.selectedPresetId.speaker': 'custom',
      'equalizer.customBandGains.speaker': jsonEncode(List.filled(16, 2)),
      'equalizer.preamp.speaker': -3.0,
      'equalizer.enabled.speaker': false,
      'equalizer.selectedPresetId.wired': 'bass',
      'equalizer.preamp.wired': -2.0,
      'equalizer.bassBoost.wired': 60.0,
      'equalizer.virtualizer.wired': 0.0,
      'equalizer.selectedPresetId.bluetooth_A': 'bass',
      'equalizer.bassBoost.bluetooth_A': 90.0,
    });
    final eq = await start();
    expect(eq.settings.enabled, isFalse);
    expect(eq.settings.bandGains, everyElement(2));
    expect(eq.settings.preamp, -3);
    device = 'wired';
    await eq.deviceChanged();
    expect(eq.activeName, 'Bass');
    device = 'bluetooth_A';
    await eq.deviceChanged();
    expect(eq.activeName, 'Custom');
    expect(eq.settings.bassBoost, 90);
  });
}

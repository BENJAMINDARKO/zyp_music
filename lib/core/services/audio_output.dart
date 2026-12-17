import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A place the sound can play: the phone speaker, a wired or USB headset,
/// a Bluetooth device, HDMI or a line output.
class AudioOutput {
  final int id;

  /// speaker, wired, usb, bluetooth, hdmi or line.
  final String kind;
  final String name;

  const AudioOutput({required this.id, required this.kind, required this.name});

  String get label {
    switch (kind) {
      case 'speaker':
        return 'Phone speaker';
      case 'wired':
        return _named('Wired headphones');
      case 'usb':
        return _named('USB audio');
      case 'hdmi':
        return _named('HDMI');
      case 'line':
        return _named('Line out');
      default:
        return _named('Bluetooth');
    }
  }

  // Android names wired and built-in outputs after the phone model, which
  // tells the user nothing; Bluetooth and USB names are the product's own.
  String _named(String fallback) {
    final n = name.trim();
    if (n.isEmpty || kind == 'wired' || kind == 'line') return fallback;
    return n;
  }
}

/// What the phone can play through, and which one the user picked.
@immutable
class AudioOutputs {
  final List<AudioOutput> all;

  /// The output the user picked; null lets Android choose.
  final int? chosenId;

  const AudioOutputs(this.all, this.chosenId);

  static const empty = AudioOutputs([], null);

  /// The output that is playing: the chosen one, or the one Android picks
  /// by itself (Bluetooth, then wired or USB, then the speaker).
  AudioOutput? get playing {
    if (chosenId != null) {
      for (final o in all) {
        if (o.id == chosenId) return o;
      }
    }
    for (final kind in const ['bluetooth', 'wired', 'usb', 'hdmi', 'line']) {
      for (final o in all) {
        if (o.kind == kind) return o;
      }
    }
    for (final o in all) {
      if (o.kind == 'speaker') return o;
    }
    return all.isEmpty ? null : all.first;
  }
}

/// Sends the app's sound to the output the user picks. Where the app can't
/// (connecting a Bluetooth device, casting), [openSystemSwitcher] opens
/// Android's own output panel.
class AudioOutputService {
  AudioOutputService._() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') unawaited(refresh());
    });
  }

  static final instance = AudioOutputService._();

  static const _channel =
      MethodChannel('com.benjamindarko.monochrome/audio_output');

  final state = ValueNotifier<AudioOutputs>(AudioOutputs.empty);

  Future<void> refresh() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('list');
      if (raw == null) return;
      final outputs = [
        for (final o in (raw['outputs'] as List? ?? const []))
          AudioOutput(
            id: (o as Map)['id'] as int,
            kind: o['type'] as String? ?? 'speaker',
            name: o['name'] as String? ?? '',
          ),
      ];
      state.value = AudioOutputs(outputs, raw['chosen'] as int?);
    } on MissingPluginException {
      // Not on Android, or in a test.
    } catch (e) {
      debugPrint('[AudioOutput] list failed: $e');
    }
  }

  /// Plays through [output], or lets Android choose when it is null.
  Future<bool> choose(AudioOutput? output) async {
    try {
      final ok = await _channel
              .invokeMethod<bool>('select', {'id': output?.id}) ??
          false;
      await refresh();
      return ok;
    } catch (e) {
      debugPrint('[AudioOutput] select failed: $e');
      return false;
    }
  }

  Future<bool> openSystemSwitcher() async {
    try {
      return await _channel.invokeMethod<bool>('openSystemSwitcher') ?? false;
    } catch (e) {
      debugPrint('[AudioOutput] switcher failed: $e');
      return false;
    }
  }
}

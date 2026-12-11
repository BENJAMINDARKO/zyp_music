import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The vocal remover: turns the lead singer down by taking out what is
/// mixed in the centre of a stereo song. Works on every player the app
/// makes, so it holds through crossfades. Mono songs play unchanged.
class VocalRemoverService extends ChangeNotifier {
  static const MethodChannel _channel =
      MethodChannel('com.benjamindarko.monochrome/vocal_control');

  static final VocalRemoverService _instance = VocalRemoverService._internal();
  factory VocalRemoverService() => _instance;

  double _vocalReductionFactor = 0.0;
  bool _isMonoTrack = false;

  /// 0 = song as recorded, 1 = lead vocal removed as far as it can be.
  double get vocalReductionFactor => _vocalReductionFactor;
  bool get isActive => _vocalReductionFactor > 0.0;

  /// The playing song is mono (or not stereo), so nothing can be removed.
  bool get isMonoTrack => _isMonoTrack;

  double? _pending;
  bool _sending = false;

  VocalRemoverService._internal() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onChannelCount') {
        final channels = call.arguments is int ? call.arguments as int : 2;
        final mono = channels != 2;
        if (mono != _isMonoTrack) {
          _isMonoTrack = mono;
          notifyListeners();
        }
      }
    });
    unawaited(_syncFromNative());
  }

  /// The audio can outlive the screen: if the app's UI restarts while
  /// music plays, show the level that is really in effect.
  Future<void> _syncFromNative() async {
    try {
      final v = await _channel.invokeMethod<double>('getVocalReduction');
      if (v != null && _pending == null && !_sending && v != _vocalReductionFactor) {
        _vocalReductionFactor = v.clamp(0.0, 1.0);
        notifyListeners();
      }
    } catch (_) {
      // Not running on Android (tests): nothing to sync.
    }
  }

  /// Sets the level. Slider drags send many values; only the newest one
  /// still waiting is sent, so the native side never falls behind.
  Future<void> setVocalReduction(double factor) async {
    final f = factor.isNaN ? 0.0 : factor.clamp(0.0, 1.0);
    if (f == _vocalReductionFactor && _pending == null) return;
    _vocalReductionFactor = f;
    notifyListeners();
    _pending = f;
    if (_sending) return;
    _sending = true;
    try {
      while (_pending != null) {
        final v = _pending!;
        _pending = null;
        try {
          await _channel.invokeMethod('setVocalReduction', {'factor': v});
        } on PlatformException catch (e) {
          debugPrint("Vocal remover: couldn't set level: ${e.message}");
        } on MissingPluginException {
          break;
        }
      }
    } finally {
      _sending = false;
    }
  }
}

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

class VocalRemoverService extends ChangeNotifier {
  static const MethodChannel _channel = MethodChannel('com.benjamindarko.monochrome/vocal_control');
  
  static final VocalRemoverService _instance = VocalRemoverService._internal();
  factory VocalRemoverService() => _instance;
  
  double _vocalReductionFactor = 0.0;
  bool _isMonoTrack = false;
  
  double get vocalReductionFactor => _vocalReductionFactor;
  bool get isMonoTrack => _isMonoTrack;

  VocalRemoverService._internal() {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onMonoTrack') {
        // Mono songs can't have their vocals removed; the setting is
        // kept for the next stereo song.
        if (!_isMonoTrack) {
          _isMonoTrack = true;
          notifyListeners();
        }
      }
    });
  }

  Future<void> setVocalReduction(double factor) async {
    // Kept even on a mono song (which can't be changed), so it applies
    // from the next stereo song on.
    _vocalReductionFactor = factor.clamp(0.0, 1.0);
    notifyListeners();
    
    try {
      await _channel.invokeMethod('setVocalReduction', {'factor': _vocalReductionFactor});
    } on PlatformException catch (e) {
      debugPrint("Failed to set vocal reduction: '${e.message}'.");
    }
  }

  /// Called when a new song starts: it may be stereo again.
  void resetMonoState() {
    if (_isMonoTrack) {
      _isMonoTrack = false;
      notifyListeners();
    }
  }
}

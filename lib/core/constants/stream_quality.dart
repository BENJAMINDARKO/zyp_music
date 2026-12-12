import 'package:shared_preferences/shared_preferences.dart';

/// How the audio-quality settings turn into the quality asked of YouTube.
///
/// YouTube offers three useful choices for a song: about 48 kbps, about
/// 128 kbps, and the best it has (up to about 256 kbps). Nothing is lossless.
abstract final class StreamQuality {
  /// Follow the "Audio quality" setting.
  static const asSet = 'adaptive';

  static const best = 'best';
  static const normal = 'yt128';
  static const low = 'yt48';

  /// Download quality: the same as "Audio quality".
  static const sameAsPlayback = 'same';

  static const playbackKey = 'youtubeMusicQuality';
  static const downloadKey = 'downloadQuality';

  /// Reads a saved value, including ones written by older versions.
  static String normalise(String? saved) => switch (saved) {
        normal || 'M4A 128kbps' => normal,
        low => low,
        _ => best,
      };

  static String normaliseDownload(String? saved) =>
      saved == null || saved == sameAsPlayback
          ? sameAsPlayback
          : normalise(saved);

  /// Whether [quality] overrides the "Audio quality" setting.
  static bool isOverride(String? quality) =>
      quality == best || quality == normal || quality == low;

  /// The quality to request for a download. Returns [asSet] when downloads
  /// use the same quality as playback, so an already loaded copy is reused.
  static Future<String> forDownloads() async {
    final prefs = await SharedPreferences.getInstance();
    final download = normaliseDownload(prefs.getString(downloadKey));
    final playback = normalise(prefs.getString(playbackKey));
    return download == sameAsPlayback || download == playback
        ? asSet
        : download;
  }
}

import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

/// How the audio-quality settings turn into the quality asked of YouTube.
///
/// YouTube offers three useful choices for a song: about 48 kbps, about
/// 128 kbps, and the best it has: about 256 kbps for Premium accounts, about
/// 130 for everyone else. Nothing is lossless.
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

  /// The quality chosen for playing songs.
  static Future<String> forPlayback() async => normalise(
      (await SharedPreferences.getInstance()).getString(playbackKey));

  /// The quality chosen for downloads and exports.
  static Future<String> forDownloads() async {
    final prefs = await SharedPreferences.getInstance();
    final download = normaliseDownload(prefs.getString(downloadKey));
    return download == sameAsPlayback
        ? normalise(prefs.getString(playbackKey))
        : download;
  }

  /// Whether this account was given a 256 kbps stream.
  static bool premium = false;

  /// The bitrate of an audio file of [bytes] lasting [length]; null when the
  /// length isn't known.
  static double? kbps(int bytes, Duration? length) =>
      length == null || length.inSeconds < 1
          ? null
          : bytes * 8 / length.inMilliseconds;

  // "Low" comes out at 48 to 58 kbps. The next one up is about 128, but falls
  // well below that for quiet songs and speech.
  static const _aboveLow = 68;
  static const _aboveNormal = 190;

  /// Whether a saved copy at [kbps] will do for playing at [quality]. A better
  /// copy than asked for costs no data, so it is used.
  static bool goodEnough(double? kbps, String quality) =>
      kbps == null ||
      quality == low ||
      kbps >= (quality == best && premium ? _aboveNormal : _aboveLow);

  /// Whether a saved copy at [kbps] is what a download at [quality] would get.
  static bool matches(double? kbps, String quality) =>
      kbps == null ||
      switch (quality) {
        low => kbps < _aboveLow,
        normal => kbps >= _aboveLow && kbps < _aboveNormal,
        _ => kbps >= (premium ? _aboveNormal : _aboveLow),
      };

  static final Map<String, String> _fetched = {};

  /// Notes that the saved copy of a song is what YouTube gave when asked for
  /// [quality]. Some songs have nothing better, and asking again each time
  /// they play would only use data.
  static void noteFetched(String trackId, String quality) =>
      _fetched[trackId] = quality;

  /// [matches] or [goodEnough] for the file at [path], which is named after
  /// its song when it was kept from listening.
  static Future<bool> fileFits(String path, Duration? length, String quality,
      {bool exactly = false}) async {
    final name = path.split('/').last;
    final dot = name.lastIndexOf('.');
    if (dot > 0 && _fetched[name.substring(0, dot)] == quality) {
      return File(path).exists();
    }
    try {
      final rate = kbps(await File(path).length(), length);
      return exactly ? matches(rate, quality) : goodEnough(rate, quality);
    } on FileSystemException {
      return false;
    }
  }
}

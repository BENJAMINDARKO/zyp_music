import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/constants/stream_quality.dart';

class SettingsProvider extends ChangeNotifier {
  static const _keyPrebufferCount = 'prebufferCount';

  // Interface
  static const _keyShowRecommendedSongs = 'showRecommendedSongs';
  static const _keyShowRecommendedAlbums = 'showRecommendedAlbums';
  static const _keyShowRecommendedArtists = 'showRecommendedArtists';
  static const _keyShowJumpBackIn = 'showJumpBackIn';
  static const _keyShowTrendingNow = 'showTrendingNow';
  static const _keyShowSuggestedArtists = 'showSuggestedArtists';
  static const _keyShowStartListening = 'showStartListening';
  static const _keyShowTopArtists = 'showTopArtists';
  static const _keyShowPopularAlbums = 'showPopularAlbums';
  static const _keyDynamicAccentColor = 'dynamicAccentColor';
  static const keyKeepPlaybackSpeed = 'keepPlaybackSpeed';
  static const _keySeekbarStyle = 'seekbarStyle';
  static const _keyInvertSeekbarColor = 'invertSeekbarColor';

  // Scrobbling
  static const _keyScrobbleThreshold = 'scrobbleThreshold';

  /// Percentage of a song that has to be heard before it is scrobbled. Not
  /// above 90: crossfades end songs a little early, so the rest is never heard.
  static const int minScrobbleThreshold = 10;
  static const int maxScrobbleThreshold = 90;

  // Audio
  static const _keyYoutubeMusicFormat = 'youtubeMusicFormat';

  // Search
  static const _keyExplicitFilter = 'explicitFilter';

  // Downloads
  static const _keyExportFolder = 'androidDownloadFolder';
  static const _keyExportAsZip = 'exportAsZip';
  static const defaultExportFolder = '/storage/emulated/0/Music/ZYPMusic';

  // Region
  static const _keyPreferredGl = 'preferredGl';
  static const _keyChartsLocalOnly = 'chartsLocalOnly';
  static const List<Map<String, String>> countryOptions = [
    {'code': 'GH', 'name': 'Ghana'},
    {'code': 'NG', 'name': 'Nigeria'},
    {'code': 'KE', 'name': 'Kenya'},
    {'code': 'ZA', 'name': 'South Africa'},
    {'code': 'TZ', 'name': 'Tanzania'},
    {'code': 'UG', 'name': 'Uganda'},
    {'code': 'ZM', 'name': 'Zambia'},
    {'code': 'ZW', 'name': 'Zimbabwe'},
    {'code': 'US', 'name': 'United States'},
    {'code': 'GB', 'name': 'United Kingdom'},
    {'code': 'DE', 'name': 'Germany'},
    {'code': 'FR', 'name': 'France'},
    {'code': 'BR', 'name': 'Brazil'},
    {'code': 'IN', 'name': 'India'},
    {'code': 'JP', 'name': 'Japan'},
    {'code': 'AU', 'name': 'Australia'},
    {'code': 'CA', 'name': 'Canada'},
  ];

  int _prebufferCount = 3;

  // Limits of the "Songs to load ahead" setting.
  // The Hive-driven preload loop reads this on every queue change.
  static const int minPrebufferCount = 1;
  static const int maxPrebufferCount = 5;

  bool _showRecommendedSongs = true;
  bool _showRecommendedAlbums = true;
  bool _showRecommendedArtists = true;
  bool _showJumpBackIn = true;

  // Music Now Tab
  bool _showTrendingNow = true;
  bool _showSuggestedArtists = true;
  bool _showStartListening = true;
  bool _showTopArtists = true;
  bool _showPopularAlbums = true;
  bool _dynamicAccentColor = true;
  bool _keepPlaybackSpeed = false;
  String _seekbarStyle = 'Prism';

  int _scrobbleThreshold = 75;
  bool _invertSeekbarColor = false;
  String _playbackQuality = StreamQuality.best;
  String _youtubeMusicFormat = 'Any';
  String _downloadQuality = StreamQuality.sameAsPlayback;
  String _exportFolder = defaultExportFolder;
  bool _exportAsZip = false;

  String _explicitFilter = 'both';

  String? _preferredGl;

  int get prebufferCount => _prebufferCount;

  String? get preferredGl => _preferredGl;

  bool _chartsLocalOnly = true;

  /// Home's chart shows only artists from the chosen region.
  bool get chartsLocalOnly => _chartsLocalOnly;

  Future<void> setChartsLocalOnly(bool value) async {
    _chartsLocalOnly = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyChartsLocalOnly, value);
    notifyListeners();
  }

  /// Returns the prebuffer count clamped to the supported 1..5 range.
  int get prebufferCountClamped =>
      _prebufferCount.clamp(minPrebufferCount, maxPrebufferCount);

  bool get showRecommendedSongs => _showRecommendedSongs;
  bool get showRecommendedAlbums => _showRecommendedAlbums;
  bool get showRecommendedArtists => _showRecommendedArtists;
  bool get showJumpBackIn => _showJumpBackIn;
  bool get showTrendingNow => _showTrendingNow;
  bool get showSuggestedArtists => _showSuggestedArtists;
  bool get showStartListening => _showStartListening;
  bool get showTopArtists => _showTopArtists;
  bool get showPopularAlbums => _showPopularAlbums;

  bool get dynamicAccentColor => _dynamicAccentColor;

  /// Keep the chosen playback speed when the next song starts.
  bool get keepPlaybackSpeed => _keepPlaybackSpeed;
  String get seekbarStyle {
    if (!['Gradient', 'Minimal', 'Wavy', 'Segmented', 'Prism'].contains(_seekbarStyle)) {
      return 'Prism';
    }
    return _seekbarStyle;
  }

  int get scrobbleThreshold => _scrobbleThreshold;

  /// Light progress bars instead of the accent colour.
  bool get invertSeekbarColor => _invertSeekbarColor;

  /// One of the [StreamQuality] values.
  String get playbackQuality => _playbackQuality;
  String get youtubeMusicFormat => _youtubeMusicFormat;

  /// A [StreamQuality] value, or [StreamQuality.sameAsPlayback].
  String get downloadQuality => _downloadQuality;

  /// Where "Export to folder" saves songs.
  String get exportFolder => _exportFolder;

  /// Albums and playlists are exported as one ZIP file.
  bool get exportAsZip => _exportAsZip;

  String get explicitFilter => _explicitFilter;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();

    _prebufferCount = (prefs.getInt(_keyPrebufferCount) ?? 3)
        .clamp(minPrebufferCount, maxPrebufferCount);
    
    _showRecommendedSongs = prefs.getBool(_keyShowRecommendedSongs) ?? true;
    _showRecommendedAlbums = prefs.getBool(_keyShowRecommendedAlbums) ?? true;
    _showRecommendedArtists = prefs.getBool(_keyShowRecommendedArtists) ?? true;
    _showJumpBackIn = prefs.getBool(_keyShowJumpBackIn) ?? true;

    _showTrendingNow = prefs.getBool(_keyShowTrendingNow) ?? true;
    _showSuggestedArtists = prefs.getBool(_keyShowSuggestedArtists) ?? true;
    _showStartListening = prefs.getBool(_keyShowStartListening) ?? true;
    _showTopArtists = prefs.getBool(_keyShowTopArtists) ?? true;
    _showPopularAlbums = prefs.getBool(_keyShowPopularAlbums) ?? true;

    _dynamicAccentColor = prefs.getBool(_keyDynamicAccentColor) ?? true;
    _keepPlaybackSpeed = prefs.getBool(keyKeepPlaybackSpeed) ?? false;
    _seekbarStyle = prefs.getString(_keySeekbarStyle) ?? 'Prism';

    _explicitFilter = prefs.getString(_keyExplicitFilter) ?? 'both';

    _scrobbleThreshold = (prefs.getInt(_keyScrobbleThreshold) ?? 75)
        .clamp(minScrobbleThreshold, maxScrobbleThreshold);
    _invertSeekbarColor = prefs.getBool(_keyInvertSeekbarColor) ?? false;
    _playbackQuality =
        StreamQuality.normalise(prefs.getString(StreamQuality.playbackKey));
    _youtubeMusicFormat = prefs.getString(_keyYoutubeMusicFormat) ?? 'Any';
    _downloadQuality = StreamQuality.normaliseDownload(
        prefs.getString(StreamQuality.downloadKey));
    final folder = prefs.getString(_keyExportFolder) ?? '';
    _exportFolder = folder.startsWith('/') ? folder : defaultExportFolder;
    // Older versions offered the same choice twice, under these names.
    _exportAsZip = prefs.getBool(_keyExportAsZip) ??
        (prefs.getString('bulkDownloadMethod') == 'ZIP Archive' ||
            prefs.getBool('forceZipAsBlob') == true);

    final gl = prefs.getString(_keyPreferredGl);
    _preferredGl = (gl != null && gl.isNotEmpty) ? gl : null;
    _chartsLocalOnly = prefs.getBool(_keyChartsLocalOnly) ?? true;

    notifyListeners();
  }

  Future<void> setPreferredGl(String code) async {
    _preferredGl = code;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyPreferredGl, code);
    notifyListeners();
  }

  Future<void> setPrebufferCount(int count) async {
    _prebufferCount = count.clamp(minPrebufferCount, maxPrebufferCount);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyPrebufferCount, _prebufferCount);
    notifyListeners();
  }

  Future<void> setBoolSetting(String key, bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(key, value);
    switch (key) {
      case _keyShowRecommendedSongs: _showRecommendedSongs = value; break;
      case _keyShowRecommendedAlbums: _showRecommendedAlbums = value; break;
      case _keyShowRecommendedArtists: _showRecommendedArtists = value; break;
      case _keyShowJumpBackIn: _showJumpBackIn = value; break;
      case _keyShowTrendingNow: _showTrendingNow = value; break;
      case _keyShowSuggestedArtists: _showSuggestedArtists = value; break;
      case _keyShowStartListening: _showStartListening = value; break;
      case _keyShowTopArtists: _showTopArtists = value; break;
      case _keyShowPopularAlbums: _showPopularAlbums = value; break;
      case _keyDynamicAccentColor: _dynamicAccentColor = value; break;
      case _keyInvertSeekbarColor: _invertSeekbarColor = value; break;
      case _keyExportAsZip: _exportAsZip = value; break;
      case keyKeepPlaybackSpeed: _keepPlaybackSpeed = value; break;
    }
    notifyListeners();
  }

  Future<void> setScrobbleThreshold(int percent) async {
    _scrobbleThreshold =
        percent.clamp(minScrobbleThreshold, maxScrobbleThreshold);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyScrobbleThreshold, _scrobbleThreshold);
    notifyListeners();
  }

  Future<void> setSeekbarStyle(String style) async {
    return setStringSetting(_keySeekbarStyle, style);
  }

  Future<void> setStringSetting(String key, String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, value);
    switch (key) {
      case StreamQuality.playbackKey: _playbackQuality = value; break;
      case StreamQuality.downloadKey: _downloadQuality = value; break;
      case _keyExportFolder: _exportFolder = value; break;
      case _keyYoutubeMusicFormat: _youtubeMusicFormat = value; break;
      case _keyExplicitFilter: _explicitFilter = value; break;
      case _keySeekbarStyle: _seekbarStyle = value; break;
    }
    notifyListeners();
  }
}

import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/metadata_sync_config.dart';

/// Keeps the Spider Web Matrix files up to date from the CDN, once a day.
class DynamicMetadataSyncService {
  static const String _lastSyncKey = 'metadata_last_sync_timestamp';
  static const Duration _interval = Duration(days: 1);

  /// The matrix set: accepted only when every file arrives intact.
  static const Map<String, String> matrixFiles = {
    MetadataSyncConfig.artistsMatrixCdnUrl: MetadataSyncConfig.artistsFilename,
    MetadataSyncConfig.proximityMatrixCdnUrl: MetadataSyncConfig.proximityFilename,
    MetadataSyncConfig.countryRegionCdnUrl: MetadataSyncConfig.countryRegionFilename,
    MetadataSyncConfig.normalizationCdnUrl: MetadataSyncConfig.normalizationFilename,
  };

  final http.Client _client;
  DynamicMetadataSyncService({http.Client? client}) : _client = client ?? http.Client();

  /// Fetches the newest matrix when the last sync is over a day old.
  /// Returns true when the matrix files were replaced.
  Future<bool> syncIfRequired() async {
    final prefs = await SharedPreferences.getInstance();
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - (prefs.getInt(_lastSyncKey) ?? 0) < _interval.inMilliseconds) {
      return false;
    }

    final bodies = <String, String>{};
    for (final e in matrixFiles.entries) {
      final body = await _fetchMap(e.key);
      // One bad file: keep the previous set and try again next start.
      if (body == null) return false;
      bodies[e.value] = body;
    }

    final dir = (await getApplicationDocumentsDirectory()).path;
    for (final e in bodies.entries) {
      await _write(dir, e.key, e.value);
    }

    // Blocklists stand alone; a failure here leaves the old copy.
    for (final e in const {
      MetadataSyncConfig.djMixBlocklistCdnUrl: MetadataSyncConfig.djMixBlocklistFilename,
      MetadataSyncConfig.aiArtistBlocklistCdnUrl: MetadataSyncConfig.aiArtistBlocklistFilename,
    }.entries) {
      final body = await _fetchMap(e.key);
      if (body != null) await _write(dir, e.value, body);
    }

    await prefs.setInt(_lastSyncKey, now);
    return true;
  }

  /// The body of [url] when it answers 200 with a JSON object, else null.
  Future<String?> _fetchMap(String url) async {
    try {
      final r = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) return null;
      final body = utf8.decode(r.bodyBytes);
      return isJsonMap(body) ? body : null;
    } catch (_) {
      return null;
    }
  }

  static bool isJsonMap(String body) {
    try {
      return jsonDecode(body) is Map;
    } catch (_) {
      return false;
    }
  }

  Future<void> _write(String dir, String name, String body) async {
    final tmp = File('$dir/$name.tmp');
    await tmp.writeAsString(body, flush: true);
    await tmp.rename('$dir/$name');
  }
}

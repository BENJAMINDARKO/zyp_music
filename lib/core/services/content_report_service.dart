import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/metadata_sync_config.dart';
import '../../domain/entities/video.dart';

/// Type of content report submitted to the community-curated
/// Supabase `content_reports` table.
enum ContentReportType { djMix, aiArtist }

/// Mirrors [GenreFeedbackService]: posts anonymous, lightly
/// de-duplicated content reports (DJ-mix misclassification or
/// AI-artist flag) to the Supabase `content_reports` table for
/// curator triage. The reporter is identified by a stable
/// per-device SHA-256 hash (stored in SharedPreferences) so a
/// single device cannot inflate report counts.
class ContentReportService {
  static const String _table = 'content_reports';
  static const String _deviceIdPrefKey = 'content_report_device_id';

  Future<bool> submitReport({
    required ContentReportType type,
    required Track track,
  }) async {
    final deviceHash = await _getOrCreateDeviceHash();
    return _sendToSupabase(<String, dynamic>{
      'report_type': type == ContentReportType.djMix ? 'dj_mix' : 'ai_artist',
      'artist_name': (track.author ?? 'unknown').trim().toLowerCase(),
      'track_id': type == ContentReportType.djMix ? track.id : null,
      'track_title': track.title,
      'reporter_device_hash': deviceHash,
    });
  }

  Future<bool> _sendToSupabase(Map<String, dynamic> body) async {
    final endpoint =
        Uri.parse('${MetadataSyncConfig.supabaseUrl}/rest/v1/$_table');
    try {
      final response = await http
          .post(
            endpoint,
            headers: <String, String>{
              'apikey': MetadataSyncConfig.supabaseAnonKey,
              'Authorization': 'Bearer ${MetadataSyncConfig.supabaseAnonKey}',
              'Content-Type': 'application/json',
              'Prefer': 'return=minimal',
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 10));
      return response.statusCode == 201;
    } catch (e) {
      return false;
    }
  }

  /// Returns a stable SHA-256 hash identifying this device. The
  /// underlying plaintext id is a one-time random hex string
  /// generated via [Random.secure] and persisted in
  /// SharedPreferences; the hash is what gets sent to Supabase
  /// so the server never sees PII, just a stable per-device
  /// fingerprint for de-duplication.
  Future<String> _getOrCreateDeviceHash() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_deviceIdPrefKey);
    if (id == null) {
      // Generate a 128-bit random hex string without a uuid dep.
      final random = Random.secure();
      final bytes = List<int>.generate(16, (_) => random.nextInt(256));
      id = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      await prefs.setString(_deviceIdPrefKey, id);
    }
    final digest = sha256.convert(utf8.encode(id));
    return digest.toString();
  }
}
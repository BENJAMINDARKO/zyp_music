import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';

import '../config/metadata_sync_config.dart';

/// Loads the community-curated artist blocklists (DJ-mix and
/// AI-artist) from either the dynamically-synced CDN file
/// (produced by [DynamicMetadataSyncService] under the app's
/// documents directory) or the bundled asset fallback shipped
/// with the APK.
///
/// [initialize] must be called once at boot (alongside the
/// other metadata initialisations in `main.dart`) before any
/// caller invokes [isBlocked]. The in-memory sets are then
/// reused for the lifetime of the process; the next sync cycle
/// (7-day window) refreshes the on-disk files for the next boot.
class ContentModerationService {
  Set<String> _djMixArtists = const <String>{};
  Set<String> _aiArtists = const <String>{};

  Future<void> initialize() async {
    _djMixArtists = await _loadArtistSet(
      MetadataSyncConfig.djMixBlocklistFilename,
      fallbackAsset: 'assets/data/dj_mix_artist_blocklist.json',
    );
    _aiArtists = await _loadArtistSet(
      MetadataSyncConfig.aiArtistBlocklistFilename,
      fallbackAsset: 'assets/data/ai_artist_blocklist.json',
    );
  }

  /// Returns true when [artist] is on either the DJ-mix or
  /// AI-artist global blocklist. The comparison is
  /// case-insensitive and trims surrounding whitespace so it
  /// matches the storage-time normalization (lowercase + trim).
  bool isBlocked(String? artist) {
    if (artist == null || artist.isEmpty) return false;
    final norm = artist.trim().toLowerCase();
    return _djMixArtists.contains(norm) || _aiArtists.contains(norm);
  }

  Future<Set<String>> _loadArtistSet(
    String dynamicFilename, {
    required String fallbackAsset,
  }) async {
    // 1. Try the dynamically-synced file in the app's documents dir.
    try {
      final docDir = await getApplicationDocumentsDirectory();
      final dynamicFile = File('${docDir.path}/$dynamicFilename');
      if (await dynamicFile.exists()) {
        final decoded = jsonDecode(await dynamicFile.readAsString());
        if (decoded is Map && decoded['artists'] is List) {
          return Set<String>.from(
              (decoded['artists'] as List).map((e) => e.toString()));
        }
      }
    } catch (_) {
      // Fall through to the bundled asset.
    }

    // 2. Fall back to the bundled asset shipped with the APK.
    try {
      final bundled = jsonDecode(await rootBundle.loadString(fallbackAsset));
      if (bundled is Map && bundled['artists'] is List) {
        return Set<String>.from(
            (bundled['artists'] as List).map((e) => e.toString()));
      }
    } catch (_) {
      // Empty blocklist is safe — nothing is blocked.
    }
    return const <String>{};
  }
}
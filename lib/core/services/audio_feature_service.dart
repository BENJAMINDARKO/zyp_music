import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/datasources/local/playlist_database.dart';
import '../audio/beat_grid.dart';
import '../utils/app_logger.dart';
import 'local_http_proxy_server.dart';

/// Measures tempo (BPM) and energy for songs that exist as local files
/// (downloads or the playback cache) and stores them in `track_metadata`
/// and in the listening history. The measuring itself is native
/// (`AudioFeatureAnalyzer.kt`) and runs off the UI thread, one file at a time.
class AudioFeatureService {
  AudioFeatureService._();
  static final AudioFeatureService instance = AudioFeatureService._();

  static const _channel =
      MethodChannel('com.benjamindarko.monochrome/audio_features');
  static const _tag = 'AudioFeatures';

  /// Bump when the measuring method changes, so earlier results are redone.
  static const _version = 3;
  static const _versionKey = 'audioFeaturesVersion';

  final PlaylistDatabase _db = PlaylistDatabase();
  final Map<String, Future<({double? bpm, double? energy})>> _inFlight = {};
  final Set<String> _noFile = {};
  bool _backfilling = false;

  /// Returns stored features, measuring the local file first when either
  /// value is missing. Null fields mean there was no local file to measure.
  /// With [streaming], a song that isn't on the phone is measured from the
  /// first part of its stream as it downloads.
  Future<({double? bpm, double? energy})> ensure(
    String trackId, {
    bool streaming = false,
  }) async {
    var bpm = await _db.getTrackBpm(trackId);
    var energy = await _db.getTrackEnergy(trackId);
    if (bpm != null && energy != null) {
      await _writeHistory(trackId, bpm, energy);
      return (bpm: bpm, energy: energy);
    }
    final running = _inFlight[trackId];
    if (running != null) return running;
    if (!streaming && _noFile.contains(trackId)) {
      return (bpm: bpm, energy: energy);
    }
    final work = _measure(trackId, bpm, energy, streaming);
    _inFlight[trackId] = work;
    try {
      return await work;
    } finally {
      _inFlight.remove(trackId);
    }
  }

  Future<({double? bpm, double? energy})> _measure(
    String trackId,
    double? bpm,
    double? energy,
    bool streaming,
  ) async {
    try {
      final path = await _audioPath(trackId, streaming: streaming);
      if (path == null) {
        if (!streaming) _noFile.add(trackId);
        return (bpm: bpm, energy: energy);
      }
      final res = await _channel
          .invokeMapMethod<String, dynamic>('analyze', {'path': path})
          .timeout(const Duration(seconds: 45));
      if (res == null) {
        AppLogger.log('Could not measure $trackId', name: _tag);
        return (bpm: bpm, energy: energy);
      }
      final candidates = [
        for (final c in (res['candidates'] as List? ?? const []))
          if (c is List && c.length == 2)
            (bpm: (c[0] as num).toDouble(), score: (c[1] as num).toDouble()),
      ];
      final genre = await _genreOf(trackId);
      final measuredBpm = candidates.isEmpty
          ? (res['bpm'] as num?)?.toDouble()
          : pickTempo(candidates, genre);
      final measuredEnergy = (res['energy'] as num?)?.toDouble();
      // A value the user set by hand wins over a measured one.
      if (bpm == null && measuredBpm != null) {
        bpm = measuredBpm;
        await _db.setTrackBpm(trackId, bpm);
      }
      if (energy == null && measuredEnergy != null) {
        energy = measuredEnergy;
        await _db.setTrackEnergy(trackId, energy);
      }
      await _writeHistory(trackId, bpm, energy);
      AppLogger.log('Measured $trackId: bpm=$bpm energy=$energy', name: _tag);
      return (bpm: bpm, energy: energy);
    } catch (e) {
      AppLogger.log('Measuring $trackId failed: $e', name: _tag);
      return (bpm: bpm, energy: energy);
    }
  }

  /// Tempos read clearly this session, to confirm weaker readings from
  /// other parts of the same song.
  final Map<String, double> _clearBpm = {};

  /// Where the beats fall in the [length] of the song from [from], for
  /// lining two songs up. Null when the tempo can't be measured there or the
  /// beat isn't clear.
  Future<BeatGrid?> beatGrid(
    String trackId, {
    Duration from = Duration.zero,
    Duration length = const Duration(seconds: 40),
  }) async {
    try {
      final bpm = (await ensure(trackId, streaming: true)).bpm;
      if (bpm == null || bpm <= 0) return null;
      final path = await _audioPath(trackId, streaming: true);
      if (path == null) return null;
      final res = await _channel.invokeMapMethod<String, dynamic>('beatGrid', {
        'path': path,
        'startMs': from.inMilliseconds,
        'lengthMs': length.inMilliseconds,
        'bpm': bpm,
      }).timeout(const Duration(seconds: 30));
      if (res == null) return null;
      final grid = BeatGrid(
        bpm: (res['bpm'] as num).toDouble(),
        beatMs: (res['beatMs'] as num).toDouble(),
        barMs: (res['barMs'] as num).toDouble(),
        confidence: (res['confidence'] as num).toDouble(),
      );
      AppLogger.log(
        'Beat grid $trackId from ${from.inSeconds}s: '
        '${grid.bpm.toStringAsFixed(2)} BPM, bar at '
        '${grid.barMs.round()}ms, confidence '
        '${grid.confidence.toStringAsFixed(1)}',
        name: _tag,
      );
      if (!grid.isTrusted(knownBpm: _clearBpm[trackId])) return null;
      if (grid.confidence >= BeatGrid.kMinConfidence) {
        _clearBpm[trackId] = grid.bpm;
      }
      return grid;
    } catch (e) {
      AppLogger.log('Beat grid for $trackId failed: $e', name: _tag);
      return null;
    }
  }

  /// Fills in history rows that were saved without tempo or energy, for
  /// songs that still have a local file. Runs quietly in the background.
  Future<void> backfillHistory() async {
    if (_backfilling) return;
    _backfilling = true;
    try {
      final db = await _db.database;
      final prefs = await SharedPreferences.getInstance();
      if ((prefs.getInt(_versionKey) ?? 1) < _version) {
        // Nothing sets these by hand yet, so every stored value
        // is an older measurement and can be redone.
        await db.rawUpdate(
            'UPDATE track_metadata SET bpm = NULL, energy_level = NULL');
        await db.rawUpdate(
            'UPDATE dj_listening_history SET bpm = 0, energy_level = 0.5');
        await prefs.setInt(_versionKey, _version);
      }
      final rows = await db.rawQuery(
        'SELECT DISTINCT track_id FROM dj_listening_history '
        'WHERE bpm IS NULL OR bpm <= 0 OR energy_level IS NULL '
        'OR energy_level = 0.5',
      );
      var done = 0;
      for (final r in rows) {
        final id = r['track_id'] as String?;
        if (id == null) continue;
        final f = await ensure(id);
        if (f.bpm != null || f.energy != null) done++;
        // Leave room for playback and the UI between files.
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
      AppLogger.log('History backfill: $done of ${rows.length} songs measured',
          name: _tag);
    } catch (e) {
      AppLogger.log('History backfill failed: $e', name: _tag);
    } finally {
      _backfilling = false;
    }
  }

  /// Typical tempo ranges for genre families, used only to choose between
  /// close candidates; songs outside them keep their strongest tempo.
  static const _tempoRanges = <(String, double, double)>[
    ('amapiano', 105, 120),
    ('afro', 95, 125), // afrobeats, afro-fusion, afroswing, afropop
    ('highlife', 95, 125),
    ('hiplife', 90, 120),
    ('azonto', 110, 130),
    ('alté', 85, 120),
    ('dancehall', 85, 110),
    ('reggae', 70, 100),
    ('drill', 135, 150),
    ('gqom', 120, 135),
    ('kwaito', 100, 120),
  ];

  /// Picks a tempo from [candidates] (strongest first, scores relative to
  /// the best). When the strongest falls outside the genre's usual range and
  /// a close runner-up (at least 75% as strong) falls inside it, the
  /// runner-up wins: this settles the 4:3 and 3:2 mix-ups syncopated
  /// rhythms cause.
  static double? pickTempo(
    List<({double bpm, double score})> candidates,
    String? genre,
  ) {
    if (candidates.isEmpty) return null;
    final best = candidates.first.bpm;
    final g = genre?.toLowerCase();
    if (g == null || g.isEmpty || g == 'unknown') return best;
    for (final (key, lo, hi) in _tempoRanges) {
      if (!g.contains(key)) continue;
      if (best >= lo && best <= hi) return best;
      for (final c in candidates.skip(1)) {
        if (c.score >= 0.75 && c.bpm >= lo && c.bpm <= hi) return c.bpm;
      }
      return best;
    }
    return best;
  }

  Future<String?> _genreOf(String trackId) async {
    try {
      final stored = await _db.getTrackGenre(trackId);
      if (stored != null && stored.isNotEmpty) return stored;
      final db = await _db.database;
      final rows = await db.rawQuery(
        "SELECT primary_genre FROM dj_listening_history WHERE track_id = ? "
        "AND primary_genre IS NOT NULL AND primary_genre != 'Unknown' LIMIT 1",
        [trackId],
      );
      return rows.isEmpty ? null : rows.first['primary_genre'] as String?;
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeHistory(String trackId, double? bpm, double? energy) async {
    if (bpm == null && energy == null) return;
    final db = await _db.database;
    await db.rawUpdate(
      'UPDATE dj_listening_history SET '
      'bpm = COALESCE(?, bpm), energy_level = COALESCE(?, energy_level) '
      'WHERE track_id = ?',
      [bpm, energy, trackId],
    );
  }

  Future<String?> _audioPath(String trackId, {required bool streaming}) async {
    final local = await _localFile(trackId);
    if (local != null || !streaming) return local;
    return LocalHttpProxyServer.instance.audioForMeasuring(trackId);
  }

  Future<String?> _localFile(String trackId) async {
    final downloaded = await _db.getDownloadedFilePath(trackId);
    if (downloaded != null) {
      final path = downloaded.startsWith('file://')
          ? Uri.parse(downloaded).toFilePath()
          : downloaded;
      if (await File(path).exists()) return path;
    }
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}/audio_cache');
    if (!await dir.exists()) return null;
    await for (final f in dir.list()) {
      if (f is! File) continue;
      final name = f.uri.pathSegments.last;
      if (name.startsWith('$trackId.') &&
          !name.endsWith('.tmp') &&
          !name.endsWith('.part')) {
        return f.path;
      }
    }
    return null;
  }
}

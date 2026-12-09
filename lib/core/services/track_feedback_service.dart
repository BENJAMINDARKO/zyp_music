import 'dart:async';

import 'package:sqflite/sqflite.dart';

import '../../data/datasources/local/playlist_database.dart';
import '../../domain/entities/video.dart';
import 'content_report_service.dart';

/// Local on-device record of a single "Suggest Less" action.
/// Stored in the `user_track_feedback` table; the kind enum maps
/// to the DB's `feedback_type` text column.
enum TrackFeedbackType { dislike, djMixReport, aiArtistReport }

String _feedbackTypeToString(TrackFeedbackType t) {
  switch (t) {
    case TrackFeedbackType.dislike:
      return 'dislike';
    case TrackFeedbackType.djMixReport:
      return 'dj_mix_report';
    case TrackFeedbackType.aiArtistReport:
      return 'ai_artist_report';
  }
}

/// Records "Suggest Less" feedback locally and (for DJ-mix and
/// AI-artist reports) submits a fire-and-forget anonymous report
/// to Supabase via [ContentReportService].
///
/// Three feedback flavours, per the spec:
///   * **dislike** — pure local track suppression. Never reported
///     to Supabase; the track is just hard-blocked from AutoDJ on
///     this device.
///   * **dj_mix_report** — local suppression of the *artist* plus
///     a community report so curated curators can add the artist
///     to the global DJ-mix blocklist.
///   * **ai_artist_report** — same shape, separate report type:
///     local artist block + community report for the AI-artist
///     blocklist.
///
/// DJ-mix and AI reports suppress the artist optimistically on
/// this device immediately; the community-curated global blocklist
/// arrives later via the CDN sync pipeline
/// ([ContentModerationService]).
class TrackFeedbackService {
  TrackFeedbackService(this._db, this._contentReportService);

  final PlaylistDatabase _db;
  final ContentReportService _contentReportService;

  Set<String>? _cachedDislikedIds;
  Set<String>? _cachedBlockedArtists;

  /// Cached disliked-track-id set, populated after the first
  /// [getDislikedTrackIds] call. Exposed (read-only) so the
  /// AutoDJ hot path can short-circuit without an `await`.
  Set<String>? get cachedDislikedIds => _cachedDislikedIds;

  /// Cached blocked-artist set, populated after the first
  /// [getBlockedArtists] call. Exposed (read-only) so the
  /// AutoDJ hot path can short-circuit without an `await`.
  Set<String>? get cachedBlockedArtists => _cachedBlockedArtists;

  /// Records a track-level dislike. Suppresses only [track] from
  /// future AutoDJ pulls on this device. No Supabase report.
  Future<void> recordDislike(Track track) async {
    final database = await _db.database;
    await database.insert(
      'user_track_feedback',
      <String, dynamic>{
        'track_id': track.id,
        'track_title': track.title,
        'artist_name': _normalize(track.author),
        'feedback_type': _feedbackTypeToString(TrackFeedbackType.dislike),
        'created_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _cachedDislikedIds?.add(track.id);
  }

  /// Flags [track] as a DJ mix / compilation misclassified as a
  /// single track. Locally blocks the *artist* immediately
  /// (optimistic block) and fires a community report to Supabase.
  Future<void> recordDjMixReport(Track track) async {
    final artist = _normalize(track.author);
    final database = await _db.database;
    await database.insert(
      'user_track_feedback',
      <String, dynamic>{
        'track_id': track.id,
        'track_title': track.title,
        'artist_name': artist,
        'feedback_type': _feedbackTypeToString(TrackFeedbackType.djMixReport),
        'created_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await _blockArtistLocally(artist, reason: 'dj_mix');
    unawaited(_contentReportService.submitReport(
      type: ContentReportType.djMix,
      track: track,
    ));
  }

  /// Flags [track]'s artist as AI-generated content. Locally
  /// blocks the *artist* immediately and fires a community
  /// report to Supabase.
  Future<void> recordAiArtistReport(Track track) async {
    final artist = _normalize(track.author);
    final database = await _db.database;
    await database.insert(
      'user_track_feedback',
      <String, dynamic>{
        'track_id': track.id,
        'track_title': track.title,
        'artist_name': artist,
        'feedback_type':
            _feedbackTypeToString(TrackFeedbackType.aiArtistReport),
        'created_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await _blockArtistLocally(artist, reason: 'ai_artist');
    unawaited(_contentReportService.submitReport(
      type: ContentReportType.aiArtist,
      track: track,
    ));
  }

  Future<void> _blockArtistLocally(String artist,
      {required String reason}) async {
    if (artist.isEmpty) return;
    final database = await _db.database;
    await database.insert(
      'user_artist_blocklist',
      <String, dynamic>{
        'artist_name': artist,
        'reason': reason,
        'created_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    _cachedBlockedArtists?.add(artist);
  }

  /// Returns the set of disliked track ids on this device.
  /// Used by [AutoDjRoutingService] to gate candidates. The
  /// result is cached after the first DB read; subsequent
  /// calls return the cached set (kept in sync by the record
  /// methods above) so the hot path never hits SQLite.
  Future<Set<String>> getDislikedTrackIds() async {
    if (_cachedDislikedIds != null) return _cachedDislikedIds!;
    final database = await _db.database;
    final rows = await database.query(
      'user_track_feedback',
      columns: const <String>['track_id'],
    );
    _cachedDislikedIds =
        rows.map((r) => r['track_id'] as String).toSet();
    return _cachedDislikedIds!;
  }

  /// Returns the set of artist names blocked on this device.
  /// Used by [AutoDjRoutingService] to gate candidates. Cached
  /// like [getDislikedTrackIds].
  Future<Set<String>> getBlockedArtists() async {
    if (_cachedBlockedArtists != null) return _cachedBlockedArtists!;
    final database = await _db.database;
    final rows = await database.query(
      'user_artist_blocklist',
      columns: const <String>['artist_name'],
    );
    _cachedBlockedArtists =
        rows.map((r) => r['artist_name'] as String).toSet();
    return _cachedBlockedArtists!;
  }

  String _normalize(String? raw) => (raw ?? '').trim().toLowerCase();

  /// Eagerly populates both the disliked-id and blocked-artist
  /// in-memory caches from the SQLite tables so the AutoDJ hot
  /// path's [_isSuppressed] gate can short-circuit without an
  /// `await`. Call once at boot after construction.
  Future<void> warmCaches() async {
    await getDislikedTrackIds();
    await getBlockedArtists();
  }
}
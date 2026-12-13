import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:zyp_music/data/datasources/local/playlist_database.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('getListeningStats', () {
    late PlaylistDatabase db;
    late String dbPath;

    setUp(() async {
      dbPath = '${Directory.systemTemp.path}/test_stats_${DateTime.now().millisecondsSinceEpoch}.db';
      db = PlaylistDatabase.forTesting(dbPath);
      await db.database;
    });

    tearDown(() async {
      await db.close();
      try {
        await File(dbPath).delete();
      } catch (_) {}
    });

    test('returns empty for empty history', () async {
      final result = await db.getListeningStats();
      expect(result, equals(ListeningStats.empty));
    });

    test('returns empty for history with only data older than 30 days',
        () async {
      final d = await db.database;
      final oldTs = DateTime.now()
          .subtract(const Duration(days: 35))
          .millisecondsSinceEpoch;
      await d.insert('dj_listening_history', {
        'track_id': 'old',
        'artist_name': 'Old Artist',
        'primary_genre': 'Rock',
        'timestamp': oldTs,
      });

      final result = await db.getListeningStats();
      expect(result.distinctGenreCount, equals(0));
    });

    test('counts only rows within 30-day window', () async {
      final d = await db.database;
      final now = DateTime.now().millisecondsSinceEpoch;
      final oldTs = DateTime.now()
          .subtract(const Duration(days: 35))
          .millisecondsSinceEpoch;
      for (var i = 0; i < 5; i++) {
        await d.insert('dj_listening_history', {
          'track_id': 'recent_$i',
          'artist_name': 'Recent Artist',
          'primary_genre': 'Hip-Hop',
          'timestamp': now - (i * 1000),
        });
      }
      for (var i = 0; i < 5; i++) {
        await d.insert('dj_listening_history', {
          'track_id': 'old_$i',
          'artist_name': 'Old Artist',
          'primary_genre': 'Rock',
          'timestamp': oldTs - (i * 1000),
        });
      }

      final result = await db.getListeningStats();
      expect(result.distinctGenreCount, equals(1));
      expect(result.distinctArtistCount, equals(1));
    });

    test('excludes Unknown genre from genre count', () async {
      final d = await db.database;
      final now = DateTime.now().millisecondsSinceEpoch;
      await d.insert('dj_listening_history', {
        'track_id': 'hh_1',
        'artist_name': 'HH Artist',
        'primary_genre': 'Hip-Hop',
        'timestamp': now,
      });
      await d.insert('dj_listening_history', {
        'track_id': 'afro_1',
        'artist_name': 'Afro Artist',
        'primary_genre': 'Afrobeats',
        'timestamp': now,
      });
      await d.insert('dj_listening_history', {
        'track_id': 'unknown_1',
        'artist_name': 'Unknown',
        'primary_genre': 'Unknown',
        'timestamp': now,
      });

      final result = await db.getListeningStats();
      expect(result.distinctGenreCount, equals(2));
    });

    test('returns top 3 artists sorted by play count', () async {
      final d = await db.database;
      final now = DateTime.now().millisecondsSinceEpoch;
      for (var i = 0; i < 10; i++) {
        await d.insert('dj_listening_history', {
          'track_id': 'a_$i',
          'artist_name': 'ArtistA',
          'primary_genre': 'Pop',
          'timestamp': now - (i * 1000),
        });
      }
      for (var i = 0; i < 7; i++) {
        await d.insert('dj_listening_history', {
          'track_id': 'b_$i',
          'artist_name': 'ArtistB',
          'primary_genre': 'Pop',
          'timestamp': now - (i * 1000),
        });
      }
      for (var i = 0; i < 5; i++) {
        await d.insert('dj_listening_history', {
          'track_id': 'c_$i',
          'artist_name': 'ArtistC',
          'primary_genre': 'Pop',
          'timestamp': now - (i * 1000),
        });
      }
      for (var i = 0; i < 3; i++) {
        await d.insert('dj_listening_history', {
          'track_id': 'd_$i',
          'artist_name': 'ArtistD',
          'primary_genre': 'Pop',
          'timestamp': now - (i * 1000),
        });
      }

      final result = await db.getListeningStats();
      expect(result.topArtists.length, equals(3));
      expect(result.topArtists[0].artistName, equals('ArtistA'));
      expect(result.topArtists[1].artistName, equals('ArtistB'));
      expect(result.topArtists[2].artistName, equals('ArtistC'));
    });

    test('returns fewer than 3 artists when history is sparse', () async {
      final d = await db.database;
      final now = DateTime.now().millisecondsSinceEpoch;
      for (var i = 0; i < 5; i++) {
        await d.insert('dj_listening_history', {
          'track_id': 'a_$i',
          'artist_name': 'ArtistA',
          'primary_genre': 'Pop',
          'timestamp': now - (i * 1000),
        });
      }
      for (var i = 0; i < 3; i++) {
        await d.insert('dj_listening_history', {
          'track_id': 'b_$i',
          'artist_name': 'ArtistB',
          'primary_genre': 'Pop',
          'timestamp': now - (i * 1000),
        });
      }

      final result = await db.getListeningStats();
      expect(result.topArtists.length, equals(2));
    });
  });
}

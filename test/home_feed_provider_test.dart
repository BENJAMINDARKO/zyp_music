import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:zyp_music/data/datasources/local/playlist_database.dart';
import 'package:zyp_music/data/datasources/remote/youtube_remote_datasource.dart';
import 'package:zyp_music/presentation/providers/home_feed_provider.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('HomeFeedProvider', () {
    late PlaylistDatabase database;
    late String dbPath;

    setUp(() async {
      dbPath =
          '${Directory.systemTemp.path}/test_provider_${DateTime.now().millisecondsSinceEpoch}.db';
      database = PlaylistDatabase.forTesting(dbPath);
      await database.database;
    });

    tearDown(() async {
      await database.close();
      try {
        await File(dbPath).delete();
      } catch (_) {}
    });

    HomeFeedProvider make() => HomeFeedProvider(
        database: database, dataSource: YoutubeRemoteDataSource());

    test('loads listening stats once, and forgets them when told', () async {
      final provider = make();
      expect(provider.listeningStats, isNull);
      var notified = false;
      provider.addListener(() => notified = true);

      await Future.wait([
        provider.loadListeningStats(),
        provider.loadListeningStats(),
      ]);
      expect(provider.listeningStats, isNotNull);
      expect(notified, isTrue);

      provider.invalidate();
      expect(provider.listeningStats, isNull);
    });

    test('a failed load gives empty stats instead of crashing', () async {
      await database.close();
      try {
        await File(dbPath).delete();
      } catch (_) {}

      final provider = make();
      await provider.loadListeningStats();
      expect(provider.listeningStats, isNotNull);
    });

    test('plays from the last month weigh more than old ones', () async {
      final d = await database.database;
      final now = DateTime.now();
      Future<void> play(String artist, int daysAgo) =>
          d.insert('dj_listening_history', {
            'track_id': '$artist$daysAgo',
            'artist_name': artist,
            'timestamp':
                now.subtract(Duration(days: daysAgo)).millisecondsSinceEpoch,
          });
      for (var i = 0; i < 4; i++) {
        await play('Old favourite', 200 + i);
      }
      await play('New favourite', 1);
      await play('New favourite', 2);

      expect(await database.getArtistPlays(), [
        (name: 'New favourite', plays: 6),
        (name: 'Old favourite', plays: 4),
      ]);
    });
  });
}

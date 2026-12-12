import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:zyp_music/data/datasources/local/playlist_database.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('opening the database cleans " - Topic" from downloads and favourites',
      () async {
    final dir = Directory.systemTemp.createTempSync('zyp_topic_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final path = '${dir.path}/test.db';

    final first = PlaylistDatabase.forTesting(path);
    final db = await first.database;
    await db.insert('downloaded_tracks', {
      'id': 'd', 'playlistId': 'p', 'title': 'Topic - Topic',
      'author': 'Burna Boy - Topic', 'filePath': '/x', 'downloadedAt': 1,
    });
    for (final (id, author) in [('a', 'Tems - Topic'), ('b', 'Hot Topic')]) {
      await db.insert('favorite_tracks',
          {'id': id, 'title': 'T', 'author': author, 'favoritedAt': 1});
    }
    await first.close();

    final again = PlaylistDatabase.forTesting(path);
    addTearDown(again.close);
    final reopened = await again.database;
    final download = (await reopened.query('downloaded_tracks')).single;
    expect(download['author'], 'Burna Boy');
    expect(download['title'], 'Topic - Topic');
    final favourites = await reopened.query('favorite_tracks', orderBy: 'id');
    expect(favourites.map((r) => r['author']), ['Tems', 'Hot Topic']);
  });
}

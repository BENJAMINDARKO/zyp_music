import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:zyp_music/data/datasources/local/playlist_database.dart';

void main() {
  test('a database that failed to open is tried again, not waited on forever',
      () async {
    // No database factory yet, so opening fails, for everyone waiting on it.
    final both = [PlaylistDatabase().database, PlaylistDatabase().database];
    for (final attempt in both) {
      await expectLater(attempt, throwsStateError);
    }

    final dir = Directory.systemTemp.createTempSync('zyp_reopen_');
    addTearDown(() => dir.deleteSync(recursive: true));
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await databaseFactory.setDatabasesPath(dir.path);
    final db = await PlaylistDatabase()
        .database
        .timeout(const Duration(seconds: 5));
    expect(db.isOpen, isTrue);
    await PlaylistDatabase().close();
  });
}

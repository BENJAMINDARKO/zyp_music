// Phase 3 — Silence Scan Worker + track_metadata table.
// Validation gate coverage: "Verify via SQL inspectors that your
// background SilenceScanWorker successfully populates valid
// millisecond values inside the track_metadata tables."

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:zyp_music/core/audio/silence_scan_worker.dart';
import 'package:zyp_music/data/datasources/local/playlist_database.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  // The PlaylistDatabase singleton uses a hard-coded
  // `getDatabasesPath()` path which throws in the test VM. To
  // exercise the DAO methods without the singleton, we use
  // a thin test wrapper that exposes the same surface against
  // an in-memory FFI database.
  group('SilenceScanWorker (in-memory FFI)', () {
    test('scanAndPersist writes a finite millisecond value to track_metadata',
        () async {
      // 1. Spin up a fresh in-memory database with the
      //    track_metadata schema the worker needs.
      final db = await databaseFactory.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            await db.execute('''
              CREATE TABLE track_metadata (
                track_id          TEXT PRIMARY KEY,
                silence_start_ms  INTEGER DEFAULT NULL,
                scanned_at        INTEGER NOT NULL
              )
            ''');
          },
        ),
      );

      // 2. Wrap it in a test playlist database.
      final playlistDb = _TestPlaylistDatabase(db);

      // 3. A second of tone, then a second of silence.
      final tmp = Directory.systemTemp.createTempSync('zyp_scan_');
      final file = File('${tmp.path}/sample.wav')..writeAsBytesSync(_toneThenSilence());
      addTearDown(() {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });

      // 4. Run the worker.
      final worker = SilenceScanWorker(playlistDb);
      final ms = await worker.scanAndPersist('track1', file.path);
      expect(ms, isNotNull);
      expect(ms, closeTo(1000, 150));

      // 5. SQL-inspector style assertion: read the row back.
      final row = await playlistDb.getTrackMetadata('track1');
      expect(row, isNotNull);
      expect(row!['track_id'], 'track1');
      expect(row['silence_start_ms'], ms);
      expect(row['scanned_at'], isA<int>());
      expect((row['scanned_at'] as int) > 0, isTrue);

      await db.close();
    });

    test('re-scanning the same track overwrites the previous row', () async {
      final db = await databaseFactory.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            await db.execute('''
              CREATE TABLE track_metadata (
                track_id          TEXT PRIMARY KEY,
                silence_start_ms  INTEGER DEFAULT NULL,
                scanned_at        INTEGER NOT NULL
              )
            ''');
          },
        ),
      );
      final playlistDb = _TestPlaylistDatabase(db);
      final tmp = Directory.systemTemp.createTempSync('zyp_scan_');
      final file = File('${tmp.path}/sample.wav')..writeAsBytesSync(_toneThenSilence());
      addTearDown(() {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });

      final worker = SilenceScanWorker(playlistDb);
      await worker.scanAndPersist('track2', file.path);
      final firstScannedAt = (await playlistDb.getTrackMetadata('track2'))!
          .cast<String, Object?>()['scanned_at'] as int;
      // Wait > 1ms so the second scan's timestamp differs.
      await Future<void>.delayed(const Duration(milliseconds: 5));
      await worker.scanAndPersist('track2', file.path);
      final second = await playlistDb.getTrackMetadata('track2');
      expect(second!['scanned_at'] as int, greaterThan(firstScannedAt));

      await db.close();
    });

    test('silence-scan scheduler enqueue is fire-and-forget', () async {
      final db = await databaseFactory.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) async {
            await db.execute('''
              CREATE TABLE track_metadata (
                track_id          TEXT PRIMARY KEY,
                silence_start_ms  INTEGER DEFAULT NULL,
                scanned_at        INTEGER NOT NULL
              )
            ''');
          },
        ),
      );
      final playlistDb = _TestPlaylistDatabase(db);
      final tmp = Directory.systemTemp.createTempSync('zyp_scan_sched_');
      final file = File('${tmp.path}/sample.wav')..writeAsBytesSync(_toneThenSilence());
      addTearDown(() {
        try {
          tmp.deleteSync(recursive: true);
        } catch (_) {}
      });

      final scheduler = SilenceScanScheduler(SilenceScanWorker(playlistDb));
      // Two rapid enqueues for the same trackId should be
      // debounced — the second is dropped while the first is
      // in flight.
      scheduler.enqueue('dup', file.path);
      scheduler.enqueue('dup', file.path);
      // Give the worker time to finish.
      Map<String, Object?>? row;
      for (var i = 0; i < 100 && row == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        row = await playlistDb.getTrackMetadata('dup');
      }
      expect(row, isNotNull);
      expect(playlistDb.writes, 1);
      await db.close();
    });

    test('a compressed song gives no answer and writes nothing', () async {
      final tmp = Directory.systemTemp.createTempSync('zyp_scan_');
      final file = File('${tmp.path}/sample.m4a')..writeAsBytesSync([1, 2, 3]);
      addTearDown(() => tmp.deleteSync(recursive: true));
      // The fake database would throw if it were touched.
      final worker = SilenceScanWorker(_UntouchedDatabase());
      expect(await worker.scanAndPersist('track3', file.path), isNull);
    });
  });
}

/// A 16-bit mono WAV file: a second of 440 Hz, then a second of nothing.
Uint8List _toneThenSilence() {
  const rate = 8000;
  final b = ByteData(44 + rate * 4);
  void tag(int at, String s) {
    for (var i = 0; i < 4; i++) {
      b.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  b.setUint32(4, 36 + rate * 4, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little);
  b.setUint16(22, 1, Endian.little);
  b.setUint32(24, rate, Endian.little);
  b.setUint32(28, rate * 2, Endian.little);
  b.setUint16(32, 2, Endian.little);
  b.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  b.setUint32(40, rate * 4, Endian.little);
  for (var i = 0; i < rate; i++) {
    b.setInt16(44 + i * 2, (12000 * sin(2 * pi * 440 * i / rate)).round(),
        Endian.little);
  }
  return b.buffer.asUint8List();
}

class _UntouchedDatabase implements PlaylistDatabase {
  @override
  noSuchMethod(Invocation invocation) =>
      throw StateError('touched: ${invocation.memberName}');
}

// ---------------------------------------------------------------------------
// Test double
// ---------------------------------------------------------------------------

class _TestPlaylistDatabase implements PlaylistDatabase {
  final Database _raw;
  int writes = 0;
  _TestPlaylistDatabase(this._raw);

  @override
  Future<int?> getSilenceStartMs(String trackId) async {
    final rows = await _raw.query('track_metadata',
        columns: ['silence_start_ms'],
        where: 'track_id = ?',
        whereArgs: [trackId],
        limit: 1);
    if (rows.isEmpty) return null;
    return rows.first['silence_start_ms'] as int?;
  }

  @override
  Future<void> upsertTrackMetadata(
      String trackId, int? silenceStartMs) async {
    writes++;
    await _raw.insert('track_metadata', {
      'track_id': trackId,
      'silence_start_ms': silenceStartMs,
      'scanned_at': DateTime.now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  @override
  Future<Map<String, Object?>?> getTrackMetadata(String trackId) async {
    final rows = await _raw.query('track_metadata',
        where: 'track_id = ?',
        whereArgs: [trackId],
        limit: 1);
    if (rows.isEmpty) return null;
    return rows.first;
  }

  @override
  noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('Test fake: ${invocation.memberName}');
}

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:just_audio/just_audio.dart' show ProcessingState;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:zyp_music/core/constants/repeat_mode.dart';
import 'package:zyp_music/core/services/hybrid_cache_service.dart';
import 'package:zyp_music/core/services/listening_event_log.dart';
import 'package:zyp_music/core/services/listening_story.dart';
import 'package:zyp_music/core/services/listening_summary.dart';
import 'package:zyp_music/domain/entities/video.dart';
import 'package:zyp_music/domain/repositories/audio_repository.dart';
import 'package:zyp_music/presentation/providers/player_provider.dart';
import 'package:zyp_music/presentation/providers/settings_provider.dart';

/// A song in someone's hands: plays, jumps and pauses on a made-up clock.
class _Hands {
  final OpenListen listen;
  final double? leave;
  DateTime at = DateTime(2026, 12, 16);
  int pos;
  int counted = 0;
  _Hands({int seconds = 200, this.pos = 0, this.leave})
      : listen = OpenListen(
            trackId: 'a', startedAt: 0, source: PlaySource.you, liveDj: false,
            durationMs: seconds * 1000) {
    _tell();
  }
  void _tell({bool playing = true}) {
    if (listen.heardTo(Duration(milliseconds: pos), at,
        playing: playing, leaveAtMs: leave)) {
      counted++;
    }
  }

  void play(int seconds, {double speed = 1}) {
    for (var i = 0; i < seconds * 5; i++) {
      at = at.add(const Duration(milliseconds: 200));
      pos += (200 * speed).round();
      _tell();
    }
  }

  void jump(int second) {
    at = at.add(const Duration(milliseconds: 200));
    pos = second * 1000;
    _tell();
  }

  void pauseThenJump(int second) {
    _tell(playing: false);
    at = at.add(const Duration(minutes: 10));
    pos = second * 1000;
    _tell();
  }
}

class _Repo implements AudioRepository {
  final state = StreamController<ProcessingState>.broadcast();
  final position = StreamController<Duration>.broadcast();
  final playing = StreamController<bool>.broadcast();
  final duration = StreamController<Duration>.broadcast();

  @override
  Future<({String url, bool fromCache})> getAudioUrl(Track track,
          {String quality = 'adaptive', String? format}) async =>
      (url: 'x', fromCache: false);
  @override
  Future<String?> getLyrics(Track track) async => null;
  @override
  Future<String?> getLyricsOffline(Track track) async => null;
  @override
  Stream<ProcessingState> get processingStateStream => state.stream;
  @override
  Stream<bool> get playingStream => playing.stream;
  @override
  Stream<Duration> get positionStream => position.stream;
  @override
  Stream<Duration> get bufferedPositionStream => const Stream.empty();
  @override
  Stream<Duration> get durationStream => duration.stream;
  @override
  Stream<void> get onSkipNextRequested => const Stream.empty();
  @override
  Stream<void> get onSkipPreviousRequested => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation i) => Future<void>.value();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a song counts once, at 80%', () {
    final h = _Hands()..play(159);
    expect(h.counted, 0);
    h.play(41);
    expect(h.counted, 1);
    expect(h.listen.heardMs, 200000);
  });

  test('music jumped over is not heard', () {
    final h = _Hands()
      ..play(10)
      ..jump(190)
      ..play(10);
    expect(h.counted, 0);
    expect(h.listen.heardMs, 20000);
    final paused = _Hands()
      ..play(10)
      ..pauseThenJump(190)
      ..play(10);
    expect(paused.counted, 0);
    expect(paused.listen.heardMs, 20000);
  });

  test('a small skip forward, and double speed, still count', () {
    expect((_Hands()..play(20)..jump(40)..play(160)).counted, 1);
    expect((_Hands()..play(100, speed: 2)).counted, 1);
  });

  test('a song picked up again after a restart', () {
    expect((_Hands(pos: 100000)..play(70)).counted, 1);
    // It counted before the restart.
    expect((_Hands(pos: 170000)..play(30)).counted, 0);
    expect((_Hands(pos: 170000)..play(5)..jump(0)..play(165)).counted, 1);
  });

  test('Live DJ leaving early', () {
    expect((_Hands(leave: 90000)..play(84)).counted, 0);
    expect((_Hands(leave: 90000)..play(86)).counted, 1);
    expect((_Hands(pos: 40000, leave: 90000)..play(46)).counted, 1);
  });

  test('minutes are what was heard, not the length of the song', () {
    final now = DateTime(2026, 12, 16, 12);
    final rows = ListeningStory.mergePlays(const [], [
      ListeningEvent(
          trackId: 'a', artist: 'x', listenedMs: 180000, durationMs: 220000,
          startedAt: now.subtract(const Duration(hours: 1)).millisecondsSinceEpoch,
          completed: true),
    ], const {});
    final s = ListeningSummary.compute(rows, RecapPeriod.week, now: now);
    expect(s.minutes, 3);
    expect(s.minutesEstimated, isFalse);
  });

  group('in the player', () {
    late Directory dir;
    late Database db;
    late _Repo repo;
    late PlayerProvider p;
    final log = ListeningEventLog.instance;
    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 40));

    setUpAll(() {
      dir = Directory.systemTemp.createTempSync('zyp_count');
      Hive.init(dir.path);
      sqfliteFfiInit();
    });
    tearDownAll(() async {
      await Hive.close();
      dir.deleteSync(recursive: true);
    });
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath,
          options: OpenDatabaseOptions(singleInstance: false));
      await ListeningEventLog.createTable(db);
      log.useDatabase(db);
      repo = _Repo();
      p = PlayerProvider(repo, SettingsProvider(), HybridCacheService());
      await settle();
      final song = Track(id: 'a', title: 'a', author: 'x',
          source: TrackSource.youtube, duration: const Duration(seconds: 10));
      p.setQueue([song]);
      await p.playTrack(song);
      repo.playing.add(true);
      repo.duration.add(const Duration(seconds: 10));
      await settle();
    });
    tearDown(() async {
      await settle();
      await db.close();
    });

    Future<void> hear({int from = 0, int to = 10}) async {
      for (var s = from; s <= to; s++) {
        repo.position.add(Duration(seconds: s));
      }
      await settle();
    }

    test('saved while it still plays, then kept up to date', () async {
      final before = log.revision.value;
      await hear(to: 7);
      expect(await log.all(), isEmpty);
      await hear(from: 8, to: 8);
      expect((await log.all()).single.completed, isTrue);
      expect(log.revision.value, greaterThan(before));
      await hear(from: 9);
      p.beginStory();
      await p.endStory(restore: false);
      await settle();
      expect((await log.all()).single.listenedMs, 10000);
    });

    test('every repeat counts', () async {
      while (p.repeatMode != PlaybackRepeatMode.one) {
        p.cycleRepeatMode();
      }
      for (var i = 0; i < 3; i++) {
        await hear();
        repo.state.add(ProcessingState.completed);
        await settle();
      }
      expect((await log.all()).where((e) => e.completed), hasLength(3));
    });

    test('back to the start while paused is a new play too', () async {
      await hear();
      repo.playing.add(false);
      await settle();
      repo.position.add(Duration.zero);
      await settle();
      repo.playing.add(true);
      await settle();
      await hear();
      expect((await log.all()).where((e) => e.completed), hasLength(2));
    });

    test('the Stats story neither counts nor breaks off the song', () async {
      await hear(to: 5);
      p.beginStory();
      await hear();
      await p.endStory();
      repo.playing.add(true);
      await settle();
      await hear(from: 5);
      final all = await log.all();
      expect(all.single.completed, isTrue);
      expect(all.single.trackId, 'a');
    });
  });
}

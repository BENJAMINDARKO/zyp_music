import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:just_audio/just_audio.dart' show ProcessingState;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zyp_music/core/services/auto_dj_routing_service.dart';
import 'package:zyp_music/core/services/connectivity_service.dart';
import 'package:zyp_music/core/services/hybrid_cache_service.dart';
import 'package:zyp_music/core/services/queue_manager.dart';
import 'package:zyp_music/domain/entities/auto_dj_mode.dart';
import 'package:zyp_music/domain/entities/video.dart';
import 'package:zyp_music/domain/repositories/audio_repository.dart';
import 'package:zyp_music/presentation/providers/player_provider.dart';
import 'package:zyp_music/presentation/providers/settings_provider.dart';

Track song(String id) =>
    Track(id: id, title: id, author: 'x', source: TrackSource.youtube);

class _Router implements AutoDjRoutingService {
  int calls = 0;

  @override
  Future<Track?> resolveNext({
    required Track current,
    required AutoDJMode mode,
    bool mix = false,
    required Set<String> recentIds,
    List<Track> history = const <Track>[],
  }) async {
    calls++;
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Repo implements AudioRepository {
  final state = StreamController<ProcessingState>.broadcast();
  final played = <String>[];

  @override
  Future<({String url, bool fromCache})> getAudioUrl(Track track,
          {String quality = 'adaptive', String? format}) async =>
      (url: 'x', fromCache: false);
  @override
  Future<void> playTrack(Track track, String url,
      {bool fromCache = false}) async {
    played.add(track.id);
  }

  @override
  Future<String?> getLyrics(Track track) async => null;
  @override
  Future<String?> getLyricsOffline(Track track) async => null;
  @override
  Stream<ProcessingState> get processingStateStream => state.stream;
  @override
  Stream<bool> get playingStream => const Stream.empty();
  @override
  Stream<Duration> get positionStream => const Stream.empty();
  @override
  Stream<Duration> get bufferedPositionStream => const Stream.empty();
  @override
  Stream<Duration> get durationStream => const Stream.empty();
  @override
  Stream<void> get onSkipNextRequested => const Stream.empty();
  @override
  Stream<void> get onSkipPreviousRequested => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation i) => Future<void>.value();
}

class _Online implements ConnectivityService {
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUpAll(() {
    dir = Directory.systemTemp.createTempSync('zyp_story');
    Hive.init(dir.path);
  });
  tearDownAll(() async {
    await Hive.close();
    dir.deleteSync(recursive: true);
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 40));

  test('story songs play to the end and go round, then the queue comes back',
      () async {
    SharedPreferences.setMockInitialValues(
        {'auto_dj_base_mode': AutoDJMode.similarSongs.name});
    final repo = _Repo();
    final router = _Router();
    final p = PlayerProvider(repo, SettingsProvider(), HybridCacheService(),
        queueManager: QueueManager(
          audioRepository: repo,
          hybridCache: HybridCacheService(),
          connectivity: _Online(),
        )..setRouter(router));
    await settle();
    p.setQueue([song('mine'), song('later')]);
    await p.playTrack(song('mine'));
    await settle();
    final recent = p.recentlyPlayed.map((t) => t.id).toList();
    router.calls = 0;

    p.beginStory();
    await p.playStoryMusic([song('a'), song('b')]);
    await settle();
    expect(p.queue.map((t) => t.id), ['a', 'b']);
    for (final next in ['b', 'a', 'b']) {
      repo.state.add(ProcessingState.completed);
      await settle();
      expect(p.currentTrack?.id, next);
    }

    await p.endStory();
    await settle();
    expect(p.queue.map((t) => t.id), ['mine', 'later']);
    expect(p.currentTrack?.id, 'mine');
    expect(p.isStoryMode, isFalse);
    expect(p.recentlyPlayed.map((t) => t.id), recent);
    expect(router.calls, 0, reason: 'the DJ never heard of it');
    expect(repo.played, ['mine', 'a', 'b', 'a', 'b', 'mine']);
  });
}

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:just_audio/just_audio.dart' show AudioPlayer, AudioSource, ProcessingState;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zyp_music/core/audio/dsp_crossfade_engine.dart';
import 'package:zyp_music/core/audio/gapless_queue_mixer.dart';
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

/// Picks the first library song it isn't told to skip.
class _Router implements AutoDjRoutingService {
  _Router(this.library);
  final List<Track> library;

  /// Holds picks back until completed, like a slow search.
  Completer<void>? wait;
  int calls = 0;

  @override
  Future<Track?> resolveNext({
    required Track current,
    AutoDJMode? baseMode,
    AutoDJMode? smartMode,
    AutoDJMode? mode,
    required Set<String> recentIds,
    List<Track> history = const <Track>[],
  }) async {
    calls++;
    await wait?.future;
    return library
        .where((t) => t.id != current.id && !recentIds.contains(t.id))
        .firstOrNull;
  }

  @override
  dynamic noSuchMethod(Invocation i) => null;
}

class _Repo implements AudioRepository {
  final position = StreamController<Duration>.broadcast();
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
  Stream<ProcessingState> get processingStateStream => const Stream.empty();
  @override
  Stream<bool> get playingStream => const Stream.empty();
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

class _Online implements ConnectivityService {
  @override
  dynamic noSuchMethod(Invocation i) => null;
}

/// A player whose liked songs have already loaded, which picking waits for.
class _Player extends PlayerProvider {
  _Player(super.repo, super.settings, super.cache, {super.queueManager});

  @override
  Future<void> get smartDjBootstrapInitialization => Future.value();
}

QueueManager manager(List<Track> library) => QueueManager(
      audioRepository: _Repo(),
      hybridCache: HybridCacheService(),
      connectivity: _Online(),
    )
      ..setRouter(_Router(library))
      ..setCurrentModes(AutoDJMode.off, AutoDJMode.smartDj)
      ..enableAutoDJ();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUpAll(() {
    dir = Directory.systemTemp.createTempSync('zyp_auto_dj');
    Hive.init(dir.path);
  });
  tearDownAll(() async {
    await Hive.close();
    dir.deleteSync(recursive: true);
  });

  group('Auto DJ does not repeat the queue', () {
    final library = [song('a'), song('b'), song('c')];

    test('songs already queued are skipped', () async {
      final m = manager(library)..queuedIds = () => ['a', 'b', 'z'];
      expect((await m.generateNextAutoDJTrack(song('z')))?.id, 'c');
    });

    test('repeats one when every song is queued, instead of stopping',
        () async {
      final m = manager(library)..queuedIds = () => ['a', 'b', 'c'];
      expect((await m.generateNextAutoDJTrack(song('c')))?.id, 'a');
    });
  });

  group('A song queued twice', () {
    final queue = [song('a'), song('b'), song('c'), song('a')];
    int at(String id, int current) =>
        PlayerProvider.queueIndexOf(queue, id, current);

    test('plays from the copy coming up', () => expect(at('a', 2), 3));
    test('stays put when it is already playing', () => expect(at('a', 0), 0));
    test('earlier songs are still found', () => expect(at('b', 2), 1));
    test('missing songs are not', () => expect(at('q', 1), -1));
  });

  group('Auto DJ mode across launches', () {
    Future<PlayerProvider> launch() async {
      final p =
          PlayerProvider(_Repo(), SettingsProvider(), HybridCacheService());
      await Future<void>.delayed(const Duration(milliseconds: 50));
      return p;
    }

    test('is remembered, and so is turning it off', () async {
      SharedPreferences.setMockInitialValues({});
      final first = await launch();
      expect(first.activeAutoDJMode, AutoDJMode.off);
      await first.setAutoDJMode(AutoDJMode.smartDj);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final second = await launch();
      expect(second.activeAutoDJMode, AutoDJMode.smartDj);
      await second.setAutoDJMode(AutoDJMode.off);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect((await launch()).activeAutoDJMode, AutoDJMode.off);
    });

    test('an unknown saved mode counts as off', () async {
      SharedPreferences.setMockInitialValues({'auto_dj_smart_mode': 'gone'});
      expect((await launch()).activeAutoDJMode, AutoDJMode.off);
    });
  });

  test('start latency is the time not spent playing', () {
    double? ms(double elapsed, double position, [double speed = 1]) =>
        DspCrossfadeEngine.startLatency(
            elapsedMs: elapsed, positionMs: position, speed: speed);
    expect(ms(600, 250), 350);
    expect(ms(600, 265, 1.06), closeTo(350, 0.1));
    expect(ms(600, 0), isNull);
    expect(ms(600, 700), isNull);
  });

  group('Smart DJ picks the next song early', () {
    late _Repo repo;
    late _Router router;
    late PlayerProvider p;

    Future<void> settle() =>
        Future<void>.delayed(const Duration(milliseconds: 30));
    Future<void> at(int seconds) async {
      repo.position.add(Duration(seconds: seconds));
      await settle();
    }

    List<String> ids() => p.queue.map((t) => t.id).toList();

    // A 140 s song (too short for a mid-song cut) playing last in the queue,
    // due to mix 5 s before its end.
    setUp(() async {
      SharedPreferences.setMockInitialValues({
        'auto_dj_smart_mode': AutoDJMode.smartDj.name,
      });
      repo = _Repo();
      router = _Router([]);
      final m = QueueManager(
        audioRepository: repo,
        hybridCache: HybridCacheService(),
        connectivity: _Online(),
      )..setRouter(router);
      p = _Player(repo, SettingsProvider(), HybridCacheService(),
          queueManager: m);
      p.setMixer(GaplessQueueMixer(
        player: AudioPlayer(),
        sourceBuilder: (t) async => AudioSource.uri(Uri.parse('x:${t.id}')),
        nextTrackResolver: (_) async => null,
        silenceResolver: (_) async => null,
        durationStream: (_) => const Stream.empty(),
      ));
      await settle();
      p.setQueue([song('now')]);
      await p.playTrack(song('now'));
      await settle();
      repo.duration.add(const Duration(seconds: 140));
      await settle();
      router
        ..library.addAll([song('a'), song('b')])
        ..calls = 0;
    });

    test('a minute before the mix, once', () async {
      await at(70);
      expect(ids(), ['now']);
      await at(76);
      await at(77);
      expect(ids(), ['now', 'a']);
      expect(router.calls, 1);
    });

    test('a removed pick is replaced by another song', () async {
      await at(76);
      p.removeFromQueue(1);
      await at(78);
      expect(ids(), ['now', 'b']);
    });

    test('a song queued while it was picking plays instead', () async {
      final wait = router.wait = Completer<void>();
      await at(76);
      p.queue.add(song('mine'));
      wait.complete();
      await settle();
      await at(80);
      expect(ids(), ['now', 'mine']);
    });

    test('a slow pick is not made twice', () async {
      final wait = router.wait = Completer<void>();
      await at(76);
      await at(126);
      wait.complete();
      await settle();
      expect(ids(), ['now', 'a']);
      expect(router.calls, 1);
    });

    test('not with Auto DJ off', () async {
      await p.setAutoDJMode(AutoDJMode.off);
      await at(76);
      expect(ids(), ['now']);
    });
  });
}

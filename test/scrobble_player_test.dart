import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zyp_music/core/services/hybrid_cache_service.dart';
import 'package:zyp_music/domain/entities/video.dart';
import 'package:zyp_music/domain/repositories/audio_repository.dart';
import 'package:zyp_music/presentation/providers/player_provider.dart';
import 'package:zyp_music/presentation/providers/settings_provider.dart';
import 'package:zyp_music/service/listenbrainz_service.dart';

class _Offline extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _NoNetwork();
}

class _NoNetwork implements HttpClient {
  @override
  dynamic noSuchMethod(Invocation i) =>
      throw const SocketException('offline');
}

class _Repo implements AudioRepository {
  final _skipNextCtrl = StreamController<void>.broadcast();
  final _skipPrevCtrl = StreamController<void>.broadcast();
  @override Stream<void> get onSkipNextRequested => _skipNextCtrl.stream;
  @override Stream<void> get onSkipPreviousRequested => _skipPrevCtrl.stream;
  final position = StreamController<Duration>.broadcast();
  final playing = StreamController<bool>.broadcast();
  final duration = StreamController<Duration>.broadcast();

  @override Future<({String url, bool fromCache})> getAudioUrl(Track track, {String quality = 'adaptive', String? format}) async => (url: '', fromCache: false);
  @override Future<void> playTrack(Track track, String audioUrl, {bool fromCache = true}) async {}
  @override Future<void> play(String url) async {}
  @override Future<void> pause() async {}
  @override Future<void> resume() async {}
  @override Future<void> stop() async {}
  @override Future<void> seek(Duration position) async {}
  @override Future<void> setPlaybackSpeed(double speed) async {}
  @override Future<Duration> getPosition() async => Duration.zero;
  @override Future<Duration> getDuration() async => Duration.zero;
  @override Future<bool> isPlaying() async => false;
  @override Stream<bool> get playingStream => playing.stream;
  @override Stream<ProcessingState> get processingStateStream => const Stream.empty();
  @override Stream<Duration> get positionStream => position.stream;
  @override Stream<Duration> get bufferedPositionStream => const Stream.empty();
  @override Stream<Duration> get durationStream => duration.stream;
  @override bool get currentTrackCompleted => false;
  @override Future<String?> getLyrics(Track track) async => null;
  @override Future<String?> getLyricsOffline(Track track) async => null;
  @override Future<String?> refreshLyrics(Track track) async => null;
  @override Future<List<Track>> getUpNexts(Track track) async => [];
  @override Future<void> preloadTrack(Track track) async {}
  @override Future<void> preloadTrackLyrics(Track track) async {}
  @override Future<AudioSource> buildAudioSource(Track track) => throw UnimplementedError();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a song heard past the threshold is queued for ListenBrainz', () async {
    HttpOverrides.global = _Offline();
    addTearDown(() => HttpOverrides.global = null);
    Hive.init(Directory.systemTemp.createTempSync('zyp_scrobble_').path);
    SharedPreferences.setMockInitialValues({'scrobbleThreshold': 50});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
            (call) async => call.method == 'read' ? 'token' : null);

    final settings = SettingsProvider();
    await settings.load();
    final repo = _Repo();
    final player = PlayerProvider(repo, settings, HybridCacheService());
    player.setQueue(
        [const Track(id: 't', title: 'Song', author: 'Artist')]);
    await player.playFromQueue(0);
    repo.duration.add(const Duration(seconds: 20));
    repo.playing.add(true);
    await pumpEventQueue();

    Future<void> hear(int from, int to) async {
      for (var s = from; s <= to; s++) {
        repo.position.add(Duration(seconds: s));
      }
      await pumpEventQueue();
    }

    await hear(0, 9);
    expect(await ListenBrainzService().waitingCount(), 0);
    await hear(10, 12);
    expect(await ListenBrainzService().waitingCount(), 1);
  });
}

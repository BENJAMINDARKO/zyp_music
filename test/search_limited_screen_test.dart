import 'package:dart_ytmusic_api/yt_music.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zyp_music/core/services/search_gate.dart';
import 'package:zyp_music/data/datasources/remote/youtube_remote_datasource.dart';
import 'package:zyp_music/domain/entities/video.dart';
import 'package:zyp_music/domain/repositories/playlist_repository.dart';
import 'package:zyp_music/presentation/providers/playlist_provider.dart';
import 'package:zyp_music/service/auth_service.dart';
import 'package:zyp_music/ui/screens/search_screen.dart';

class _SignedOut implements AuthService {
  @override
  Future<String?> getCookieHeader() async => null;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Refused implements PlaylistRepository {
  bool refused = true;

  @override
  Future<List<Track>> searchTracks(String query) async =>
      refused ? throw const SearchLimited() : const [];

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('the YouTube Music package searches through the gate', () async {
    // Set up in the background; in a test it has no internet.
    await YoutubeRemoteDataSource(authService: _SignedOut()).init();
    SearchGate.instance.refused();
    await expectLater(
        YTMusic().searchSongs('anything'), throwsA(isA<SearchLimited>()));
  });

  testWidgets('a refused search says so, and can be tried again', (tester) async {
    final repository = _Refused();
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => PlaylistProvider(repository),
      child: const MaterialApp(home: SearchScreen(initialQuery: 'young thug')),
    ));
    await tester.pump();
    await tester.pump();
    expect(find.text('YouTube is limiting searches. Try again shortly.'), findsOneWidget);
    expect(find.textContaining('No tracks found'), findsNothing);

    repository.refused = false;
    await tester.tap(find.text('Try again'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('limiting searches'), findsNothing);
    expect(find.textContaining('No tracks found'), findsOneWidget);
  });
}

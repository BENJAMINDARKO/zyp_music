import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/data/datasources/remote/charts_remote_datasource.dart';
import 'package:zyp_music/data/datasources/remote/youtube_remote_datasource.dart';
import 'package:zyp_music/data/repositories/charts_repository_impl.dart';
import 'package:zyp_music/domain/entities/album.dart';
import 'package:zyp_music/domain/entities/video.dart';
import 'package:zyp_music/presentation/providers/charts_provider.dart';

class _YouTube implements YoutubeRemoteDataSource {
  bool up = false;
  int asked = 0;

  @override
  Future<List<Album>> searchAlbums(String query) async {
    asked++;
    if (!up) throw Exception('timed out');
    return [Album(id: 'a', title: 'Album', artistName: query)];
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Remote implements ChartsRemoteDataSource {
  @override
  final YoutubeRemoteDataSource youtubeDataSource;
  _Remote(this.youtubeDataSource);

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Charts implements ChartsRepositoryImpl {
  @override
  final ChartsRemoteDataSource remoteDataSource;
  _Charts(this.remoteDataSource);

  @override
  Future<List<Album>> albumsOf(String artist) =>
      remoteDataSource.youtubeDataSource.searchAlbums(artist);

  @override
  Future<List<Track>> regionChart(String region, {bool forceRefresh = false}) async => [];

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  testWidgets('albums are looked for again when no search got through', (tester) async {
    final youTube = _YouTube();
    final charts = ChartsProvider(_Charts(_Remote(youTube)))
      ..setTaste(artists: () async => ['Bisa Kdei'], order: (songs) async => songs);
    await tester.pump(const Duration(milliseconds: 1));
    expect(youTube.asked, 1);
    expect(charts.featuredAlbums, isEmpty);

    youTube.up = true;
    await tester.pump(const Duration(seconds: 5));
    await tester.pump();
    expect(charts.featuredAlbums.single.artistName, 'Bisa Kdei');

    await tester.pump(const Duration(hours: 1));
    expect(youTube.asked, 2, reason: 'it has its answer');
    charts.dispose();
  });

  testWidgets('popular albums come in between those by their artists', (tester) async {
    final youTube = _YouTube()..up = true;
    final charts = ChartsProvider(_Charts(_Remote(youTube)))
      ..setTaste(
        artists: () async => ['Bisa Kdei'],
        order: (songs) async => songs,
        albums: () async => const [
          Album(id: 'a', title: 'Album', artistName: 'Bisa Kdei'),
          Album(id: 'b', title: 'Popular', artistName: 'O\'Kenneth'),
        ],
      );
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump();
    expect(charts.featuredAlbums.map((a) => a.id), ['a', 'b']);
    charts.dispose();
  });
}

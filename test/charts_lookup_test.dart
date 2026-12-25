import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zyp_music/core/services/song_lists.dart';
import 'package:zyp_music/data/datasources/remote/charts_remote_datasource.dart';
import 'package:zyp_music/data/datasources/remote/youtube_remote_datasource.dart';
import 'package:zyp_music/data/models/video_model.dart';
import 'package:zyp_music/data/repositories/charts_repository_impl.dart';
import 'package:zyp_music/domain/entities/album.dart';
import 'package:zyp_music/domain/entities/video.dart';
import 'package:zyp_music/presentation/providers/charts_provider.dart';

class _YouTube implements YoutubeRemoteDataSource {
  bool up = true;
  final asked = <String>[];

  @override
  Future<List<TrackModel>> searchTracks(String query) async {
    asked.add(query);
    if (!up) throw Exception('403');
    if (query.startsWith('Gone')) return const [];
    final [title, artist] = query.split(' ');
    return [TrackModel(id: 'yt-$title', title: title, author: artist)];
  }

  @override
  Future<List<Album>> searchAlbums(String query) async {
    albumSearches++;
    return [Album(id: query, title: 'Album', artistName: query)];
  }

  int albumSearches = 0;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

String _page(List<Map<String, Object?>> songs) =>
    '<html><body><script id="serialized-server-data" type="application/json">${jsonEncode({
      'data': [
        {
          'data': {
            'sections': [
              {'items': []},
              {'items': songs},
            ],
          },
        },
      ],
    })}</script></body></html>';

void main() {
  late _YouTube youTube;
  late Directory dir;
  var songs = 100;

  setUp(() {
    songs = 100;
    youTube = _YouTube();
    dir = Directory.systemTemp.createTempSync('charts');
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() => dir.deleteSync(recursive: true));

  SongLists lists() => SongLists(youTube,
      isAfrican: (_) async => true, file: () async => File('${dir.path}/l.json'));

  ChartsRepositoryImpl repository() => ChartsRepositoryImpl(
        remoteDataSource: ChartsRemoteDataSource(
          youtubeDataSource: youTube,
          client: MockClient((_) async => http.Response.bytes(
              utf8.encode(_page([
                for (var i = 0; i < songs; i++)
                  {'title': 'Song$i', 'artistName': 'Beyoncé', 'duration': 180000},
              ])),
              200,
              headers: {'content-type': 'text/html'})),
        ),
      )..songLists = lists();

  Future<ChartsProvider> open(ChartsRepositoryImpl r) async {
    final charts = ChartsProvider(r);
    while (charts.isLoadingRegion || charts.isLoadingAlbums || charts.regionTopArtists.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return charts;
  }

  test('only the start of a chart is looked up, then more on scrolling', () async {
    final charts = await open(repository());
    expect(youTube.asked, hasLength(6));
    expect(charts.regionTopSongs.first.id, 'yt-Song0');
    expect(charts.regionTopSongs.first.author, 'Beyoncé');
    expect(charts.regionTopArtists, ['Beyoncé']);
    await charts.showMoreOfChart();
    expect(charts.regionTopSongs, hasLength(12));
    expect(youTube.asked, hasLength(12), reason: 'the first are known');
    charts.dispose();
  });

  test('songs found are remembered after the app is closed', () async {
    final first = repository();
    (await open(first)).dispose();
    await first.songLists!.save();
    youTube.asked.clear();
    final charts = await open(repository());
    expect(charts.regionTopSongs, hasLength(6));
    expect(youTube.asked, isEmpty);
    charts.dispose();
  });

  test('a block leaves the chart to finish later, without asking on each redraw', () async {
    final charts = await open(repository());
    youTube
      ..up = false
      ..asked.clear();
    await charts.showMoreOfChart();
    expect(youTube.asked, hasLength(6));
    for (var i = 0; i < 20; i++) {
      await charts.showMoreOfChart();
    }
    expect(youTube.asked, hasLength(6));
    expect(charts.regionTopSongs, hasLength(6), reason: 'what was there stays');
    charts.dispose();
  });

  test('albums are looked for once a day, however often the app is opened', () async {
    for (var i = 0; i < 3; i++) {
      final charts = await open(repository());
      expect(charts.featuredAlbums.single.artistName, 'Beyoncé');
      charts.dispose();
    }
    expect(youTube.albumSearches, 1);
  });

  test('a song that is not there is asked for once a week', () async {
    const gone = Track(id: '', title: 'Gone', author: 'Nobody');
    final l = lists();
    expect(await l.match(gone), isNull);
    expect(l.isMatched(gone), isTrue);
    await l.match(gone);
    expect(youTube.asked, hasLength(1));
    await l.save();
    final file = File('${dir.path}/l.json');
    final json = jsonDecode(file.readAsStringSync()) as Map;
    final misses = json['misses'] as Map;
    misses[misses.keys.single] = DateTime.now()
        .subtract(const Duration(days: 8))
        .millisecondsSinceEpoch;
    file.writeAsStringSync(jsonEncode(json));
    await lists().match(gone);
    expect(youTube.asked, hasLength(2));
  });
}

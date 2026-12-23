import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zyp_music/core/services/artist_homes.dart';
import 'package:zyp_music/core/services/artist_learner.dart';

http.Response _ok(Object body) => http.Response.bytes(
    utf8.encode(jsonEncode(body)), 200,
    headers: {'content-type': 'application/json; charset=utf-8'});

Map<String, dynamic> _play(String artist, String title) =>
    {'artist_name': artist, 'title': title};

void main() {
  late SharedPreferences prefs;
  late Map<String, String> sure, likely;
  late List<Uri> asked;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    sure = {};
    likely = {};
    asked = [];
  });

  ArtistHomes homes(http.Response Function(http.Request) answer,
      {String? Function(String)? known}) {
    final client = MockClient((r) async {
      asked.add(r.url);
      return answer(r);
    });
    return ArtistHomes(
      prefs: prefs,
      lookup: ArtistLookup(client: client, gap: Duration.zero),
      client: client,
      gap: Duration.zero,
      known: known ?? (_) => null,
      use: ({required sure, required likely}) {},
    );
  }

  void read(ArtistHomes h) {
    final o = jsonDecode(prefs.getString('artist_homes') ?? '{}') as Map;
    sure = Map<String, String>.from(o['sure'] as Map? ?? {});
    likely = Map<String, String>.from(o['likely'] as Map? ?? {});
  }

  /// Services that know Lasmid by the song, and nothing else.
  http.Response world(http.Request r) {
    final u = r.url;
    if (u.host == 'api.deezer.com' && u.path == '/search') {
      return _ok({
        'data': [
          if (u.queryParameters['q']!.startsWith('Lasmid'))
            {'title': 'Friday Night', 'artist': {'id': 7, 'name': 'Lasmid'}},
          if (u.queryParameters['q']!.startsWith('Nobody'))
            {'title': 'Another Song', 'artist': {'id': 8, 'name': 'Nobody'}},
        ]
      });
    }
    if (u.path == '/ws/2/url') {
      return _ok({
        'resource': 'https://www.deezer.com/artist/7',
        'relations': [
          {'artist': {'name': 'Lasmid', 'country': 'GH'}}
        ]
      });
    }
    if (u.host == 'query.wikidata.org') {
      return _ok({'results': {'bindings': []}});
    }
    return _ok({'artists': [], 'data': []});
  }

  test('an artist is found by their song, then by their id, and remembered', () async {
    final h = homes(world);
    await h.learn(ArtistHomes.questionsFrom([_play('Lasmid', 'Friday Night (Official Video)')]));
    read(h);
    expect(sure, {'lasmid': 'GH'});
    expect(h.found.value, 1);
    expect(h.left.value, 0);

    asked.clear();
    final again = homes(world)..start();
    await again.learn(ArtistHomes.questionsFrom([_play('Lasmid', 'Friday Night')]));
    expect(asked, isEmpty);
  });

  test('a namesake with other songs is not taken, and not asked about again', () async {
    final h = homes(world);
    final q = ArtistHomes.questionsFrom([_play('Nobody', 'My Song')]);
    await h.learn(q);
    read(h);
    expect(sure, isEmpty);
    expect(likely, isEmpty);
    asked.clear();
    await h.learn(q);
    expect(asked, isEmpty);
  });

  test('a service that is down means ask again, not unknown', () async {
    var down = true;
    final h = homes((r) => down ? http.Response('', 503) : world(r));
    final q = ArtistHomes.questionsFrom([_play('Lasmid', 'Friday Night')]);
    await h.learn(q);
    read(h);
    expect(sure, isEmpty);
    down = false;
    await h.learn(q);
    read(h);
    expect(sure, {'lasmid': 'GH'});
  });

  test('the most played come first, without the unknown', () {
    final q = ArtistHomes.questionsFrom([
      _play('A', 'x'),
      _play('B', 'y'),
      _play('B', 'z'),
      _play('B', 'z'),
      _play('Unknown', 'n'),
    ]);
    expect(q.map((e) => e.name), ['B', 'A']);
    expect(q.first.titles, ['z', 'y']);
  });

  test('a shared name counts only when all who have it are from one country', () {
    String body(List<String?> countries) => jsonEncode({
          'artists': [for (final c in countries) {'name': 'The Tempos', 'country': c}]
        });
    expect(ArtistHomes.parseNames(body(['GH']), ['The Tempos']), {'the tempos': 'GH'});
    expect(ArtistHomes.parseNames(body(['GH', 'US']), ['The Tempos']), isEmpty);
    expect(ArtistHomes.parseNames(body(['US', null]), ['The Tempos']), isEmpty);
    // MusicBrainz's "Europe" and "Worldwide" are not countries.
    expect(ArtistHomes.parseNames(body(['XE']), ['The Tempos']), isEmpty);
  });

  test('two citizenships are settled by birth, or not at all', () {
    Map<String, String> of(String citizen, String born) =>
        ArtistHomes.parseWikidata(jsonEncode({
          'results': {
            'bindings': [
              {'id': {'value': '1'}, 'citizen': {'value': citizen}, 'born': {'value': born}}
            ]
          }
        }));
    expect(of('GB,GH', 'GH'), {'1': 'GH'});
    expect(of('GB,GH', 'FR'), isEmpty);
    expect(of('', 'NG'), {'1': 'NG'});
  });

  test('similar artists count only when nearly all agree', () {
    expect(ArtistHomes.homeOfMost(['GH', 'GH', 'GH', 'GH']), isNull);
    expect(ArtistHomes.homeOfMost(['GH', 'GH', 'GH', 'GH', 'GH']), 'GH');
    expect(ArtistHomes.homeOfMost(['GH', 'GH', 'GH', 'GH', 'NG']), isNull);
  });
}

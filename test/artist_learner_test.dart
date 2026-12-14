import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zyp_music/core/services/artist_learner.dart';
import 'package:zyp_music/core/services/genre_feedback_service.dart';
import 'package:zyp_music/core/utils/normalise.dart';

/// Answers from a fixed table instead of the network.
class _FakeLookup extends ArtistLookup {
  final Map<String, ArtistFind> answers;
  final List<String> asked = [];
  _FakeLookup(this.answers);

  @override
  Future<ArtistFind> find(List<String> names, {String? title, String? nearby}) async {
    asked.add(names.join('|'));
    return answers[names.last] ?? const ArtistFind(null, []);
  }
}

const _offline = ArtistFind(null, [], complete: false);

void main() {
  group('Wikidata', () {
    String rows(List<Map<String, String>> r) => jsonEncode({
      'results': {
        'bindings': [
          for (final row in r)
            {
              for (final e in row.entries) e.key: {'value': e.value},
            },
        ],
      },
    });

    test('takes the row with the most genres, not a namesake', () {
      final f = ArtistLookup.parseWikidata(
        rows([
          {'item': 'Q1', 'iso': 'US', 'genres': 'pop'},
          {'item': 'Q2', 'iso': 'gh', 'genres': 'highlife|afrobeats|hiplife'},
        ]),
        'X',
      )!;
      expect(f.country, 'GH');
      expect(f.genres.keys, ['highlife', 'afrobeats', 'hiplife']);
    });

    test('a country alone is still a find', () {
      final f = ArtistLookup.parseWikidata(
        rows([
          {'item': 'Q1', 'iso': 'NG'},
        ]),
        'X',
      )!;
      expect(f.country, 'NG');
      expect(f.genres, isEmpty);
    });

    test('no country and no genres is not found', () {
      expect(
        ArtistLookup.parseWikidata(
          rows([
            {'item': 'Q1'},
          ]),
          'X',
        ),
        isNull,
      );
      expect(ArtistLookup.parseWikidata(rows([]), 'X'), isNull);
    });
  });

  group('MusicBrainz', () {
    String artists(List<Map<String, Object?>> a) => jsonEncode({'artists': a});

    test('keeps the artists of that name, by any spelling or alias', () {
      final got = ArtistLookup.parseMusicBrainz(
        artists([
          {
            'name': 'G\u2010Unit',
            'country': 'us',
            'tags': [
              {'name': 'hip hop', 'count': 8},
              {'name': 'rap', 'count': 4},
              {'name': 'voted down', 'count': 0},
            ],
          },
          {
            'name': 'Gorilla Unit',
            'aliases': [
              {'name': 'G Unit'},
            ],
          },
          {'name': 'G-Unit Radio', 'country': 'US'},
        ]),
        ['G-Unit'],
      );
      expect(got.length, 2);
      expect(got.first.country, 'US');
      expect(got.first.genres, {'hip hop': 1.0, 'rap': 0.5});
    });

    test('is asked again when busy, and gives up as a failure', () async {
      var calls = 0;
      ArtistLookup lookup(int busy) => ArtistLookup(
        gap: Duration.zero,
        client: MockClient((_) async {
          calls++;
          return calls <= busy
              ? http.Response('busy', 503)
              : http.Response(
                  artists([
                    {'name': 'KiDi', 'country': 'GH'},
                  ]),
                  200,
                );
        }),
      );
      expect((await lookup(2).musicBrainz(['KiDi'])).single.country, 'GH');
      expect(calls, 3);
      calls = 0;
      await expectLater(lookup(99).musicBrainz(['KiDi']), throwsException);
    });
  });

  group('Weighing the sources', () {
    const list = <String, ({String? country, List<String> genres})>{
      'Wizkid': (country: 'NG', genres: ['Afrobeats']),
      'Davido': (country: 'NG', genres: ['Afrobeats']),
      'Asake': (country: 'NG', genres: ['Afrobeats', 'Amapiano']),
      'Rema': (country: 'NG', genres: ['Afrobeats', 'Trap']),
      'Feid': (country: 'CO', genres: ['Reggaeton']),
      'Anuel AA': (country: 'PR', genres: ['Reggaeton', 'Trap']),
      'Ozuna': (country: 'PR', genres: ['Reggaeton']),
    };
    const names = {
      'afrobeats': 'Afrobeats', 'reggaeton': 'Reggaeton', 'latin pop': 'Latin Pop',
      'folk': 'Folk', 'highlife': 'Highlife', 'hiplife': 'Hiplife',
    };
    final lookup = ArtistLookup(
        curated: (n) => list[n], genreOf: (g) => names[g.toLowerCase()] ?? '');
    Similar like(List<String> s, {bool bySong = false}) =>
        (name: 'Fido', similar: s, bySong: bySong);
    const nigerians = ['Wizkid', 'Davido', 'Asake', 'Rema'];
    const latins = ['Feid', 'Anuel AA', 'Ozuna'];
    const latin = SourceArtist('Fido', 'PR', {'reggaeton': 1, 'latin pop': 1});
    const afro = SourceArtist('Fido', null, {'Afrobeats': 1}, bySong: true);

    test('one source alone is not believed', () {
      expect(lookup.weigh(['Fido'], musicBrainz: const [latin]).genres, isEmpty);
      expect(lookup.weigh(['Fido'], similar: like(nigerians)).genres, isEmpty);
      expect(lookup.weigh(['Fido'], apple: afro).genres, isEmpty);
    });

    test('except several similar artists, when found by the song', () {
      final f = lookup.weigh(['Fido'], similar: like(nigerians, bySong: true));
      expect([f.genres, f.country, f.agreed], [['Afrobeats'], 'NG', false]);
      expect(lookup.weigh(['Fido'], similar: like(['Wizkid', 'Davido'], bySong: true)).genres,
          isEmpty, reason: 'two are too few');
    });

    test('two that agree are, down to the family of the genre', () {
      final f = lookup.weigh(
        ['Act'],
        musicBrainz: const [SourceArtist('Act', 'GH', {'hiplife': 1, 'folk': 1, 'seen live': 1})],
        apple: const SourceArtist('Act', null, {'Highlife': 1}),
      );
      expect(f.genres.toSet(), {'Hiplife', 'Highlife'}, reason: 'only one says Folk');
      expect((f.country, f.source), ('GH', 'musicbrainz+apple'));
    });

    test('what the song leads to beats namesakes, however many agree on them', () {
      // Fido: MusicBrainz, Wikidata and Deezer's search know the reggaeton
      // singer; the song playing is by the Nigerian.
      final f = lookup.weigh(
        ['Fido'],
        musicBrainz: const [latin, SourceArtist('Fido', 'NG', {})],
        wikidata: latin,
        deezer: like(latins),
        similar: like(nigerians, bySong: true),
        apple: afro,
      );
      expect([f.genres, f.country], [['Afrobeats'], 'NG']);
      expect(f.source, 'youtube+apple');
    });

    test('contradicting answers leave the artist without a genre', () {
      final f = lookup.weigh(
        ['Fido'],
        musicBrainz: const [latin],
        wikidata: latin,
        apple: afro,
      );
      expect([f.genres, f.source], [isEmpty, null]);
      expect(f.country, isNull);
    });

    test('nearby songs choose between namesakes, and nothing more', () {
      const both = [
        SourceArtist('Fido', 'PR', {'reggaeton': 1}),
        SourceArtist('Fido', 'NG', {'afrobeats': 1}),
      ];
      expect(lookup.weigh(['Fido'], musicBrainz: both).country, 'PR');
      final f = lookup.weigh(['Fido'], musicBrainz: both, nearby: 'NG');
      expect([f.country, f.genres], ['NG', isEmpty]);
      expect(lookup.weigh(['Fido'], nearby: 'NG').country, isNull);
    });

    test('the whole name wins over its first half', () {
      final f = lookup.weigh(
        ['Hall & Oates', 'Hall'],
        musicBrainz: const [
          SourceArtist('Hall', 'GB', {'folk': 1}),
          SourceArtist('Hall & Oates', 'US', {'highlife': 1}),
        ],
      );
      expect((f.name, f.country), ('Hall & Oates', 'US'));
    });

    test('a source that cannot be reached makes "nothing" incomplete', () async {
      final down = ArtistLookup(
        gap: Duration.zero,
        client: MockClient((_) async => http.Response('', 503)),
      );
      final f = await down.find(['X']);
      expect(f.genres, isEmpty);
      expect(f.complete, isFalse);
    });
  });

  test('a song is the same whatever the upload adds to its title', () {
    expect(ArtistLookup.songTitle('Lasmid - Friday Night (Official Video)', ['Lasmid']), 'Friday Night');
    expect(ArtistLookup.songTitle('Goodsin feat. Reekado Banks', ['Olivetheboy']), 'Goodsin');
    expect(ArtistLookup.songTitle('Sin - City', ['Olivetheboy']), 'Sin - City');
    expect(ArtistLookup.sameSong('Goodsin', 'Olivetheboy', 'GoodSin (Remix)', 'Olivetheboy & Oxlade'), isTrue);
    expect(ArtistLookup.sameSong('Goodsin', 'Olivetheboy', 'Goodsin', 'Someone Else'), isFalse);
    expect(ArtistLookup.sameSong('', 'Olivetheboy', '', 'Olivetheboy'), isFalse);
  });

  group('Apple and Deezer', () {
    const names = {
      'hip-hop': 'Hip-Hop', 'highlife': 'Highlife', 'gospel': 'Gospel',
      'afrobeats': 'Afrobeats', 'pop': 'Pop', 'latin pop': 'Latin Pop',
    };
    const list = ['Wizkid', 'Davido', 'Asake', 'Rema'];
    List<Map> songs(Map<(String, int, String), int> of) => [
          for (final e in of.entries)
            for (var i = 0; i < e.value; i++)
              {
                'artistName': e.key.$1, 'artistId': e.key.$2,
                'primaryGenreName': e.key.$3, 'trackName': 'Song $i',
              },
        ];
    final lookup = ArtistLookup(genreOf: (g) => names[g.toLowerCase()] ?? '');
    List<String>? genres(Map<(String, int, String), int> of, String name) =>
        lookup.parseApple(songs(of), name)?.genres.keys.toList();

    test('counts what an artist\'s songs are filed under', () {
      expect(genres({('Kweku Smoke', 1, 'Hip-Hop/Rap'): 33}, 'Kweku Smoke'), ['Hip-Hop']);
      expect(
        genres({
          ('Nacee', 1, 'Afrobeats'): 25,
          ('Nacee', 1, 'Christian'): 15,
          ('Nacee', 1, 'African'): 3,
        }, 'Nacee'),
        ['Afrobeats', 'Gospel'],
      );
    });

    test('says nothing when the songs are vague, few or by namesakes', () {
      expect(genres({('A', 1, 'Worldwide'): 20, ('A', 1, 'Pop'): 9}, 'A'), isNull);
      expect(genres({('A', 1, 'Pop'): 2}, 'A'), isNull);
      expect(genres({('A', 1, 'Pop'): 5, ('A', 2, 'Highlife'): 5}, 'A'), isNull);
      expect(genres({('A & B', 1, 'Pop'): 9}, 'A'), isNull);
    });

    test('lists an artist\'s songs with everyone on them, not a namesake\'s', () async {
      final l = ArtistLookup(
        client: MockClient((r) async => http.Response(
            jsonEncode({
              'results': [
                {'artistName': 'Fido', 'artistId': 1, 'trackName': 'Other (feat. Bad Bunny)'},
                {'artistName': 'Fido', 'artistId': 2, 'trackName': 'Joy Is Coming'},
                {'artistName': 'Fido & Rema', 'artistId': 2, 'trackName': 'Awolowo'},
              ],
            }),
            200)),
      );
      final songs = await l.songsBy('fido', title: 'joy is coming');
      expect([for (final s in songs) s.artist], ['Fido', 'Fido & Rema']);
      expect(await l.songsBy('fido'), isEmpty, reason: 'two share the name');
    });

    ArtistLookup over(List<Uri> asked, {int status = 200}) => ArtistLookup(
      gap: Duration.zero,
      genreOf: (g) => names[g.toLowerCase()] ?? '',
      curated: (n) => list.contains(n) ? (country: 'NG', genres: ['Afrobeats']) : null,
      client: MockClient((r) async {
        asked.add(r.url);
        Map results(List<Map> l) => {'results': l};
        final body = switch ((r.url.host, r.url.path)) {
          ('itunes.apple.com', '/lookup') => results(songs({('Fido', 2, 'Afrobeats'): 5})),
          ('itunes.apple.com', _) => results([
              {'artistName': 'Fido', 'artistId': 1, 'trackName': 'Other', 'primaryGenreName': 'Latin Pop'},
              {'artistName': 'Fido', 'artistId': 2, 'trackName': 'Joy Is Coming', 'primaryGenreName': 'African'},
            ]),
          ('api.deezer.com', '/search') => {
              'data': [
                {'title': 'Joy', 'artist': {'id': 8, 'name': 'Dido'}},
                {'title': 'Joy is Coming', 'artist': {'id': 9, 'name': 'Fido'}},
              ],
            },
          ('api.deezer.com', '/search/artist') => {
              'data': [
                {'id': 7, 'name': 'Dido'},
                {'id': 8, 'name': 'Fido'},
                {'id': 9, 'name': 'Fido'},
              ],
            },
          ('api.deezer.com', '/artist/9/related') => {
              'data': [for (final n in list) {'name': n}],
            },
          _ => <String, Object>{},
        };
        return http.Response(jsonEncode(body), status);
      }),
    );

    test('both find the artist by the song, not only the name', () async {
      final f = await over([]).find(['Fido'], title: 'Fido - Joy Is Coming (Official Video)');
      expect([f.genres, f.country, f.source], [['Afrobeats'], 'NG', 'deezer+apple']);
    });

    test('a name several artists have is no answer without the song', () async {
      expect(await over([]).deezer(['Fido']), isNull);
      expect(await over([]).apple(['Fido']), isNull);
    });

    test('only the name and the title are sent', () async {
      final asked = <Uri>[];
      await over(asked).find(['Fido'], title: 'Joy Is Coming', nearby: 'GH');
      final sent = {for (final u in asked) ...u.queryParameters.keys};
      expect(sent, {'query', 'fmt', 'limit', 'format', 'q', 'term', 'entity', 'country', 'id'});
      expect(asked.where((u) => u.host == 'itunes.apple.com').first.queryParameters,
          {'term': 'Fido Joy Is Coming', 'limit': '10', 'entity': 'song', 'country': 'GH'});
    });

    test('too many questions is "not yet", never "unknown"', () async {
      final f = await over([], status: 403).find(['Fido'], title: 'Joy Is Coming');
      expect([f.genres, f.complete], [isEmpty, false]);
    });
  });

  group('Suggestions', () {
    test('a suggestion holds the artist and nothing about the listener', () {
      expect(
        GenreFeedbackService.artistRow(
            artistName: 'Act', genres: const ['Highlife'], country: 'GH'),
        {
          'target_type': 'artist',
          'artist_name': 'Act',
          'suggested_genres': ['Highlife'],
          'suggested_country': 'GH',
          'track_id': null,
          'title': null,
        },
      );
    });

    late SharedPreferences prefs;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    test('an artist with no genres is never queued or sent', () async {
      var sent = 0;
      final outbox = SuggestionOutbox(
        prefs,
        post: (_) async {
          sent++;
          return 201;
        },
      );
      expect(await outbox.add(const LearnedArtist('Someone', 'GH', [])), isFalse);
      await outbox.flush();
      expect(outbox.pending, 0);
      expect(sent, 0);
    });

    test('kept for retry only when unreachable or the server failed', () async {
      expect(SuggestionOutbox.keepForRetry(null), isTrue);
      expect(SuggestionOutbox.keepForRetry(500), isTrue);
      expect(SuggestionOutbox.keepForRetry(503), isTrue);
      expect(SuggestionOutbox.keepForRetry(201), isFalse);
      expect(SuggestionOutbox.keepForRetry(400), isFalse);
      expect(SuggestionOutbox.keepForRetry(409), isFalse);

      final answers = {'A': null, 'B': 503, 'C': 400, 'D': 201, 'E': -1};
      final outbox = SuggestionOutbox(
        prefs,
        post: (row) async {
          final a = answers[row['artist_name']];
          if (a == -1) throw Exception('offline');
          return a;
        },
      );
      for (final n in answers.keys) {
        await outbox.add(LearnedArtist(n, null, const ['Afrobeats']));
      }
      await outbox.flush();
      final left = (jsonDecode(prefs.getString('artist_suggestions_pending')!) as List)
          .map((r) => r['artist_name'])
          .toList();
      expect(left, ['A', 'B', 'E']);
    });

    test('the row matches what GenreFeedbackService sends', () async {
      Map<String, dynamic>? row;
      final outbox = SuggestionOutbox(
        prefs,
        post: (r) async {
          row = r;
          return 201;
        },
      );
      await outbox.add(const LearnedArtist('KiDi', 'GH', ['Highlife']));
      await outbox.flush();
      expect(row, {
        'target_type': 'artist',
        'artist_name': 'KiDi',
        'suggested_genres': ['Highlife'],
        'suggested_country': 'GH',
        'track_id': null,
        'title': null,
      });
    });
  });

  group('Learner', () {
    late SharedPreferences prefs;
    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
    });

    ArtistLearner build(
      _FakeLookup lookup,
      Map<String, LearnedArtist> matrix,
      List<Map<String, dynamic>> sent, {
      List<Duration> retryAfter = const [],
    }) {
      final builtIn = {...matrix.keys};
      return ArtistLearner(
        prefs: prefs,
        retryAfter: retryAfter,
        matrixKnows: builtIn.contains,
        mergeIntoMatrix: (all) {
          for (final a in all) {
            matrix.putIfAbsent(artistKey(a.name), () => a);
          }
        },
        normalizeGenre: (g) => ArtistLearner.normalizeGenreWith(
          g,
          table: (t) => {'afro beats': 'Afrobeats', 'highlife music': 'Highlife'}[t.toLowerCase()],
          knownGenres: const ['Hip-Hop', 'Highlife', 'Afrobeats'],
        ),
        lookup: lookup,
        outbox: SuggestionOutbox(
          prefs,
          post: (r) async {
            sent.add(r);
            return 201;
          },
        ),
      );
    }

    test('learns, normalises, merges, saves and suggests', () async {
      final matrix = <String, LearnedArtist>{};
      final sent = <Map<String, dynamic>>[];
      final lookup = _FakeLookup({
        'New Act': const ArtistFind('GH', [
          'afro beats',
          'Afrobeats',
          'hip-hop',
          'highlife music',
          'street pop',
        ]),
      });
      final learner = build(lookup, matrix, sent);
      LearnedArtist? a;
      learner.onLearned = (x) => a = x;
      expect(await learner.lookUp('New Act'), ArtistAnswer.known);
      expect(a!.genres, [
        'Afrobeats',
        'Hip-Hop',
        'Highlife',
      ], reason: '"street pop" is not a genre here');
      expect(matrix['new act']?.country, 'GH');
      expect(jsonDecode(prefs.getString('learned_artists')!)['new act']['g'], a!.genres);
      await Future<void>.delayed(Duration.zero);
      await learner.outbox.flush();
      expect(sent.single['artist_name'], 'New Act');
    });

    test('only when every source answered is an artist unknown', () async {
      final lookup = _FakeLookup({'Gone': _offline, 'Quiet One': const ArtistFind('NG', [])});
      final learner = build(lookup, {}, []);
      expect(await learner.lookUp('Quiet One'), ArtistAnswer.unknown);
      expect(await learner.lookUp('Gone'), ArtistAnswer.failed);
      expect(await learner.lookUp('Quiet One'), ArtistAnswer.unknown);
      expect(lookup.asked, ['Quiet One', 'Gone'], reason: 'an answer is not asked for twice');
      await learner.lookUp('Gone');
      expect(lookup.asked.length, 3, reason: 'a failure is');
    });

    test('a failed lookup is tried again by itself', () async {
      final answers = {'Act': _offline};
      final learner = build(
        _FakeLookup(answers),
        {},
        [],
        retryAfter: const [Duration(milliseconds: 10)],
      );
      LearnedArtist? got;
      learner.onLearned = (a) => got = a;
      expect(await learner.lookUp('Act'), ArtistAnswer.failed);
      answers['Act'] = const ArtistFind('GH', ['Highlife']);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(got?.genres, ['Highlife']);
    });

    test('known artists, repeats, Topic channels and Various Artists are not looked up', () async {
      final lookup = _FakeLookup({});
      final learner = build(lookup, {
        'kidi': const LearnedArtist('KiDi', 'GH', ['Highlife']),
      }, []);
      expect(await learner.lookUp('KiDi feat. Kuami Eugene'), ArtistAnswer.known);
      expect(await learner.lookUp('Various Artists'), ArtistAnswer.failed);
      expect(await learner.lookUp(''), ArtistAnswer.failed);
      await Future.wait([learner.lookUp('Stranger - Topic'), learner.lookUp('Stranger')]);
      expect(lookup.asked, ['Stranger']);
    });

    test('a saved artist without a genre is looked up again', () async {
      await prefs.setString(
        'learned_artists',
        jsonEncode({
          'rich gang': {
            'n': 'Rich Gang',
            'c': 'US',
            'g': ['Seen Live'],
          },
        }),
      );
      final learner = build(
        _FakeLookup({
          'Rich Gang': const ArtistFind('US', ['hip-hop'], source: 'x'),
        }),
        {},
        [],
      )..start();
      LearnedArtist? got;
      learner.onLearned = (a) => got = a;
      expect(await learner.lookUp('Rich Gang'), ArtistAnswer.known);
      expect(got?.genres, ['Hip-Hop']);
    });

    test('one learned from a single source is checked again, and may be taken back', () async {
      Future<(LearnedArtist?, List<Map<String, dynamic>>)> again(ArtistFind now) async {
        await prefs.setString('learned_artists',
            '{"act":{"n":"Act","c":"PR","g":["Highlife"],"s":"musicbrainz","p":0.6}}');
        final matrix = <String, LearnedArtist>{};
        final sent = <Map<String, dynamic>>[];
        final learner = ArtistLearner(
          prefs: prefs,
          retryAfter: const [],
          matrixKnows: (_) => false,
          mergeIntoMatrix: (all) => matrix.addAll({for (final a in all) artistKey(a.name): a}),
          normalizeGenre: (g) => g,
          lookup: _FakeLookup({'Act': now}),
          outbox: SuggestionOutbox(prefs, post: (r) async {
            sent.add(r);
            return 201;
          }),
        )..start();
        await learner.lookUp('Act');
        await learner.outbox.flush();
        final left = jsonDecode(prefs.getString('learned_artists')!) as Map;
        expect(left.containsKey('act'), matrix['act']!.genres.isNotEmpty);
        return (matrix['act'], sent);
      }

      final (right, sent) = await again(const ArtistFind('PR', ['Highlife'], source: 'x+y'));
      expect([right!.checked, sent], [true, isEmpty], reason: 'it was suggested before');
      expect((await again(const ArtistFind('NG', ['Afrobeats'], source: 'x+y'))).$2, hasLength(1));
      expect((await again(const ArtistFind('NG', ['Afrobeats'], source: 'x', agreed: false))).$2,
          isEmpty, reason: 'only what two sources say is suggested');
      expect((await again(const ArtistFind(null, []))).$1!.genres, isEmpty);
      expect((await again(_offline)).$1!.genres, ['Highlife'], reason: 'nobody could be asked');
    });

    test('an answer given when the app still asked is kept, not looked up again', () async {
      final sent = <Map<String, dynamic>>[];
      final lookup = _FakeLookup({
        'Act': const ArtistFind('US', ['hip-hop']),
      });
      await prefs.setString('learned_artists',
          '{"act":{"n":"Act","c":"GH","g":["Highlife"],"s":"user","p":1}}');
      final matrix = <String, LearnedArtist>{};
      final again = build(lookup, matrix, sent)..start();
      expect(await again.lookUp('Act'), ArtistAnswer.known);
      expect(lookup.asked, isEmpty);
      expect(matrix['act']!.genres, ['Highlife']);
    });

    test('learned artists come back on the next start, under the synced matrix', () async {
      final sent = <Map<String, dynamic>>[];
      await build(
        _FakeLookup({
          'Act': const ArtistFind('GH', ['Highlife']),
        }),
        {},
        sent,
      ).lookUp('Act');
      final matrix = <String, LearnedArtist>{
        'act': const LearnedArtist('Act', 'NG', ['Afrobeats']),
      };
      build(_FakeLookup({}), matrix, sent).start();
      expect(matrix['act']!.country, 'NG', reason: 'the synced matrix wins');
      final empty = <String, LearnedArtist>{};
      build(_FakeLookup({}), empty, sent).start();
      expect(empty['act']!.country, 'GH');
    });

    test('the lead artist keeps its spelling', () {
      expect(leadArtist('Kweku Smoke feat. Black Sherif'), 'Kweku Smoke');
      expect(leadArtist('KiDi x Kuami Eugene'), 'KiDi');
      expect(leadArtist('Kwesi Arthur - Topic'), 'Kwesi Arthur');
      expect(leadArtist('Burna Boy, Ed Sheeran'), 'Burna Boy');
      expect(leadArtist('Florence & the Machine'), 'Florence & the Machine');
      expect(leadArtist('Lil Nas X'), 'Lil Nas X');
      expect(ArtistLearner.namesIn('Earth, Wind & Fire'), ['Earth, Wind & Fire', 'Earth']);
      expect(ArtistLearner.namesIn('KiDi feat. Kuami Eugene'), ['KiDi']);
    });
  });
}

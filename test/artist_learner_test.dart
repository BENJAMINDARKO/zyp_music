import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zyp_music/core/services/artist_learner.dart';
import 'package:zyp_music/core/utils/normalise.dart';

/// Answers from a fixed table instead of the network.
class _FakeLookup extends ArtistLookup {
  final Map<String, ArtistFind> answers;
  final List<String> asked = [];
  _FakeLookup(this.answers);

  @override
  Future<ArtistFind> find(List<String> names) async {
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
      'Gunna': (country: 'US', genres: ['Trap', 'Hip-Hop']),
      'Lil Baby': (country: 'US', genres: ['Trap', 'Hip-Hop']),
      'Migos': (country: 'US', genres: ['Trap']),
      'Adele': (country: 'GB', genres: ['Pop']),
    };
    final lookup = ArtistLookup(
      curated: (n) => list[n],
      genreOf: (g) =>
          const {'trap': 'Trap', 'hip hop': 'Hip-Hop', 'pop': 'Pop', 'folk': 'Folk'}[g
              .toLowerCase()] ??
          '',
    );
    ({String name, List<String> similar}) like(List<String> s) => (name: 'Rich Gang', similar: s);

    test('tags that are not genres never get through', () {
      final f = lookup.weigh(
        ['X'],
        musicBrainz: [
          const SourceArtist('X', null, {'seen live': 1, 'god': 1, 'pop': 0.5}),
        ],
      );
      expect(f.genres, ['Pop']);
    });

    test('similar artists tell namesakes apart', () {
      final f = lookup.weigh(
        ['Rich Gang'],
        musicBrainz: const [
          SourceArtist('Rich Gang', 'DE', {'folk': 1}),
          SourceArtist('Rich Gang', 'US', {'hip hop': 1}),
        ],
        similar: like(['Gunna', 'Lil Baby', 'Migos']),
      );
      expect(f.country, 'US');
      expect(f.genres, containsAll(['Hip-Hop', 'Trap']));
      expect(f.genres, isNot(contains('Folk')));
    });

    test('a namesake without genres does not win on its country', () {
      final f = lookup.weigh(
        ['Neil'],
        musicBrainz: const [
          SourceArtist('Neil', 'CA', {'folk': 1}),
          SourceArtist('Neil', 'US', {}),
        ],
        similar: (name: 'Neil', similar: ['Gunna', 'Lil Baby', 'Migos']),
      );
      expect(f.country, 'CA');
      expect(f.genres, contains('Folk'));
    });

    test('similar artists speak alone only when several agree', () {
      expect(
        lookup.weigh(['Rich Gang'], similar: like(['Gunna', 'Lil Baby', 'Migos'])).genres.first,
        'Trap',
      );
      expect(lookup.weigh(['Rich Gang'], similar: like(['Gunna', 'Lil Baby'])).genres, isEmpty);
      expect(
        lookup.weigh(['Rich Gang'], similar: like(['Gunna', 'Adele', 'Nobody'])).genres,
        isEmpty,
      );
    });

    test('the whole name wins over its first half', () {
      final f = lookup.weigh(
        ['Hall & Oates', 'Hall'],
        musicBrainz: const [
          SourceArtist('Hall', 'GB', {'folk': 1}),
          SourceArtist('Hall & Oates', 'US', {'pop': 1}),
        ],
      );
      expect((f.name, f.country, f.genres.single), ('Hall & Oates', 'US', 'Pop'));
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

  group('Suggestions', () {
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

    test('what the listener says is kept, suggested, and not looked up again', () async {
      final sent = <Map<String, dynamic>>[];
      final lookup = _FakeLookup({
        'Act': const ArtistFind('US', ['hip-hop']),
      });
      final first = build(lookup, {}, sent);
      await first.saveAnswer('Act & Friend', ['Highlife'], 'GH');
      await first.outbox.flush();
      final again = build(lookup, {}, sent)..start();
      expect(await again.lookUp('Act'), ArtistAnswer.known);
      expect(lookup.asked, isEmpty);
      await again.outbox.flush();
      expect(sent.single['suggested_genres'], ['Highlife']);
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

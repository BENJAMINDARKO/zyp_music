import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zyp_music/core/services/artist_learner.dart';

/// Answers from a fixed table instead of the network.
class _FakeLookup extends ArtistLookup {
  final Map<String, ArtistFind?> answers;
  final List<String> asked = [];
  _FakeLookup(this.answers);

  @override
  Future<ArtistFind?> find(String artist) async {
    asked.add(artist);
    return answers[artist];
  }
}

void main() {
  group('Wikidata', () {
    String rows(List<Map<String, String>> r) => jsonEncode({
          'results': {
            'bindings': [
              for (final row in r) {for (final e in row.entries) e.key: {'value': e.value}}
            ]
          }
        });

    test('takes the row with the most genres, not a namesake', () {
      final f = ArtistLookup.parseWikidata(rows([
        {'item': 'Q1', 'iso': 'US', 'genres': 'pop'},
        {'item': 'Q2', 'iso': 'gh', 'genres': 'highlife|afrobeats|hiplife'},
      ]))!;
      expect(f.country, 'GH');
      expect(f.genres, ['highlife', 'afrobeats', 'hiplife']);
    });

    test('a country alone is still a find', () {
      final f = ArtistLookup.parseWikidata(rows([
        {'item': 'Q1', 'iso': 'NG'},
      ]))!;
      expect(f.country, 'NG');
      expect(f.genres, isEmpty);
    });

    test('no country and no genres is not found', () {
      expect(ArtistLookup.parseWikidata(rows([{'item': 'Q1'}])), isNull);
      expect(ArtistLookup.parseWikidata(rows([])), isNull);
    });
  });

  group('MusicBrainz', () {
    String artists(List<Map<String, Object?>> a) => jsonEncode({'artists': a});

    test('needs score 90 and the same name; top 5 tags by count', () {
      final f = ArtistLookup.parseMusicBrainz(
        artists([
          {'name': 'Kidi', 'score': 100, 'country': 'US', 'tags': [{'name': 'rock', 'count': 9}]},
          {
            'name': 'KiDi',
            'score': 95,
            'country': 'GH',
            'tags': [
              {'name': 'pop', 'count': 1},
              {'name': 'highlife', 'count': 7},
              {'name': 'afrobeats', 'count': 5},
              {'name': 'afropop', 'count': 4},
              {'name': 'r&b', 'count': 3},
              {'name': 'dancehall', 'count': 2},
            ],
          },
        ]),
        'KIDI',
      )!;
      // The first same-name hit with score ≥ 90 wins.
      expect(f.country, 'US');
      expect(f.genres, ['rock']);

      final g = ArtistLookup.parseMusicBrainz(
        artists([
          {'name': 'KiDi', 'score': 95, 'country': 'GH', 'tags': [
            {'name': 'pop', 'count': 1},
            {'name': 'highlife', 'count': 7},
            {'name': 'afrobeats', 'count': 5},
            {'name': 'afropop', 'count': 4},
            {'name': 'r&b', 'count': 3},
            {'name': 'dancehall', 'count': 2},
          ]},
        ]),
        'KiDi',
      )!;
      expect(g.country, 'GH');
      expect(g.genres, ['highlife', 'afrobeats', 'afropop', 'r&b', 'dancehall']);
    });

    test('a low score or another name is not a match', () {
      expect(
        ArtistLookup.parseMusicBrainz(
            artists([{'name': 'KiDi', 'score': 80, 'country': 'GH'}]), 'KiDi'),
        isNull,
      );
      expect(
        ArtistLookup.parseMusicBrainz(
            artists([{'name': 'KiDi Band', 'score': 99, 'country': 'GH'}]), 'KiDi'),
        isNull,
      );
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
      final outbox = SuggestionOutbox(prefs, post: (_) async {
        sent++;
        return 201;
      });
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
      final outbox = SuggestionOutbox(prefs, post: (row) async {
        final a = answers[row['artist_name']];
        if (a == -1) throw Exception('offline');
        return a;
      });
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
      final outbox = SuggestionOutbox(prefs, post: (r) async {
        row = r;
        return 201;
      });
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
      List<Map<String, dynamic>> sent,
    ) =>
        ArtistLearner(
          prefs: prefs,
          matrixKnows: matrix.containsKey,
          mergeIntoMatrix: (all) {
            for (final a in all) {
              matrix.putIfAbsent(ArtistLearner.keyOf(a.name), () => a);
            }
          },
          normalizeGenre: (g) => ArtistLearner.normalizeGenreWith(
            g,
            table: (t) => {'afro beats': 'Afrobeats', 'highlife music': 'Highlife'}[t.toLowerCase()],
            knownGenres: const ['Hip-Hop'],
          ),
          lookup: lookup,
          outbox: SuggestionOutbox(prefs, post: (r) async {
            sent.add(r);
            return 201;
          }),
          gap: Duration.zero,
        );

    test('learns, normalises, merges, saves and suggests', () async {
      final matrix = <String, LearnedArtist>{};
      final sent = <Map<String, dynamic>>[];
      final lookup = _FakeLookup({
        'New Act': const ArtistFind('GH', ['afro beats', 'Afrobeats', 'hip-hop', 'highlife music', 'street pop']),
      });
      final learner = build(lookup, matrix, sent);
      final a = (await learner.learn('New Act'))!;
      expect(a.genres, ['Afrobeats', 'Hip-Hop', 'Highlife', 'Street Pop']);
      expect(matrix['new act']?.country, 'GH');
      expect(jsonDecode(prefs.getString('learned_artists')!)['new act']['g'], a.genres);
      await Future<void>.delayed(Duration.zero);
      await learner.outbox.flush();
      expect(sent.single['artist_name'], 'New Act');
    });

    test('a country-only find stays on the phone', () async {
      final sent = <Map<String, dynamic>>[];
      final learner = build(_FakeLookup({'Quiet One': const ArtistFind('NG', [])}), {}, sent);
      await learner.learn('Quiet One');
      await learner.outbox.flush();
      expect(learner.learnedCount, 1);
      expect(sent, isEmpty);
      expect(learner.outbox.pending, 0);
    });

    test('known artists, repeats, Topic channels and Various Artists are not looked up', () async {
      final lookup = _FakeLookup({});
      final learner = build(lookup, {'kidi': const LearnedArtist('KiDi', 'GH', ['Highlife'])}, []);
      learner.notePlayed('KiDi feat. Kuami Eugene');
      learner.notePlayed('Various Artists');
      learner.notePlayed('');
      learner.notePlayed('Stranger - Topic');
      learner.notePlayed('Stranger');
      learner.notePlayed('Stranger & Friend');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(lookup.asked, ['Stranger']);
    });

    test('learned artists come back on the next start, under the synced matrix', () async {
      final sent = <Map<String, dynamic>>[];
      await build(_FakeLookup({'Act': const ArtistFind('GH', ['Highlife'])}), {}, sent).learn('Act');
      final matrix = <String, LearnedArtist>{'act': const LearnedArtist('Act', 'NG', ['Afrobeats'])};
      build(_FakeLookup({}), matrix, sent).start();
      expect(matrix['act']!.country, 'NG', reason: 'the synced matrix wins');
      final empty = <String, LearnedArtist>{};
      build(_FakeLookup({}), empty, sent).start();
      expect(empty['act']!.country, 'GH');
    });

    test('the lead artist keeps its spelling', () {
      expect(ArtistLearner.leadName('Kweku Smoke feat. Black Sherif'), 'Kweku Smoke');
      expect(ArtistLearner.leadName('KiDi x Kuami Eugene'), 'KiDi');
      expect(ArtistLearner.leadName('Kwesi Arthur - Topic'), 'Kwesi Arthur');
      expect(ArtistLearner.leadName('Burna Boy, Ed Sheeran'), 'Burna Boy');
    });
  });
}

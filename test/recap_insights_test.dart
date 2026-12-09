import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/core/services/listening_summary.dart';
import 'package:zyp_music/core/services/recap_insights.dart';

Map<String, dynamic> play(String id, String artist, DateTime at,
        {String genre = 'Afrobeats', double bpm = 0, double energy = 0.5}) =>
    {
      'track_id': id,
      'artist_name': artist,
      'title': 'Song $id',
      'author': artist,
      'primary_genre': genre,
      'timestamp': at.millisecondsSinceEpoch,
      'bpm': bpm,
      'energy_level': energy,
    };

const graph = {
  'Afrobeats': {'Highlife': 0.78, 'Afro-Fusion': 0.8, 'Amapiano': 0.6},
  'Highlife': {'Afrobeats': 0.78, 'Hiplife': 0.85},
  'Asakaa': {'Drill': 0.85, 'Hiplife': 0.8},
  'Drill': {'Asakaa': 0.85},
  'Hiplife': {'Highlife': 0.85, 'Asakaa': 0.8},
  'Country': <String, double>{},
};

const artists = {
  'Black Sherif': (country: 'GH', genres: ['Asakaa', 'Hiplife']),
  'Fameye': (country: 'GH', genres: ['Highlife', 'Afrobeats']),
  'Rema': (country: 'NG', genres: ['Afrobeats']),
};

final curated = [
  (name: 'Black Sherif', country: 'GH', genres: ['Asakaa']),
  (name: 'Kuami Eugene', country: 'GH', genres: ['Highlife']),
  (name: 'Kwesi Arthur', country: 'GH', genres: ['Hiplife']),
  (name: 'Burna Boy', country: 'NG', genres: ['Afrobeats']),
  (name: 'Dolly Parton', country: 'US', genres: ['Country']),
];

RecapInsights build(List<Map<String, dynamic>> rows, RecapPeriod p,
        DateTime now) =>
    RecapInsights.build(
      rows: rows,
      period: p,
      now: now,
      artistLookup: (a) => artists[a],
      neighbors: (g) => graph[g] ?? const {},
      curatedArtists: curated,
    );

void main() {
  final now = DateTime(2026, 12, 9, 20);

  test('sound, countries and lead artist of a collaboration', () {
    final rows = [
      for (var i = 0; i < 4; i++)
        play('a$i', 'Fameye', DateTime(2026, 12, 2, 10 + i)),
      play('b', 'Fameye & Rema', DateTime(2026, 12, 3, 10), genre: 'Highlife'),
      play('c', 'Rema', DateTime(2026, 12, 4, 10), genre: 'Highlife'),
      play('d', 'Unknown Person', DateTime(2026, 12, 4, 11)),
    ];
    final r = build(rows, RecapPeriod.month, now);
    expect(r.genres.first.key, 'Afrobeats');
    expect(r.soundLine, 'Afrobeats, close to Highlife');
    expect(r.soundFamilies.length, 1);
    // "Fameye & Rema" counts for Fameye; the unknown artist is left out.
    expect(r.countries.first.key, 'GH');
    expect(r.countries.first.value, 5);
    expect(r.playsWithKnownCountry, 6);
  });

  test('suggests unplayed curated artists close to the sound, home first', () {
    final rows = [
      for (var i = 0; i < 6; i++)
        play('a$i', 'Black Sherif', DateTime(2026, 12, 2, 10 + i),
            genre: 'Asakaa'),
      play('b', 'Fameye', DateTime(2026, 12, 3, 10), genre: 'Highlife'),
    ];
    final r = build(rows, RecapPeriod.month, now);
    final names = r.suggestions.map((s) => s.name).toList();
    expect(names, isNot(contains('Black Sherif'))); // already played
    expect(names, isNot(contains('Dolly Parton'))); // nowhere near
    expect(names.first, 'Kwesi Arthur'); // Hiplife sits next to Asakaa
    expect(r.suggestions.first.becauseGenre, 'Asakaa');
  });

  test('a year is told in chapters, merging months led by one genre', () {
    final rows = [
      play('1', 'Fameye', DateTime(2026, 1, 5), genre: 'Highlife'),
      play('2', 'Fameye', DateTime(2026, 2, 5), genre: 'Highlife'),
      play('3', 'Black Sherif', DateTime(2026, 6, 5), genre: 'Asakaa'),
      play('4', 'Rema', DateTime(2026, 11, 5)),
    ];
    final r = build(rows, RecapPeriod.year, now);
    expect(r.chapters.map((c) => '${c.label} ${c.headline}').toList(),
        ['Jan–Feb Highlife', 'Jun Asakaa', 'Nov Afrobeats']);
  });

  test('tempo and energy lines come from measured songs only', () {
    final rows = [
      play('d', 'Rema', DateTime(2026, 12, 8, 14), bpm: 106, energy: 0.7),
      play('n', 'Fameye', DateTime(2026, 12, 8, 23), bpm: 98, energy: 0.4),
      play('x', 'Rema', DateTime(2026, 12, 8, 15)), // not measured yet
    ];
    final r = build(rows, RecapPeriod.week, now);
    expect(r.avgBpm, 102);
    expect(r.pulseLine, 'Mostly mid-tempo, with a steady glow');
    expect(r.nightLine, 'Your nights ran calmer than your days.');
    expect(r.peakSong?['track_id'], 'd');
    expect(r.calmSong?['track_id'], 'n');
  });

  test('a first recap is not called exploring just because all is new', () {
    final rows = [
      for (var i = 0; i < 10; i++)
        play('a$i', 'Fameye', DateTime(2026, 12, 2, 22)),
      for (var i = 0; i < 2; i++)
        play('b$i', 'Rema', DateTime(2026, 12, 3, 23)),
    ];
    final r = build(rows, RecapPeriod.month, now);
    expect(r.persona.title, 'The Late-night Loyalist');
  });
}

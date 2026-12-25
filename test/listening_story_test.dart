import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/core/services/genre_proximity_graph.dart';
import 'package:zyp_music/core/services/listening_event_log.dart';
import 'package:zyp_music/core/services/listening_story.dart';
import 'package:zyp_music/core/services/recap_insights.dart';
import 'package:zyp_music/core/services/listening_summary.dart';
import 'package:zyp_music/core/services/story_export.dart';
import 'package:zyp_music/core/services/story_script.dart';
import 'package:zyp_music/core/services/story_wire.dart';
import 'package:zyp_music/ui/motion/genre_color.dart';
import 'package:zyp_music/ui/motion/thread_film.dart';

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

ListeningEvent ev(String id, String artist, DateTime at,
        {bool done = true,
        PlaySource source = PlaySource.you,
        bool karaoke = false,
        int listened = 200000}) =>
    ListeningEvent(
      trackId: id,
      title: 'Song $id',
      artist: artist,
      startedAt: at.millisecondsSinceEpoch,
      listenedMs: listened,
      durationMs: 220000,
      completed: done,
      source: source,
      karaoke: karaoke,
    );

const artists = {
  'Fameye': (country: 'GH', genres: ['Highlife']),
  'Rema': (country: 'NG', genres: ['Afrobeats']),
  'Tyla': (country: 'ZA', genres: ['Amapiano']),
};

ListeningStory build(
  List<Map<String, dynamic>> plays,
  DateTime now, {
  List<ListeningEvent> events = const [],
  List<Map<String, dynamic>> liked = const [],
  List<Map<String, dynamic>> downloads = const [],
  Map<String, Map<String, dynamic>> info = const {},
  RecapPeriod period = RecapPeriod.month,
}) =>
    ListeningStory.build(
      plays: plays,
      events: events,
      period: period,
      now: now,
      trackInfo: info,
      likedSongs: liked,
      downloads: downloads,
      artistLookup: (a) => artists[a],
      neighbors: (_) => const {},
      curatedArtists: const [],
    );

void main() {
  final now = DateTime(2026, 12, 16, 20);

  test('weather reads energy, tempo and repeats as sky', () {
    final rows = [
      for (var i = 0; i < 8; i++)
        play('r$i', 'Rema', DateTime(2026, 12, 15, 9, i)),
      play('x', 'Fameye', DateTime(2026, 12, 14, 9), bpm: 128, energy: 0.8),
      play('y', 'Fameye', DateTime(2026, 12, 13, 9), bpm: 80, energy: 0.3),
    ];
    final w = build(rows, now).weather;
    expect(w.days, hasLength(14));
    expect(w.days.last.sky, Sky.quiet); // nothing today
    expect(w.days[12].sky, Sky.heatwave);
    expect(w.days[12].heatwaveArtist, 'Rema');
    expect(w.days[11].sky, Sky.storm);
    expect(w.days[10].sky, Sky.cloudy);
    expect(w.song?.id, 'x'); // the brightest day
  });

  test('clock finds the genre and tempo of each part of the day', () {
    final rows = [
      for (var i = 0; i < 3; i++)
        play('m$i', 'Tyla', DateTime(2026, 12, 10 + i, 8),
            genre: 'Amapiano', bpm: 112),
      for (var i = 0; i < 3; i++)
        play('n$i', 'Fameye', DateTime(2026, 12, 10 + i, 23),
            genre: 'Highlife', bpm: 96),
    ];
    final c = build(rows, now).clock;
    expect(c.hours[8].plays, 3);
    expect(c.parts.first.genre, 'Amapiano');
    expect(c.parts.first.bpm, 112);
    expect(c.parts.last.genre, 'Highlife');
  });

  test('the clock names the biggest family of genres, and only real genres', () {
    final graph = GenreProximityGraph()
      ..loadMatrixForTesting({
        for (final g in ['Hip-Hop', 'Ghana Afrobeats', 'Nigerian Afrobeats', 'Asakaa'])
          g: {},
      });
    final day = DateTime(2026, 12, 10, 14);
    final c = ListeningStory.build(
      plays: [
        for (var i = 0; i < 4; i++) play('h$i', 'X', day, genre: 'Hip-Hop'),
        for (var i = 0; i < 3; i++) play('g$i', 'X', day, genre: 'Ghana Afrobeats'),
        for (var i = 0; i < 2; i++) play('n$i', 'X', day, genre: 'Nigerian Afrobeats'),
        // An album's name saved as the genre.
        for (var i = 0; i < 9; i++) play('a$i', 'Nobody', day, genre: 'Highest'),
        play('o', 'Act', DateTime(2026, 12, 10, 23), genre: 'Highest'),
      ],
      events: const [],
      period: RecapPeriod.month,
      now: now,
      artistLookup: (a) => a == 'Act' ? (country: 'GH', genres: ['Asakaa']) : null,
      neighbors: (_) => const {},
      curatedArtists: const [],
      isGenre: graph.isGenre,
    ).clock;
    expect(c.hours[14].genre, 'Ghana Afrobeats');
    expect(c.hours[14].plays, 18);
    expect(c.hours[23].genre, 'Asakaa'); // its artist's genre
    expect(graph.isGenre('hip hop'), isTrue);
    expect(graph.isGenre('Highest'), isFalse);
  });

  test('garden grows, sprouts, wilts, flowers and roots', () {
    final rows = [
      // Rema: old and still played, more lately.
      play('o1', 'Rema', DateTime(2026, 11, 1)),
      play('o2', 'Rema', DateTime(2026, 11, 25)),
      for (var i = 0; i < 3; i++) play('o3$i', 'Rema', DateTime(2026, 12, 10 + i)),
      // Fameye: dried out.
      for (var i = 0; i < 4; i++) play('f$i', 'Fameye', DateTime(2026, 11, 2 + i)),
      // Tyla: new this week.
      play('t', 'Tyla', DateTime(2026, 12, 14)),
    ];
    final g = build(rows, now,
        liked: [
          {'id': 'o1', 'author': 'Rema', 'favoritedAt': 0}
        ],
        downloads: [
          {'id': 't', 'author': 'Tyla'}
        ]).garden;
    Plant of(String a) => g.plants.firstWhere((p) => p.artist == a);
    expect(of('Rema').growth, Growth.growing);
    expect(of('Rema').flowering, isTrue);
    expect(of('Fameye').growth, Growth.wilting);
    expect(of('Tyla').growth, Growth.sprout);
    expect(of('Tyla').rooted, isTrue);
  });

  test('growing and fading need a real change, and newcomers get a place', () {
    List<Map<String, dynamic>> plays(String a, int recent, int before, [int old = 20]) => [
          for (var i = 0; i < recent; i++)
            play('$a r$i', a, now.subtract(Duration(days: 2, minutes: i))),
          for (var i = 0; i < before; i++)
            play('$a b$i', a, now.subtract(Duration(days: 20, minutes: i))),
          for (var i = 0; i < old; i++)
            play('$a o$i', a, now.subtract(Duration(days: 90, minutes: i))),
        ];
    final g = build([
      ...plays('Sarkodie', 7, 6),
      ...plays('Shatta Wale', 2, 8),
      ...plays('Davido', 4, 0),
      for (var i = 0; i < 5; i++) ...plays('Old $i', 1, 1, 15),
      ...plays('Ypee', 4, 0, 0),
    ], now).garden;
    Growth of(String a) => g.plants.firstWhere((p) => p.artist == a).growth;
    expect(of('Sarkodie'), Growth.steady);
    expect(of('Shatta Wale'), Growth.fading);
    expect(of('Davido'), Growth.growing);
    expect(of('Ypee'), Growth.sprout);
    expect(g.plants, hasLength(7));
  });

  test('passport stamps countries in the order they were first heard', () {
    final rows = [
      play('a', 'Fameye', DateTime(2026, 11, 2), genre: 'Highlife'),
      play('b', 'Rema', DateTime(2026, 11, 20)),
      play('c', 'Tyla', DateTime(2026, 12, 3), genre: 'Amapiano'),
    ];
    final p = build(rows, now).passport!;
    expect(p.stamps.map((s) => s.code), ['GH', 'NG', 'ZA']);
    expect(p.stamps.last.isNew, isTrue);
    expect(p.stamps.first.isNew, isFalse);
  });

  test('passport counts bands, unknown countries and genres truthfully', () {
    const facts = {
      'Earth, Wind & Fire': (country: 'US', genres: ['Funk']),
      'Shakira': (country: 'CO', genres: ['Latin Pop']),
      'Region Act': (country: 'FR-EU', genres: ['Pop']),
    };
    final p = ListeningStory.build(
      plays: [
        play('a', 'Earth, Wind & Fire', DateTime(2026, 12, 1), genre: 'Hip-Hop'),
        play('b', 'Shakira, Rema', DateTime(2026, 12, 2), genre: 'hip hop'),
        play('c', 'Shakira', DateTime(2026, 12, 3), genre: 'Unknown'),
        play('d', 'Region Act', DateTime(2026, 12, 4), genre: 'Pop'),
        play('e', 'Nobody Knows', DateTime(2026, 12, 5), genre: 'Pop'),
      ],
      events: const [],
      period: RecapPeriod.month,
      now: now,
      artistLookup: (a) => facts[a],
      neighbors: (_) => const {},
      curatedArtists: const [],
    ).passport!;
    expect(p.stamps.map((s) => (s.code, s.firstArtist, s.plays)),
        [('US', 'Earth, Wind & Fire', 1), ('CO', 'Shakira', 2)]);
    expect(p.unplaced, 2);
  });

  test('passport leads with where most plays come from', () {
    const facts = {
      'Kendrick Lamar': (country: 'US', genres: ['Hip-Hop']),
      'J. Cole': (country: 'US', genres: ['Hip-Hop']),
      'Sarkodie': (country: 'GH', genres: ['Hiplife']),
      'LISA': (country: 'TH', genres: ['K-Pop']),
    };
    final p = ListeningStory.build(
      plays: [
        play('s', 'Sarkodie', DateTime(2026, 1, 1), genre: 'Hip-Hop'),
        play('j', 'J. Cole', DateTime(2026, 2, 1), genre: 'Hip-Hop'),
        for (var i = 1; i < 4; i++)
          play('k$i', 'KendrickLamarVEVO', DateTime(2026, 3, i), genre: 'Hip-Hop'),
        play('l', 'LISA', DateTime(2026, 12, 2), genre: 'K-Pop'),
        play('x', 'Release', DateTime(2026, 12, 3)),
        play('k1', 'Release', DateTime(2026, 12, 4)),
      ],
      events: const [],
      period: RecapPeriod.month,
      now: now,
      artistLookup: (a) => facts[a],
      neighbors: (_) => const {},
      curatedArtists: const [
        (name: 'Another American', country: 'US', genres: ['K-Pop']),
        (name: 'Someone Korean', country: 'KR', genres: ['K-Pop']),
      ],
    ).passport!;
    expect(p.byPlays.map((s) => (s.code, s.topArtist, s.plays)).first,
        ('US', 'Kendrick Lamar', 5));
    // A play filed under "Release" counts for the song's real artist.
    expect(p.unplaced, 1);
    expect(p.nextBorder?.country, 'KR');
  });

  test('nothing older than 365 days reaches any section', () {
    final old = [
      for (var i = 0; i < 60; i++)
        play('t$i', 'Tyla', DateTime(2024, 6, 1 + i, 9), genre: 'Amapiano', bpm: 180, energy: 1),
      play('r', 'Rema', DateTime(2024, 6, 1)),
    ];
    final recent = [
      for (var i = 0; i < 90; i++)
        play('f$i', 'Fameye', DateTime(2026, 9, 14 + i, 20), genre: 'Highlife', bpm: 90, energy: 0.3),
      for (var i = 0; i < 3; i++) play('r$i', 'Rema', DateTime(2026, 12, 10 + i)),
    ];
    final events = [
      ev('t', 'Tyla', DateTime(2024, 6, 1)),
      for (var i = 0; i < 6; i++) ev('f$i', 'Fameye', DateTime(2026, 12, 1 + i)),
    ];
    for (final period in RecapPeriod.values) {
      final a = build([...old, ...recent], now, events: events, period: period);
      final b = build(recent, now, events: events.sublist(1), period: period);
      expect(a.plays.length, recent.length);
      expect(a.passport!.stamps.map((s) => (s.code, s.plays)),
          b.passport!.stamps.map((s) => (s.code, s.plays)));
      expect(a.garden.plants.map((p) => (p.artist, p.plays)),
          b.garden.plants.map((p) => (p.artist, p.plays)));
      expect(a.weather.days.map((d) => (d.sky, d.plays)),
          b.weather.days.map((d) => (d.sky, d.plays)));
      expect(a.clock.hours.map((h) => h.plays), b.clock.hours.map((h) => h.plays));
      expect(a.thenNow?.headline, b.thenNow?.headline);
      expect(a.keepers?.started, b.keepers?.started);
      expect(a.dj?.yourPicks, b.dj?.yourPicks);
      expect(a.rituals.rituals.map((r) => (r.when, r.what)),
          b.rituals.rituals.map((r) => (r.when, r.what)));
      expect(a.topSongs.map((s) => s.id), b.topSongs.map((s) => s.id));

      // Rema was there in 2024, so is not called new.
      final ng = a.passport!.stamps.firstWhere((s) => s.code == 'NG');
      expect((ng.isNew, ng.older, ng.plays), (false, true, 3));
      expect(a.garden.plants.firstWhere((p) => p.artist == 'Rema').growth,
          isNot(Growth.sprout));
    }
  });

  test('an act is counted once however it is credited', () {
    const facts = {
      'Earth, Wind & Fire': (country: 'US', genres: ['Funk']),
      'Rema': (country: 'NG', genres: ['Afrobeats']),
    };
    final s = ListeningStory.build(
      plays: [
        play('a', 'Rema', DateTime(2026, 12, 1)),
        play('b', 'Rema, Selena Gomez', DateTime(2026, 12, 2)),
        play('c', 'REMA - Topic', DateTime(2026, 12, 3)),
        play('d', 'Earth, Wind & Fire', DateTime(2026, 12, 4)),
      ],
      events: const [],
      period: RecapPeriod.month,
      now: now,
      artistLookup: (a) => facts[a],
      neighbors: (_) => const {},
      curatedArtists: const [],
    );
    expect(s.summary.artists, 2);
    expect(s.summary.topArtists.map((a) => (a.title, a.plays)),
        [('Rema', 3), ('Earth, Wind & Fire', 1)]);
    expect(s.garden.plants.map((p) => p.artist),
        unorderedEquals(['Rema', 'Earth, Wind & Fire']));
    expect(s.songsBy('Rema').map((x) => x.id), ['c', 'b', 'a']);
  });

  test('top songs of the same name keep their own counts', () {
    Map<String, dynamic> intro(String id, int day) =>
        {...play(id, 'Rema', DateTime(2026, 12, day)), 'title': 'Intro'};
    final s = build([intro('x', 1), intro('x', 2), intro('y', 3)], now);
    expect(s.topSongs.map((x) => (x.id, x.plays)), [('x', 2), ('y', 1)]);
  });

  test('a song with two uploads is one song, ties go to the latest', () {
    Map<String, dynamic> up(String id, String title, int day, [int hour = 9]) =>
        {...play(id, 'Popcaan', DateTime(2026, 12, day, hour)), 'title': title};
    final s = build([
      up('a', 'Silence', 1), up('b', 'Silence', 2), up('b', 'silence', 3),
      up('c', 'Family', 1),
      {...up('c', 'Family (Official)', 2), 'artist_name': 'Unruly'},
      up('d', 'Numbers', 4), up('d', 'Numbers', 5),
      up('e', 'Silence (Live)', 6),
    ], now);
    expect(s.topSongs.map((x) => (x.id, x.plays)),
        [('b', 3), ('d', 2), ('c', 2), ('e', 1)]);
    expect(s.summary.topSongs.map((x) => x.plays), [3, 2, 2, 1]);
    expect(s.summary.topSongs[1].title, 'Numbers');
  });

  test('weather claims nothing about songs that were not measured', () {
    // Thursdays: one with music out of five on record.
    final w = build([
      play('a', 'Rema', DateTime(2026, 11, 12, 9)),
      play('b', 'Rema', DateTime(2026, 12, 16, 9)),
    ], now).weather;
    expect(w.today.unmeasured, isTrue);
    expect(w.forecast, 'Thursdays are usually quiet for you.');
    final heard = build([
      for (final d in [3, 10]) play('t$d', 'Rema', DateTime(2026, 12, d, 9)),
    ], now).weather;
    expect(heard.forecast, 'Tomorrow is Thursday: usually around 1 song.');
  });

  test('a day is read against the usual, and only when enough was measured', () {
    List<Map<String, dynamic>> day(int d, int n, double bpm, double energy,
            {int read = 99}) => [
          for (var i = 0; i < n; i++)
            play('$d-$i', 'Artist $i', DateTime(2026, 12, d, 9, i),
                bpm: i < read ? bpm : 0, energy: energy),
        ];
    final w = build([
      ...day(10, 30, 112, 0.54),
      ...day(12, 10, 112, 0.44),
      ...day(13, 10, 112, 0.62),
      ...day(14, 10, 112, 0.54),
      ...day(15, 38, 80, 0.2, read: 4),
    ], now).weather;
    Sky on(int d) => w.days.firstWhere((x) => x.day.day == d).sky;
    expect(on(12), Sky.cloudy);
    expect(on(13), Sky.sunny);
    expect(on(14), Sky.mild);
    expect(w.days.firstWhere((x) => x.day.day == 15).unmeasured, isTrue);
    // One read Thursday is no "usually".
    expect(w.forecast, 'Tomorrow is Thursday: usually around 30 songs.');
  });

  test('one artist on repeat is not a move in sound, few measured no tempo', () {
    final rows = [
      for (var i = 0; i < 40; i++)
        play('s$i', 'Stromae', DateTime(2026, 9, 1, 9, i),
            genre: 'Afro-Fusion', bpm: i < 3 ? 90 : 0),
      for (final (m, d) in [(9, 2), (12, 10)])
        for (var i = 0; i < 20; i++)
          play('a$m$i', 'Afro $i', DateTime(2026, m, d, 9, i),
              genre: i.isEven ? 'Ghana Afrobeats' : 'Nigerian Afrobeats', bpm: m == 12 ? 120 : 0),
      for (var i = 0; i < 20; i++)
        play('h$i', 'High $i', DateTime(2026, 12, 11, 9, i), genre: 'Highlife', bpm: 120),
      for (var i = 0; i < 20; i++)
        play('p$i', 'Hop $i', DateTime(2026, 9, 3, 9, i), genre: 'Hip-Hop'),
      for (var i = 0; i < 7; i++)
        play('d$i', 'Damian Marley', DateTime(2026, 12, 9, 9, i), genre: 'Reggae'),
    ];
    final t = build(rows, now).thenNow!;
    expect(t.tempo, isNull);
    expect(t.genres.first.label, 'Highlife');
    expect(t.headline, contains('toward Highlife'));
    expect(t.headline, isNot(contains('Afro')));
    expect(t.genres.map((g) => g.label), isNot(contains('Reggae')));
  });

  test('the DJ is not credited with artists already known', () {
    final events = [
      ev('1', 'Tyla', DateTime(2026, 12, 3), source: PlaySource.autoDj),
      ev('2', 'Tyla', DateTime(2026, 12, 4)),
      ev('3', 'Rema', DateTime(2026, 12, 5), source: PlaySource.autoDj),
    ];
    final d = build([play('0', 'Tyla', DateTime(2026, 11, 1))], now,
        events: events,
        liked: [
          {
            'id': 'z',
            'author': 'Rema',
            'favoritedAt': DateTime(2026, 11, 1).millisecondsSinceEpoch
          }
        ]).dj!;
    expect(d.introductions, isEmpty);
  });

  test('the DJ genre that lands best is the one kept most', () {
    final events = [
      for (var i = 0; i < 6; i++)
        ev('h$i', 'Fameye', DateTime(2026, 12, 2, i),
            source: PlaySource.autoDj, done: i < 4),
      for (var i = 0; i < 3; i++)
        ev('a$i', 'Tyla', DateTime(2026, 12, 3, i), source: PlaySource.autoDj),
    ];
    final d = build(const [], now, events: events, info: {
      for (var i = 0; i < 6; i++) 'h$i': {'primary_genre': 'Highlife'},
      for (var i = 0; i < 3; i++) 'a$i': {'primary_genre': 'Amapiano'},
    }).dj!;
    expect(d.lesson, 'Its Amapiano picks land best with you.');
  });

  test('a genre kept less than the rest does not land best', () {
    final genres = ['Afrobeats', 'Afrobeats', 'Afrobeats', 'Highlife', 'Hip-Hop', 'Amapiano'];
    final d = build(const [], now, events: [
      for (var i = 0; i < 6; i++)
        ev('$i', 'Tyla', DateTime(2026, 12, 2, i),
            source: PlaySource.autoDj, done: i > 0),
    ], info: {
      for (var i = 0; i < 6; i++) '$i': {'primary_genre': genres[i]},
    }).dj!;
    expect(d.lesson, isNull);
    expect(d.since, DateTime(2026, 12, 2));
  });

  test('the small hours belong to the night before', () {
    final r = build([
      // 1 AM on Sundays.
      for (final d in [DateTime(2026, 11, 22, 1), DateTime(2026, 11, 29, 1),
          DateTime(2026, 12, 6, 1), DateTime(2026, 12, 13, 1)])
        play('n${d.day}', 'Rema', d),
    ], now).rituals.rituals;
    expect(r.first.when, 'Saturday nights');
    expect(r.first.streak, 4);
  });

  test('rituals never span more than the eight weeks they name', () {
    final r = build([
      for (var w = 0; w < 12; w++)
        for (var d = 0; d < 7; d++)
          play('$w-$d', 'Rema', DateTime(2026, 12, 16 - w * 7 - d, 9)),
    ], now).rituals.rituals;
    expect(r, isNotEmpty);
    expect(r.every((x) => x.weeks <= 8), isTrue);
  });

  test('a liked song is left behind only if the record can tell', () {
    final liked = [
      {'id': 'l', 'title': 'L', 'author': 'Rema', 'favoritedAt': 0}
    ];
    expect(build([play('a', 'Tyla', DateTime(2026, 12, 1))], now, liked: liked)
        .keepers, isNull);
    expect(
        build([play('a', 'Tyla', DateTime(2026, 9, 1))], now, liked: liked)
            .keepers!.leftBehind.single.id,
        'l');
  });

  test('plays missing from a restored log are kept', () {
    final merged = ListeningStory.mergePlays([
      play('mine', 'Rema', DateTime(2026, 11, 20)),
    ], [
      ev('other', 'Tyla', DateTime(2026, 11, 1)),
      ev('new', 'Tyla', DateTime(2026, 12, 1)),
    ], const {});
    expect(merged.map((r) => r['track_id']), ['mine', 'other', 'new']);
  });

  test('a song picked up at its end is not a skip', () {
    final l = OpenListen(
        trackId: 'a', startedAt: 0, source: PlaySource.you, liveDj: false,
        durationMs: 200000);
    l.heardTo(const Duration(seconds: 180), DateTime(2026), playing: true);
    l.heardTo(const Duration(seconds: 190), DateTime(2026, 1, 1, 0, 0, 10),
        playing: true);
    expect(l.countedBefore, isTrue);
  });

  test('DJ chapter counts picks, kept rate and introductions', () {
    final events = [
      ev('1', 'Rema', DateTime(2026, 12, 2)),
      ev('2', 'Tyla', DateTime(2026, 12, 3), source: PlaySource.autoDj),
      ev('3', 'Tyla', DateTime(2026, 12, 4)),
      ev('4', 'Fameye', DateTime(2026, 12, 5),
          source: PlaySource.smartDj, done: false),
    ];
    final d = build(const [], now, events: events).dj!;
    expect(d.yourPicks, 2);
    expect(d.autoPicks, 1);
    expect(d.smartPicks, 1);
    expect(d.djKept, 1);
    expect(d.djSkipped, 1);
    expect(d.introductions.single.artist, 'Tyla');
    expect(d.introductions.single.outcome, 'you went back 1 time');
  });

  test('a habit held over weeks becomes a ritual', () {
    final rows = [
      // Four Sunday mornings of Highlife.
      for (final day in [22, 29])
        play('s$day', 'Fameye', DateTime(2026, 11, day, 9), genre: 'Highlife'),
      for (final day in [6, 13])
        play('s$day', 'Fameye', DateTime(2026, 12, day, 9), genre: 'Highlife'),
    ];
    final r = build(rows, now).rituals.rituals;
    expect(r, isNotEmpty);
    expect(r.first.when, 'Sunday mornings');
    expect(r.first.what, 'Highlife');
    expect(r.first.weeks, 4);
  });

  test('keepers finds quiet favourites and finish rate', () {
    final events = [
      for (var i = 0; i < 3; i++) ev('q', 'Rema', DateTime(2026, 12, 2 + i)),
      for (var i = 0; i < 3; i++)
        ev('s$i', 'Tyla', DateTime(2026, 12, 6 + i), done: false, listened: 20000),
    ];
    final k = build(const [], now, events: events).keepers!;
    expect(k.started, 6);
    expect(k.finished, 3);
    expect(k.quietFavourites.single.song.id, 'q');
    expect(k.mostPassed?.artist, 'Tyla');
    expect(k.usualSkipSecond, 20);
  });

  test('a song left and picked up again is one listen, not a pass', () {
    final s = build(const [], now, events: [
      ev('m', 'King Paluta', DateTime(2026, 12, 14, 22, 58), done: false, listened: 126000),
      ev('m', 'King Paluta', DateTime(2026, 12, 14, 23, 0), done: false, listened: 129000),
      ev('m', 'King Paluta', DateTime(2026, 12, 14, 23, 12), done: false, listened: 131000),
      ev('c', 'Chike', DateTime(2026, 12, 14, 23, 13)),
      ev('l', 'Lasmid', DateTime(2026, 12, 15, 0, 23), done: false, listened: 129000),
      ev('l', 'Lasmid', DateTime(2026, 12, 15, 0, 26), listened: 60000),
      // Heard through twice: two plays.
      ev('c', 'Chike', DateTime(2026, 12, 15, 1)),
      ev('c', 'Chike', DateTime(2026, 12, 15, 2)),
    ]);
    final k = s.keepers!;
    expect(k.started, 5);
    expect(k.finished, 4);
    expect(k.mostPassed, isNull);
    expect(s.dj!.youKept, 4);
    final joined = ListeningStory.joinResumed([
      ev('l', 'Lasmid', DateTime(2026, 12, 15, 0, 23), done: false, listened: 129000),
      ev('l', 'Lasmid', DateTime(2026, 12, 15, 0, 26), listened: 60000),
    ]);
    expect(joined.single.listenedMs, 189000);
    expect(joined.single.completed, isTrue);
  });

  test('two weeks are a new ritual only with a few songs in each', () {
    List<Map<String, dynamic>> tuesdays(int first) => [
          for (var i = 0; i < first; i++)
            play('f$i', 'F$i', DateTime(2026, 12, 8, 14, i), genre: 'Highlife'),
          for (var i = 0; i < 14; i++)
            play('s$i', 'S$i', DateTime(2026, 12, 15, 14, i), genre: 'Highlife'),
        ];
    expect(build(tuesdays(1), now).rituals.rituals, isEmpty);
    final r = build(tuesdays(3), now).rituals.rituals;
    expect(r.first.when, 'Tuesday afternoons');
    expect(r.first.isNew, isTrue);
  });

  test('one song in a week is not a ritual, and the card says so', () {
    final c = build([
      // One big Saturday, then other sounds with a little of it.
      for (var i = 0; i < 19; i++)
        play('a$i', 'A$i', DateTime(2026, 10, 31, 9, i), genre: 'Afrobeats'),
      for (final d in [DateTime(2026, 12, 5, 9), DateTime(2026, 12, 12, 9)]) ...[
        play('x$d', 'X', d, genre: 'Afrobeats'),
        for (var i = 0; i < 5; i++) play('h$d$i', 'H$i', d, genre: 'Hip-Hop'),
      ],
    ], now).rituals;
    expect(c.rituals, isEmpty);
    expect(c.busiest, (when: 'weekend mornings', plays: 31, of: 31));
  });

  test('then and now tells how the sound moved', () {
    final rows = [
      for (var i = 0; i < 10; i++)
        play('h$i', 'High $i', DateTime(2026, 9, 1 + i), genre: 'Highlife', bpm: 100),
      for (var i = 0; i < 10; i++)
        play('a$i', 'Piano $i', DateTime(2026, 12, 1 + i), genre: 'Amapiano', bpm: 114),
    ];
    final t = build(rows, now).thenNow!;
    expect(t.headline, 'You moved from Highlife toward Amapiano and got 14 bpm faster.');
    expect(t.tempo!.change, 14);
  });

  test('history before the log, finished listens after it', () {
    final history = [
      play('old', 'Rema', DateTime(2026, 11, 1)),
      play('dup', 'Rema', DateTime(2026, 12, 2)),
    ];
    final events = [
      ev('dup', 'Rema', DateTime(2026, 12, 1)),
      ev('skip', 'Tyla', DateTime(2026, 12, 3), done: false),
    ];
    final merged = ListeningStory.mergePlays(history, events, {
      'dup': {'primary_genre': 'Afrobeats', 'bpm': 101.0}
    });
    expect(merged.map((r) => r['track_id']), ['old', 'dup']);
    expect(merged.last['bpm'], 101.0);
  });

  test('genre colours stay put and differ by listener', () {
    expect(colorOfGenre('Highlife', seed: 3), colorOfGenre('highlife', seed: 3));
    expect(colorOfGenre('Highlife', seed: 3),
        isNot(colorOfGenre('Highlife', seed: 29)));
    expect(colorOfGenre('Highlife'), isNot(colorOfGenre('Amapiano')));
  });

  test('the story reads as sentences with real numbers', () {
    final s = build([
      play('a', 'Fameye', DateTime(2026, 12, 2, 9), genre: 'Highlife'),
      for (var i = 0; i < 3; i++)
        play('b', 'Rema', DateTime(2026, 12, 3 + i, 20), bpm: 110),
    ], now);
    final script = StoryScript.of(s);
    String said(String name) {
      final b = script.beats.firstWhere((b) => b.name == name);
      return '${b.lead} ${b.key} ${b.tail}';
    }

    expect(said('First song'),
        startsWith('December opened with Song a Fameye, on a Wednesday morning.'));
    expect(said('Most played'), contains('Song b Rema, 3 times.'));
    expect(script.beats.map((b) => b.figure).whereType<PetalsFigure>().single.petals, 3);
    expect(said('Your hours'), contains('8 pm 3 songs'));
    expect(said('Places'), contains('2 countries From Nigeria and Ghana.'));
    expect(said('Who stayed'), contains('Out of 2 artists'));
    expect(script.ending.tail, startsWith('4 songs, 2 artists'));
  });

  test('song titles lose what YouTube adds', () {
    expect(StoryScript.shortTitle('Lifestyle (feat. Young Thug)'), 'Lifestyle');
    expect(StoryScript.shortTitle('Ye [Official Video]'), 'Ye');
    expect(StoryScript.shortTitle('(Intro)'), '(Intro)');
  });

  test('slides lead on by themselves until paused', () {
    final c = StoryClock(3, dwell: 2);
    void run(double s) {
      for (var i = 0; i < s * 60; i++) {
        c.advance(1 / 60);
      }
    }

    run(c.span(0, 0) + 0.1);
    expect(c.index, 1);
    c.autoPlay = false;
    run(20);
    expect(c.index, 1);
    c.next();
    run(3);
    expect(c.index, 2);
    c.back();
    run(1.5);
    expect(c.index, 1);
    // A second tap on the way arrives at once and goes on.
    c.next();
    run(0.5);
    c.next();
    expect(c.index, 2);
    run(5);
    expect(c.atEnd, isTrue);
    c.jump(1);
    c.autoPlay = true;
    run(20);
    expect(c.atEnd, isTrue);
  });

  test('a year has more slides than a month, a month more than a week, none too many', () {
    final rows = [
      for (var d = 340; d >= 0; d--)
        for (var i = 0; i < 6; i++)
          play('s${(d * 7 + i * i) % (d % 3 == 0 ? 9 : 80)}',
              artists.keys.elementAt((d + i) % 3),
              DateTime(2026, 12, 16 - d, i < 3 ? 9 : 18, i * 4),
              genre: ['Highlife', 'Afrobeats', 'Amapiano'][(d ~/ 40 + i ~/ 3) % 3],
              bpm: 90.0 + i * 6,
              energy: (i + 1) / 8),
    ];
    final slides = [
      for (final p in RecapPeriod.values)
        StoryScript.of(build(rows, now, period: p)).beats.length,
    ];
    expect(slides[1], greaterThan(slides[0]));
    expect(slides[2], greaterThan(slides[1]));
    // What belongs together shares a slide, so a year stays watchable.
    expect(slides[2], lessThanOrEqualTo(14));
    final beats = StoryScript.of(build(rows, now, period: RecapPeriod.year)).beats;
    String notes(String name) => beats.firstWhere((b) => b.name == name).notes.join('|');
    expect(notes('Your sound'), contains('Average pulse: '));
    expect(notes('Loudest day'), contains('Favourite weekday: '));
    expect(notes('Month by month'), contains('December anthem: '));
    expect(beats.every((b) => b.notes.length <= 5), isTrue);
  });

  test('the year is told from the year, not from a week or from before it', () {
    final rows = [
      // Only on record before the year.
      play('za', 'Tyla', DateTime(2025, 11, 1), genre: 'Amapiano'),
      for (var i = 0; i < 40; i++)
        play('s$i', i < 30 ? 'Fameye' : 'Rema', DateTime(2026, 3, 1 + i ~/ 2, 13, i % 2 * 5),
            bpm: i < 4 ? 150 : 0),
      // The same song as another upload.
      for (var i = 0; i < 3; i++)
        {...play(i == 0 ? 'x' : 'y', 'Rema', DateTime(2026, 4, 1 + i, 13)), 'title': 'Calm Down'},
      // Started at eleven, and never quiet for an hour until 6:10.
      for (var i = 0; i < 15; i++)
        play('n$i', 'Fameye', DateTime(2026, 5, 1, 23).add(Duration(minutes: i * 30 + (i == 14 ? 10 : 0)))),
      // An early start is a morning, not a late night.
      play('m', 'Rema', DateTime(2026, 5, 9, 7)),
    ];
    final events = [
      for (var i = 0; i < 12; i++)
        ev('e$i', 'Rema', DateTime(2026, 12, 16, 9, i * 4), done: i < 6),
    ];
    final beats = StoryScript.of(build(rows, now,
            period: RecapPeriod.year, events: events)).beats;
    String all(String name) {
      final b = beats.firstWhere((b) => b.name == name);
      return '${b.lead} ${b.key} ${b.tail} ${b.notes.join('|')}';
    }

    expect(all('Places'), contains('2 countries From Ghana and Nigeria.'));
    expect(all('Most played'), contains('Calm Down Rema, 3 times.'));
    final petals = StoryScript.of(build([
      for (var i = 0; i < 35; i++) play('p', 'Rema', DateTime(2026, 12, 1, 9 + i ~/ 5, i)),
      play('q', 'Rema', DateTime(2026, 12, 1, 8)),
    ], now)).beats.firstWhere((b) => b.name == 'Most played');
    expect(petals.tail, 'Rema, 35 times. One petal for every 3 plays.');
    expect((petals.figure as PetalsFigure).petals, 12);
    expect(all('Your hours'), contains('Latest night: until 6:10 am'));
    // Twelve logged songs and four measured ones don't speak for the year.
    final said = [for (final b in beats) all(b.name)].join();
    expect(beats.map((b) => b.name), isNot(contains('You and the DJ')));
    expect(said, isNot(contains('Heard to the end')));
    expect(said, isNot(contains('bpm')));
  });

  test('where next shares the genre of the artists played most', () {
    ArtistFacts? facts(String a) => switch (a.toLowerCase()) {
          'kendrick' => (country: 'US', genres: ['Conscious Hip-Hop', 'Hip-Hop', 'Boom Bap']),
          'jay' => (country: 'GH', genres: ['Hip-Hop']),
          _ => null,
        };
    final s = RecapInsights.build(
      rows: [
        for (var i = 0; i < 5; i++)
          play('k$i', 'Kendrick', DateTime(2026, 12, 1 + i), genre: 'Conscious Hip-Hop'),
        for (var i = 0; i < 4; i++)
          {...play('j$i', 'Jay', DateTime(2026, 12, 1 + i), genre: 'Hip-Hop'),
            'author': 'Jay', 'title': 'Song $i (feat. Guest & Thought)'},
        play('t', 'Thought', DateTime(2026, 12, 9), genre: 'Conscious Hip-Hop'),
      ],
      period: RecapPeriod.month,
      artistLookup: facts,
      neighbors: (_) => const {},
      curatedArtists: [
        (name: 'Guest', country: 'GH', genres: ['Hip-Hop']),
        (name: 'Thought', country: 'US', genres: ['Conscious Hip-Hop', 'Hip-Hop', 'Boom Bap']),
        (name: 'Far', country: 'US', genres: ['Conscious Hip-Hop', 'Pop']),
        (name: 'Marseille', country: 'FR', genres: ['Conscious Hip-Hop', 'Hip-Hop', 'Boom Bap']),
        (name: 'Talib', country: 'US', genres: ['Conscious Hip-Hop', 'Hip-Hop']),
      ],
      now: now,
    );
    expect(s.closest,
        (name: 'Talib', genre: 'Conscious Hip-Hop', like: 'Kendrick', plays: 5));
  });

  test('the longest sitting ends at the first real break', () {
    final rows = [
      for (var i = 0; i < 4; i++) play('a$i', 'Rema', DateTime(2026, 12, 1, 9, i * 4)),
      for (var i = 0; i < 7; i++) play('b$i', 'Rema', DateTime(2026, 12, 1, 20, i * 4)),
    ];
    final s = StoryScript.longestSitting(rows)!;
    expect(s.songs, 7);
    expect(s.start, DateTime(2026, 12, 1, 20));
  });

  test('status parts cover the whole story and stay under a minute', () {
    final export = StoryExport(
        StoryScript('x', [
          for (var i = 0; i < 19; i++)
            const StoryBeat(name: 'n', lead: 'a', key: 'b', tail: 'c'),
        ], const StoryBeat(name: 'e', lead: 'a', key: 'b', tail: 'c')),
        const {},
        1);
    final one = export.cuts(parts: false), cuts = export.cuts(parts: true);
    expect(one, hasLength(2));
    expect(cuts.first, 0);
    expect(cuts.last, one.last);
    for (var i = 1; i < cuts.length; i++) {
      final seconds = (cuts[i] - cuts[i - 1]) / StoryExport.fps;
      expect(seconds, inInclusiveRange(5, StoryExport.partSeconds));
    }
  });

  test('every figure draws at phone and status sizes', () {
    const song = StorySong(id: 'a', title: 'A', artist: 'B');
    const figures = <StoryFigure>[
      PluckFigure(song),
      PetalsFigure(40, song),
      DayRingFigure([0, 0, 0, 0, 0, 0, 0, 0, 5, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
      DaysFigure([(label: 'Mon', plays: 0), (label: 'Tue', plays: 3)]),
      RouteFigure(['Ghana', 'Nigeria']),
      StemsFigure([(label: 'A', plays: 2), (label: 'B', plays: 1)]),
      LanesFigure('You', 'DJ', 1),
      LoopsFigure(1),
      StrokesFigure(0),
      StepFigure('Sep', 'Now', 0, 0),
      BarsFigure([(label: 'Afrobeats', plays: 1)]),
      HeartbeatFigure(1),
      CalmToWildFigure('A', 'B', 0, 1),
      ArcFigure(['Mornings\nHighlife', 'Nights\nAmapiano']),
      SpiralFigure(900),
      LinksFigure(366),
      MeanderFigure(400),
      RaysFigure(1),
    ];
    for (var n = 1; n <= figures.length; n++) {
      final made = StoryScript('x', [
        for (final f in figures.take(n))
          StoryBeat(name: 'n', lead: 'One two', key: 'A very long name indeed', tail: 'Three.', figure: f),
      ], const StoryBeat(name: 'e', lead: 'a', key: 'b', tail: 'c'));
      // The video's engine gets the story packed, through the platform.
      const codec = StandardMessageCodec();
      final packed = StoryWire.pack(made);
      final script = StoryWire.unpack(
          codec.decodeMessage(codec.encodeMessage(packed)) as Map);
      expect(StoryWire.pack(script), packed);
      for (final size in const [Size(1080, 2460), Size(720, 1280)]) {
        final film = ThreadFilm(script: script, size: size, top: 60, bottom: 60);
        final clock = StoryClock(n, dwell: 1);
        for (var i = 0; i < 40; i++) {
          clock.advance(0.2);
          film.paint(Canvas(PictureRecorder()), clock);
        }
      }
    }
  });
}

import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/core/services/listening_event_log.dart';
import 'package:zyp_music/core/services/listening_story.dart';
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

  test('then and now tells how the sound moved', () {
    final rows = [
      for (var i = 0; i < 10; i++)
        play('h$i', 'Fameye', DateTime(2026, 9, 1 + i), genre: 'Highlife', bpm: 100),
      for (var i = 0; i < 10; i++)
        play('a$i', 'Tyla', DateTime(2026, 12, 1 + i), genre: 'Amapiano', bpm: 114),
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
    expect(said('Places'), contains('2 countries From Ghana and Nigeria.'));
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

  test('a year has more slides than a month, a month more than a week', () {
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

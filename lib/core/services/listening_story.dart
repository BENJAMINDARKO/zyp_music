import 'dart:math';

import 'listening_event_log.dart';
import 'listening_summary.dart';
import 'recap_insights.dart';

/// A song the story can show and play.
class StorySong {
  final String id;
  final String title;
  final String artist;
  final String? thumbnailUrl;
  final int durationSeconds;
  final String? genre;
  final double? bpm;
  final double? energy;
  const StorySong({
    required this.id,
    required this.title,
    required this.artist,
    this.thumbnailUrl,
    this.durationSeconds = 0,
    this.genre,
    this.bpm,
    this.energy,
  });
}

/// What the music of a moment felt like; drives the motion behind it.
class SoundMood {
  final String? genre;
  final double? bpm;
  final double? energy;
  const SoundMood({this.genre, this.bpm, this.energy});
}

// ── Weather ──────────────────────────────────────────────────────────────

enum Sky { quiet, sunny, heatwave, storm, windy, cloudy, mild }

extension SkyWords on Sky {
  String get word => switch (this) {
        Sky.quiet => 'Quiet',
        Sky.sunny => 'Bright',
        Sky.heatwave => 'Heatwave',
        Sky.storm => 'Stormy',
        Sky.windy => 'Breezy',
        Sky.cloudy => 'Mellow',
        Sky.mild => 'Mild',
      };

  String get meaning => switch (this) {
        Sky.quiet => 'no music',
        Sky.sunny => 'high energy',
        Sky.heatwave => 'one artist on repeat',
        Sky.storm => 'loud and fast',
        Sky.windy => 'quick tempo',
        Sky.cloudy => 'calm and slow',
        Sky.mild => 'easy mix',
      };
}

class SkyDay {
  final DateTime day;
  final Sky sky;
  final int plays;
  final double? energy;
  final double? bpm;
  final int artists;
  final String? heatwaveArtist;
  const SkyDay(this.day, this.sky, this.plays, this.energy, this.bpm,
      this.artists, this.heatwaveArtist);
}

class WeatherChapter {
  final List<SkyDay> days; // oldest first, last is today
  final String forecast;
  final StorySong? song;
  const WeatherChapter(this.days, this.forecast, this.song);
  SkyDay get today => days.last;
}

// ── 24-hour clock ────────────────────────────────────────────────────────

class HourSlot {
  final int hour;
  final int plays;
  final String? genre;
  final double? bpm;
  const HourSlot(this.hour, this.plays, this.genre, this.bpm);
}

class DayPart {
  final String name; // Mornings, Afternoons, Evenings, Nights
  final String? genre;
  final double? bpm;
  final int plays;
  const DayPart(this.name, this.genre, this.bpm, this.plays);
}

class ClockChapter {
  final List<HourSlot> hours; // 24
  final List<DayPart> parts;
  final int nowHour;
  final List<StorySong> nowSongs; // what this hour usually sounds like
  const ClockChapter(this.hours, this.parts, this.nowHour, this.nowSongs);
  int get busiestHour =>
      hours.reduce((a, b) => b.plays > a.plays ? b : a).hour;
}

// ── Garden ───────────────────────────────────────────────────────────────

enum Growth { sprout, growing, steady, wilting }

class Plant {
  final String artist;
  final int plays; // all time on record
  final int recent; // last 14 days
  final int before; // the 14 days before that
  final int daysSinceLast;
  final Growth growth;
  final bool flowering; // a song or the artist is liked
  final bool rooted; // something of theirs is downloaded
  final String? thumbnailUrl;
  final String? genre;
  const Plant({
    required this.artist,
    required this.plays,
    required this.recent,
    required this.before,
    required this.daysSinceLast,
    required this.growth,
    required this.flowering,
    required this.rooted,
    this.thumbnailUrl,
    this.genre,
  });
}

class GardenChapter {
  final List<Plant> plants;
  final int weedsPulled; // dislikes and blocked artists in the period
  final StorySong? song;
  const GardenChapter(this.plants, this.weedsPulled, this.song);
  Iterable<Plant> of(Growth g) => plants.where((p) => p.growth == g);
}

// ── Passport ─────────────────────────────────────────────────────────────

class Stamp {
  final String code;
  final String country;
  final String? genre;
  final String firstArtist;
  final DateTime firstHeard;
  final int plays;
  final bool isNew; // first heard in the period
  const Stamp(this.code, this.country, this.genre, this.firstArtist,
      this.firstHeard, this.plays, this.isNew);
}

class PassportChapter {
  final List<Stamp> stamps; // in the order they were first heard
  final int genres;
  final ArtistSuggestion? nextBorder;
  final StorySong? song;
  const PassportChapter(this.stamps, this.genres, this.nextBorder, this.song);
}

// ── You and the DJ ───────────────────────────────────────────────────────

class DjChapter {
  final int yourPicks;
  final int autoPicks;
  final int smartPicks;
  final int djKept;
  final int djSkipped;
  final int youKept;
  final int youSkipped;
  final List<({String artist, String outcome})> introductions;
  final String? lesson;
  final StorySong? song;
  const DjChapter({
    required this.yourPicks,
    required this.autoPicks,
    required this.smartPicks,
    required this.djKept,
    required this.djSkipped,
    required this.youKept,
    required this.youSkipped,
    required this.introductions,
    required this.lesson,
    required this.song,
  });
  int get djPicks => autoPicks + smartPicks;
  double get djHitRate =>
      djKept + djSkipped == 0 ? 0 : djKept / (djKept + djSkipped);
  double get yourHitRate =>
      youKept + youSkipped == 0 ? 0 : youKept / (youKept + youSkipped);
}

// ── Rituals ──────────────────────────────────────────────────────────────

class Ritual {
  final String when; // "Sunday mornings"
  final String what; // "Highlife", "karaoke with Sarkodie"
  final int weeks; // distinct weeks it happened in the last 8
  final int streak; // weeks in a row up to the latest one
  final bool isNew; // only in the last 3 weeks
  final List<StorySong> songs;
  const Ritual(this.when, this.what, this.weeks, this.streak, this.isNew,
      this.songs);
}

class RitualsChapter {
  final List<Ritual> rituals;
  const RitualsChapter(this.rituals);
}

// ── Keepers and passers ─────────────────────────────────────────────────

class KeepersChapter {
  final int started;
  final int finished;
  final List<({StorySong song, int times})> quietFavourites;
  final List<StorySong> leftBehind; // liked, not heard in 60 days
  final ({String artist, int skips, int starts})? mostPassed;
  final int? usualSkipSecond; // when you usually move on
  const KeepersChapter({
    required this.started,
    required this.finished,
    required this.quietFavourites,
    required this.leftBehind,
    required this.mostPassed,
    required this.usualSkipSecond,
  });
  double get finishRate => started == 0 ? 0 : finished / started;
}

// ── Then and now ─────────────────────────────────────────────────────────

class Shift {
  final String label;
  final double then;
  final double now;
  final String unit; // '%', 'bpm', '/wk'
  const Shift(this.label, this.then, this.now, this.unit);
  double get change => now - then;
}

class ThenNowChapter {
  final String thenLabel; // "Sep"
  final String nowLabel; // "this month"
  final List<Shift> genres; // shares of the genres that moved most
  final Shift? tempo;
  final Shift? energy;
  final Shift? karaoke;
  final Shift? djShare;
  final String headline;
  final StorySong? song;
  const ThenNowChapter({
    required this.thenLabel,
    required this.nowLabel,
    required this.genres,
    required this.tempo,
    required this.energy,
    required this.karaoke,
    required this.djShare,
    required this.headline,
    required this.song,
  });
}

/// Everything behind Library > Stats and its story: eight views of one
/// listener, each worked out from what was played on this phone.
class ListeningStory {
  final ListeningSummary summary;
  final RecapInsights insights;
  final SoundMood mood;
  final List<StorySong> topSongs;
  final WeatherChapter weather;
  final ClockChapter clock;
  final GardenChapter garden;
  final PassportChapter? passport;
  final DjChapter? dj;
  final RitualsChapter rituals;
  final KeepersChapter? keepers;
  final ThenNowChapter? thenNow;

  /// A number unique to this listener's taste: motion built from it differs
  /// from one person to the next.
  final int seed;

  const ListeningStory._({
    required this.summary,
    required this.insights,
    required this.mood,
    required this.topSongs,
    required this.weather,
    required this.clock,
    required this.garden,
    required this.passport,
    required this.dj,
    required this.rituals,
    required this.keepers,
    required this.thenNow,
    required this.seed,
  });

  static const _dayMs = 86400000;
  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  static String _clean(Object? v) => (v as String?)?.trim() ?? '';
  static bool _known(String s) => s.isNotEmpty && s.toLowerCase() != 'unknown';
  static double? _bpm(Map<String, dynamic> r) {
    final b = (r['bpm'] as num?)?.toDouble() ?? 0;
    return b > 0 ? b : null;
  }

  /// Energy is only real once tempo was measured; 0.5 is the default.
  static double? _energy(Map<String, dynamic> r) =>
      _bpm(r) == null ? null : (r['energy_level'] as num?)?.toDouble();

  static double? _avg(Iterable<double?> xs) {
    final v = xs.whereType<double>().toList();
    return v.isEmpty ? null : v.reduce((a, b) => a + b) / v.length;
  }

  static String? _leader(Iterable<String> xs) {
    final c = <String, int>{};
    for (final x in xs) {
      if (_known(x)) c[x] = (c[x] ?? 0) + 1;
    }
    if (c.isEmpty) return null;
    return (c.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
        .first
        .key;
  }

  static StorySong songOf(Map<String, dynamic> r) {
    final title = _clean(r['title']);
    final author = _clean(r['author']);
    return StorySong(
      id: _clean(r['track_id']),
      title: title.isEmpty ? 'Unknown song' : title,
      artist: author.isNotEmpty ? author : _clean(r['artist_name']),
      thumbnailUrl:
          _clean(r['thumbnail_url']).isEmpty ? null : _clean(r['thumbnail_url']),
      durationSeconds: r['durationSeconds'] as int? ?? 0,
      genre: _known(_clean(r['primary_genre'])) ? _clean(r['primary_genre']) : null,
      bpm: _bpm(r),
      energy: _energy(r),
    );
  }

  /// The most played songs among [rows], most first.
  static List<StorySong> topOf(Iterable<Map<String, dynamic>> rows,
      {int take = 5}) {
    final count = <String, int>{};
    final first = <String, Map<String, dynamic>>{};
    for (final r in rows) {
      final id = _clean(r['track_id']);
      if (id.isEmpty) continue;
      count[id] = (count[id] ?? 0) + 1;
      // Keep the row that knows the most about the song.
      final had = first[id];
      if (had == null || (_bpm(had) == null && _bpm(r) != null)) first[id] = r;
    }
    final ids = count.keys.toList()
      ..sort((a, b) => count[b]!.compareTo(count[a]!));
    return [for (final id in ids.take(take)) songOf(first[id]!)];
  }

  /// Joins the Smart DJ history with the newer, fuller listening log: plays
  /// from before the log began come from the history, later ones from the
  /// log's finished songs. [trackInfo] fills in genre, tempo and energy by
  /// track id.
  static List<Map<String, dynamic>> mergePlays(
    List<Map<String, dynamic>> history,
    List<ListeningEvent> events,
    Map<String, Map<String, dynamic>> trackInfo,
  ) {
    if (events.isEmpty) return history;
    final logStart = events.map((e) => e.startedAt).reduce(min);
    return [
      for (final r in history)
        if ((r['timestamp'] as int? ?? 0) < logStart) r,
      for (final e in events)
        if (e.completed)
          {
            'track_id': e.trackId,
            'artist_name': e.artist ?? trackInfo[e.trackId]?['artist_name'] ?? 'Unknown',
            'title': e.title,
            'author': e.artist,
            'thumbnail_url': e.thumbnailUrl,
            'timestamp': e.startedAt,
            'primary_genre': trackInfo[e.trackId]?['primary_genre'] ?? 'Unknown',
            'bpm': trackInfo[e.trackId]?['bpm'] ?? 0.0,
            'energy_level': trackInfo[e.trackId]?['energy_level'] ?? 0.5,
            if (e.listenedMs > 0) 'heardSeconds': e.listenedMs ~/ 1000,
            'durationSeconds': e.durationMs > 0
                ? (e.durationMs / 1000).round()
                : trackInfo[e.trackId]?['durationSeconds'],
          },
    ];
  }

  static ListeningStory build({
    required List<Map<String, dynamic>> plays,
    required List<ListeningEvent> events,
    required RecapPeriod period,
    required ArtistLookup artistLookup,
    required NeighborLookup neighbors,
    required Iterable<({String name, String? country, List<String> genres})>
        curatedArtists,
    Map<String, Map<String, dynamic>> trackInfo = const {},
    List<Map<String, dynamic>> likedSongs = const [],
    Set<String> likedArtists = const {},
    List<Map<String, dynamic>> downloads = const [],
    List<int> dislikedAt = const [],
    DateTime? now,
  }) {
    final at = now ?? DateTime.now();
    final insights = RecapInsights.build(
      rows: plays,
      period: period,
      artistLookup: artistLookup,
      neighbors: neighbors,
      curatedArtists: curatedArtists,
      now: at,
    );
    final summary = insights.summary;
    final startMs = summary.start.millisecondsSinceEpoch;
    final nowMs = at.millisecondsSinceEpoch;
    final sorted = [...plays]..sort((a, b) =>
        (a['timestamp'] as int? ?? 0).compareTo(b['timestamp'] as int? ?? 0));
    final inPeriod = [
      for (final r in sorted)
        if ((r['timestamp'] as int? ?? 0) >= startMs &&
            (r['timestamp'] as int? ?? 0) <= nowMs)
          r,
    ];
    final periodEvents = [
      for (final e in events)
        if (e.startedAt >= startMs && e.startedAt <= nowMs) e,
    ];

    final topSongs = topOf(inPeriod);
    final mood = SoundMood(
      genre: insights.genres.isEmpty ? null : insights.genres.first.key,
      bpm: insights.avgBpm,
      energy: insights.avgEnergy,
    );
    final seed = [
      for (final a in summary.topArtists) a.title.toLowerCase(),
      for (final g in insights.genres.take(3)) g.key.toLowerCase(),
    ].join('|').codeUnits.fold<int>(17, (h, c) => (h * 31 + c) & 0x3fffffff);

    return ListeningStory._(
      summary: summary,
      insights: insights,
      mood: mood,
      topSongs: topSongs,
      weather: _weather(sorted, at),
      clock: _clock(inPeriod.isEmpty ? sorted : inPeriod, at),
      garden: _garden(sorted, at, likedSongs, likedArtists, downloads,
          dislikedAt.where((t) => t >= startMs).length),
      passport: _passport(sorted, insights, artistLookup, startMs),
      dj: _dj(periodEvents, events, trackInfo, likedSongs, downloads),
      rituals: _rituals(sorted, events, at),
      keepers: _keepers(periodEvents, events, sorted, likedSongs, at),
      thenNow: _thenNow(sorted, events, at),
      seed: seed,
    );
  }

  // ── Weather ────────────────────────────────────────────────────────────

  static WeatherChapter _weather(List<Map<String, dynamic>> rows, DateTime at) {
    final today = DateTime(at.year, at.month, at.day);
    final byDay = <DateTime, List<Map<String, dynamic>>>{};
    for (final r in rows) {
      final d = DateTime.fromMillisecondsSinceEpoch(r['timestamp'] as int);
      byDay.putIfAbsent(DateTime(d.year, d.month, d.day), () => []).add(r);
    }
    SkyDay dayOf(DateTime day) {
      final rs = byDay[day] ?? const [];
      if (rs.isEmpty) return SkyDay(day, Sky.quiet, 0, null, null, 0, null);
      final energy = _avg(rs.map(_energy));
      final bpm = _avg(rs.map(_bpm));
      final artists = <String, int>{};
      for (final r in rs) {
        final a = _clean(r['artist_name']);
        if (_known(a)) artists[a] = (artists[a] ?? 0) + 1;
      }
      final top = artists.entries.isEmpty
          ? null
          : artists.entries.reduce((a, b) => b.value > a.value ? b : a);
      final Sky sky;
      if (top != null && top.value >= 6 && top.value / rs.length >= 0.5) {
        sky = Sky.heatwave;
      } else if ((energy ?? 0) >= 0.7 && (bpm ?? 0) >= 120) {
        sky = Sky.storm;
      } else if ((energy ?? 0) >= 0.6) {
        sky = Sky.sunny;
      } else if ((bpm ?? 0) >= 118) {
        sky = Sky.windy;
      } else if ((energy != null && energy < 0.4) ||
          (bpm != null && bpm < 95)) {
        sky = Sky.cloudy;
      } else {
        sky = Sky.mild;
      }
      return SkyDay(day, sky, rs.length, energy, bpm, artists.length,
          sky == Sky.heatwave ? top!.key : null);
    }

    final days = [
      for (var i = 13; i >= 0; i--)
        dayOf(DateTime(today.year, today.month, today.day - i)),
    ];

    // Forecast: how tomorrow's weekday has sounded before.
    final tomorrow = today.add(const Duration(days: 1));
    final same = [
      for (final e in byDay.entries)
        if (e.key.weekday == tomorrow.weekday) dayOf(e.key),
    ];
    final weekday = ListeningSummary.weekdayNames[tomorrow.weekday - 1];
    String forecast;
    if (same.isEmpty) {
      forecast = 'No ${weekday}s on record yet, so tomorrow is open sky.';
    } else {
      final sky = _leaderSky(same.map((d) => d.sky));
      final plays = same.map((d) => d.plays).reduce((a, b) => a + b) ~/
          same.length;
      forecast = sky == Sky.quiet
          ? '${weekday}s are usually quiet for you.'
          : 'Tomorrow is $weekday: usually ${sky.word.toLowerCase()} '
              '(${sky.meaning}), around $plays songs.';
    }

    // The song of the brightest recent day.
    final brightest = days.where((d) => d.plays > 0).fold<SkyDay?>(
        null,
        (best, d) =>
            best == null || (d.energy ?? 0) > (best.energy ?? 0) ? d : best);
    final song = brightest == null
        ? null
        : topOf(byDay[brightest.day]!, take: 1).firstOrNull;
    return WeatherChapter(days, forecast, song);
  }

  static Sky _leaderSky(Iterable<Sky> skies) {
    final c = <Sky, int>{};
    for (final s in skies) {
      c[s] = (c[s] ?? 0) + 1;
    }
    return c.entries.reduce((a, b) => b.value > a.value ? b : a).key;
  }

  // ── Clock ──────────────────────────────────────────────────────────────

  static ClockChapter _clock(List<Map<String, dynamic>> rows, DateTime at) {
    final byHour = List.generate(24, (_) => <Map<String, dynamic>>[]);
    for (final r in rows) {
      byHour[DateTime.fromMillisecondsSinceEpoch(r['timestamp'] as int).hour]
          .add(r);
    }
    final hours = [
      for (var h = 0; h < 24; h++)
        HourSlot(
          h,
          byHour[h].length,
          _leader(byHour[h].map((r) => _clean(r['primary_genre']))),
          _avg(byHour[h].map(_bpm)),
        ),
    ];
    DayPart part(String name, List<int> hs) {
      final rs = [for (final h in hs) ...byHour[h]];
      return DayPart(
        name,
        _leader(rs.map((r) => _clean(r['primary_genre']))),
        _avg(rs.map(_bpm)),
        rs.length,
      );
    }

    final parts = [
      part('Mornings', [5, 6, 7, 8, 9, 10, 11]),
      part('Afternoons', [12, 13, 14, 15, 16]),
      part('Evenings', [17, 18, 19, 20, 21]),
      part('Nights', [22, 23, 0, 1, 2, 3, 4]),
    ];
    final h = at.hour;
    final near = [
      for (final d in [0, -1, 1]) ...byHour[(h + d + 24) % 24],
    ];
    return ClockChapter(hours, parts, h, topOf(near));
  }

  // ── Garden ─────────────────────────────────────────────────────────────

  static GardenChapter _garden(
    List<Map<String, dynamic>> rows,
    DateTime at,
    List<Map<String, dynamic>> likedSongs,
    Set<String> likedArtists,
    List<Map<String, dynamic>> downloads,
    int weeds,
  ) {
    final nowMs = at.millisecondsSinceEpoch;
    final liked = {
      ...likedArtists.map((a) => a.toLowerCase()),
      for (final s in likedSongs)
        RecapInsights.leadArtist(_clean(s['author'])).toLowerCase(),
    };
    final rooted = {
      for (final d in downloads)
        RecapInsights.leadArtist(_clean(d['author'])).toLowerCase(),
    };
    final stats = <String, ({List<int> ts, Map<String, dynamic> row})>{};
    for (final r in rows) {
      final a = RecapInsights.leadArtist(_clean(r['artist_name']));
      if (!_known(a)) continue;
      final k = a.toLowerCase();
      final s = stats[k] ??= (ts: <int>[], row: r);
      s.ts.add(r['timestamp'] as int);
    }
    final plants = <Plant>[];
    for (final e in stats.entries) {
      final ts = e.value.ts;
      final recent = ts.where((t) => nowMs - t <= 14 * _dayMs).length;
      final before = ts
          .where((t) => nowMs - t > 14 * _dayMs && nowMs - t <= 28 * _dayMs)
          .length;
      final first = ts.reduce(min);
      final last = ts.reduce(max);
      final since = (nowMs - last) ~/ _dayMs;
      final Growth g;
      if (nowMs - first <= 14 * _dayMs) {
        g = Growth.sprout;
      } else if (since >= 10) {
        g = Growth.wilting;
      } else if (recent > before) {
        g = Growth.growing;
      } else {
        g = Growth.steady;
      }
      final row = e.value.row;
      plants.add(Plant(
        artist: RecapInsights.leadArtist(_clean(row['artist_name'])),
        plays: ts.length,
        recent: recent,
        before: before,
        daysSinceLast: since,
        growth: g,
        flowering: liked.contains(e.key),
        rooted: rooted.contains(e.key),
        thumbnailUrl: _clean(row['thumbnail_url']).isEmpty
            ? null
            : _clean(row['thumbnail_url']),
        genre: _known(_clean(row['primary_genre']))
            ? _clean(row['primary_genre'])
            : null,
      ));
    }
    // What's alive now first, then the ones fading that once mattered.
    double weight(Plant p) =>
        p.recent * 2.0 + p.plays + (p.growth == Growth.wilting ? -1 : 0);
    plants.sort((a, b) => weight(b).compareTo(weight(a)));
    final shown = [
      ...plants.where((p) => p.growth != Growth.wilting).take(7),
      ...plants.where((p) => p.growth == Growth.wilting && p.plays >= 3).take(2),
    ];
    final grower = shown.where((p) => p.growth == Growth.growing).firstOrNull ??
        shown.firstOrNull;
    final song = grower == null
        ? null
        : topOf(rows.where((r) =>
                RecapInsights.leadArtist(_clean(r['artist_name']))
                    .toLowerCase() ==
                grower.artist.toLowerCase()), take: 1)
            .firstOrNull;
    return GardenChapter(shown, weeds, song);
  }

  // ── Passport ───────────────────────────────────────────────────────────

  static PassportChapter? _passport(
    List<Map<String, dynamic>> rows,
    RecapInsights insights,
    ArtistLookup lookup,
    int startMs,
  ) {
    final stamps = <String, Stamp>{};
    final plays = <String, int>{};
    final cache = <String, ArtistFacts?>{};
    final firstRow = <String, Map<String, dynamic>>{};
    for (final r in rows) {
      final artist = RecapInsights.leadArtist(_clean(r['artist_name']));
      if (!_known(artist)) continue;
      final f = cache.putIfAbsent(artist.toLowerCase(), () => lookup(artist));
      final code = f?.country;
      if (code == null || RecapInsights.countryName(code) == null) continue;
      plays[code] = (plays[code] ?? 0) + 1;
      if (stamps.containsKey(code)) continue;
      final ts = r['timestamp'] as int;
      final g = _clean(r['primary_genre']);
      firstRow[code] = r;
      stamps[code] = Stamp(
        code,
        RecapInsights.countryName(code)!,
        _known(g) ? g : (f!.genres.isEmpty ? null : f.genres.first),
        artist,
        DateTime.fromMillisecondsSinceEpoch(ts),
        0,
        ts >= startMs,
      );
    }
    if (stamps.isEmpty) return null;
    final list = [
      for (final s in stamps.values)
        Stamp(s.code, s.country, s.genre, s.firstArtist, s.firstHeard,
            plays[s.code]!, s.isNew),
    ];
    final genres = rows
        .map((r) => _clean(r['primary_genre']))
        .where(_known)
        .toSet()
        .length;
    final newest = list.lastWhere((s) => s.isNew, orElse: () => list.last);
    final song = topOf(rows.where((r) {
      final a = RecapInsights.leadArtist(_clean(r['artist_name']));
      return cache[a.toLowerCase()]?.country == newest.code;
    }), take: 1)
        .firstOrNull;
    return PassportChapter(
        list, genres, insights.suggestions.firstOrNull, song);
  }

  // ── You and the DJ ─────────────────────────────────────────────────────

  static DjChapter? _dj(
    List<ListeningEvent> period,
    List<ListeningEvent> all,
    Map<String, Map<String, dynamic>> info,
    List<Map<String, dynamic>> likedSongs,
    List<Map<String, dynamic>> downloads,
  ) {
    if (period.isEmpty) return null;
    var you = 0, auto = 0, smart = 0, djKept = 0, djSkip = 0;
    var youKept = 0, youSkip = 0;
    final skippedGenres = <String, int>{};
    final djGenres = <String, int>{};
    for (final e in period) {
      switch (e.source) {
        case PlaySource.you:
          you++;
          e.completed ? youKept++ : youSkip++;
        case PlaySource.autoDj || PlaySource.smartDj:
          e.source == PlaySource.autoDj ? auto++ : smart++;
          e.completed ? djKept++ : djSkip++;
          final g = _clean(info[e.trackId]?['primary_genre']);
          if (_known(g)) {
            djGenres[g] = (djGenres[g] ?? 0) + 1;
            if (!e.completed) skippedGenres[g] = (skippedGenres[g] ?? 0) + 1;
          }
      }
    }
    if (auto + smart == 0 && you < 5) return null;

    // Artists the DJ brought first, and what the listener did with them.
    final firstBy = <String, ListeningEvent>{};
    for (final e in all) {
      final a = RecapInsights.leadArtist(e.artist ?? '').toLowerCase();
      if (!_known(a)) continue;
      firstBy.putIfAbsent(a, () => e);
    }
    final likedBy = {
      for (final s in likedSongs)
        RecapInsights.leadArtist(_clean(s['author'])).toLowerCase(),
    };
    final downloadedBy = {
      for (final d in downloads)
        RecapInsights.leadArtist(_clean(d['author'])).toLowerCase(),
    };
    final intros = <({String artist, String outcome})>[];
    for (final e in firstBy.entries) {
      if (e.value.source == PlaySource.you) continue;
      final a = e.key;
      final later = all.where((x) =>
          x.startedAt > e.value.startedAt &&
          RecapInsights.leadArtist(x.artist ?? '').toLowerCase() == a);
      final yourself = later.where((x) => x.source == PlaySource.you).length;
      final name = RecapInsights.leadArtist(e.value.artist ?? '');
      if (downloadedBy.contains(a)) {
        intros.add((artist: name, outcome: 'you downloaded them'));
      } else if (likedBy.contains(a)) {
        intros.add((artist: name, outcome: 'you liked them'));
      } else if (yourself > 0) {
        intros.add((
          artist: name,
          outcome: 'you went back $yourself time${yourself == 1 ? '' : 's'}'
        ));
      }
    }

    String? lesson;
    final worst = skippedGenres.entries
        .where((e) => e.value >= 3 && e.value / djGenres[e.key]! >= 0.5)
        .fold<MapEntry<String, int>?>(
            null, (b, e) => b == null || e.value > b.value ? e : b);
    if (worst != null) {
      lesson = 'You pass on most ${worst.key} it picks for you.';
    } else if (djKept + djSkip >= 5) {
      final best = djGenres.entries
          .fold<MapEntry<String, int>?>(
              null, (b, e) => b == null || e.value > b.value ? e : b);
      if (best != null) lesson = 'Its ${best.key} picks land best with you.';
    }

    final introEvent = intros.isEmpty
        ? null
        : firstBy[intros.first.artist.toLowerCase()];
    final song = introEvent == null
        ? null
        : StorySong(
            id: introEvent.trackId,
            title: introEvent.title ?? 'Unknown song',
            artist: introEvent.artist ?? '',
            thumbnailUrl: introEvent.thumbnailUrl,
            durationSeconds: (introEvent.durationMs / 1000).round(),
            bpm: (info[introEvent.trackId]?['bpm'] as num?)?.toDouble(),
          );
    return DjChapter(
      yourPicks: you,
      autoPicks: auto,
      smartPicks: smart,
      djKept: djKept,
      djSkipped: djSkip,
      youKept: youKept,
      youSkipped: youSkip,
      introductions: intros.take(3).toList(),
      lesson: lesson,
      song: song,
    );
  }

  // ── Rituals ────────────────────────────────────────────────────────────

  static String _partOf(int hour) => hour >= 5 && hour < 12
      ? 'mornings'
      : hour >= 12 && hour < 17
          ? 'afternoons'
          : hour >= 17 && hour < 22
              ? 'evenings'
              : 'nights';

  /// Monday of the week [d] falls in, as a day number.
  static int _week(DateTime d) =>
      DateTime(d.year, d.month, d.day - (d.weekday - 1))
          .millisecondsSinceEpoch ~/
      (7 * _dayMs);

  static RitualsChapter _rituals(
    List<Map<String, dynamic>> rows,
    List<ListeningEvent> events,
    DateTime at,
  ) {
    final fromMs = at.millisecondsSinceEpoch - 56 * _dayMs;
    final thisWeek = _week(at);
    final slots = <String, List<Map<String, dynamic>>>{};
    for (final r in rows) {
      final ts = r['timestamp'] as int;
      if (ts < fromMs) continue;
      final d = DateTime.fromMillisecondsSinceEpoch(ts);
      final part = _partOf(d.hour);
      final weekend = d.weekday >= 6;
      final day = ListeningSummary.weekdayNames[d.weekday - 1];
      slots.putIfAbsent('$day $part', () => []).add(r);
      slots.putIfAbsent('${weekend ? 'Weekend' : 'Weekday'} $part', () => []).add(r);
    }

    ({int weeks, int streak, bool isNew}) spread(Iterable<int> ts) {
      final weeks = ts
          .map((t) => _week(DateTime.fromMillisecondsSinceEpoch(t)))
          .toSet();
      var streak = 0;
      var w = weeks.contains(thisWeek) ? thisWeek : thisWeek - 1;
      while (weeks.contains(w)) {
        streak++;
        w--;
      }
      return (
        weeks: weeks.length,
        streak: streak,
        isNew: weeks.every((x) => thisWeek - x <= 2),
      );
    }

    final found = <(double, Ritual)>[];
    final usedWhat = <String>{};
    final usedWhen = <String>{};
    final keys = slots.keys.toList()
      ..sort((a, b) {
        // A single weekday names a ritual more sharply than "weekday".
        final ga = a.startsWith('Week') ? 1 : 0;
        final gb = b.startsWith('Week') ? 1 : 0;
        return ga != gb ? ga - gb : slots[b]!.length - slots[a]!.length;
      });
    for (final key in keys) {
      final rs = slots[key]!;
      if (rs.length < 4) continue;
      // What holds the slot: a genre, else an artist.
      String? what;
      List<Map<String, dynamic>> core = const [];
      final genre = _leader(rs.map((r) => _clean(r['primary_genre'])));
      final gRows = genre == null
          ? const <Map<String, dynamic>>[]
          : rs.where((r) => _clean(r['primary_genre']) == genre).toList();
      if (genre != null && gRows.length / rs.length >= 0.4) {
        what = genre;
        core = gRows;
      } else {
        final artist = _leader(rs.map(
            (r) => RecapInsights.leadArtist(_clean(r['artist_name']))));
        final aRows = artist == null
            ? const <Map<String, dynamic>>[]
            : rs
                .where((r) =>
                    RecapInsights.leadArtist(_clean(r['artist_name'])) ==
                    artist)
                .toList();
        if (artist != null && aRows.length / rs.length >= 0.35) {
          what = artist;
          core = aRows;
        }
      }
      if (what == null) continue;
      final s = spread(core.map((r) => r['timestamp'] as int));
      if (s.weeks < 3 && !(s.isNew && s.weeks >= 2)) continue;
      final when = key.split(' ');
      final whenLabel = when[0] == 'Weekend' || when[0] == 'Weekday'
          ? '${when[0]} ${when[1]}'
          : '${when[0]} ${when[1]}';
      if (usedWhat.contains('$what ${when[1]}') ||
          usedWhen.contains(whenLabel)) {
        continue;
      }
      usedWhat.add('$what ${when[1]}');
      usedWhen.add(whenLabel);
      found.add((
        s.weeks + s.streak * 0.5,
        Ritual(whenLabel, what, s.weeks, s.streak, s.isNew, topOf(core, take: 3)),
      ));
    }

    // Singing along is a ritual of its own.
    final sung = [
      for (final e in events)
        if (e.karaoke && e.startedAt >= fromMs) e,
    ];
    if (sung.length >= 3) {
      final s = spread(sung.map((e) => e.startedAt));
      if (s.weeks >= 2) {
        final part = _leaderOf(sung.map((e) =>
            _partOf(DateTime.fromMillisecondsSinceEpoch(e.startedAt).hour)));
        final artist = _leaderOf(
            sung.map((e) => RecapInsights.leadArtist(e.artist ?? '')));
        final ids = <String, ListeningEvent>{};
        for (final e in sung) {
          ids.putIfAbsent(e.trackId, () => e);
        }
        found.add((
          s.weeks + 1.0,
          Ritual(
            'Karaoke ${part ?? 'nights'}',
            artist == null ? 'singing along' : 'singing along with $artist',
            s.weeks,
            s.streak,
            s.isNew,
            [
              for (final e in ids.values.take(3))
                StorySong(
                  id: e.trackId,
                  title: e.title ?? 'Unknown song',
                  artist: e.artist ?? '',
                  thumbnailUrl: e.thumbnailUrl,
                  durationSeconds: (e.durationMs / 1000).round(),
                ),
            ],
          ),
        ));
      }
    }
    found.sort((a, b) => b.$1.compareTo(a.$1));
    return RitualsChapter([for (final f in found.take(4)) f.$2]);
  }

  static String? _leaderOf(Iterable<String> xs) => _leader(xs);

  // ── Keepers and passers ────────────────────────────────────────────────

  static KeepersChapter? _keepers(
    List<ListeningEvent> period,
    List<ListeningEvent> all,
    List<Map<String, dynamic>> plays,
    List<Map<String, dynamic>> likedSongs,
    DateTime at,
  ) {
    final nowMs = at.millisecondsSinceEpoch;
    final lastPlayed = <String, int>{};
    for (final r in plays) {
      final id = _clean(r['track_id']);
      final ts = r['timestamp'] as int;
      if (ts > (lastPlayed[id] ?? 0)) lastPlayed[id] = ts;
    }
    for (final e in all) {
      if (e.startedAt > (lastPlayed[e.trackId] ?? 0)) {
        lastPlayed[e.trackId] = e.startedAt;
      }
    }
    final leftBehind = [
      for (final s in likedSongs)
        if (nowMs - (s['favoritedAt'] as int? ?? nowMs) > 60 * _dayMs &&
            nowMs - (lastPlayed[_clean(s['id'])] ?? 0) > 60 * _dayMs)
          StorySong(
            id: _clean(s['id']),
            title: _clean(s['title']),
            artist: _clean(s['author']),
            thumbnailUrl: _clean(s['thumbnailUrl']).isEmpty
                ? null
                : _clean(s['thumbnailUrl']),
            durationSeconds: s['durationSeconds'] as int? ?? 0,
          ),
    ];
    if (period.isEmpty && leftBehind.isEmpty) return null;

    final liked = {for (final s in likedSongs) _clean(s['id'])};
    final byTrack = <String, List<ListeningEvent>>{};
    for (final e in all) {
      byTrack.putIfAbsent(e.trackId, () => []).add(e);
    }
    final quiet = <({StorySong song, int times})>[];
    for (final e in byTrack.entries) {
      final done = e.value.where((x) => x.completed).length;
      if (liked.contains(e.key) || done < 3 || done < e.value.length) continue;
      final x = e.value.last;
      quiet.add((
        song: StorySong(
          id: x.trackId,
          title: x.title ?? 'Unknown song',
          artist: x.artist ?? '',
          thumbnailUrl: x.thumbnailUrl,
          durationSeconds: (x.durationMs / 1000).round(),
        ),
        times: done,
      ));
    }
    quiet.sort((a, b) => b.times.compareTo(a.times));

    final starts = <String, int>{};
    final skips = <String, int>{};
    final skipAt = <int>[];
    for (final e in period) {
      final a = RecapInsights.leadArtist(e.artist ?? '');
      if (!_known(a)) continue;
      starts[a] = (starts[a] ?? 0) + 1;
      if (e.skipped) {
        skips[a] = (skips[a] ?? 0) + 1;
        skipAt.add(e.listenedMs ~/ 1000);
      }
    }
    ({String artist, int skips, int starts})? passed;
    for (final e in skips.entries) {
      if (e.value < 3) continue;
      if (passed == null || e.value > passed.skips) {
        passed = (artist: e.key, skips: e.value, starts: starts[e.key]!);
      }
    }
    skipAt.sort();
    return KeepersChapter(
      started: period.length,
      finished: period.where((e) => e.completed).length,
      quietFavourites: quiet.take(3).toList(),
      leftBehind: leftBehind.take(4).toList(),
      mostPassed: passed,
      usualSkipSecond: skipAt.length >= 3 ? skipAt[skipAt.length ~/ 2] : null,
    );
  }

  // ── Then and now ───────────────────────────────────────────────────────

  static ThenNowChapter? _thenNow(
    List<Map<String, dynamic>> rows,
    List<ListeningEvent> events,
    DateTime at,
  ) {
    if (rows.length < 20) return null;
    final nowMs = at.millisecondsSinceEpoch;
    final firstMs = rows.first['timestamp'] as int;
    final span = nowMs - firstMs;
    if (span < 21 * _dayMs) return null;
    // "Now" is the last 30 days (or the last third of a shorter record);
    // "then" is the same length of time at the start of the record.
    final window = min(30 * _dayMs, span ~/ 3);
    final nowRows =
        rows.where((r) => (r['timestamp'] as int) >= nowMs - window).toList();
    final thenRows =
        rows.where((r) => (r['timestamp'] as int) < firstMs + window).toList();
    if (nowRows.length < 5 || thenRows.length < 5) return null;

    Map<String, double> shares(List<Map<String, dynamic>> rs) {
      final c = <String, int>{};
      var n = 0;
      for (final r in rs) {
        final g = _clean(r['primary_genre']);
        if (!_known(g)) continue;
        c[g] = (c[g] ?? 0) + 1;
        n++;
      }
      return {for (final e in c.entries) e.key: e.value / max(n, 1) * 100};
    }

    final a = shares(thenRows), b = shares(nowRows);
    final genreShifts = [
      for (final g in {...a.keys, ...b.keys}) Shift(g, a[g] ?? 0, b[g] ?? 0, '%'),
    ]..sort((x, y) => y.change.abs().compareTo(x.change.abs()));

    Shift? measured(String label, double? Function(Map<String, dynamic>) f,
        String unit, double scale) {
      final x = _avg(thenRows.map(f)), y = _avg(nowRows.map(f));
      return x == null || y == null ? null : Shift(label, x * scale, y * scale, unit);
    }

    final tempo = measured('Tempo', _bpm, 'bpm', 1);
    final energy = measured('Energy', _energy, '%', 100);

    Shift? perWeek(String label, bool Function(ListeningEvent) f) {
      if (events.isEmpty) return null;
      final logStart = events.first.startedAt;
      if (nowMs - logStart < 14 * _dayMs) return null;
      final half = logStart + (nowMs - logStart) ~/ 2;
      final weeks = max(1, (half - logStart) / (7 * _dayMs));
      final x = events.where((e) => e.startedAt < half && f(e)).length / weeks;
      final y = events.where((e) => e.startedAt >= half && f(e)).length / weeks;
      return Shift(label, x, y, '/wk');
    }

    final karaoke = perWeek('Karaoke', (e) => e.karaoke);
    Shift? djShare;
    if (events.length >= 20 &&
        nowMs - events.first.startedAt >= 14 * _dayMs) {
      final half = events.first.startedAt +
          (nowMs - events.first.startedAt) ~/ 2;
      double share(Iterable<ListeningEvent> es) {
        final l = es.toList();
        return l.isEmpty
            ? 0
            : l.where((e) => e.source != PlaySource.you).length / l.length * 100;
      }

      djShare = Shift(
          'DJ picks',
          share(events.where((e) => e.startedAt < half)),
          share(events.where((e) => e.startedAt >= half)),
          '%');
    }

    final moves = <String>[];
    final up = genreShifts.where((s) => s.change >= 10).firstOrNull;
    final down = genreShifts.where((s) => s.change <= -10).firstOrNull;
    if (up != null && down != null) {
      moves.add('moved from ${down.label} toward ${up.label}');
    } else if (up != null) {
      moves.add('leaned into ${up.label}');
    } else if (down != null) {
      moves.add('stepped back from ${down.label}');
    }
    if (tempo != null && tempo.change.abs() >= 5) {
      moves.add('got ${tempo.change.abs().round()} bpm '
          '${tempo.change > 0 ? 'faster' : 'slower'}');
    }
    if (karaoke != null && karaoke.now >= 1 && karaoke.now >= karaoke.then * 2) {
      moves.add('sing along more');
    }
    final headline = moves.isEmpty
        ? 'Your sound has held steady.'
        : 'You ${_joinWords(moves)}.';
    final thenDate = DateTime.fromMillisecondsSinceEpoch(firstMs);
    return ThenNowChapter(
      thenLabel: '${_months[thenDate.month - 1]} ${thenDate.day}',
      nowLabel: 'Now',
      genres: genreShifts.take(3).toList(),
      tempo: tempo,
      energy: energy,
      karaoke: karaoke,
      djShare: djShare,
      headline: headline,
      song: topOf(nowRows, take: 1).firstOrNull,
    );
  }

  static String _joinWords(List<String> xs) => xs.length == 1
      ? xs.first
      : '${xs.sublist(0, xs.length - 1).join(', ')} and ${xs.last}';
}

import 'dart:math';

import 'listening_event_log.dart';
import 'listening_summary.dart';
import 'genre_families.dart';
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

  /// Times played among the songs it was picked from; 0 when not counted.
  final int plays;
  const StorySong({
    required this.id,
    required this.title,
    required this.artist,
    this.thumbnailUrl,
    this.durationSeconds = 0,
    this.genre,
    this.bpm,
    this.energy,
    this.plays = 0,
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

  /// Songs were played, but none has had its sound measured.
  bool get unmeasured =>
      plays > 0 && sky == Sky.mild && energy == null && bpm == null;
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

enum Growth { sprout, growing, steady, fading, wilting }

class Plant {
  final String artist;
  final int plays; // in the past year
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
  final String firstArtist;
  final String topArtist; // most played
  final DateTime firstHeard;
  final int plays;
  final bool isNew; // first heard in the period
  final bool older; // also heard more than a year ago
  const Stamp(this.code, this.country, this.firstArtist, this.topArtist,
      this.firstHeard, this.plays, this.isNew,
      {this.older = false});
}

class PassportChapter {
  final List<Stamp> stamps; // the past year, by when first heard
  final int unplaced; // plays by artists whose country isn't known
  final ArtistSuggestion? nextBorder;
  final StorySong? song;
  const PassportChapter(
      this.stamps, this.unplaced, this.nextBorder, this.song);

  /// The same stamps, most played first.
  List<Stamp> get byPlays =>
      [...stamps]..sort((a, b) => b.plays.compareTo(a.plays));

  int get placed => stamps.fold(0, (n, s) => n + s.plays);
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

  /// When the counting began, if that was after the period did.
  final DateTime? since;
  const DjChapter({
    this.since,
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

  /// When most of the last eight weeks' plays were ("weekday afternoons"),
  /// said when no sound has a time of its own.
  final ({String when, int plays, int of})? busiest;
  const RitualsChapter(this.rituals, {this.busiest});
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

  /// What it compares, when not the chapter's own two dates.
  final String? note;
  const Shift(this.label, this.then, this.now, this.unit, {this.note});
  double get change => now - then;
}

class ThenNowChapter {
  final int days; // how long each side is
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
    required this.days,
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

  /// The past year's plays, oldest first, each under the act it counts for.
  final List<Map<String, dynamic>> plays;

  const ListeningStory._({
    required this.plays,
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

  /// The most played songs of [artist], as named in the garden.
  List<StorySong> songsBy(String artist, {int take = 10}) =>
      topOf(plays.where((r) => _clean(r['artist_name']) == artist), take: take);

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

  /// Average tempo of [rs], when enough of them were measured to say.
  static double? _tempo(List<Map<String, dynamic>> rs) =>
      rs.where((r) => _bpm(r) != null).length * 5 < rs.length
          ? null
          : _avg(rs.map(_bpm));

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

  /// The genre that stands for [xs]: the most common one of the biggest
  /// family, so Ghanaian and Nigerian Afrobeats don't lose to a smaller genre
  /// for being counted apart.
  static String? _sound(Iterable<String> xs) {
    final families = <Object, List<String>>{};
    for (final x in xs.where(_known)) {
      (families[familiesOf([x]).firstOrNull ?? x] ??= []).add(x);
    }
    if (families.isEmpty) return null;
    return _leader(
        families.values.reduce((a, b) => b.length > a.length ? b : a));
  }

  static StorySong songOf(Map<String, dynamic> r, {int plays = 0}) {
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
      plays: plays,
    );
  }

  /// The most played songs among [rows], most first.
  static List<StorySong> topOf(Iterable<Map<String, dynamic>> rows,
      {int take = 5}) {
    final count = <String, int>{};
    final last = <String, int>{};
    final uploads = <String, Map<String, int>>{};
    final first = <String, Map<String, dynamic>>{};
    final songOfId = ListeningSummary.songKeys(rows);
    for (final r in rows) {
      final id = _clean(r['track_id']);
      if (id.isEmpty) continue;
      final song = songOfId[r['track_id']]!;
      count[song] = (count[song] ?? 0) + 1;
      last[song] = max(last[song] ?? 0, r['timestamp'] as int? ?? 0);
      (uploads[song] ??= {}).update(id, (n) => n + 1, ifAbsent: () => 1);
      // Keep the row that knows the most about the song.
      final had = first[id];
      if (had == null || (_bpm(had) == null && _bpm(r) != null)) first[id] = r;
    }
    // Of two played as often, the one heard last comes first.
    final songs = count.keys.toList()
      ..sort((a, b) => count[a] != count[b]
          ? count[b]!.compareTo(count[a]!)
          : last[b]!.compareTo(last[a]!));
    // Shown and played as the upload heard most.
    Map<String, dynamic> best(String song) => first[uploads[song]!
        .entries
        .reduce((a, b) => b.value > a.value ? b : a)
        .key]!;
    return [
      for (final s in songs.take(take)) songOf(best(s), plays: count[s]!),
    ];
  }

  /// Joins the Smart DJ history with the newer, fuller listening log: plays
  /// the log doesn't have come from the history, the others from the log's
  /// finished songs. [trackInfo] fills in genre, tempo and energy by
  /// track id.
  static List<Map<String, dynamic>> mergePlays(
    List<Map<String, dynamic>> history,
    List<ListeningEvent> events,
    Map<String, Map<String, dynamic>> trackInfo,
  ) {
    if (events.isEmpty) return history;
    final logStart = events.map((e) => e.startedAt).reduce(min);
    final logged = <String, List<int>>{};
    for (final e in events) {
      (logged[e.trackId] ??= []).add(e.startedAt);
    }
    // A log restored from another phone can begin before this phone's did, so
    // a later history row goes only when the log has that song around then.
    bool inLog(Map<String, dynamic> r) {
      final ts = r['timestamp'] as int? ?? 0;
      return ts >= logStart &&
          (logged[r['track_id']] ?? const [])
              .any((t) => (t - ts).abs() <= _dayMs);
    }

    return [
      for (final r in history)
        if (!inLog(r)) r,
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

  /// [events] with a song that was left and picked up again as one listen: the
  /// app logs it anew after a restart or when it is resumed, and the first part
  /// would look like a skip.
  static List<ListeningEvent> joinResumed(List<ListeningEvent> events) {
    final out = <ListeningEvent>[];
    for (final e in [...events]..sort((a, b) => a.startedAt.compareTo(b.startedAt))) {
      final last = out.lastOrNull;
      if (last == null ||
          last.completed ||
          last.trackId != e.trackId ||
          e.startedAt - last.startedAt > _dayMs ~/ 2) {
        out.add(e);
        continue;
      }
      // Older versions logged how far into the song it was, not what was heard
      // since, so a bigger number already holds the first part.
      final heard = e.listenedMs >= last.listenedMs
          ? e.listenedMs
          : e.listenedMs + last.listenedMs;
      final length = max(e.durationMs, last.durationMs);
      out.last = ListeningEvent(
        trackId: last.trackId,
        title: last.title,
        artist: last.artist,
        thumbnailUrl: last.thumbnailUrl,
        startedAt: last.startedAt,
        listenedMs: length > 0 ? min(heard, length) : heard,
        durationMs: length,
        completed: e.completed,
        source: last.source,
        liveDj: last.liveDj,
        lyrics: last.lyrics || e.lyrics,
        karaoke: last.karaoke || e.karaoke,
      );
    }
    return out;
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
    bool Function(String tag)? isGenre,
    DateTime? now,
  }) {
    final at = now ?? DateTime.now();
    final tidy = PlayTidier(artistLookup, isGenre: isGenre);
    plays = tidy.rows(plays);
    events = [
      for (final e in joinResumed(events)) e.countedFor(tidy.act(e.artist ?? '')),
    ];
    List<Map<String, dynamic>> credited(List<Map<String, dynamic>> songs) => [
          for (final s in songs) {...s, 'act': tidy.act(_clean(s['author']))},
        ];
    likedSongs = credited(likedSongs);
    downloads = credited(downloads);
    likedArtists = {for (final a in likedArtists) tidy.act(a)};
    trackInfo = {
      for (final e in trackInfo.entries)
        e.key: {
          ...e.value,
          'primary_genre': tidy.genreIn(e.value['primary_genre']),
        },
    };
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
    // Every section reads the past year. Older plays only keep an artist or
    // a country known from before from being called new.
    final yearMs = ListeningSummary.yearBefore(at).millisecondsSinceEpoch;
    final sorted = [
      for (final r in plays)
        if ((r['timestamp'] as int? ?? 0) >= yearMs) r,
    ]..sort((a, b) =>
        (a['timestamp'] as int? ?? 0).compareTo(b['timestamp'] as int? ?? 0));
    final older = {
      for (final r in plays)
        if ((r['timestamp'] as int? ?? 0) < yearMs)
          _clean(r['artist_name']).toLowerCase(),
    };
    events = [
      for (final e in events)
        if (e.startedAt >= yearMs) e,
    ];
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
      plays: sorted,
      summary: summary,
      insights: insights,
      mood: mood,
      topSongs: topSongs,
      weather: _weather(sorted, at),
      clock: _clock(inPeriod.isEmpty ? sorted : inPeriod, at),
      garden: _garden(sorted, older, at, likedSongs, likedArtists, downloads,
          dislikedAt.where((t) => t >= startMs).length),
      passport: _passport(sorted, older, insights, artistLookup, startMs),
      dj: _dj(periodEvents, events, sorted, older, trackInfo, likedSongs, downloads,
          startMs),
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
    final measured = rows.where((r) => _bpm(r) != null).toList();
    final usualEnergy = measured.length < 30 ? null : _avg(measured.map(_energy));
    final usualBpm = measured.length < 30 ? null : _avg(measured.map(_bpm));
    SkyDay dayOf(DateTime day) {
      final rs = byDay[day] ?? const [];
      if (rs.isEmpty) return SkyDay(day, Sky.quiet, 0, null, null, 0, null);
      // A song or two can't speak for a whole day.
      final read = rs.where((r) => _bpm(r) != null).length;
      final enough = read >= min(3, rs.length) && read * 4 >= rs.length;
      final energy = enough ? _avg(rs.map(_energy)) : null;
      final bpm = enough ? _avg(rs.map(_bpm)) : null;
      // How far from the listener's usual sound. A day of many songs averages
      // out near the middle, so against fixed marks every day would be mild.
      final lift = read >= 5 && usualEnergy != null && energy != null
          ? energy - usualEnergy
          : 0.0;
      final pace = read >= 5 && usualBpm != null && bpm != null ? bpm - usualBpm : 0.0;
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
      } else if ((energy ?? 0) >= 0.7 && (bpm ?? 0) >= 120 ||
          lift >= 0.06 && pace >= 6) {
        sky = Sky.storm;
      } else if ((energy ?? 0) >= 0.6 || lift >= 0.06) {
        sky = Sky.sunny;
      } else if ((bpm ?? 0) >= 118 || pace >= 6) {
        sky = Sky.windy;
      } else if ((energy != null && energy < 0.4) ||
          (bpm != null && bpm < 95) ||
          lift <= -0.06 ||
          pace <= -6) {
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
    // The last eight of them since the record began, silent ones too.
    final tomorrow = DateTime(today.year, today.month, today.day + 1);
    final firstDay = byDay.isEmpty
        ? today
        : byDay.keys.reduce((a, b) => b.isBefore(a) ? b : a);
    final same = <SkyDay>[];
    for (var w = 1; w <= 8; w++) {
      final d = DateTime(tomorrow.year, tomorrow.month, tomorrow.day - 7 * w);
      if (d.isBefore(firstDay)) break;
      same.add(dayOf(d));
    }
    final weekday = ListeningSummary.weekdayNames[tomorrow.weekday - 1];
    String forecast;
    if (same.isEmpty) {
      forecast = 'No ${weekday}s on record yet, so tomorrow is open sky.';
    } else {
      final heard = same.where((d) => d.plays > 0).toList();
      if (heard.length * 2 <= same.length) {
        forecast = '${weekday}s are usually quiet for you.';
      } else {
        // The middle one, which a single huge day can't pull up.
        final counts = [for (final d in heard) d.plays]..sort();
        final plays = counts[counts.length ~/ 2];
        final songs = 'around $plays song${plays == 1 ? '' : 's'}';
        // "Usually" takes a few days that agree.
        final read = heard.where((d) => !d.unmeasured).map((d) => d.sky).toList();
        final sky = read.isEmpty ? null : _leaderSky(read);
        if (sky == null || read.length < 3 ||
            read.where((s) => s == sky).length * 2 <= read.length) {
          forecast = 'Tomorrow is $weekday: usually $songs.';
        } else {
          forecast = 'Tomorrow is $weekday: usually ${sky.word.toLowerCase()} '
              '(${sky.meaning}), $songs.';
        }
      }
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
          _sound(byHour[h].map((r) => _clean(r['primary_genre']))),
          _tempo(byHour[h]),
        ),
    ];
    DayPart part(String name, List<int> hs) {
      final rs = [for (final h in hs) ...byHour[h]];
      return DayPart(
        name,
        _sound(rs.map((r) => _clean(r['primary_genre']))),
        _tempo(rs),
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
    Set<String> older,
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
        _clean(s['act']).toLowerCase(),
    };
    final rooted = {
      for (final d in downloads)
        _clean(d['act']).toLowerCase(),
    };
    final stats = <String, ({List<int> ts, List<Map<String, dynamic>> rows})>{};
    for (final r in rows) {
      final a = _clean(r['artist_name']);
      if (!_known(a)) continue;
      final k = a.toLowerCase();
      final s = stats[k] ??= (ts: <int>[], rows: []);
      s.ts.add(r['timestamp'] as int);
      s.rows.add(r);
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
      if (nowMs - first <= 14 * _dayMs && !older.contains(e.key)) {
        g = Growth.sprout;
      } else if (since >= 10) {
        g = Growth.wilting;
      } else if (recent >= 3 && recent - before >= 2 && recent >= before * 1.25) {
        // A play more or less than last time is still steady.
        g = Growth.growing;
      } else if (before - recent >= 2 && recent <= before * 0.6) {
        g = Growth.fading;
      } else {
        g = Growth.steady;
      }
      final row = e.value.rows.first;
      final thumb = e.value.rows
          .map((r) => _clean(r['thumbnail_url']))
          .where((t) => t.isNotEmpty)
          .firstOrNull;
      plants.add(Plant(
        artist: _clean(row['artist_name']),
        plays: ts.length,
        recent: recent,
        before: before,
        daysSinceLast: since,
        growth: g,
        flowering: liked.contains(e.key),
        rooted: rooted.contains(e.key),
        thumbnailUrl: thumb,
        genre: _leader(e.value.rows.map((r) => _clean(r['primary_genre']))),
      ));
    }
    // What's alive now first, then the ones fading that once mattered.
    double weight(Plant p) =>
        p.recent * 2.0 + p.plays + (p.growth == Growth.wilting ? -1 : 0);
    plants.sort((a, b) => weight(b).compareTo(weight(a)));
    final alive = plants.where((p) => p.growth != Growth.wilting).toList();
    // Someone new can't have as many plays as the old favourites, so the
    // most played newcomer has a place of their own.
    final sprout = alive
        .skip(7)
        .where((p) => p.growth == Growth.sprout && p.plays >= 3)
        .firstOrNull;
    final hasSprout = alive.take(7).any((p) => p.growth == Growth.sprout);
    final shown = [
      if (sprout == null || hasSprout)
        ...alive.take(7)
      else ...[...alive.take(6), sprout],
      ...plants.where((p) => p.growth == Growth.wilting && p.plays >= 3).take(2),
    ];
    final grower = shown.where((p) => p.growth == Growth.growing).firstOrNull ??
        shown.firstOrNull;
    final song = grower == null
        ? null
        : topOf(rows.where((r) =>
                _clean(r['artist_name'])
                    .toLowerCase() ==
                grower.artist.toLowerCase()), take: 1)
            .firstOrNull;
    return GardenChapter(shown, weeds, song);
  }

  // ── Passport ───────────────────────────────────────────────────────────

  static PassportChapter? _passport(
    List<Map<String, dynamic>> rows,
    Set<String> older,
    RecapInsights insights,
    ArtistLookup lookup,
    int startMs,
  ) {
    final first = <String, ({String artist, int at})>{};
    final plays = <String, Map<String, int>>{};
    final cache = <String, ArtistFacts?>{};
    var unplaced = 0;
    ArtistFacts? facts(String credit) => cache.putIfAbsent(
        credit.toLowerCase(), () => RecapInsights.factsOf(credit, lookup));
    for (final r in rows) {
      final credit = _clean(r['artist_name']);
      final f = _known(credit) ? facts(credit) : null;
      final code = f?.country;
      if (code == null || RecapInsights.countryName(code) == null) {
        unplaced++;
        continue;
      }
      final by = plays.putIfAbsent(code, () => {});
      by[credit] = (by[credit] ?? 0) + 1;
      first.putIfAbsent(code, () => (artist: credit, at: r['timestamp'] as int));
    }
    if (first.isEmpty) return null;
    final before = {
      for (final a in older)
        if (_known(a)) ?facts(a)?.country,
    };
    final list = [
      for (final MapEntry(key: code, value: f) in first.entries)
        Stamp(
          code,
          RecapInsights.countryName(code)!,
          f.artist,
          plays[code]!
              .entries
              .reduce((a, b) => b.value > a.value ? b : a)
              .key,
          DateTime.fromMillisecondsSinceEpoch(f.at),
          plays[code]!.values.fold(0, (a, b) => a + b),
          f.at >= startMs && !before.contains(code),
          older: before.contains(code),
        ),
    ];
    final newest = list.lastWhere((s) => s.isNew, orElse: () => list.last);
    final song = topOf(rows.where((r) {
      return cache[_clean(r['artist_name']).toLowerCase()]?.country ==
          newest.code;
    }), take: 1)
        .firstOrNull;
    // Somewhere new, or it is no border.
    final next = insights.suggestions
        .where((a) =>
            a.country != null &&
            RecapInsights.countryName(a.country!) != null &&
            !first.containsKey(a.country))
        .firstOrNull;
    return PassportChapter(list, unplaced, next, song);
  }

  // ── You and the DJ ─────────────────────────────────────────────────────

  static DjChapter? _dj(
    List<ListeningEvent> period,
    List<ListeningEvent> all,
    List<Map<String, dynamic>> rows,
    Set<String> older,
    Map<String, Map<String, dynamic>> info,
    List<Map<String, dynamic>> likedSongs,
    List<Map<String, dynamic>> downloads,
    int startMs,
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

    // Artists the DJ brought first in the period, and what the listener did
    // with them since. Anyone played before that was no introduction.
    final firstRow = <String, int>{};
    for (final r in rows) {
      firstRow.putIfAbsent(
          _clean(r['artist_name']).toLowerCase(), () => r['timestamp'] as int);
    }
    final periodStart = period.first.startedAt;
    final firstBy = <String, ListeningEvent>{};
    for (final e in all) {
      final a = e.act.toLowerCase();
      if (!_known(a)) continue;
      firstBy.putIfAbsent(a, () => e);
    }
    bool since(List<Map<String, dynamic>> songs, String time, String act, int from) =>
        songs.any((s) =>
            _clean(s['act']).toLowerCase() == act &&
            (s[time] as int? ?? from) >= from);
    final intros = <({String artist, String outcome})>[];
    for (final e in firstBy.entries) {
      if (e.value.source == PlaySource.you) continue;
      final a = e.key;
      final met = e.value.startedAt;
      if (met < periodStart ||
          older.contains(a) ||
          (firstRow[a] ?? met) < met) {
        continue;
      }
      final later = all.where((x) =>
          x.startedAt > e.value.startedAt &&
          x.act.toLowerCase() == a);
      final yourself = later.where((x) => x.source == PlaySource.you).length;
      final name = e.value.act;
      if (since(downloads, 'downloadedAt', a, met)) {
        intros.add((artist: name, outcome: 'you downloaded them'));
      } else if (since(likedSongs, 'favoritedAt', a, met)) {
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
        .where((e) => e.value >= 3 && e.value / djGenres[e.key]! > 0.5)
        .fold<MapEntry<String, int>?>(
            null, (b, e) => b == null || e.value > b.value ? e : b);
    if (worst != null) {
      lesson = 'You pass on most ${worst.key} it picks for you.';
    } else if (djKept + djSkip >= 5) {
      double kept(MapEntry<String, int> e) =>
          1 - (skippedGenres[e.key] ?? 0) / e.value;
      final picks = djGenres.values.fold(0, (n, v) => n + v);
      final skips = skippedGenres.values.fold(0, (n, v) => n + v);
      // "Best" has to beat everything else it picked.
      bool beatsRest(MapEntry<String, int> e) {
        final others = picks - e.value;
        if (others < 3) return false;
        return kept(e) > 1 - (skips - (skippedGenres[e.key] ?? 0)) / others;
      }

      final best = djGenres.entries
          .where((e) => e.value >= 3 && kept(e) > 0.5 && beatsRest(e))
          .fold<MapEntry<String, int>?>(
              null, (b, e) => b == null || kept(e) > kept(b) ? e : b);
      if (best != null) {
        lesson = 'Its ${best.key} picks land best with you.';
      }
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
    final began = all.first.startedAt;
    return DjChapter(
      since: began > startMs ? DateTime.fromMillisecondsSinceEpoch(began) : null,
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
    // This week and the seven before it.
    final fromMs = DateTime(at.year, at.month, at.day - (at.weekday - 1) - 49)
        .millisecondsSinceEpoch;
    // The small hours belong to the night before: 1 AM on Sunday is
    // Saturday night.
    DateTime nightOf(int ts) {
      final d = DateTime.fromMillisecondsSinceEpoch(ts);
      return d.hour < 5 ? DateTime(d.year, d.month, d.day - 1, 23) : d;
    }

    final thisWeek = _week(nightOf(at.millisecondsSinceEpoch));
    final slots = <String, List<Map<String, dynamic>>>{};
    for (final r in rows) {
      final ts = r['timestamp'] as int;
      if (ts < fromMs) continue;
      final d = nightOf(ts);
      final part = _partOf(d.hour);
      final weekend = d.weekday >= 6;
      final day = ListeningSummary.weekdayNames[d.weekday - 1];
      slots.putIfAbsent('$day $part', () => []).add(r);
      slots.putIfAbsent('${weekend ? 'Weekend' : 'Weekday'} $part', () => []).add(r);
    }

    ({int weeks, int streak, bool isNew}) spread(Iterable<int> ts) {
      final weeks = ts
          .map((t) => _week(nightOf(t)))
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
      final genre = _sound(rs.map((r) => _clean(r['primary_genre'])));
      Object kind(String g) => familiesOf([g]).firstOrNull ?? g;
      final gRows = genre == null
          ? const <Map<String, dynamic>>[]
          : rs
              .where((r) => kind(_clean(r['primary_genre'])) == kind(genre))
              .toList();
      if (genre != null && gRows.length / rs.length >= 0.4) {
        final exact =
            gRows.where((r) => _clean(r['primary_genre']) == genre).length;
        what = exact >= gRows.length * 0.8
            ? genre
            : familiesOf([genre]).firstOrNull?.label ?? genre;
        core = gRows;
      } else {
        final artist = _leader(rs.map(
            (r) => _clean(r['artist_name'])));
        final aRows = artist == null
            ? const <Map<String, dynamic>>[]
            : rs
                .where((r) =>
                    _clean(r['artist_name']) ==
                    artist)
                .toList();
        if (artist != null && aRows.length / rs.length >= 0.35) {
          what = artist;
          core = aRows;
        }
      }
      if (what == null) continue;
      // A week counts when this led it, not for one such song among many.
      int weekOf(Map<String, dynamic> r) => _week(nightOf(r['timestamp'] as int));
      final inWeek = <int, int>{}, ofWeek = <int, int>{};
      for (final r in rs) {
        ofWeek.update(weekOf(r), (n) => n + 1, ifAbsent: () => 1);
      }
      for (final r in core) {
        inWeek.update(weekOf(r), (n) => n + 1, ifAbsent: () => 1);
      }
      core = [
        for (final r in core)
          if (inWeek[weekOf(r)]! >= ofWeek[weekOf(r)]! * 0.4) r,
      ];
      if (core.isEmpty) continue;
      final s = spread(core.map((r) => r['timestamp'] as int));
      // Two weeks are only a new ritual when both had a few such songs.
      final fresh = s.isNew &&
          s.weeks >= 2 &&
          core.every((r) => inWeek[weekOf(r)]! >= 3);
      if (s.weeks < 3 && !fresh) continue;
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
            sung.map((e) => e.act));
        // Named only when they really are what gets sung.
        final often = artist != null &&
            sung.where((e) => e.act == artist).length / sung.length >= 0.35;
        final ids = <String, ListeningEvent>{};
        for (final e in sung) {
          ids.putIfAbsent(e.trackId, () => e);
        }
        found.add((
          s.weeks + 1.0,
          Ritual(
            'Karaoke ${part ?? 'nights'}',
            often ? 'singing along with $artist' : 'singing along',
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
    final wide = {
      for (final e in slots.entries)
        if (e.key.startsWith('Week')) e.key: e.value.length,
    };
    final total = wide.values.fold(0, (n, v) => n + v);
    final top = wide.entries
        .fold<MapEntry<String, int>?>(null, (b, e) => b == null || e.value > b.value ? e : b);
    return RitualsChapter(
      [for (final f in found.take(4)) f.$2],
      busiest: found.isEmpty && top != null && total >= 20
          ? (when: top.key.toLowerCase(), plays: top.value, of: total)
          : null,
    );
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
    // A liked song never seen played may just be older than the record.
    final recordStart = [
      if (plays.isNotEmpty) plays.first['timestamp'] as int,
      if (all.isNotEmpty) all.first.startedAt,
    ].fold<int>(nowMs, min);
    final leftBehind = [
      for (final s in likedSongs)
        if (nowMs - (s['favoritedAt'] as int? ?? nowMs) > 60 * _dayMs &&
            nowMs - (lastPlayed[_clean(s['id'])] ?? recordStart) > 60 * _dayMs)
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
    // The same song liked as another upload is liked too.
    String nameOf(Object? title, Object? act) =>
        '${_clean(title)}|${_clean(act)}'.toLowerCase();
    final likedNames = {for (final s in likedSongs) nameOf(s['title'], s['act'])};
    final byTrack = <String, List<ListeningEvent>>{};
    for (final e in all) {
      byTrack.putIfAbsent(e.trackId, () => []).add(e);
    }
    final quiet = <({StorySong song, int times})>[];
    for (final e in byTrack.entries) {
      final done = e.value.where((x) => x.completed).length;
      if (liked.contains(e.key) ||
          likedNames.contains(nameOf(e.value.last.title, e.value.last.act)) ||
          done < 3 || done < e.value.length) continue;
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
      final a = e.act;
      if (!_known(a)) continue;
      starts[a] = (starts[a] ?? 0) + 1;
      if (e.skipped) {
        skips[a] = (skips[a] ?? 0) + 1;
        skipAt.add(e.listenedMs ~/ 1000);
      }
    }
    ({String artist, int skips, int starts})? passed;
    for (final e in skips.entries) {
      // Passing on someone means leaving their songs more often than not.
      if (e.value < 3 || e.value * 2 <= starts[e.key]!) continue;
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

    // Ghanaian and Nigerian Afrobeats are one sound here.
    String kind(String g) => familiesOf([g]).firstOrNull?.label ?? g;
    Map<String, double> shares(List<Map<String, dynamic>> rs) {
      final c = <String, int>{};
      var n = 0;
      for (final r in rs) {
        final g = kind(_clean(r['primary_genre']));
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

    // The sound moved only if it did without its biggest artist too: weeks of
    // one act are about them, not about the genre.
    double without(List<Map<String, dynamic>> rs, String genre) {
      final top = _leader(rs
          .where((r) => kind(_clean(r['primary_genre'])) == genre)
          .map((r) => _clean(r['artist_name'])));
      return shares(rs.where((r) => _clean(r['artist_name']) != top).toList())[genre] ?? 0;
    }

    bool holds(Shift s) {
      if (s.change.abs() < 5) return false;
      final rest = without(nowRows, s.label) - without(thenRows, s.label);
      return rest.sign == s.change.sign && rest.abs() >= s.change.abs() * 0.5;
    }

    genreShifts.retainWhere(holds);

    Shift? measured(String label, double? Function(Map<String, dynamic>) f,
        String unit, double scale) {
      // A few measured songs say nothing about a month.
      bool enough(List<Map<String, dynamic>> rs) {
        final read = rs.where((r) => f(r) != null);
        return read.length * 5 >= rs.length &&
            read.map((r) => r['track_id']).toSet().length >= 10;
      }

      final x = _avg(thenRows.map(f)), y = _avg(nowRows.map(f));
      return x == null || y == null || !enough(thenRows) || !enough(nowRows)
          ? null : Shift(label, x * scale, y * scale, unit);
    }

    final tempo = measured('Tempo', _bpm, 'bpm', 1);
    final energy = measured('Energy', _energy, '%', 100);

    String dated(int ms) {
      final d = DateTime.fromMillisecondsSinceEpoch(ms);
      return '${_months[d.month - 1]} ${d.day}'
          '${d.year == at.year ? '' : ' ${d.year}'}';
    }

    // Skips, DJ picks and karaoke are only known since the log began, which
    // is later than the plays: its first half against its second.
    final logNote = events.isEmpty
        ? null
        : 'since ${dated(events.first.startedAt)}: first half, second half';

    Shift? perWeek(String label, bool Function(ListeningEvent) f) {
      if (events.isEmpty) return null;
      final logStart = events.first.startedAt;
      if (nowMs - logStart < 14 * _dayMs) return null;
      final half = logStart + (nowMs - logStart) ~/ 2;
      final weeks = max(1, (half - logStart) / (7 * _dayMs));
      final x = events.where((e) => e.startedAt < half && f(e)).length / weeks;
      final y = events.where((e) => e.startedAt >= half && f(e)).length / weeks;
      return Shift(label, x, y, '/wk', note: logNote);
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
          '%',
          note: logNote);
    }

    if ((a.isEmpty || b.isEmpty) && tempo == null && energy == null) return null;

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
    return ThenNowChapter(
      days: window ~/ _dayMs,
      thenLabel: dated(firstMs),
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

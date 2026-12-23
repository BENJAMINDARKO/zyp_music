import 'dart:math';

import 'listening_story.dart';
import 'listening_summary.dart';
import 'recap_insights.dart';

/// What the thread draws on a slide. Every shape carries real numbers.
sealed class StoryFigure {
  const StoryFigure();
}

/// The thread is plucked for the first time, over the cover of [song].
class PluckFigure extends StoryFigure {
  final StorySong song;
  const PluckFigure(this.song);
}

/// One petal for every time the listener came back to the same song.
class PetalsFigure extends StoryFigure {
  final int petals;
  final StorySong song;
  const PetalsFigure(this.petals, this.song);
}

/// The 24 hours as a ring, a spike for each hour with music in it.
class DayRingFigure extends StoryFigure {
  final List<int> plays;
  const DayRingFigure(this.plays);
}

/// Days side by side: taller with more songs.
class DaysFigure extends StoryFigure {
  final List<({String label, int plays})> days;
  const DaysFigure(this.days);
}

/// Hops from place to place, in the order they were first heard.
class RouteFigure extends StoryFigure {
  final List<String> places;
  const RouteFigure(this.places);
}

/// Stems as tall as the plays behind them.
class StemsFigure extends StoryFigure {
  final List<({String label, int plays})> stems;
  const StemsFigure(this.stems);
}

/// Weaves between two lanes, staying longer in the one with more.
class LanesFigure extends StoryFigure {
  final String top, bottom;
  final double topShare; // 0..1
  const LanesFigure(this.top, this.bottom, this.topShare);
}

/// Handwriting loops, one a week.
class LoopsFigure extends StoryFigure {
  final int loops;
  const LoopsFigure(this.loops);
}

/// Ten strokes: the share that reaches the top is the share finished.
class StrokesFigure extends StoryFigure {
  final double finished; // 0..1
  const StrokesFigure(this.finished);
}

/// A step from what was to what is.
class StepFigure extends StoryFigure {
  final String thenLabel, nowLabel;
  final double then, now;
  final String unit;
  const StepFigure(this.thenLabel, this.nowLabel, this.then, this.now,
      {this.unit = '%'});
}

/// Rows one above the other, each as long as the plays behind it.
class BarsFigure extends StoryFigure {
  final List<({String label, int plays})> bars;
  const BarsFigure(this.bars);
}

/// A heart trace, one peak for every beat.
class HeartbeatFigure extends StoryFigure {
  final int beats;
  const HeartbeatFigure(this.beats);
}

/// Water that goes from the calmest song to the wildest; 0..1 each.
class CalmToWildFigure extends StoryFigure {
  final String calmLabel, wildLabel;
  final double calm, wild;
  const CalmToWildFigure(this.calmLabel, this.wildLabel, this.calm, this.wild);
}

/// The way of the sun, with a stop for each part of the day.
class ArcFigure extends StoryFigure {
  final List<String> stops;
  const ArcFigure(this.stops);
}

/// Wound up like a spring, one turn for each.
class SpiralFigure extends StoryFigure {
  final int turns;
  const SpiralFigure(this.turns);
}

/// A chain, one link for each day.
class LinksFigure extends StoryFigure {
  final int links;
  const LinksFigure(this.links);
}

/// A river with one ripple for every song.
class MeanderFigure extends StoryFigure {
  final int ripples;
  const MeanderFigure(this.ripples);
}

/// Sparks from the middle, one for each.
class RaysFigure extends StoryFigure {
  final int rays;
  const RaysFigure(this.rays);
}

/// One slide. Read in order, [lead], [key] and [tail] make a sentence, and
/// each slide's sentence carries on from the one before.
class StoryBeat {
  final String name;
  final String lead;
  final String key;
  final String tail;
  final StoryFigure? figure;
  final List<String> notes;
  const StoryBeat({
    required this.name,
    required this.lead,
    required this.key,
    required this.tail,
    this.figure,
    this.notes = const [],
  });

  /// This slide with one more note under its heading.
  StoryBeat noted(String note) => StoryBeat(
        name: name,
        lead: lead,
        key: key,
        tail: tail,
        figure: figure,
        notes: [if (notes.isEmpty) 'Also', ...notes, note],
      );
}

/// How a story is drawn. Each period takes turns between looks of its own;
/// the year starts with the thread.
enum StoryStyle {
  thread,
  crate,
  posters,
  tickets,
  blocks,
  flaps,
  filmStrip,
  spotlight,
  neon;

  static const weekly = [crate, posters, tickets];
  static const monthly = [blocks, flaps, filmStrip];
  static const yearly = [thread, spotlight, neon];

  /// The look for the period starting on [start]: the next one each week,
  /// each month, or each year.
  static StoryStyle of(RecapPeriod period, DateTime start) {
    switch (period) {
      case RecapPeriod.year:
        // 2026 the thread, 2027 the spotlight, 2028 neon.
        return yearly[(start.year - 2026) % yearly.length];
      case RecapPeriod.week:
        final days = DateTime.utc(start.year, start.month, start.day)
            .difference(DateTime.utc(1970, 1, 5)) // a Monday
            .inDays;
        return weekly[(days ~/ 7) % weekly.length];
      case RecapPeriod.month:
        return monthly[(start.year * 12 + start.month - 1) % monthly.length];
    }
  }

  static StoryStyle parse(Object? v) =>
      values.where((s) => s.name == v).firstOrNull ?? thread;

  /// How the last slide sums it up, after "That was your week,".
  String get wrapUp => switch (this) {
        thread => 'all on one thread.',
        crate => 'one record at a time.',
        posters => 'pasted up poster by poster.',
        tickets => 'one ticket at a time.',
        blocks => 'stacked up block by block.',
        flaps => 'every stop on the board.',
        filmStrip => 'frame by frame.',
        spotlight => 'every moment in the light.',
        neon => 'up in lights.',
      };
}

/// One day of a week's or month's story.
class StoryDay {
  /// "Mon", or the day of the month.
  final String label;
  final int plays;

  /// The day's most played song.
  final StorySong? song;
  final String? genre;
  final double? bpm;

  /// The most played genres, most first (months of a year only).
  final List<String> genres;

  /// The most played artist.
  final String? artist;

  /// Not here yet: the story was made before this day (or month) began.
  final bool ahead;
  const StoryDay(this.label, this.plays,
      {this.song,
      this.genre,
      this.bpm,
      this.genres = const [],
      this.artist,
      this.ahead = false});
}

/// The listener's stats told as one story: how it began, what they kept
/// going back to, when, where it took them, who stayed, and who that makes
/// them. The last beat looks back over all the others.
class StoryScript {
  final String title; // "December 2026"
  final List<StoryBeat> beats;
  final StoryBeat ending;
  final StoryStyle style;

  /// Every day of the week or month, for the looks that draw days.
  final List<StoryDay> days;

  /// Average beats a minute, when known.
  final double? tempo;

  /// The period's top artists and genres, with their plays, most first.
  final List<({String label, int plays})> artists;
  final List<({String label, int plays})> genres;

  /// What the listener is called at the end.
  final String persona;

  const StoryScript(this.title, this.beats, this.ending,
      {this.style = StoryStyle.thread,
      this.days = const [],
      this.tempo,
      this.artists = const [],
      this.genres = const [],
      this.persona = ''});

  /// Days of a week or month; months of a year.
  static List<StoryDay> _days(
      RecapPeriod period, DateTime start, List<Map<String, dynamic>> rows) {
    final year = period == RecapPeriod.year;
    final n = year
        ? 12
        : period == RecapPeriod.week
            ? 7
            : DateTime(start.year, start.month + 1, 0).day;
    final byDay = List.generate(n, (_) => <Map<String, dynamic>>[]);
    final first = DateTime.utc(start.year, start.month, start.day);
    for (final r in rows) {
      final at = DateTime.fromMillisecondsSinceEpoch(r['timestamp'] as int? ?? 0);
      final i = year
          ? (at.year == start.year ? at.month - 1 : -1)
          : DateTime.utc(at.year, at.month, at.day).difference(first).inDays;
      if (i >= 0 && i < n) byDay[i].add(r);
    }
    const short = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final today = DateTime.now();
    bool ahead(int i) => year
        ? DateTime(start.year, i + 1).isAfter(today)
        : DateTime(start.year, start.month, start.day + i).isAfter(today);
    return [
      for (var i = 0; i < n; i++)
        () {
          final rs = byDay[i];
          final day = DateTime(start.year, start.month, start.day + i);
          final genres = <String, int>{};
          final artists = <String, int>{};
          final bpms = <double>[];
          for (final r in rs) {
            final a = ((r['author'] as String?)?.trim().isNotEmpty ?? false)
                ? (r['author'] as String).trim()
                : (r['artist_name'] as String?)?.trim() ?? '';
            if (a.isNotEmpty && a.toLowerCase() != 'unknown') {
              artists[a] = (artists[a] ?? 0) + 1;
            }
            final g = (r['primary_genre'] as String?)?.trim() ?? '';
            if (g.isNotEmpty && g.toLowerCase() != 'unknown') {
              genres[g] = (genres[g] ?? 0) + 1;
            }
            final b = (r['bpm'] as num?)?.toDouble() ?? 0;
            if (b > 0) bpms.add(b);
          }
          final ranked = genres.keys.toList()
            ..sort((a, b) => genres[b]!.compareTo(genres[a]!));
          return StoryDay(
            year
                ? _months[i].substring(0, 3)
                : period == RecapPeriod.week
                    ? short[day.weekday - 1]
                    : '${day.day}',
            rs.length,
            song: ListeningStory.topOf(rs, take: 1).firstOrNull,
            genre: ranked.firstOrNull,
            genres: ranked.take(3).toList(),
            artist: artists.isEmpty
                ? null
                : artists.entries.reduce((a, b) => b.value > a.value ? b : a).key,
            ahead: rs.isEmpty && ahead(i),
            bpm: bpms.isEmpty ? null : bpms.reduce((a, b) => a + b) / bpms.length,
          );
        }(),
    ];
  }

  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June', 'July',
    'August', 'September', 'October', 'November', 'December',
  ];

  static const _countries = {
    'GH': 'Ghana', 'NG': 'Nigeria', 'ZA': 'South Africa', 'US': 'the US',
    'GB': 'the UK', 'UK': 'the UK', 'CA': 'Canada', 'JM': 'Jamaica',
    'FR': 'France', 'CI': 'Ivory Coast', 'KE': 'Kenya', 'TZ': 'Tanzania',
  };

  /// Drops what YouTube adds to a title: "(feat. X)", "[Official Video]".
  static String shortTitle(String t) {
    final s = t
        .replaceAll(RegExp(r'\s*[\(\[][^\)\]]*[\)\]]'), '')
        .replaceAll(RegExp(r'\s+(feat|ft)\.?\s.*$', caseSensitive: false), '')
        .trim();
    return s.isEmpty ? t.trim() : s;
  }

  static String count(int n, String one, [String? many]) =>
      '${thousands(n)} ${n == 1 ? one : many ?? '${one}s'}';

  static String thousands(int n) => n.toString().replaceAllMapped(
      RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');

  static String hourName(int h) =>
      '${h % 12 == 0 ? 12 : h % 12} ${h < 12 ? 'am' : 'pm'}';

  static String _and(List<String> xs) => xs.length < 2
      ? xs.join()
      : '${xs.sublist(0, xs.length - 1).join(', ')} and ${xs.last}';

  static String _partOfDay(int h) => h < 5
      ? 'night'
      : h < 12
          ? 'morning'
          : h < 18
              ? 'afternoon'
              : h < 22
                  ? 'evening'
                  : 'night';

  /// Listens needed before a share of them says anything.
  static const _enough = 10;

  /// "3 h 20 min", "45 minutes".
  static String howLong(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60;
    return h == 0
        ? count(m, 'minute')
        : m == 0
            ? count(h, 'hour')
            : '$h h $m min';
  }

  /// The longest run of songs with no more than 15 quiet minutes between
  /// them, from [rows] in time order.
  static ({int songs, Duration length, DateTime start})? longestSitting(
      List<Map<String, dynamic>> rows) {
    const gap = 15 * 60000;
    ({int songs, Duration length, DateTime start})? best;
    int at(int i) => rows[i]['timestamp'] as int? ?? 0;
    int long(int i) {
      final s = rows[i]['durationSeconds'] as int? ?? 0;
      return (s > 0 ? s : ListeningSummary.assumedSongSeconds) * 1000;
    }

    var from = 0;
    for (var i = 0; i < rows.length; i++) {
      if (i > 0 && at(i) - at(i - 1) > long(i - 1) + gap) from = i;
      final length = Duration(milliseconds: at(i) - at(from) + long(i));
      if (best == null || length > best.length) {
        best = (
          songs: i - from + 1,
          length: length,
          start: DateTime.fromMillisecondsSinceEpoch(at(from)),
        );
      }
    }
    return best;
  }

  /// The song that closed the latest night in [rows], given in time order: of
  /// the listening that began in the evening or the small hours and ran past
  /// midnight, the one that went quiet latest, before noon.
  static ({StorySong song, DateTime at})? latestNight(
      List<Map<String, dynamic>> rows) {
    const quiet = 60 * 60000;
    int ms(int i) => rows[i]['timestamp'] as int? ?? 0;
    DateTime at(int i) => DateTime.fromMillisecondsSinceEpoch(ms(i));
    int? best;
    var from = 0;
    for (var i = 0; i < rows.length; i++) {
      if (i + 1 < rows.length && ms(i + 1) - ms(i) <= quiet) continue;
      final start = at(from), end = at(i);
      from = i + 1;
      final nextDay = DateTime(start.year, start.month, start.day + 1);
      final night = start.hour < 4
          ? DateTime(start.year, start.month, start.day)
          : start.hour >= 18
              ? nextDay
              : null;
      if (night == null ||
          end.isBefore(night) ||
          DateTime(end.year, end.month, end.day) != night ||
          end.hour >= 12) {
        continue;
      }
      int clock(DateTime d) => d.hour * 60 + d.minute;
      if (best == null || clock(end) > clock(at(best))) best = i;
    }
    return best == null
        ? null
        : (song: ListeningStory.songOf(rows[best]), at: at(best));
  }

  /// The week gets the essentials, the month goes further, and the year adds
  /// slides only a year can have. What belongs with an earlier slide is a note
  /// on it, so a longer period doesn't mean a much longer film.
  factory StoryScript.of(ListeningStory s) {
    final sum = s.summary;
    final opening = switch (sum.period) {
      RecapPeriod.week => 'Your week',
      RecapPeriod.month => _months[sum.start.month - 1],
      RecapPeriod.year => '${sum.start.year}',
    };
    final span = switch (sum.period) {
      RecapPeriod.week => 'week',
      RecapPeriod.month => opening,
      RecapPeriod.year => opening,
    };
    final beats = <StoryBeat>[];
    // With [note], a month or a year puts it on the slide called [into], when
    // that is there, instead of adding [beat].
    void add(RecapPeriod from, StoryBeat beat, {String? into, String? note}) {
      if (sum.period.index < from.index) return;
      final at = note == null || sum.period == RecapPeriod.week
          ? -1
          : beats.indexWhere((b) => b.name == into);
      if (at < 0) {
        beats.add(beat);
      } else {
        for (final line in note!.split('\n')) {
          beats[at] = beats[at].noted(line);
        }
      }
    }

    const week = RecapPeriod.week,
        month = RecapPeriod.month,
        year = RecapPeriod.year;

    final rows = [...s.insights.periodRows]..sort((a, b) =>
        (a['timestamp'] as int? ?? 0).compareTo(b['timestamp'] as int? ?? 0));
    final first = rows.isEmpty ? null : ListeningStory.songOf(rows.first);
    if (first != null) {
      final at = DateTime.fromMillisecondsSinceEpoch(
          rows.first['timestamp'] as int? ?? 0);
      add(week, StoryBeat(
        name: 'First song',
        lead: '$opening opened with',
        key: shortTitle(first.title),
        tail: '${first.artist}, on a '
            '${ListeningSummary.weekdayNames[at.weekday - 1]} '
            '${_partOfDay(at.hour)}. One song, and the thread started moving.',
        figure: PluckFigure(first),
      ));
    }

    final top = s.topSongs.firstOrNull;
    final topPlays = top?.plays ?? 0;
    if (top != null && topPlays >= 2) {
      final same = first != null && first.id == top.id;
      // The flower has room for 14 petals, so past that each stands for more.
      final each = const [1, 2, 3, 5, 10, 20, 50, 100]
              .where((n) => topPlays / n <= 14)
              .firstOrNull ??
          (topPlays / 14).ceil();
      final others = [
        for (final x in s.topSongs.skip(1).take(3))
          '${shortTitle(x.title)}, ${x.plays}',
      ];
      add(week, StoryBeat(
        name: 'Most played',
        lead: same
            ? 'It never really stopped. You came back to it'
            : 'Then one song kept pulling you back:',
        key: same ? count(topPlays, 'time') : shortTitle(top.title),
        tail: same
            ? 'Nothing else got played more.'
            : '${top.artist}, ${count(topPlays, 'time')}. '
                'One petal for every ${each == 1 ? 'play' : '$each plays'}.',
        figure: PetalsFigure((topPlays / each).round(), top),
        notes: others.isEmpty ? const [] : ['Next in line', ...others],
      ));
    }

    if (s.clock.hours.any((h) => h.plays > 0)) {
      final peak = s.clock.busiestHour;
      final slot = s.clock.hours[peak];
      final detail = [
        if (slot.genre != null) 'mostly ${slot.genre}',
        if (slot.bpm != null) 'around ${slot.bpm!.round()} bpm',
      ].join(', ');
      add(week, StoryBeat(
        name: 'Your hours',
        lead: 'It found its place in your day. You were deepest in at',
        key: hourName(peak),
        tail: detail.isEmpty
            ? '${count(slot.plays, 'song')} in that hour alone.'
            : '${count(slot.plays, 'song')} in that hour, $detail.',
        figure: DayRingFigure([for (final h in s.clock.hours) h.plays]),
      ));
    }

    final parts = s.clock.parts
        .where((p) => p.plays > 0 && p.genre != null)
        .toList();
    if (parts.length >= 2 && parts.map((p) => p.genre).toSet().length >= 2) {
      final last = parts.lastWhere((p) => p.genre != parts.first.genre);
      add(month, StoryBeat(
        name: 'Parts of the day',
        lead: 'It changed clothes as the day went on. Your '
            '${last.name.toLowerCase()} belonged to',
        key: last.genre!,
        tail: 'The ${parts.first.name.toLowerCase()} were for '
            '${parts.first.genre}.',
        figure: ArcFigure([for (final p in parts) '${p.name}\n${p.genre}']),
      ), into: 'Your hours', note: '${parts.first.name}: ${parts.first.genre}\n${last.name}: ${last.genre}');
    }

    final plays = <String, int>{};
    final songOfId = ListeningSummary.songKeys(rows);
    for (final r in rows) {
      final id = songOfId[r['track_id'] as String? ?? '']!;
      plays[id] = (plays[id] ?? 0) + 1;
    }
    final once = plays.values.where((n) => n == 1).length;
    final again = plays.length - once;
    if (once >= 5 && again > 0) {
      add(month, StoryBeat(
        name: 'Once or again',
        lead: '${once > again ? 'Most' : 'Some'} songs get one chance with you. '
            'You played',
        key: count(once, 'song'),
        tail: 'just once. ${thousands(again)} earned another listen.',
        figure: LanesFigure('Once, ${thousands(once)}',
            'Again, ${thousands(again)}', once / plays.length),
      ));
    }

    DateTime dayOf(Map<String, dynamic> r) {
      final t = DateTime.fromMillisecondsSinceEpoch(r['timestamp'] as int? ?? 0);
      return DateTime(t.year, t.month, t.day);
    }

    final byDay = <DateTime, List<Map<String, dynamic>>>{};
    for (final r in rows) {
      byDay.putIfAbsent(dayOf(r), () => []).add(r);
    }
    if (byDay.length >= 2) {
      final big = byDay.entries
          .reduce((a, b) => b.value.length > a.value.length ? b : a);
      final artists = {for (final r in big.value) r['artist_name']}.length;
      final weekday = ListeningSummary.weekdayNames[big.key.weekday - 1];
      // A window of at most a month that ends on the last day played, or
      // holds the big day when that is further back.
      final lastDay = byDay.keys.last;
      var from = byDay.keys.first;
      if (lastDay.difference(from).inDays > 30) {
        from = DateTime(big.key.year, big.key.month, big.key.day - 15);
      }
      final span = min(lastDay.difference(from).inHours ~/ 23, 30);
      add(week, StoryBeat(
        name: 'Loudest day',
        lead: 'Some days it hummed. Some days it took over, like',
        key: sum.period == week
            ? weekday
            : '${_months[big.key.month - 1].substring(0, 3)} ${big.key.day}',
        tail: '${sum.period == week ? '' : 'A $weekday. '}'
            '${count(big.value.length, 'song')} in one day, '
            'from ${count(artists, 'artist')}.',
        figure: DaysFigure([
          for (var i = 0; i <= span; i++)
            () {
              final d = DateTime(from.year, from.month, from.day + i);
              return (
                label: span < 8
                    ? ListeningSummary.weekdayNames[d.weekday - 1]
                        .substring(0, 3)
                    : '${d.day}',
                plays: byDay[d]?.length ?? 0,
              );
            }(),
        ]),
      ));
    }

    final sitting = longestSitting(rows);
    if (sitting != null && sitting.songs >= 5) {
      add(week, StoryBeat(
        name: 'Longest sitting',
        lead: 'Once, you forgot to stop. The music ran for',
        key: howLong(sitting.length),
        tail: '${count(sitting.songs, 'song')} without a real break, from a '
            '${ListeningSummary.weekdayNames[sitting.start.weekday - 1]} '
            '${_partOfDay(sitting.start.hour)}.',
        figure: MeanderFigure(sitting.songs),
      ), into: 'Loudest day', note: 'Longest sitting: ${howLong(sitting.length)}, ${count(sitting.songs, 'song')}');
    }

    if (sum.minutes >= 120) {
      final hours = (sum.minutes / 60).round();
      // Few enough turns to see each one.
      final each = const [1, 2, 5, 10, 24, 50, 100, 250]
              .where((n) => hours / n <= 14)
              .firstOrNull ??
          1000;
      add(week, StoryBeat(
        name: 'Added up',
        lead: 'Put end to end, it adds up to'
            '${sum.minutesEstimated ? ' about' : ''}',
        key: count(hours, 'hour'),
        tail: '${hours > 24 ? 'That is ${(hours / 24).toStringAsFixed(1)} whole days. ' : ''}'
            'One turn for every ${each == 1 ? 'hour' : '$each hours'}.',
        figure: SpiralFigure((hours / each).round()),
      ));
    }

    if (sum.longestStreak >= 3) {
      add(month, StoryBeat(
        name: 'Days in a row',
        lead: 'And you kept turning up. Your longest run was',
        key: count(sum.longestStreak, 'day'),
        tail: 'You pressed play on ${sum.activeDays} of '
            '${count(sum.daysElapsed, 'day')}.',
        figure: LinksFigure(sum.longestStreak),
      ), into: 'Added up', note: 'Longest run: ${count(sum.longestStreak, 'day')} in a row');
    }

    final sounds = s.insights.genres.take(4).toList();
    if (sounds.length >= 2) {
      final all = s.insights.genres.fold<int>(0, (n, g) => n + g.value);
      add(week, StoryBeat(
        name: 'Your sound',
        lead: 'If it needed one name, the name would be',
        key: sounds.first.key,
        tail: '${(sounds.first.value / all * 100).round()}% of the songs '
            'with a known genre.',
        figure: BarsFigure(
            [for (final g in sounds) (label: g.key, plays: g.value)]),
      ));
    }

    final bpm = s.insights.avgBpm;
    if (bpm != null) {
      final beatsShown = (bpm / 12).round();
      add(month, StoryBeat(
        name: 'Tempo',
        lead: 'It had a pulse of its own. On average,',
        key: '${bpm.round()} bpm',
        tail: 'One peak for every beat. This is five seconds of it.',
        figure: HeartbeatFigure(beatsShown),
      ), into: 'Your sound', note: 'Average pulse: ${bpm.round()} bpm');
    }

    final wild = s.insights.peakSong, calm = s.insights.calmSong;
    if (bpm != null && wild != null && calm != null && wild['track_id'] != calm['track_id']) {
      final w = ListeningStory.songOf(wild), c = ListeningStory.songOf(calm);
      if ((w.energy ?? 0) - (c.energy ?? 0) >= 0.15) {
        add(month, StoryBeat(
          name: 'Calm to wild',
          lead: 'It could whisper, and it could shout. The wildest was',
          key: shortTitle(w.title),
          tail: 'By ${w.artist}. The calmest was ${shortTitle(c.title)}.',
          figure: CalmToWildFigure(shortTitle(c.title), shortTitle(w.title),
              c.energy!.clamp(0.0, 1.0), w.energy!.clamp(0.0, 1.0)),
        ), into: 'Your sound', note: 'Wildest: ${shortTitle(w.title)}\nCalmest: ${shortTitle(c.title)}');
      }
    }

    // The passport holds every play on record; this is the period's own.
    final places = s.insights.countries;
    if (places.length >= 2) {
      final names = [
        for (final x in places)
          _countries[x.key] ?? RecapInsights.countryName(x.key)!,
      ];
      add(month, StoryBeat(
        name: 'Places',
        lead: 'You stayed put. The music did not. It came from',
        key: count(names.length, 'country', 'countries'),
        tail: names.length <= 3
            ? 'From ${_and(names)}.'
            : 'Most of it from ${names.first}, then ${names[1]} and ${names[2]}.',
        figure: RouteFigure([
          for (final n in names.take(7))
            n.startsWith('the ') ? n.substring(4) : n
        ]),
      ));
    }

    final voices = sum.topArtists.take(4).toList();
    if (voices.length >= 2) {
      add(week, StoryBeat(
        name: 'Who stayed',
        lead: 'Out of ${count(sum.artists, 'artist')}, '
            'the one who stayed closest was',
        key: voices.first.title,
        tail: '${count(voices.first.plays, 'song')}, more than anyone else.',
        figure: StemsFigure(
            [for (final v in voices) (label: v.title, plays: v.plays)]),
      ));
    }

    final growing = (s.garden.of(Growth.growing).toList()
          ..sort((a, b) => (b.recent - b.before).compareTo(a.recent - a.before)))
        .firstOrNull;
    if (growing != null && growing.before > 0) {
      add(month, StoryBeat(
        name: 'Growing on you',
        lead: 'Some voices grow on you. Lately it has been',
        key: growing.artist,
        tail: '${count(growing.recent, 'song')} in two weeks, up from '
            '${growing.before} in the two before.',
        figure: StepFigure('Before', 'Lately', growing.before.toDouble(),
            growing.recent.toDouble(), unit: ''),
      ), into: 'Who stayed', note: 'Growing on you: ${growing.artist}');
    }

    final met = <String, int>{};
    for (final r in rows) {
      final a = (r['artist_name'] as String? ?? '').trim();
      if (a.isNotEmpty && a.toLowerCase() != 'unknown') {
        met[a.toLowerCase()] = (met[a.toLowerCase()] ?? 0) + 1;
      }
    }
    final passing = met.values.where((n) => n == 1).length;
    if (sum.newArtists > 0 && sum.newArtists < sum.artists) {
      add(year, StoryBeat(
        name: 'New voices',
        lead: 'You kept the door open. In came',
        key: count(sum.newArtists, 'new artist'),
        tail: s.insights.discoveries.isEmpty
            ? 'You had never played them before.'
            : '${s.insights.discoveries.first.artist} made the best first '
                'impression.',
        figure: RaysFigure(sum.newArtists),
      ));
    } else if (passing >= 5 && passing < met.length) {
      add(year, StoryBeat(
        name: 'Passing through',
        lead: 'Others only passed through:',
        key: count(passing, 'artist'),
        tail: 'One song each, then gone. '
            '${thousands(met.length - passing)} came back.',
        figure: RaysFigure(passing),
      ));
    }

    // Skips and DJ picks are logged from some day on. They stand for the
    // period only when the log holds most of it.
    bool covers(int logged) => logged >= _enough && logged * 2 >= rows.length;

    final dj = s.dj;
    if (dj != null && covers(dj.yourPicks + dj.djPicks)) {
      final all = dj.yourPicks + dj.djPicks;
      add(month, dj.djPicks == 0
          ? StoryBeat(
              name: 'You and the DJ',
              lead: 'Nobody told you what to play. It was',
              key: 'all you',
              tail: 'Each of the last ${count(all, 'song')} was your own pick.',
              figure: const LanesFigure('You', 'DJ', 1),
            )
          : StoryBeat(
              name: 'You and the DJ',
              lead: 'You had company, though. The DJ chose',
              key: count(dj.djPicks, 'song'),
              tail: 'You heard ${dj.djKept} of them through.',
              figure: LanesFigure('You, ${dj.yourPicks}', 'DJ, ${dj.djPicks}',
                  dj.yourPicks / all),
            ));
    }

    final habit = s.rituals.rituals.firstOrNull;
    if (habit != null) {
      add(month, StoryBeat(
        name: 'Habit',
        lead: 'Somewhere along the way it turned into a habit:',
        key: habit.when,
        tail: '${habit.what}, in ${count(habit.weeks, 'week')} out of the last 8.',
        figure: LoopsFigure(habit.weeks),
      ), into: 'Added up', note: 'A habit: ${habit.when}, ${habit.what}');
    }

    final keep = s.keepers;
    if (keep != null && covers(keep.started)) {
      add(month, StoryBeat(
        name: 'Finished',
        lead: 'Not every song made it. You heard to the end',
        key: '${thousands(keep.finished)} of ${thousands(keep.started)}',
        tail: keep.usualSkipSecond == null
            ? 'The rest you let go.'
            : 'The rest you let go, usually ${keep.usualSkipSecond} seconds in.',
        figure: StrokesFigure(keep.finishRate),
      ), into: 'Once or again', note: 'Heard to the end: ${thousands(keep.finished)} of ${thousands(keep.started)}');
    }

    final passed = keep?.mostPassed;
    if (passed != null && passed.starts >= 4 && covers(keep!.started)) {
      add(year, StoryBeat(
        name: 'Never agreed',
        lead: 'You and one artist never quite agreed:',
        key: passed.artist,
        tail: 'You moved on from ${passed.skips} of '
            '${count(passed.starts, 'song')}.',
        figure: StrokesFigure(1 - passed.skips / passed.starts),
      ), into: 'Who stayed', note: 'Never agreed: ${passed.artist}, ${passed.skips} of ${passed.starts} skipped');
    }

    final waiting = keep?.leftBehind.firstOrNull;
    if (waiting != null) {
      add(year, StoryBeat(
        name: 'Still waiting',
        lead: 'And one you love has been waiting for you:',
        key: shortTitle(waiting.title),
        tail: '${waiting.artist}. You have not played it in two months.',
        figure: PluckFigure(waiting),
      ), into: 'Once or again', note: 'Waiting for you: ${shortTitle(waiting.title)}');
    }

    if (sum.period == year) _yearOnly(add, s, rows);

    final tn = s.thenNow;
    final move = tn?.genres.firstOrNull;
    if (tn != null && move != null && move.change.abs() >= 1) {
      add(year, StoryBeat(
        name: 'Then and now',
        lead: 'And it changed you. Since ${tn.thenLabel.replaceAll(' ', '\u00a0')}, the biggest shift was',
        key: move.label,
        tail: 'From ${move.then.round()}% to ${move.now.round()}% '
            'of what you play.',
        figure: StepFigure(tn.thenLabel, 'Now', move.then, move.now),
      ));
    }

    final next = s.insights.suggestions.firstOrNull;
    final close = s.insights.closest;
    if (close != null) {
      add(month, StoryBeat(
        name: 'Where next',
        lead: 'The thread has further to go. Follow it to',
        key: close.name,
        tail: 'They make ${close.genre}, like ${close.like}, who you played '
            '${count(close.plays, 'time')}. None of their own songs in your '
            'plays yet.',
        figure: RouteFigure([close.like, close.genre, close.name]),
      ));
    } else if (next != null) {
      final way = <String>{next.becauseGenre, next.matchedGenre, next.name};
      add(month, StoryBeat(
        name: 'Where next',
        lead: 'The thread has further to go. Follow it to',
        key: next.name,
        // Their genre, then the listener's: the two are often not the same.
        tail: next.matchedGenre == next.becauseGenre
            ? 'They are not in your plays yet, and they play the ${next.becauseGenre} you love.'
            : 'They are not in your plays yet. They play ${next.matchedGenre}, '
                'close to the ${next.becauseGenre} you love.',
        figure: RouteFigure(way.toList()),
      ));
    }

    final name = s.insights.persona.title;
    final style = StoryStyle.of(sum.period, sum.start);
    return StoryScript(
      sum.period == RecapPeriod.year
          ? '${sum.start.year} blueprint'
          : sum.periodLabel,
      beats,
      style: style,
      days: _days(sum.period, sum.start, rows),
      tempo: s.insights.avgBpm,
      artists: [
        for (final a in sum.topArtists.take(6)) (label: a.title, plays: a.plays),
      ],
      genres: [
        for (final g in s.insights.genres.take(4)) (label: g.key, plays: g.value),
      ],
      persona: name,
      StoryBeat(
        name: 'The whole thread',
        lead: 'That was your $span, ${style.wrapUp} '
            '${name.startsWith('The ') ? 'We call you the' : 'We call you'}',
        key: name.startsWith('The ') ? name.substring(4) : name,
        tail: '${count(sum.plays, 'song')}, ${count(sum.artists, 'artist')}, '
            '${sum.minutesEstimated ? 'about ' : ''}'
            '${count(max(sum.minutes, 0), 'minute')}.',
      ),
    );
  }

  static void _yearOnly(
      void Function(RecapPeriod, StoryBeat, {String? into, String? note}) add,
      ListeningStory s, List<Map<String, dynamic>> rows) {
    const year = RecapPeriod.year;
    final byMonth = <int, List<Map<String, dynamic>>>{};
    for (final r in rows) {
      final at = DateTime.fromMillisecondsSinceEpoch(r['timestamp'] as int? ?? 0);
      byMonth.putIfAbsent(at.month, () => []).add(r);
    }
    final months = byMonth.keys.toList();
    String short(int m) => _months[m - 1].substring(0, 3);

    if (months.length >= 2) {
      final big =
          months.reduce((a, b) => byMonth[b]!.length > byMonth[a]!.length ? b : a);
      add(year, StoryBeat(
        name: 'Month by month',
        lead: 'Step back, and the months have a shape. The biggest was',
        key: _months[big - 1],
        tail: '${count(byMonth[big]!.length, 'song')} in that month.',
        figure: DaysFigure([
          for (var m = months.first; m <= months.last; m++)
            (label: short(m), plays: byMonth[m]?.length ?? 0),
        ]),
      ));

      // The last seven months, so every name has room.
      final anthems = <({int month, StorySong song, int plays})>[];
      for (final m in months) {
        final top = ListeningStory.topOf(byMonth[m]!, take: 1).firstOrNull;
        if (top == null) continue;
        anthems.add((
          month: m,
          song: top,
          plays: top.plays,
        ));
      }
      final shown = anthems.skip(max(0, anthems.length - 7)).toList();
      add(year, StoryBeat(
        name: 'Anthems',
        lead: 'Every month had its anthem. ${_months[shown.last.month - 1]} had',
        key: shortTitle(shown.last.song.title),
        tail: 'The song you played most in each month.',
        figure: BarsFigure([
          for (final a in shown)
            (
              label: '${short(a.month)}: ${shortTitle(a.song.title)}',
              plays: a.plays,
            ),
        ]),
      ), into: 'Month by month', note: '${_months[shown.last.month - 1]} anthem: ${shortTitle(shown.last.song.title)}');
    }

    final eras = s.insights.chapters;
    if (eras.length >= 2 && eras.map((c) => c.headline).toSet().length >= 2) {
      final long = eras.reduce((a, b) => b.plays > a.plays ? b : a);
      add(year, StoryBeat(
        name: 'Eras',
        lead: 'You went through eras. The big one was',
        key: long.headline,
        tail: '${long.label}, ${count(long.plays, 'song')}.',
        figure: BarsFigure([
          for (final c in eras.skip(max(0, eras.length - 5)))
            (label: '${c.label}: ${c.headline}', plays: c.plays),
        ]),
      ), into: 'Month by month', note: 'Biggest era: ${long.headline}, ${long.label}');
    }

    final weekday = s.summary.busiestWeekday;
    if (weekday != null) {
      final each = s.summary.playsByWeekday;
      add(year, StoryBeat(
        name: 'Your weekday',
        lead: 'If you were a day of the week, you would be',
        key: weekday,
        tail: '${count(each.reduce(max), 'song')} landed on that day.',
        figure: DaysFigure([
          for (var i = 0; i < 7; i++)
            (
              label: ListeningSummary.weekdayNames[i].substring(0, 3),
              plays: each[i],
            ),
        ]),
      ), into: 'Loudest day', note: 'Favourite weekday: $weekday, ${count(each.reduce(max), 'song')}');
    }

    final late = latestNight(rows);
    if (late != null) {
      final h = late.at.hour % 12 == 0 ? 12 : late.at.hour % 12;
      add(year, StoryBeat(
        name: 'Latest night',
        lead: 'Your latest night ran on until',
        key: '$h:${late.at.minute.toString().padLeft(2, '0')} am',
        tail: '${_months[late.at.month - 1]} ${late.at.day}, with '
            '${shortTitle(late.song.title)} by ${late.song.artist}.',
        figure: PluckFigure(late.song),
      ), into: 'Your hours', note: 'Latest night: until $h:${late.at.minute.toString().padLeft(2, '0')} am, ${shortTitle(late.song.title)}');
    }

    final mark = const [10000, 5000, 2500, 1000, 500, 250, 100, 50]
        .where((n) => n <= rows.length)
        .firstOrNull;
    if (mark != null) {
      final song = ListeningStory.songOf(rows[mark - 1]);
      add(year, StoryBeat(
        name: 'Milestone',
        lead: 'Song number ${thousands(mark)} of your year was',
        key: shortTitle(song.title),
        tail: '${song.artist}. You probably did not notice. The thread did.',
        figure: PluckFigure(song),
      ), into: 'First song', note: 'Song number ${thousands(mark)}: ${shortTitle(song.title)}');
    }
  }
}

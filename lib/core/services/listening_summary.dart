import 'dart:math';

/// A calendar period for listening stats and the shareable recap.
enum RecapPeriod { week, month, year }

extension RecapPeriodLabel on RecapPeriod {
  String get label => switch (this) {
        RecapPeriod.week => 'Week',
        RecapPeriod.month => 'Month',
        RecapPeriod.year => 'Year',
      };
}

/// Plays of one artist or song within the period.
class RankedItem {
  final String title;
  final String? subtitle;
  final int plays;
  final String? thumbnailUrl;
  const RankedItem({
    required this.title,
    this.subtitle,
    required this.plays,
    this.thumbnailUrl,
  });
}

/// One part of the Prism score, with the real numbers behind it.
class ScorePart {
  final String name;
  final double value; // 0..1
  final double weight; // share of the final score
  final String explanation;
  const ScorePart(this.name, this.value, this.weight, this.explanation);
}

/// Everything the stats screen and the recap card show, worked out only from
/// the listening history. A song counts as played once 80% of it was heard.
class ListeningSummary {
  static const _monthNames = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  static const weekdayNames = [
    'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday',
  ];

  /// Used when a song's length isn't known (only downloads store it).
  static const assumedSongSeconds = 210;

  final RecapPeriod period;
  final DateTime start;
  final DateTime end;
  final int plays;
  final int minutes;
  final bool minutesEstimated;
  final int artists;
  final int newArtists;
  final int activeDays;
  final int daysElapsed;
  final int longestStreak;
  final List<RankedItem> topArtists;
  final List<RankedItem> topSongs;
  final List<RankedItem> topGenres;
  final List<int> playsByWeekday; // Monday first
  final int? peakHour;
  final List<ScorePart> scoreParts;

  const ListeningSummary._({
    required this.period,
    required this.start,
    required this.end,
    required this.plays,
    required this.minutes,
    required this.minutesEstimated,
    required this.artists,
    required this.newArtists,
    required this.activeDays,
    required this.daysElapsed,
    required this.longestStreak,
    required this.topArtists,
    required this.topSongs,
    required this.topGenres,
    required this.playsByWeekday,
    required this.peakHour,
    required this.scoreParts,
  });

  bool get isEmpty => plays == 0;

  /// 0 to 100, the weighted sum of [scoreParts].
  int get prismScore => isEmpty
      ? 0
      : (scoreParts.fold<double>(0, (sum, p) => sum + p.value * p.weight) * 100)
          .round()
          .clamp(0, 100);

  /// "2–8 Dec 2026", "December 2026" or "2026".
  String get periodLabel {
    switch (period) {
      case RecapPeriod.week:
        final last = start.add(const Duration(days: 6));
        final sameMonth = last.month == start.month;
        return sameMonth
            ? '${start.day}–${last.day} ${_monthNames[last.month - 1]} ${last.year}'
            : '${start.day} ${_monthNames[start.month - 1]} – '
                '${last.day} ${_monthNames[last.month - 1]} ${last.year}';
      case RecapPeriod.month:
        const full = [
          'January', 'February', 'March', 'April', 'May', 'June', 'July',
          'August', 'September', 'October', 'November', 'December',
        ];
        return '${full[start.month - 1]} ${start.year}';
      case RecapPeriod.year:
        return '${start.year}';
    }
  }

  String? get busiestWeekday {
    if (isEmpty) return null;
    var best = 0;
    for (var i = 1; i < 7; i++) {
      if (playsByWeekday[i] > playsByWeekday[best]) best = i;
    }
    return weekdayNames[best];
  }

  String? get peakHourLabel {
    final h = peakHour;
    if (h == null) return null;
    final twelve = h % 12 == 0 ? 12 : h % 12;
    return '$twelve ${h < 12 ? 'AM' : 'PM'}';
  }

  /// As far back as Listening Stats looks: 365 days before [now]. Older plays
  /// only tell whether something is really new.
  static DateTime yearBefore(DateTime now) =>
      DateTime(now.year, now.month, now.day - 365);

  static DateTime periodStart(RecapPeriod period, DateTime now) {
    switch (period) {
      case RecapPeriod.week:
        final today = DateTime(now.year, now.month, now.day);
        return DateTime(today.year, today.month, today.day - (now.weekday - 1));
      case RecapPeriod.month:
        return DateTime(now.year, now.month);
      case RecapPeriod.year:
        return DateTime(now.year);
    }
  }

  /// [rows] are listening-history rows, any order, with at least
  /// `timestamp`, `track_id` and `artist_name`; `title`, `author`,
  /// `thumbnail_url`, `primary_genre` and `durationSeconds` are used if present.
  static final _unnamed =
      RegExp(r'^(?:intro|outro|interlude|skit|prelude|untitled|freestyle)\b');

  /// What makes two plays the same song: title and artist, since YouTube has
  /// many songs more than once. An artist's intros are different songs, so
  /// those, and songs without a name, go by their id.
  static String songKey(Map<String, dynamic> r) {
    String clean(Object? v) => ((v as String?) ?? '').trim().toLowerCase();
    final title = clean(r['title']), artist = clean(r['artist_name']);
    return title.isEmpty ||
            artist.isEmpty ||
            artist == 'unknown' ||
            _unnamed.hasMatch(title)
        ? clean(r['track_id']).isEmpty ? '' : r['track_id'] as String
        : '$title|$artist';
  }

  /// The [songKey] of each track id in [rows], by the name it has most often:
  /// one upload is one song, however a play of it was credited.
  static Map<String, String> songKeys(Iterable<Map<String, dynamic>> rows) {
    final names = <String, Map<String, int>>{};
    for (final r in rows) {
      (names[(r['track_id'] as String?) ?? ''] ??= {})
          .update(songKey(r), (n) => n + 1, ifAbsent: () => 1);
    }
    return names.map((id, keys) => MapEntry(
        id, keys.entries.reduce((a, b) => b.value > a.value ? b : a).key));
  }

  static ListeningSummary compute(
    List<Map<String, dynamic>> rows,
    RecapPeriod period, {
    DateTime? now,
  }) {
    final at = now ?? DateTime.now();
    final start = periodStart(period, at);
    final startMs = start.millisecondsSinceEpoch;
    final endMs = at.millisecondsSinceEpoch;

    String clean(Object? v) => (v as String?)?.trim() ?? '';
    bool known(String s) => s.isNotEmpty && s.toLowerCase() != 'unknown';

    // First time each artist was ever played, to tell new artists apart.
    final firstPlay = <String, int>{};
    for (final r in rows) {
      final artist = clean(r['artist_name']).toLowerCase();
      final ts = r['timestamp'] as int? ?? 0;
      if (!known(artist)) continue;
      final seen = firstPlay[artist];
      if (seen == null || ts < seen) firstPlay[artist] = ts;
    }

    final inPeriod = [
      for (final r in rows)
        if ((r['timestamp'] as int? ?? 0) >= startMs &&
            (r['timestamp'] as int? ?? 0) <= endMs)
          r,
    ];

    var seconds = 0;
    var estimated = false;
    final artistPlays = <String, int>{};
    final artistDisplay = <String, String>{};
    final artistThumb = <String, String>{};
    final songOfId = songKeys(inPeriod);
    final songPlays = <String, int>{};
    final songLast = <String, int>{};
    final songInfo = <String, Map<String, dynamic>>{};
    final genrePlays = <String, int>{};
    final weekday = List<int>.filled(7, 0);
    final hours = List<int>.filled(24, 0);
    final days = <DateTime>{};

    // A song of unknown length lasted no longer than until the next one.
    final starts = [for (final r in inPeriod) r['timestamp'] as int]..sort();
    final until = {
      for (var i = 0; i + 1 < starts.length; i++)
        if (starts[i + 1] > starts[i])
          starts[i]: ((starts[i + 1] - starts[i]) / 1000).round(),
    };

    for (final r in inPeriod) {
      final ts = DateTime.fromMillisecondsSinceEpoch(r['timestamp'] as int);
      // What was really heard, where the log knows it.
      final dur = r['heardSeconds'] as int? ?? r['durationSeconds'] as int? ?? 0;
      if (dur > 0) {
        seconds += dur;
      } else {
        seconds += min(
            assumedSongSeconds, until[r['timestamp']] ?? assumedSongSeconds);
        estimated = true;
      }
      final artist = clean(r['artist_name']);
      final key = artist.toLowerCase();
      if (known(artist)) {
        artistPlays[key] = (artistPlays[key] ?? 0) + 1;
        artistDisplay.putIfAbsent(key, () => artist);
        final thumb = clean(r['thumbnail_url']);
        if (thumb.isNotEmpty) artistThumb.putIfAbsent(key, () => thumb);
      }
      final id = songOfId[(r['track_id'] as String?) ?? '']!;
      songLast[id] = max(songLast[id] ?? 0, r['timestamp'] as int);
      songPlays[id] = (songPlays[id] ?? 0) + 1;
      songInfo.putIfAbsent(id, () => r);
      final genre = clean(r['primary_genre']);
      if (known(genre)) genrePlays[genre] = (genrePlays[genre] ?? 0) + 1;
      weekday[ts.weekday - 1]++;
      hours[ts.hour]++;
      days.add(DateTime(ts.year, ts.month, ts.day));
    }

    List<MapEntry<String, int>> ranked(Map<String, int> m) =>
        m.entries.toList()..sort((a, b) => b.value.compareTo(a.value));

    final topArtists = [
      for (final e in ranked(artistPlays).take(5))
        RankedItem(
          title: artistDisplay[e.key]!,
          plays: e.value,
          thumbnailUrl: artistThumb[e.key],
        ),
    ];
    final topSongs = [
      // Of two played as often, the one heard last comes first.
      for (final e in (songPlays.entries.toList()
            ..sort((a, b) => a.value != b.value
                ? b.value.compareTo(a.value)
                : songLast[b.key]!.compareTo(songLast[a.key]!)))
          .take(5))
        RankedItem(
          title: clean(songInfo[e.key]!['title']).isNotEmpty
              ? clean(songInfo[e.key]!['title'])
              : 'Unknown song',
          subtitle: clean(songInfo[e.key]!['author']).isNotEmpty
              ? clean(songInfo[e.key]!['author'])
              : clean(songInfo[e.key]!['artist_name']),
          plays: e.value,
          thumbnailUrl: clean(songInfo[e.key]!['thumbnail_url']).isEmpty
              ? null
              : clean(songInfo[e.key]!['thumbnail_url']),
        ),
    ];
    final topGenres = [
      for (final e in ranked(genrePlays).take(5))
        RankedItem(title: e.key, plays: e.value),
    ];

    final newArtists = artistPlays.keys
        .where((a) => (firstPlay[a] ?? 0) >= startMs)
        .length;

    // Longest run of consecutive listening days inside the period.
    final sortedDays = days.toList()..sort();
    var longest = 0, run = 0;
    DateTime? prev;
    for (final d in sortedDays) {
      run = (prev != null && d.difference(prev).inHours.abs() <= 25) ? run + 1 : 1;
      longest = max(longest, run);
      prev = d;
    }

    int? peak;
    var peakCount = 0;
    for (var h = 0; h < 24; h++) {
      if (hours[h] > peakCount) {
        peakCount = hours[h];
        peak = h;
      }
    }

    // Whole days, whatever the clocks did in between.
    final daysElapsed = DateTime.utc(at.year, at.month, at.day)
            .difference(DateTime.utc(start.year, start.month, start.day))
            .inDays +
        1;
    final plays = inPeriod.length;
    final artists = artistPlays.length;

    // The four parts of the Prism score. Each is 0..1 and comes straight from
    // the history; nothing is assumed.
    final consistency = (days.length / daysElapsed).clamp(0.0, 1.0);
    // Discovery and variety look perfect on a handful of songs, so they only
    // count fully from 20 songs onwards.
    final sample = (plays / 20).clamp(0.0, 1.0);
    final discovery = artists == 0 ? 0.0 : newArtists / artists * sample;
    // Two plays per artist on average counts as fully varied.
    final variety = plays == 0
        ? 0.0
        : (artists / plays / 0.5).clamp(0.0, 1.0) * sample;
    final fewSongs = plays < 20 ? ' Counts fully from 20 songs.' : '';
    // Eight songs a day on average counts as full depth.
    final depth = (plays / (daysElapsed * 8)).clamp(0.0, 1.0);
    final parts = [
      ScorePart('Consistency', consistency, 0.35,
          'You listened on ${days.length} of $daysElapsed days.'),
      ScorePart('Discovery', discovery, 0.25,
          '$newArtists of $artists artists were new to you.$fewSongs'),
      ScorePart('Variety', variety, 0.20,
          '$artists artists across $plays songs.$fewSongs'),
      ScorePart('Depth', depth, 0.20,
          '${(plays / daysElapsed).toStringAsFixed(1)} songs a day on average.'),
    ];

    return ListeningSummary._(
      period: period,
      start: start,
      end: at,
      plays: plays,
      minutes: (seconds / 60).round(),
      minutesEstimated: estimated,
      artists: artists,
      newArtists: newArtists,
      activeDays: days.length,
      daysElapsed: daysElapsed,
      longestStreak: longest,
      topArtists: topArtists,
      topSongs: topSongs,
      topGenres: topGenres,
      playsByWeekday: weekday,
      peakHour: peak,
      scoreParts: parts,
    );
  }
}

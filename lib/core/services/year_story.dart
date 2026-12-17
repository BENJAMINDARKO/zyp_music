import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

import 'listening_story.dart';

/// How much of a year the plays on record cover. A year's blueprint is only
/// made once they reach back about three months.
class YearReach {
  final int year;

  /// Days from the first song of [year] to the last, both counted.
  final int days;

  /// Days of [year] with at least one song.
  final int activeDays;

  const YearReach(this.year, this.days, this.activeDays);

  /// About three months: 90 days, less 10 for a quiet stretch.
  static const minDays = 80;
  static const minActiveDays = 20;

  bool get ready => days >= minDays && activeDays >= minActiveDays;

  /// Why there is no blueprint yet, and how far the year has got.
  static String notEnough(YearReach r) {
    String n(int v, String one) => '$v ${v == 1 ? one : '${one}s'}';
    final short = <String>[
      if (r.days < minDays) '${n(r.days, 'day')} of the $minDays it needs',
      if (r.activeDays < minActiveDays)
        '${n(r.activeDays, 'day')} with music of the $minActiveDays it needs',
    ];
    return "There isn't enough listening yet to make your ${r.year} blueprint. "
        'It reads about three months of songs, and your year so far '
        'covers ${short.join(' and ')}. Keep listening, or bring in your '
        'YouTube Music history.';
  }

  static YearReach of(Iterable<Map<String, dynamic>> plays, int year) {
    DateTime? first, last;
    final active = <int>{};
    for (final r in plays) {
      final t = r['timestamp'] as int?;
      if (t == null) continue;
      final d = DateTime.fromMillisecondsSinceEpoch(t);
      if (d.year != year) continue;
      final day = DateTime(d.year, d.month, d.day);
      active.add(day.month * 100 + day.day);
      if (first == null || day.isBefore(first)) first = day;
      if (last == null || day.isAfter(last)) last = day;
    }
    if (first == null || last == null) return YearReach(year, 0, 0);
    // Whole days apart, whatever the clocks did in between.
    final apart = DateTime.utc(last.year, last.month, last.day)
        .difference(DateTime.utc(first.year, first.month, first.day))
        .inDays;
    return YearReach(year, apart + 1, active.length);
  }
}

/// What Home needs for the year's blueprint: the story, made only once the
/// year has enough listening in it, and how far it has got.
typedef YearBlueprint = ({ListeningStory? story, YearReach reach});

/// When Home brings up the year's story: from a day between 20 and 23
/// December, drawn once a year, until it is closed or the year is over.
class YearStory {
  static const firstDay = 20, lastDay = 23;

  /// For trying the banner in a test build:
  /// `--dart-define=YEAR_STORY_NOW=true`.
  static const _always = bool.fromEnvironment('YEAR_STORY_NOW');

  static String _dayKey(int year) => 'year_story_day_$year';
  static String _closedKey(int year) => 'year_story_closed_$year';

  /// This year's day, drawn the first time it is asked for.
  static Future<int> dayFor(int year, {Random? random}) async {
    final prefs = await SharedPreferences.getInstance();
    final kept = prefs.getInt(_dayKey(year));
    if (kept != null && kept >= firstDay && kept <= lastDay) return kept;
    final day = firstDay + (random ?? Random()).nextInt(lastDay - firstDay + 1);
    await prefs.setInt(_dayKey(year), day);
    return day;
  }

  static Future<bool> isDue(DateTime now, {Random? random}) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_closedKey(now.year)) ?? false) return false;
    if (_always) return true;
    return now.month == DateTime.december &&
        now.day >= await dayFor(now.year, random: random);
  }

  static Future<void> close(int year) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_closedKey(year), true);
  }
}

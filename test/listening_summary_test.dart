import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/core/services/listening_summary.dart';

Map<String, dynamic> play(String id, String artist, DateTime at,
        {String genre = 'Afrobeats', int? seconds}) =>
    {
      'track_id': id,
      'artist_name': artist,
      'title': 'Song $id',
      'author': artist,
      'primary_genre': genre,
      'timestamp': at.millisecondsSinceEpoch,
      'durationSeconds': seconds,
    };

void main() {
  // Wednesday 9 December 2026, 20:00.
  final now = DateTime(2026, 12, 9, 20);

  test('week starts on Monday and only counts plays inside it', () {
    final rows = [
      play('a', 'Black Sherif', DateTime(2026, 12, 7, 9)),
      play('b', 'Black Sherif', DateTime(2026, 12, 8, 21)),
      play('c', 'Sarkodie', DateTime(2026, 12, 9, 21 - 2)),
      play('old', 'Old Artist', DateTime(2026, 11, 2, 10)),
    ];
    final s = ListeningSummary.compute(rows, RecapPeriod.week, now: now);
    expect(s.start, DateTime(2026, 12, 7));
    expect(s.plays, 3);
    expect(s.artists, 2);
    expect(s.topArtists.first.title, 'Black Sherif');
    expect(s.activeDays, 3);
    expect(s.daysElapsed, 3);
    expect(s.longestStreak, 3);
    expect(s.periodLabel, '7–13 Dec 2026');
  });

  test('an artist first heard before the period is not new', () {
    final rows = [
      play('x', 'Sarkodie', DateTime(2026, 10, 1)),
      play('y', 'Sarkodie', DateTime(2026, 12, 8)),
      play('z', 'King Promise', DateTime(2026, 12, 8)),
    ];
    final s = ListeningSummary.compute(rows, RecapPeriod.month, now: now);
    expect(s.newArtists, 1);
  });

  test('minutes use real lengths and say when they are estimated', () {
    final known = ListeningSummary.compute(
        [play('a', 'A', DateTime(2026, 12, 8), seconds: 180)],
        RecapPeriod.week,
        now: now);
    expect(known.minutes, 3);
    expect(known.minutesEstimated, isFalse);
    final guessed = ListeningSummary.compute(
        [play('a', 'A', DateTime(2026, 12, 8))], RecapPeriod.week, now: now);
    expect(guessed.minutesEstimated, isTrue);
  });

  test('Prism score has no floor and rises with real listening', () {
    final empty = ListeningSummary.compute([], RecapPeriod.year, now: now);
    expect(empty.prismScore, 0);
    final light = ListeningSummary.compute(
        [play('a', 'A', DateTime(2026, 3, 1))], RecapPeriod.year, now: now);
    final heavy = ListeningSummary.compute([
      for (var d = 0; d < 3; d++)
        for (var i = 0; i < 8; i++)
          play('s$d$i', 'Artist $i', DateTime(2026, 12, 7 + d, 10 + i)),
    ], RecapPeriod.week, now: now);
    expect(light.prismScore, lessThan(40));
    expect(heavy.prismScore, greaterThan(80));
  });
}

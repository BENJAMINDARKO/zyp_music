import 'dart:math';

import '../../domain/entities/video.dart';

/// A track from the listening history, with how often and how recently it
/// was played.
class PlayedTrack {
  const PlayedTrack(this.track, {required this.plays, this.lastPlayed});
  final Track track;
  final int plays;
  final DateTime? lastPlayed;
}

/// One day's Daily Prism mix and where its songs came from.
class DailyPrism {
  const DailyPrism({
    required this.tracks,
    required this.fromHistory,
    required this.fromLiked,
    required this.fresh,
  });

  static const DailyPrism empty =
      DailyPrism(tracks: [], fromHistory: 0, fromLiked: 0, fresh: 0);

  final List<Track> tracks;

  /// Songs the listener has played before.
  final int fromHistory;

  /// Liked songs that were not already picked from the history.
  final int fromLiked;

  /// Suggested songs the listener has neither played nor liked.
  final int fresh;

  bool get isEmpty => tracks.isEmpty;

  /// True when at least one song came from the listener's own activity.
  bool get isPersonal => fromHistory + fromLiked > 0;
}

/// Builds the Daily Prism: a mix of songs the listener plays, songs they
/// like, and a few they have not heard. The same inputs on the same day give
/// the same mix; the next day gives a different one.
class DailyPrismBuilder {
  static const int defaultSize = 25;

  static DailyPrism build({
    required List<PlayedTrack> played,
    required List<Track> liked,
    required List<Track> suggestions,
    required DateTime day,
    int size = defaultSize,
  }) {
    final random = Random(day.year * 10000 + day.month * 100 + day.day);
    final chosen = <String, Track>{};

    // About half from what they play, a third from what they like, and the
    // rest new to them.
    final historyTarget = (size * 0.48).round();
    final likedTarget = (size * 0.32).round();
    final freshTarget = size - historyTarget - likedTarget;

    final byWeight = _weightedOrder(played, day, random);
    final likedOrder = List.of(liked)..shuffle(random);
    final playedIds = {for (final p in played) p.track.id};
    final likedIds = {for (final t in liked) t.id};
    final freshOrder = suggestions
        .where((t) => !playedIds.contains(t.id) && !likedIds.contains(t.id))
        .toList()
      ..shuffle(random);

    int take(Iterable<Track> from, int count) {
      var added = 0;
      for (final track in from) {
        if (added >= count || chosen.length >= size) break;
        if (chosen.containsKey(track.id)) continue;
        chosen[track.id] = track;
        added++;
      }
      return added;
    }

    var fromHistory = take(byWeight, historyTarget);
    var fromLiked = take(likedOrder, likedTarget);
    var fresh = take(freshOrder, freshTarget);

    // Fill what one group could not supply from the others.
    fromHistory += take(byWeight, size);
    fromLiked += take(likedOrder, size);
    fresh += take(freshOrder, size);
    if (chosen.length < size) {
      // Nothing new left: fall back to any suggestion.
      fresh += take(List.of(suggestions)..shuffle(random), size);
    }

    final tracks = chosen.values.toList()..shuffle(random);
    _separateArtists(tracks);

    return DailyPrism(
      tracks: tracks,
      fromHistory: fromHistory,
      fromLiked: fromLiked,
      fresh: fresh,
    );
  }

  /// Played tracks in a random order that favours songs played often and
  /// recently (weighted sampling without replacement).
  static List<Track> _weightedOrder(
      List<PlayedTrack> played, DateTime day, Random random) {
    final keyed = <({double key, Track track})>[];
    for (final p in played) {
      final last = p.lastPlayed;
      final age = last == null ? 365 : day.difference(last).inDays;
      final recency = age <= 14 ? 1.0 : (age <= 60 ? 0.6 : 0.35);
      final weight = (1 + log(max(1, p.plays))) * recency;
      // nextDouble can return 0, which would make every weight tie.
      final u = max(random.nextDouble(), 1e-9);
      keyed.add((key: pow(u, 1 / weight).toDouble(), track: p.track));
    }
    keyed.sort((a, b) => b.key.compareTo(a.key));
    return [for (final k in keyed) k.track];
  }

  /// Moves songs so the same artist does not play twice in a row, where the
  /// list allows it.
  static void _separateArtists(List<Track> tracks) {
    String artist(Track t) => (t.author ?? '').trim().toLowerCase();
    for (var i = 1; i < tracks.length; i++) {
      if (artist(tracks[i]).isEmpty ||
          artist(tracks[i]) != artist(tracks[i - 1])) {
        continue;
      }
      for (var j = i + 1; j < tracks.length; j++) {
        final fitsHere = artist(tracks[j]) != artist(tracks[i - 1]);
        final fitsThere = j + 1 >= tracks.length ||
            artist(tracks[i]) != artist(tracks[j + 1]);
        if (fitsHere && fitsThere && artist(tracks[i]) != artist(tracks[j - 1])) {
          final swap = tracks[i];
          tracks[i] = tracks[j];
          tracks[j] = swap;
          break;
        }
      }
    }
  }
}

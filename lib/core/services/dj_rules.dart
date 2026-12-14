import 'dart:collection';
import 'dart:math';

import '../../domain/entities/auto_dj_mode.dart';
import '../../domain/entities/video.dart';

/// An artist's genres and country, from the artist matrix or the
/// enrichment cache. Empty [genres] means the artist is unknown.
class DjProfile {
  final List<String> genres;
  final String? country;
  const DjProfile(this.genres, this.country);
  static const unknown = DjProfile(<String>[], null);
  bool get isKnown => genres.isNotEmpty;
}

/// Measured tempo and energy of one song (`track_metadata`).
class DjFeatures {
  final double? bpm;
  final double? energy;
  const DjFeatures({this.bpm, this.energy});
}

/// What a DJ session is about: the song the listener chose, with its
/// artist's genres, country, year, tempo and energy.
class DjAnchor {
  final Track track;
  final List<String> genres;
  final String? country;
  final int? year;
  final DjFeatures? features;

  /// What the listener's own songs around [track] have in common. Only a
  /// hint for when nobody knows the artist: people mix countries.
  final DjProfile? nearby;
  const DjAnchor({
    required this.track,
    required this.genres,
    this.country,
    this.year,
    this.features,
    this.nearby,
  });

  DjAnchor copyWith({List<String>? genres, String? country, DjFeatures? features}) =>
      DjAnchor(
        track: track,
        genres: genres ?? this.genres,
        country: country ?? this.country,
        year: year,
        features: features ?? this.features,
        nearby: nearby,
      );
}

/// Picks the next song for Similar, Same artist and Deep cuts.
///
/// Every pick is measured against the session [anchor], which only the
/// listener sets (by starting a song, picking one from the queue or
/// switching mode). The DJ's own picks never move it, so a session can't
/// wander off one small step at a time.
///
/// Every mode:
///  - never repeats one of the last 200 songs, or a re-upload of a song
///    already heard (same title and lead artist);
///  - leaves out karaoke, covers, remixes, live and speed edits, long mixes
///    and the like, unless the anchor carries the same tag;
///  - blocks the artist just queued, keeps others from the last 10 rare,
///    and lets an artist appear at most twice until 10 different artists
///    have. Queued songs count, since the queue runs well ahead;
///  - takes an artist it doesn't know only from the anchor's own radio,
///    near its top, never two in a row, and at a discount.
///
/// Per mode:
///  - Similar: genre closeness of 0.55 to the anchor, same world region.
///  - Same artist: only songs crediting the anchor's artist; nearer years
///    first.
///  - Deep cuts: 0.55 to the anchor, from artists not in the listening
///    history and not the anchor's own.
///
/// The limits never relax into other genres: when nothing passes, [pick]
/// returns null.
///
/// Smart DJ doesn't pick songs. With it on, the best few songs the mode
/// accepts are ranked by how well they mix out of the song before
/// ([bestToMix]); it never adds one the mode would refuse.
class AnchoredDj {
  AnchoredDj({
    required this.proximity,
    required this.regionScore,
    Random? random,
  }) : _random = random ?? Random();

  /// Genre closeness of two genre lists, 0..1.
  final double Function(List<String> a, List<String> b) proximity;

  /// 1.0 same country, 0.85 same region, lower elsewhere; 1.0 when unknown.
  final double Function(String? a, String? b) regionScore;
  final Random _random;

  static const int lookahead = 10;
  static const int historyLimit = 200;
  static const int artistCooldown = 10;
  static const int rotationCap = 2;
  static const int rotationUnique = 10;
  static const int topK = 5;
  static const double sameRegion = 0.85;
  static const int unverifiedRadioDepth = 25;
  static const double unverifiedDiscount = 0.5;

  /// Songs more than this many years from the anchor's don't follow it
  /// (except in Deep cuts), when both years are known.
  static const int maxYearGap = 15;

  /// Genres only older acts are filed under. An artist carrying one, and
  /// none of [_modernMarkers], is an older act.
  static const Set<String> _oldEraMarkers = {
    'burger highlife', 'guitar band highlife', 'palmwine highlife',
    'adowa', 'adadamu', 'afrobeat (fela)', 'juju', 'apala', 'sakara',
    'motown', 'disco', 'classic rock', 'rock and roll', 'rockabilly',
    'doo-wop', 'bebop', 'swing', 'big band', 'delta blues', 'mbaqanga',
  };
  static const Set<String> _modernMarkers = {
    'afrobeats', 'ghana afrobeats', 'afro-fusion', 'afroswing', 'amapiano',
    'drill', 'asakaa', 'trap', 'alte',
  };

  /// Whether [genres] mark an older act (Daddy Lumba, Amakye Dede, Motown).
  static bool isOldEra(List<String> genres) {
    var old = false;
    for (final g in genres) {
      final k = g.trim().toLowerCase();
      if (_modernMarkers.contains(k)) return false;
      if (_oldEraMarkers.contains(k) || k.startsWith('classic ')) old = true;
    }
    return old;
  }

  /// Whether [t] is from another era than the anchor: an older act after a
  /// current one, or a song [maxYearGap] years apart. Deep cuts and Time
  /// travel are about other eras, so callers skip this for them.
  static bool outOfEra({
    required List<String> anchorGenres,
    required int? anchorYear,
    required List<String> genres,
    required int? year,
  }) {
    if (!isOldEra(anchorGenres) && isOldEra(genres)) return true;
    if (anchorYear != null && year != null && anchorYear > 0 && year > 0) {
      return (anchorYear - year).abs() > maxYearGap;
    }
    return false;
  }

  final List<String> _artists = <String>[]; // newest first
  final Queue<String> _ids = Queue<String>();
  final Queue<String> _keys = Queue<String>();
  final Map<String, int> _plays = <String, int>{};
  final List<Track> _recent = <Track>[]; // newest first
  String? _lastRegistered;

  DjAnchor? anchor;

  void lockAnchor(DjAnchor a) => anchor = a;

  void reset() {
    _artists.clear();
    _ids.clear();
    _keys.clear();
    _plays.clear();
    _recent.clear();
    _lastRegistered = null;
  }

  /// Counts [t] as heard: called for each song the DJ queues and each song
  /// the listener plays. Calling twice in a row for one song is a no-op.
  void registerPlayed(Track t) {
    if (_lastRegistered == t.id) return;
    _lastRegistered = t.id;
    final artist = leadArtist(t.author);
    if (artist.isNotEmpty) {
      _artists.insert(0, artist);
      if (_artists.length > artistCooldown + 1) _artists.removeLast();
      _plays[artist] = (_plays[artist] ?? 0) + 1;
    }
    _ids.addLast(t.id);
    while (_ids.length > historyLimit) {
      _ids.removeFirst();
    }
    _keys.addLast(songKey(t));
    while (_keys.length > historyLimit) {
      _keys.removeFirst();
    }
    _recent.insert(0, t);
    if (_recent.length > artistCooldown) _recent.removeLast();
  }

  bool hasPlayed(String id) => _ids.contains(id);

  /// 0.0 for the artist just queued, 0.05 within the last 10, else 1.0.
  double cooldown(String artist) {
    final i = _artists.indexOf(norm(artist));
    if (i < 0) return 1.0;
    if (i == 0) return 0.0;
    if (i <= artistCooldown) return 0.05;
    return 1.0;
  }

  bool rotationBlocked(String artist) =>
      _plays.length < rotationUnique && (_plays[norm(artist)] ?? 0) >= rotationCap;

  /// Scores [candidates] (in the order their source ranked them) and picks
  /// one from the best few, or returns null when none keeps to [mode].
  ///
  /// [previous] is the song the pick will follow. [anchorRadio] holds the
  /// ids on the anchor's own radio, in order: the only place an unknown
  /// artist is taken from. [familiarArtists] are lead artists from the
  /// listening history (for Deep cuts). With [mix], the best of the accepted
  /// songs to mix out of [previous] is taken.
  Track? pick({
    required AutoDJMode mode,
    required List<Track> candidates,
    required Track previous,
    required DjProfile Function(Track t) profileOf,
    DjFeatures? Function(String id)? featuresOf,
    Set<String> familiarArtists = const <String>{},
    List<String> anchorRadio = const <String>[],
    Set<String> circle = const <String>{},
    bool mix = false,
  }) {
    if (mode == AutoDJMode.off) return null;
    final features = featuresOf ?? (_) => null;
    var a = anchor;
    if (a == null) {
      final p = profileOf(previous);
      a = DjAnchor(
        track: previous,
        genres: p.genres,
        country: p.country,
        year: previous.year,
        features: features(previous.id),
      );
    }
    if (a.genres.isEmpty) {
      // An artist nobody has filed: take the genres its own radio agrees on.
      final radioSet = anchorRadio.take(15).toSet();
      final onRadio = candidates.where((t) => radioSet.contains(t.id)).toList();
      final inferred = inferGenres(onRadio, profileOf);
      if (inferred.isNotEmpty) {
        a = a.copyWith(genres: inferred, country: a.country ?? inferCountry(onRadio, profileOf));
      } else if (a.nearby case final hint?) {
        a = a.copyWith(genres: hint.genres, country: a.country ?? hint.country);
      }
    }
    anchor = a;
    final anchorTrack = a.track;

    final anchorCredits = credits(anchorTrack.author);
    final anchorLead = leadArtist(anchorTrack.author);
    final previousLead = leadArtist(previous.author);
    final previousGenres = profileOf(previous).genres;
    final previousUnverified = previous.id != anchorTrack.id && previousGenres.isEmpty;

    final heard = <String>{
      songKey(anchorTrack),
      songKey(previous),
      ..._keys,
    };

    final scored = <MapEntry<Track, double>>[];
    for (var rank = 0; rank < candidates.length; rank++) {
      final t = candidates[rank];
      if (t.id == previous.id || t.id == anchorTrack.id || hasPlayed(t.id)) continue;
      if (heard.contains(songKey(t))) continue;
      if (isJunk(t, anchorTrack)) continue;
      final artist = leadArtist(t.author);
      final sameArtist = mode == AutoDJMode.sameArtist;

      if (sameArtist) {
        // Search also returns covers and namesakes: keep only real credits.
        if (credits(t.author).intersection(anchorCredits).isEmpty) {
          continue;
        }
        final s = 1.0 / (1.0 + rank * 0.04) * yearBonus(a.year, t.year);
        scored.add(MapEntry(t, s));
        continue;
      }

      if (artist == previousLead || cooldown(artist) == 0.0 || rotationBlocked(artist)) continue;
      var score = 1.0 / (1.0 + rank * 0.04) * cooldown(artist);

      final profile = profileOf(t);
      final verified = profile.isKnown && a.genres.isNotEmpty;
      if (circle.contains(t.id)) {
        // Someone the anchor's artist records with belongs, whatever their
        // genre is called.
        score *= regionScore(a.country, profile.country);
        if (outOfEra(anchorGenres: a.genres, anchorYear: a.year, genres: profile.genres, year: t.year)) {
          continue;
        }
      } else if (verified) {
        final toAnchor = proximity(a.genres, profile.genres);
        if (toAnchor < minGenre(mode)) continue;
        score *= toAnchor;
        if (mode != AutoDJMode.deepCuts &&
            outOfEra(anchorGenres: a.genres, anchorYear: a.year, genres: profile.genres, year: t.year)) {
          continue;
        }
        final region = regionScore(a.country, profile.country);
        if (region < sameRegion) continue;
        score *= region;
      } else {
        // Unknown artist: trust only the anchor's own radio, near its top,
        // never twice running.
        final at = anchorRadio.indexOf(t.id);
        if (at < 0 || at > unverifiedRadioDepth || previousUnverified) continue;
        if (mode != AutoDJMode.deepCuts &&
            outOfEra(anchorGenres: a.genres, anchorYear: a.year, genres: const [], year: t.year)) {
          continue;
        }
        score *= unverifiedDiscount;
      }

      if (mode == AutoDJMode.deepCuts) {
        if (familiarArtists.contains(artist) || artist == anchorLead) continue;
      }

      scored.add(MapEntry(t, score));
    }

    if (scored.isEmpty) return null;
    scored.sort((x, y) => y.value.compareTo(x.value));
    // Roulette over the best few, so one anchor doesn't always lead to one song.
    final top = scored.take(topK).toList();
    if (mix) {
      return bestToMix([for (final e in top) e.key], previous: previous, featuresOf: features) ??
          top.first.key;
    }
    var roll = _random.nextDouble() * top.fold<double>(0, (s, e) => s + e.value);
    for (final e in top) {
      roll -= e.value;
      if (roll <= 0) return e.key;
    }
    return top.first.key;
  }

  /// The least genre closeness to the anchor each mode accepts.
  static double minGenre(AutoDJMode mode) {
    switch (mode) {
      case AutoDJMode.similarSongs:
      case AutoDJMode.deepCuts:
        return 0.55;
      default:
        return 0.0;
    }
  }

  /// Of [songs] (best first), the one whose tempo and energy are closest to
  /// [previous]. Null when [previous] or every song is unmeasured, or none
  /// comes close: the mode's own favourite should play then, and the change
  /// is made with a cut or an echo instead of a blend.
  static Track? bestToMix(
    List<Track> songs, {
    required Track previous,
    required DjFeatures? Function(String id) featuresOf,
  }) {
    final from = featuresOf(previous.id);
    if (from == null) return null;
    Track? best;
    var bestFit = minMixFit;
    for (final t in songs) {
      final f = featuresOf(t.id);
      if (f == null) continue;
      final fit = mixFit(from, f);
      if (fit > bestFit) {
        best = t;
        bestFit = fit;
      }
    }
    return best;
  }

  static const double minMixFit = 0.45;

  /// How well a song measured [b] follows one measured [a], 0..1.
  static double mixFit(DjFeatures a, DjFeatures b) {
    final tempoA = a.bpm ?? 0, tempoB = b.bpm ?? 0;
    final tempo = tempoA > 0 && tempoB > 0 ? tempoCloseness(tempoA, tempoB) : 0.5;
    final ea = a.energy, eb = b.energy;
    final energy = ea != null && eb != null ? max(1.0 - (ea - eb).abs(), 0.3) : 0.7;
    return tempo * energy;
  }

  static String norm(String? s) => (s ?? '').trim().toLowerCase();

  static final RegExp _creditSplit = RegExp(
    r'\s*(?:,|&|\+|/|(?<=\s)x(?=\s)|\bfeat\.?|\bft\.?|\bfeaturing\b|\bwith\b|\band\b)\s*',
    caseSensitive: false,
  );

  /// Everyone credited: "Burna Boy & Ed Sheeran feat. Tems" → burna boy,
  /// ed sheeran, tems. YouTube's " - Topic" channel suffix is dropped.
  static Set<String> credits(String? artist) {
    final cleaned = (artist ?? '').replaceAll(RegExp(r'\s*-\s*topic\s*$', caseSensitive: false), '');
    return cleaned.split(_creditSplit).map(norm).where((s) => s.isNotEmpty).toSet();
  }

  static final RegExp _featured = RegExp(
      r'[(\[\s](?:feat\.?|ft\.?|featuring)\s+([^)\]]+)',
      caseSensitive: false);

  /// Everyone on [t]: its artists and those its title features, lowercased.
  static Set<String> everyoneOn(Track t) => {
        ...credits(t.author),
        for (final m in _featured.allMatches(t.title)) ...credits(m.group(1)),
      };

  /// The first credited artist, lowercased.
  static String leadArtist(String? artist) {
    final c = credits(artist);
    return c.isEmpty ? '' : c.first;
  }

  /// "Americana (2021 Remastered Version)" by Piero Piccioni →
  /// "americana|piero piccioni": a re-upload has the same key.
  static String songKey(Track t) {
    final title = t.title
        .replaceAll(RegExp(r'\s*[(\[][^)\]]*[)\]]'), '')
        .replaceAll(RegExp(r'\s+-\s+.*$'), '')
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N} ]', unicode: true), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return '$title|${leadArtist(t.author)}';
  }

  static final RegExp _junk = RegExp(
    r'karaoke|instrumental|\bcover\b|sped[ -]?up|slowed|nightcore|\b8d\b|reverb|type beat|'
    r'\bloop\b|\b1 hour\b|\bhour\b.*\bmix\b|full album|non[- ]?stop|\bmixtape\b|\bmegamix\b|'
    r'\bdj mix\b|\bringtone\b|\bremix\b|\blive\b|acoustic|a cappella|acapella',
    caseSensitive: false,
  );

  /// The edit tags in [title] (karaoke, cover, remix, live, ...).
  static Set<String> junkTags(String title) =>
      _junk.allMatches(title).map((m) => m.group(0)!.toLowerCase()).toSet();

  /// True for uploads that aren't the song as released. A tag the anchor
  /// itself carries is allowed (a live anchor may go on with live songs).
  /// Anything under a minute or over 12 minutes is left out.
  static bool isJunk(Track t, Track anchor) {
    final secs = t.duration?.inSeconds;
    if (secs != null && ((secs > 0 && secs < 60) || secs > 12 * 60)) return true;
    final tags = junkTags(t.title);
    if (tags.isEmpty) return false;
    return !junkTags(anchor.title).containsAll(tags);
  }

  /// Same year 1.0, then 0.7, 0.55, 0.4, 0.3 and 0.2 from five years apart;
  /// unknown is neutral.
  static double yearBonus(int? anchor, int? year) {
    if (anchor == null || year == null) return 1.0;
    switch ((year - anchor).abs()) {
      case 0:
        return 1.0;
      case 1:
        return 0.7;
      case 2:
        return 0.55;
      case 3:
        return 0.4;
      case 4:
        return 0.3;
      default:
        return 0.2;
    }
  }

  /// 1.0 at the same tempo, falling off over about 12 BPM, never below 0.3.
  /// Half and double time count as close.
  static double tempoCloseness(double target, double bpm) {
    final d = [bpm, bpm * 2, bpm / 2].map((b) => (b - target).abs()).reduce(min);
    return max(exp(-(d / 12.0) * (d / 12.0)), 0.3);
  }

  /// Genres shared by at least two of [tracks]' known artists, most common
  /// first (at most three).
  static List<String> inferGenres(List<Track> tracks, DjProfile Function(Track) profileOf) {
    final counts = <String, int>{};
    final seen = <String>{};
    for (final t in tracks) {
      if (!seen.add(leadArtist(t.author))) continue;
      for (final g in profileOf(t).genres) {
        counts[g] = (counts[g] ?? 0) + 1;
      }
    }
    final shared = counts.entries.where((e) => e.value >= 2).toList()
      ..sort((x, y) => y.value.compareTo(x.value));
    return shared.take(3).map((e) => e.key).toList();
  }

  /// What [songs], nearest first, say about an unknown one among them: the
  /// country and genres of the nearest, when all of them are from one region
  /// of the world. Null when they are not, or nobody knows them.
  DjProfile? hintFrom(Iterable<DjProfile> songs) {
    final known = [
      for (final p in songs)
        if (p.isKnown && p.country != null) p,
    ];
    if (known.isEmpty) return null;
    final nearest = known.first;
    if (known.any((p) => regionScore(nearest.country, p.country) < sameRegion)) return null;
    return DjProfile(nearest.genres.take(3).toList(), nearest.country!.toUpperCase());
  }

  /// The country most of [tracks]' known artists come from, when one
  /// clearly leads (at least two artists).
  static String? inferCountry(List<Track> tracks, DjProfile Function(Track) profileOf) {
    final counts = <String, int>{};
    final seen = <String>{};
    for (final t in tracks) {
      if (!seen.add(leadArtist(t.author))) continue;
      final c = profileOf(t).country;
      if (c != null && c.isNotEmpty) counts[c.toUpperCase()] = (counts[c.toUpperCase()] ?? 0) + 1;
    }
    if (counts.isEmpty) return null;
    final best = counts.entries.reduce((x, y) => y.value > x.value ? y : x);
    return best.value >= 2 ? best.key : null;
  }
}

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
  const DjAnchor({
    required this.track,
    required this.genres,
    this.country,
    this.year,
    this.features,
  });

  DjAnchor copyWith({List<String>? genres, String? country, DjFeatures? features}) =>
      DjAnchor(
        track: track,
        genres: genres ?? this.genres,
        country: country ?? this.country,
        year: year,
        features: features ?? this.features,
      );
}

/// Picks the next song for Similar, Smart DJ, Same artist and Deep cuts.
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
///  - Smart DJ: 0.40 to the anchor and 0.30 to the song before; tempo,
///    energy and era close to the anchor and the last few songs, with
///    energy never more than 0.35 from the anchor's. One pick in ten may
///    leave the region, never the genre.
///  - Same artist: only songs crediting the anchor's artist; nearer years
///    first.
///  - Deep cuts: 0.55 to the anchor, from artists not in the listening
///    history and not the anchor's own.
///
/// The limits never relax into other genres: when nothing passes, [pick]
/// returns null.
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
  static const double regionLeave = 0.10;
  static const int markovWindow = 3;
  static const int topK = 5;
  static const double sameRegion = 0.85;
  static const double minFlowGenre = 0.30;
  static const double maxEnergyJump = 0.35;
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
  /// listening history (for Deep cuts).
  Track? pick({
    required AutoDJMode mode,
    required List<Track> candidates,
    required Track previous,
    required DjProfile Function(Track t) profileOf,
    DjFeatures? Function(String id)? featuresOf,
    Set<String> familiarArtists = const <String>{},
    List<String> anchorRadio = const <String>[],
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
      }
    }
    anchor = a;
    final anchorTrack = a.track;

    final leave = mode == AutoDJMode.smartDj && _random.nextDouble() < regionLeave;
    final anchorCredits = credits(anchorTrack.author);
    final anchorLead = leadArtist(anchorTrack.author);
    final previousLead = leadArtist(previous.author);
    final previousGenres = profileOf(previous).genres;
    final previousUnverified = previous.id != anchorTrack.id && previousGenres.isEmpty;

    // Tempo and energy to aim for: the anchor's, blended with the last few songs'.
    final aimed = <DjFeatures>[
      if (a.features != null) a.features!,
      for (final t in _recent.take(markovWindow))
        if (features(t.id) != null) features(t.id)!,
    ];
    final bpms = aimed.map((f) => f.bpm).whereType<double>().where((b) => b > 0).toList();
    final energies = aimed.map((f) => f.energy).whereType<double>().toList();
    final targetBpm = bpms.isEmpty ? null : bpms.reduce((x, y) => x + y) / bpms.length;
    final targetEnergy =
        energies.isEmpty ? null : energies.reduce((x, y) => x + y) / energies.length;
    final anchorEnergy = a.features?.energy;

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
        if (credits(t.author).intersection(anchorCredits).isEmpty && artist != anchorLead) {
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
      if (verified) {
        final toAnchor = proximity(a.genres, profile.genres);
        if (toAnchor < minGenre(mode)) continue;
        if (mode == AutoDJMode.smartDj && previousGenres.isNotEmpty) {
          if (proximity(previousGenres, profile.genres) < minFlowGenre) continue;
        }
        score *= toAnchor;
        if (mode != AutoDJMode.deepCuts &&
            outOfEra(anchorGenres: a.genres, anchorYear: a.year, genres: profile.genres, year: t.year)) {
          continue;
        }
        final region = regionScore(a.country, profile.country);
        if (region < sameRegion && !leave) continue;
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

      if (mode == AutoDJMode.smartDj) {
        score *= max(yearBonus(a.year, t.year), 0.4);
        final f = features(t.id);
        if (targetBpm != null && f?.bpm != null && f!.bpm! > 0) {
          score *= tempoCloseness(targetBpm, f.bpm!);
        }
        final e = f?.energy;
        if (e != null) {
          if (anchorEnergy != null && (anchorEnergy - e).abs() > maxEnergyJump) continue;
          if (targetEnergy != null) score *= max(1.0 - (targetEnergy - e).abs(), 0.3);
        }
      }
      scored.add(MapEntry(t, score));
    }

    if (scored.isEmpty) return null;
    scored.sort((x, y) => y.value.compareTo(x.value));
    // Roulette over the best few, so one anchor doesn't always lead to one song.
    final top = scored.take(topK).toList();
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
      case AutoDJMode.smartDj:
        return 0.40;
      default:
        return 0.0;
    }
  }

  static String norm(String? s) => (s ?? '').trim().toLowerCase();

  static final RegExp _creditSplit = RegExp(
    r'\s*(?:,|&|\+|/|\bx\b|\bfeat\.?|\bft\.?|\bfeaturing\b|\bwith\b|\band\b)\s*',
    caseSensitive: false,
  );

  /// Everyone credited: "Burna Boy & Ed Sheeran feat. Tems" → burna boy,
  /// ed sheeran, tems. YouTube's " - Topic" channel suffix is dropped.
  static Set<String> credits(String? artist) {
    final cleaned = (artist ?? '').replaceAll(RegExp(r'\s*-\s*topic\s*$', caseSensitive: false), '');
    return cleaned.split(_creditSplit).map(norm).where((s) => s.isNotEmpty).toSet();
  }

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

/// Builds a mood card's mix from each chosen artist's own songs.
class MoodMix {
  static const int perArtist = 3;
  static const int maxSongs = 30;

  /// [songs] are search results for each of [artists]. Only songs credited
  /// to that artist are kept (search also returns covers, tributes and
  /// namesakes), edits and long mixes are left out, and the artists take
  /// turns so no two songs by one artist play back to back.
  static List<Track> build(List<String> artists, Map<String, List<Track>> songs) {
    final seen = <String>{};
    final perArtistLists = <List<Track>>[];
    for (final a in artists) {
      final name = AnchoredDj.norm(a);
      final probe = Track(id: '', title: '', author: a);
      final kept = (songs[a] ?? const <Track>[])
          .where((t) =>
              AnchoredDj.credits(t.author).contains(name) &&
              !AnchoredDj.isJunk(t, probe) &&
              seen.add(t.id))
          .take(perArtist)
          .toList();
      if (kept.isNotEmpty) perArtistLists.add(kept);
    }
    final out = <Track>[];
    var round = 0;
    while (out.length < maxSongs && perArtistLists.any((l) => round < l.length)) {
      for (final l in perArtistLists) {
        if (round < l.length && out.length < maxSongs) out.add(l[round]);
      }
      round++;
    }
    return out;
  }

  /// Matrix artists filed under any of [genres] (and, when given, from one
  /// of [countries]), shuffled, plus any [named] artists first; at most
  /// [limit].
  static List<String> pickArtists({
    required Iterable<({String name, String? country, List<String> genres})> matrix,
    List<String> genres = const <String>[],
    List<String> countries = const <String>[],
    List<String> named = const <String>[],
    int limit = 10,
    Random? random,
  }) {
    final wanted = genres.map(AnchoredDj.norm).toSet();
    final where = countries.map((c) => c.toUpperCase()).toSet();
    final pool = matrix
        .where((a) =>
            a.genres.any((g) => wanted.contains(AnchoredDj.norm(g))) &&
            (where.isEmpty || (a.country != null && where.contains(a.country))))
        .map((a) => a.name)
        .toList()
      ..shuffle(random ?? Random());
    final out = <String>[];
    final seen = <String>{};
    for (final n in [...named, ...pool]) {
      if (out.length >= limit) break;
      if (seen.add(AnchoredDj.norm(n))) out.add(n);
    }
    return out;
  }
}

import 'dart:math';

import 'listening_summary.dart';

/// What the curated artist list knows about one artist.
typedef ArtistFacts = ({String? country, List<String> genres});

/// Looks an artist up in the curated list by name; null when unknown.
typedef ArtistLookup = ArtistFacts? Function(String artist);

/// Direct neighbours of a genre in the genre graph, with similarity 0..1.
typedef NeighborLookup = Map<String, double> Function(String genre);

/// A curated artist the user hasn't played, and why it fits them.
class ArtistSuggestion {
  final String name;
  final String? country;
  final double score;
  final String becauseGenre; // the user's genre that matched best
  final String matchedGenre; // the artist's genre it matched
  const ArtistSuggestion({
    required this.name,
    required this.country,
    required this.score,
    required this.becauseGenre,
    required this.matchedGenre,
  });
}

/// A stretch of time and what defined it ("Jan–Mar", "Highlife").
class Chapter {
  final String label;
  final String headline;
  final int plays;
  const Chapter(this.label, this.headline, this.plays);
}

/// The listening personality: a name plus the facts it was built from.
class Persona {
  final String title;
  final String summary;
  final List<String> reasons;
  const Persona(this.title, this.summary, this.reasons);
}

/// The story told by a recap: the user's sound, where it comes from, how it
/// moved and what to play next. Every line is worked out from real plays, the
/// genre graph and the curated artist list; nothing is compared with other
/// listeners because the app has no such data.
class RecapInsights {
  final ListeningSummary summary;
  final List<Map<String, dynamic>> periodRows;

  /// Genres played, by number of plays, most first.
  final List<MapEntry<String, int>> genres;

  /// Neighbouring genres of the top genre that the user also played.
  final List<String> soundNeighbours;

  /// Groups of genres that sit close together in the graph.
  final List<List<String>> soundFamilies;

  /// Country code → plays, for plays whose lead artist is known.
  final List<MapEntry<String, int>> countries;
  final int playsWithKnownCountry;

  final List<RankedItem> onRepeat;
  final List<({String artist, int plays, DateTime firstHeard})> discoveries;
  final List<Chapter> chapters;
  final Persona persona;
  final List<ArtistSuggestion> suggestions;

  /// Average measured tempo and energy (0..1); null when nothing was measured.
  final double? avgBpm;
  final double? avgEnergy;

  /// Average energy for day (06–18) and night (18–06) plays, when both exist.
  final double? dayEnergy;
  final double? nightEnergy;

  /// The measured song with the most energy and the calmest one.
  final Map<String, dynamic>? peakSong;
  final Map<String, dynamic>? calmSong;

  const RecapInsights._({
    required this.summary,
    required this.periodRows,
    required this.genres,
    required this.soundNeighbours,
    required this.soundFamilies,
    required this.countries,
    required this.playsWithKnownCountry,
    required this.onRepeat,
    required this.discoveries,
    required this.chapters,
    required this.persona,
    required this.suggestions,
    required this.avgBpm,
    required this.avgEnergy,
    required this.dayEnergy,
    required this.nightEnergy,
    required this.peakSong,
    required this.calmSong,
  });

  static const countryNames = {
    'GH': 'Ghana', 'NG': 'Nigeria', 'KE': 'Kenya', 'ZA': 'South Africa',
    'TZ': 'Tanzania', 'UG': 'Uganda', 'ZM': 'Zambia', 'ZW': 'Zimbabwe',
    'CI': "Côte d'Ivoire", 'CM': 'Cameroon', 'SN': 'Senegal', 'CD': 'DR Congo',
    'ML': 'Mali', 'BJ': 'Benin', 'TG': 'Togo', 'ET': 'Ethiopia', 'RW': 'Rwanda',
    'MW': 'Malawi', 'AO': 'Angola', 'MZ': 'Mozambique', 'EG': 'Egypt',
    'MA': 'Morocco', 'US': 'the United States', 'GB': 'the United Kingdom',
    'CA': 'Canada', 'JM': 'Jamaica', 'TT': 'Trinidad and Tobago',
    'FR': 'France', 'DE': 'Germany', 'ES': 'Spain', 'IT': 'Italy',
    'NL': 'the Netherlands', 'SE': 'Sweden', 'IE': 'Ireland', 'BR': 'Brazil',
    'CO': 'Colombia', 'PR': 'Puerto Rico', 'MX': 'Mexico', 'AR': 'Argentina',
    'IN': 'India', 'JP': 'Japan', 'KR': 'South Korea', 'AU': 'Australia',
  };

  /// "Ghana", or null for codes that aren't a single country.
  static String? countryName(String code) => countryNames[code];

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  static final _leadSplitter = RegExp(
      r'\s*(?:,|&| x | feat\.?| ft\.?| featuring | and )\s*',
      caseSensitive: false);

  static String leadArtist(String artist) =>
      artist.split(_leadSplitter).first.trim();

  static RecapInsights build({
    required List<Map<String, dynamic>> rows,
    required RecapPeriod period,
    required ArtistLookup artistLookup,
    required NeighborLookup neighbors,
    required Iterable<({String name, String? country, List<String> genres})>
        curatedArtists,
    DateTime? now,
  }) {
    final summary = ListeningSummary.compute(rows, period, now: now);
    final startMs = summary.start.millisecondsSinceEpoch;
    final endMs = summary.end.millisecondsSinceEpoch;
    final inPeriod = [
      for (final r in rows)
        if ((r['timestamp'] as int? ?? 0) >= startMs &&
            (r['timestamp'] as int? ?? 0) <= endMs)
          r,
    ]..sort((a, b) => (a['timestamp'] as int).compareTo(b['timestamp'] as int));

    String clean(Object? v) => (v as String?)?.trim() ?? '';
    bool known(String s) => s.isNotEmpty && s.toLowerCase() != 'unknown';

    // ── Genres ──────────────────────────────────────────────────────────
    final genreCounts = <String, int>{};
    for (final r in inPeriod) {
      final g = clean(r['primary_genre']);
      if (known(g)) genreCounts[g] = (genreCounts[g] ?? 0) + 1;
    }
    final genres = genreCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    double similarity(String a, String b) {
      if (a.toLowerCase() == b.toLowerCase()) return 1;
      return max(neighbors(a)[b] ?? 0, neighbors(b)[a] ?? 0);
    }

    final soundNeighbours = <String>[];
    if (genres.isNotEmpty) {
      final top = genres.first.key;
      final close = genres.skip(1).where((g) => similarity(top, g.key) >= 0.6);
      soundNeighbours.addAll(close.take(2).map((g) => g.key));
    }

    // Families: genres joined when the graph rates them 0.6 or closer.
    final families = <List<String>>[];
    for (final g in genres.map((e) => e.key)) {
      final home = families.firstWhere(
        (f) => f.any((m) => similarity(m, g) >= 0.6),
        orElse: () {
          final f = <String>[];
          families.add(f);
          return f;
        },
      );
      home.add(g);
    }

    // ── Countries ───────────────────────────────────────────────────────
    final countryCounts = <String, int>{};
    var withCountry = 0;
    final factsCache = <String, ArtistFacts?>{};
    ArtistFacts? facts(String artist) =>
        factsCache.putIfAbsent(artist, () => artistLookup(leadArtist(artist)));
    for (final r in inPeriod) {
      final artist = clean(r['artist_name']);
      if (!known(artist)) continue;
      final code = facts(artist)?.country;
      if (code == null || countryName(code) == null) continue;
      countryCounts[code] = (countryCounts[code] ?? 0) + 1;
      withCountry++;
    }
    final countries = countryCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    // ── On repeat and discoveries ───────────────────────────────────────
    final onRepeat =
        summary.topSongs.where((s) => s.plays >= 3).toList(growable: false);

    final firstEver = <String, int>{};
    for (final r in rows) {
      final a = clean(r['artist_name']).toLowerCase();
      if (!known(a)) continue;
      final ts = r['timestamp'] as int? ?? 0;
      if (ts < (firstEver[a] ?? 1 << 62)) firstEver[a] = ts;
    }
    final newPlays = <String, int>{};
    final display = <String, String>{};
    for (final r in inPeriod) {
      final a = clean(r['artist_name']);
      final k = a.toLowerCase();
      if (!known(a) || (firstEver[k] ?? 0) < startMs) continue;
      newPlays[k] = (newPlays[k] ?? 0) + 1;
      display.putIfAbsent(k, () => a);
    }
    final discoveries = [
      for (final e in (newPlays.entries.toList()
            ..sort((a, b) => b.value.compareTo(a.value)))
          .take(5))
        (
          artist: display[e.key]!,
          plays: e.value,
          firstHeard: DateTime.fromMillisecondsSinceEpoch(firstEver[e.key]!),
        ),
    ];

    // ── Chapters: what defined each month of a year, or week of a month ─
    final chapters = <Chapter>[];
    if (period != RecapPeriod.week) {
      final buckets = <int, List<Map<String, dynamic>>>{};
      for (final r in inPeriod) {
        final d = DateTime.fromMillisecondsSinceEpoch(r['timestamp'] as int);
        final key = period == RecapPeriod.year ? d.month : ((d.day - 1) ~/ 7);
        buckets.putIfAbsent(key, () => []).add(r);
      }
      final keys = buckets.keys.toList()..sort();
      String leader(List<Map<String, dynamic>> rs, String field) {
        final c = <String, int>{};
        for (final r in rs) {
          final v = clean(r[field]);
          if (known(v)) c[v] = (c[v] ?? 0) + 1;
        }
        if (c.isEmpty) return '';
        return (c.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
            .first
            .key;
      }

      for (final k in keys) {
        final rs = buckets[k]!;
        final field =
            period == RecapPeriod.year ? 'primary_genre' : 'artist_name';
        final head = leader(rs, field);
        if (head.isEmpty) continue;
        final label = period == RecapPeriod.year
            ? _months[k - 1]
            : 'Week ${k + 1}';
        // Merge neighbouring months led by the same genre: "Jan–Mar".
        if (period == RecapPeriod.year &&
            chapters.isNotEmpty &&
            chapters.last.headline == head) {
          final prev = chapters.removeLast();
          final first = prev.label.split('–').first;
          chapters.add(Chapter('$first–$label', head, prev.plays + rs.length));
        } else {
          chapters.add(Chapter(label, head, rs.length));
        }
      }
    }

    // ── Persona ─────────────────────────────────────────────────────────
    final peak = summary.peakHour;
    final when = peak == null
        ? ''
        : (peak >= 22 || peak < 5)
            ? 'Late-night'
            : peak < 12
                ? 'Morning'
                : peak < 18
                    ? 'Daytime'
                    : 'Evening';
    final newShare =
        summary.artists == 0 ? 0.0 : summary.newArtists / summary.artists;
    final topArtistShare = summary.topArtists.isEmpty || summary.plays == 0
        ? 0.0
        : summary.topArtists.first.plays / summary.plays;
    final String role;
    final String roleLine;
    // A first recap has only new artists, so discovery needs some depth too.
    final hasHistory = firstEver.values.any((t) => t < startMs);
    if (families.length >= 4) {
      role = 'Wanderer';
      roleLine = 'You crossed ${families.length} sound families.';
    } else if (hasHistory && newShare >= 0.4) {
      role = 'Explorer';
      roleLine =
          '${(newShare * 100).round()}% of the artists you played were new to you.';
    } else if (topArtistShare >= 0.25) {
      role = 'Loyalist';
      roleLine =
          '${summary.topArtists.first.title} was ${(topArtistShare * 100).round()}% of everything you played.';
    } else {
      role = 'Curator';
      roleLine =
          'You spread ${summary.plays} plays across ${summary.artists} artists.';
    }
    final reasons = <String>[
      roleLine,
      if (summary.peakHourLabel != null)
        'You pressed play most around ${summary.peakHourLabel}.',
      if (summary.longestStreak > 1)
        'Your longest run was ${summary.longestStreak} days in a row.',
    ];
    final persona = Persona(
      'The ${when.isEmpty ? '' : '$when '}$role',
      switch (role) {
        'Wanderer' => 'No single sound holds you for long.',
        'Explorer' => 'Always after the next new voice.',
        'Loyalist' => 'When you love an artist, you stay.',
        _ => 'A wide shelf, carefully kept.',
      },
      reasons,
    );

    // ── Suggestions: curated artists close to your sound ────────────────
    // Reach from each of your top genres: the genre itself, its neighbours,
    // and their neighbours at a discount.
    final totalGenrePlays = genres.fold<int>(0, (s, e) => s + e.value);
    final reach = <String, Map<String, double>>{};
    for (final g in genres.take(5)) {
      final m = <String, double>{g.key: 1.0};
      neighbors(g.key).forEach((n, w) {
        m[n] = max(m[n] ?? 0, w);
        neighbors(n).forEach((n2, w2) {
          final v = w * w2 * 0.9;
          if (v > (m[n2] ?? 0)) m[n2] = v;
        });
      });
      reach[g.key] = m;
    }
    final played = <String>{
      for (final r in rows) leadArtist(clean(r['artist_name'])).toLowerCase(),
    };
    final countryTotal = max(1, withCountry);
    final suggestions = <ArtistSuggestion>[];
    if (totalGenrePlays > 0) {
      for (final a in curatedArtists) {
        if (played.contains(a.name.toLowerCase())) continue;
        // Affinity: how well the artist covers each of your genres, weighted
        // by how much you play them, so artists spanning your mix rank first.
        var affinity = 0.0;
        var bestPart = 0.0;
        var because = '', matched = '';
        for (final g in genres.take(5)) {
          final weight = g.value / totalGenrePlays;
          var sim = 0.0;
          var ag0 = '';
          for (final ag in a.genres) {
            final v = reach[g.key]?[ag] ?? 0;
            if (v > sim) {
              sim = v;
              ag0 = ag;
            }
          }
          affinity += weight * sim;
          if (weight * sim > bestPart) {
            bestPart = weight * sim;
            because = g.key;
            matched = ag0;
          }
        }
        if (affinity <= 0) continue;
        final home = a.country == null ? 0 : (countryCounts[a.country] ?? 0);
        final score = affinity * (1 + home / countryTotal);
        if (score >= 0.3) {
          suggestions.add(ArtistSuggestion(
            name: a.name,
            country: a.country,
            score: score,
            becauseGenre: because,
            matchedGenre: matched,
          ));
        }
      }
      suggestions.sort((a, b) => b.score.compareTo(a.score));
      // Mix genres: take the best artist of each matched genre in turn.
      final groups = <String, List<ArtistSuggestion>>{};
      for (final x in suggestions) {
        groups.putIfAbsent(x.matchedGenre, () => []).add(x);
      }
      final mixed = <ArtistSuggestion>[];
      for (var round = 0; mixed.length < suggestions.length; round++) {
        for (final list in groups.values) {
          if (round < list.length) mixed.add(list[round]);
        }
      }
      suggestions
        ..clear()
        ..addAll(mixed);
    }

    // ── Tempo and energy (measured from the audio) ──────────────────────
    double? num0(Object? v) => (v as num?)?.toDouble();
    final measured = [
      for (final r in inPeriod)
        if ((num0(r['bpm']) ?? 0) > 0) r,
    ];
    double? avg(Iterable<double> xs) {
      final l = xs.toList();
      return l.isEmpty ? null : l.reduce((a, b) => a + b) / l.length;
    }

    bool isNight(Map<String, dynamic> r) {
      final h = DateTime.fromMillisecondsSinceEpoch(r['timestamp'] as int).hour;
      return h >= 18 || h < 6;
    }

    final avgBpm = avg(measured.map((r) => num0(r['bpm'])!));
    final avgEnergy = avg(measured.map((r) => num0(r['energy_level']) ?? 0.5));
    final dayE = avg(measured
        .where((r) => !isNight(r))
        .map((r) => num0(r['energy_level']) ?? 0.5));
    final nightE = avg(measured
        .where(isNight)
        .map((r) => num0(r['energy_level']) ?? 0.5));
    Map<String, dynamic>? peakSong, calmSong;
    for (final r in measured) {
      final e = num0(r['energy_level']) ?? 0.5;
      if (peakSong == null || e > (num0(peakSong['energy_level']) ?? 0)) {
        peakSong = r;
      }
      if (calmSong == null || e < (num0(calmSong['energy_level']) ?? 1)) {
        calmSong = r;
      }
    }

    return RecapInsights._(
      summary: summary,
      periodRows: inPeriod,
      genres: genres,
      soundNeighbours: soundNeighbours,
      soundFamilies: families,
      countries: countries,
      playsWithKnownCountry: withCountry,
      onRepeat: onRepeat,
      discoveries: discoveries,
      chapters: chapters,
      persona: persona,
      suggestions: suggestions.take(25).toList(),
      avgBpm: avgBpm,
      avgEnergy: avgEnergy,
      dayEnergy: measured.any((r) => !isNight(r)) ? dayE : null,
      nightEnergy: measured.any(isNight) ? nightE : null,
      peakSong: peakSong,
      calmSong: calmSong,
    );
  }

  /// "Hip-Hop", "Hip-Hop, close to Asakaa" or "…close to Asakaa and Drill".
  String get soundLine {
    if (genres.isEmpty) return '';
    final top = genres.first.key;
    if (soundNeighbours.isEmpty) return top;
    return '$top, close to ${soundNeighbours.join(' and ')}';
  }

  String get rangeLine {
    final n = soundFamilies.length;
    if (n <= 1) return 'You stayed inside one sound family.';
    if (n <= 3) return 'You moved between $n sound families.';
    return 'You roamed across $n sound families.';
  }

  /// "Mostly mid-tempo and lively", from average tempo and energy.
  String? get pulseLine {
    if (avgBpm == null || avgEnergy == null) return null;
    final pace = avgBpm! < 95
        ? 'Mostly slow and steady'
        : avgBpm! < 118
            ? 'Mostly mid-tempo'
            : 'Mostly up-tempo';
    final feel = avgEnergy! < 0.45
        ? 'kept calm'
        : avgEnergy! < 0.6
            ? 'with a steady glow'
            : 'and turned up';
    return '$pace, $feel';
  }

  /// How night listening compares with day listening, when it differs.
  String? get nightLine {
    if (dayEnergy == null || nightEnergy == null) return null;
    final d = nightEnergy! - dayEnergy!;
    if (d <= -0.05) return 'Your nights ran calmer than your days.';
    if (d >= 0.05) return 'You turned it up after dark.';
    return 'Day or night, your energy held steady.';
  }

  /// Share of plays (0..1) from the top country, if known.
  double get topCountryShare => countries.isEmpty || playsWithKnownCountry == 0
      ? 0
      : countries.first.value / playsWithKnownCountry;
}

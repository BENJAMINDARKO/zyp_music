import 'dart:math';

import '../utils/normalise.dart' as names;
import 'listening_summary.dart';

/// What the curated artist list knows about one artist.
typedef ArtistFacts = ({String? country, List<String> genres});

/// Looks an artist up in the curated list by name; null when unknown.
typedef ArtistLookup = ArtistFacts? Function(String artist);

/// Gives every act and genre one name, so that "Burna Boy" and "Burna Boy, Ed
/// Sheeran", or "Hip-Hop" and "hip hop", are counted together.
class PlayTidier {
  final ArtistLookup lookup;

  /// Whether a tag is a genre at all. Songs were once saved with their album's
  /// name for a genre; such a play takes its artist's genre instead.
  final bool Function(String tag)? isGenre;
  PlayTidier(this.lookup, {this.isGenre});

  final _acts = <String, String>{};
  final _actNames = <String, String>{};
  final _genreNames = <String, String>{};

  /// Who [credit] counts for: the whole credit when it is one act ("Earth,
  /// Wind & Fire"), otherwise the first artist.
  String act(String credit) => _acts.putIfAbsent(credit, () {
        if (names.isPlaceholderArtist(credit)) return 'Unknown';
        final whole = names.channelArtist(credit);
        final lead = names.leadArtist(whole);
        final one = lead != whole && lookup(lead) == null && lookup(whole) != null;
        final name = one ? whole : lead;
        final key = names.artistKey(name);
        return key.isEmpty ? name : _actNames.putIfAbsent(key, () => name);
      });

  String genre(String g) => _genreNames.putIfAbsent(
      g.toLowerCase().replaceAll(RegExp(r'[\s\-_/]+'), ''), () => g);

  bool _real(String g) =>
      g.isNotEmpty && g.toLowerCase() != 'unknown' && (isGenre?.call(g) ?? true);

  final _mainGenres = <String, String>{};
  String _mainGenre(String artist) => _mainGenres.putIfAbsent(
      artist, () => lookup(artist)?.genres.firstOrNull ?? 'Unknown');

  bool _outdated(Map<String, dynamic> r) {
    final now = lookup(r['artist_name'] as String)?.genres ?? const <String>[];
    return now.isNotEmpty && !now.map(genre).contains(r['primary_genre']);
  }

  /// [tag] under one spelling, or 'Unknown' when it isn't a genre.
  String genreIn(Object? tag) {
    final g = ((tag as String?) ?? '').trim();
    return _real(g) ? genre(g) : 'Unknown';
  }

  List<Map<String, dynamic>> rows(Iterable<Map<String, dynamic>> rows) {
    final out = [
      for (final r in rows)
        {
          ...r,
          'artist_name': act((r['artist_name'] as String?) ?? ''),
          'primary_genre': genreIn(r['primary_genre']),
        },
    ];
    // A play without an artist takes it from another play of the same song.
    final named = <Object?, String>{
      for (final r in out)
        if (r['artist_name'] != 'Unknown' && r['artist_name'] != '')
          r['track_id']: r['artist_name'] as String,
    };
    for (final r in out) {
      if (r['artist_name'] == 'Unknown') {
        r['artist_name'] = named[r['track_id']] ?? 'Unknown';
      }
      // An imported play only has its artist's genre as it was at the import.
      if (isGenre != null && r['imported'] == true && _outdated(r)) {
        r['primary_genre'] = 'Unknown';
      }
      if (isGenre != null && r['primary_genre'] == 'Unknown') {
        r['primary_genre'] = genre(_mainGenre(r['artist_name'] as String));
      }
    }
    return out;
  }
}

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

  /// The artist closest in genre to the ones played most, with no song of
  /// their own played: what they share, and with whom.
  final ({String name, String genre, String like, int plays})? closest;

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
    required this.closest,
    required this.avgBpm,
    required this.avgEnergy,
    required this.dayEnergy,
    required this.nightEnergy,
    required this.peakSong,
    required this.calmSong,
  });

  static const countryNames = {
    'AD': 'Andorra', 'AE': 'the United Arab Emirates', 'AF': 'Afghanistan',
    'AG': 'Antigua and Barbuda', 'AL': 'Albania', 'AM': 'Armenia',
    'AO': 'Angola', 'AR': 'Argentina', 'AT': 'Austria', 'AU': 'Australia',
    'AW': 'Aruba', 'AZ': 'Azerbaijan', 'BA': 'Bosnia and Herzegovina',
    'BB': 'Barbados', 'BD': 'Bangladesh', 'BE': 'Belgium', 'BF': 'Burkina Faso',
    'BG': 'Bulgaria', 'BH': 'Bahrain', 'BI': 'Burundi', 'BJ': 'Benin',
    'BM': 'Bermuda', 'BN': 'Brunei', 'BO': 'Bolivia', 'BR': 'Brazil',
    'BS': 'the Bahamas', 'BT': 'Bhutan', 'BW': 'Botswana', 'BY': 'Belarus',
    'BZ': 'Belize', 'CA': 'Canada', 'CD': 'DR Congo',
    'CF': 'the Central African Republic', 'CG': 'the Republic of the Congo',
    'CH': 'Switzerland', 'CI': "Côte d'Ivoire", 'CL': 'Chile', 'CM': 'Cameroon',
    'CN': 'China', 'CO': 'Colombia', 'CR': 'Costa Rica', 'CU': 'Cuba',
    'CV': 'Cape Verde', 'CW': 'Curaçao', 'CY': 'Cyprus', 'CZ': 'Czechia',
    'DE': 'Germany', 'DJ': 'Djibouti', 'DK': 'Denmark', 'DM': 'Dominica',
    'DO': 'the Dominican Republic', 'DZ': 'Algeria', 'EC': 'Ecuador',
    'EE': 'Estonia', 'EG': 'Egypt', 'ER': 'Eritrea', 'ES': 'Spain',
    'ET': 'Ethiopia', 'FI': 'Finland', 'FJ': 'Fiji', 'FO': 'the Faroe Islands',
    'FR': 'France', 'GA': 'Gabon', 'GB': 'the United Kingdom', 'GD': 'Grenada',
    'GE': 'Georgia', 'GF': 'French Guiana', 'GH': 'Ghana', 'GL': 'Greenland',
    'GM': 'Gambia', 'GN': 'Guinea', 'GP': 'Guadeloupe',
    'GQ': 'Equatorial Guinea', 'GR': 'Greece', 'GT': 'Guatemala',
    'GW': 'Guinea-Bissau', 'GY': 'Guyana', 'HK': 'Hong Kong', 'HN': 'Honduras',
    'HR': 'Croatia', 'HT': 'Haiti', 'HU': 'Hungary', 'ID': 'Indonesia',
    'IE': 'Ireland', 'IL': 'Israel', 'IN': 'India', 'IQ': 'Iraq', 'IR': 'Iran',
    'IS': 'Iceland', 'IT': 'Italy', 'JM': 'Jamaica', 'JO': 'Jordan',
    'JP': 'Japan', 'KE': 'Kenya', 'KG': 'Kyrgyzstan', 'KH': 'Cambodia',
    'KM': 'the Comoros', 'KN': 'Saint Kitts and Nevis', 'KP': 'North Korea',
    'KR': 'South Korea', 'KW': 'Kuwait', 'KZ': 'Kazakhstan', 'LA': 'Laos',
    'LB': 'Lebanon', 'LC': 'Saint Lucia', 'LI': 'Liechtenstein',
    'LK': 'Sri Lanka', 'LR': 'Liberia', 'LS': 'Lesotho', 'LT': 'Lithuania',
    'LU': 'Luxembourg', 'LV': 'Latvia', 'LY': 'Libya', 'MA': 'Morocco',
    'MC': 'Monaco', 'MD': 'Moldova', 'ME': 'Montenegro', 'MG': 'Madagascar',
    'MK': 'North Macedonia', 'ML': 'Mali', 'MM': 'Myanmar', 'MN': 'Mongolia',
    'MQ': 'Martinique', 'MR': 'Mauritania', 'MT': 'Malta', 'MU': 'Mauritius',
    'MV': 'the Maldives', 'MW': 'Malawi', 'MX': 'Mexico', 'MY': 'Malaysia',
    'MZ': 'Mozambique', 'NA': 'Namibia', 'NE': 'Niger', 'NG': 'Nigeria',
    'NI': 'Nicaragua', 'NL': 'the Netherlands', 'NO': 'Norway', 'NP': 'Nepal',
    'NZ': 'New Zealand', 'OM': 'Oman', 'PA': 'Panama', 'PE': 'Peru',
    'PF': 'French Polynesia', 'PG': 'Papua New Guinea', 'PH': 'the Philippines',
    'PK': 'Pakistan', 'PL': 'Poland', 'PR': 'Puerto Rico', 'PS': 'Palestine',
    'PT': 'Portugal', 'PY': 'Paraguay', 'QA': 'Qatar', 'RE': 'Réunion',
    'RO': 'Romania', 'RS': 'Serbia', 'RU': 'Russia', 'RW': 'Rwanda',
    'SA': 'Saudi Arabia', 'SB': 'the Solomon Islands', 'SC': 'Seychelles',
    'SD': 'Sudan', 'SE': 'Sweden', 'SG': 'Singapore', 'SI': 'Slovenia',
    'SK': 'Slovakia', 'SL': 'Sierra Leone', 'SM': 'San Marino', 'SN': 'Senegal',
    'SO': 'Somalia', 'SR': 'Suriname', 'SS': 'South Sudan',
    'ST': 'São Tomé and Príncipe', 'SV': 'El Salvador', 'SY': 'Syria',
    'SZ': 'Eswatini', 'TD': 'Chad', 'TG': 'Togo', 'TH': 'Thailand',
    'TJ': 'Tajikistan', 'TL': 'Timor-Leste', 'TM': 'Turkmenistan',
    'TN': 'Tunisia', 'TO': 'Tonga', 'TR': 'Turkey', 'TT': 'Trinidad and Tobago',
    'TW': 'Taiwan', 'TZ': 'Tanzania', 'UA': 'Ukraine', 'UG': 'Uganda',
    'US': 'the United States', 'UY': 'Uruguay', 'UZ': 'Uzbekistan',
    'VC': 'Saint Vincent and the Grenadines', 'VE': 'Venezuela',
    'VI': 'the US Virgin Islands', 'VN': 'Vietnam', 'VU': 'Vanuatu',
    'WS': 'Samoa', 'XK': 'Kosovo', 'YE': 'Yemen', 'ZA': 'South Africa',
    'ZM': 'Zambia', 'ZW': 'Zimbabwe',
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

  /// What is known about the act credited as [credit]: the whole name when it
  /// is one act ("Earth, Wind & Fire"), otherwise the first artist.
  static ArtistFacts? factsOf(String credit, ArtistLookup lookup) =>
      lookup(credit) ?? lookup(names.leadArtist(credit));

  static RecapInsights build({
    required List<Map<String, dynamic>> rows,
    required RecapPeriod period,
    required ArtistLookup artistLookup,
    required NeighborLookup neighbors,
    required Iterable<({String name, String? country, List<String> genres})>
        curatedArtists,
    bool Function(String tag)? isGenre,
    DateTime? now,
  }) {
    rows = PlayTidier(artistLookup, isGenre: isGenre).rows(rows);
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
        factsCache.putIfAbsent(artist, () => factsOf(artist, artistLookup));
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
        // Three songs of a sound don't make a month its era.
        if (period == RecapPeriod.year &&
            rs.length >= 10 &&
            rs.where((r) => clean(r[field]) == head).length < 5) {
          continue;
        }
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
    // A family counts once it is a real part of the listening.
    final knownPlays = genreCounts.values.fold<int>(0, (n, v) => n + v);
    final crossed = families
        .where((f) =>
            f.fold<int>(0, (n, g) => n + genreCounts[g]!) * 20 >= knownPlays)
        .length;
    if (crossed >= 4) {
      role = 'Wanderer';
      roleLine = 'You crossed $crossed sound families.';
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
      for (final r in rows) ...[
        names.artistKey(clean(r['artist_name'])),
        // "Patapaa – One Corner", put up by someone else.
        if (RegExp(r'^(.+?)\s+[-–—]\s+\S').firstMatch(clean(r['title']))
            case final m?)
          names.artistKey(names.leadArtist(m[1])),
      ],
    };
    // Two letters swapped is the same name: "Jay Bhad", "Jay Bahd".
    String letters(String key) => (key.split('')..sort()).join();
    final playedLetters = {
      for (final k in played)
        if (k.length >= 6) letters(k),
    };
    bool isPlayed(String key) =>
        played.contains(key) ||
        key.length >= 6 && playedLetters.contains(letters(key));

    final yearMs = ListeningSummary.yearBefore(summary.end).millisecondsSinceEpoch;
    final heardAsGuest = {
      for (final r in rows)
        if ((r['timestamp'] as int? ?? 0) >= yearMs)
          for (final g
            in names.guestArtists(clean(r['author']), clean(r['title'])))
          names.artistKey(g),
    };

    // ── Closest in genre to the artists played most ─────────────────────
    final artistPlays = <String, int>{};
    for (final r in inPeriod) {
      final a = clean(r['artist_name']);
      if (known(a)) artistPlays[a] = (artistPlays[a] ?? 0) + 1;
    }
    final favourites = [
      for (final e in (artistPlays.entries.toList()
            ..sort((a, b) => b.value.compareTo(a.value)))
          .take(10))
        (name: e.key, plays: e.value, genres: facts(e.key)?.genres ?? const <String>[]),
    ];
    ({String name, String genre, String like, int plays})? closest;
    var closestScore = 0.0;
    final topGenre = genres.firstOrNull?.key;
    for (final a in curatedArtists) {
      // The first genre is what an artist mainly makes.
      if (topGenre == null || a.genres.firstOrNull != topGenre) continue;
      final key = names.artistKey(a.name);
      if (isPlayed(key)) continue;
      var score = 0.0, best = 0.0;
      ({String name, int plays, List<String> genres})? like;
      for (final f in favourites) {
        if (!f.genres.contains(topGenre)) continue;
        final shared = f.genres.toSet().intersection(a.genres.toSet()).length;
        final part = f.plays *
            shared /
            f.genres.toSet().union(a.genres.toSet()).length *
            (f.genres.first == topGenre ? 1 : 0.5) *
            // The same scene, and most likely the same language.
            (a.country != null && a.country == facts(f.name)?.country ? 2 : 1);
        score += part;
        if (part > best) {
          best = part;
          like = f;
        }
      }
      // Already heard as a guest: a small push, never the reason.
      if (heardAsGuest.contains(key)) score *= 1.15;
      if (like != null && score > closestScore) {
        closestScore = score;
        closest = (
          name: a.name,
          genre: topGenre,
          like: like.name,
          plays: like.plays,
        );
      }
    }
    final countryTotal = max(1, withCountry);
    final suggestions = <ArtistSuggestion>[];
    if (totalGenrePlays > 0) {
      for (final a in curatedArtists) {
        final key = names.artistKey(a.name);
        if (isPlayed(key) || heardAsGuest.contains(key)) continue;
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

    // A few measured songs can't speak for the whole period.
    final avgBpm = measured.length * 5 < inPeriod.length
        ? null
        : avg(measured.map((r) => num0(r['bpm'])!));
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
      if (e <= 0) continue; // a reading that failed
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
      closest: closest,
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

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/app_logger.dart';
import '../utils/normalise.dart';
import 'genre_feedback_service.dart';

/// An artist's country and genres, as learned on this device.
class LearnedArtist {
  final String name;
  final String? country;
  final List<String> genres;

  /// Where it came from: [fromUser], or the sources that agreed. Null for
  /// artists saved up to 1.5.0, which are looked up again when they play.
  final String? source;

  /// How sure the lookup was, 0..1.
  final double confidence;
  const LearnedArtist(this.name, this.country, this.genres,
      {this.source, this.confidence = 0});

  static const fromUser = 'user';
  bool get isUsers => source == fromUser;

  Map<String, dynamic> toJson() => {
        'n': name,
        'c': country ?? '',
        'g': genres,
        if (source != null) 's': source,
        if (confidence > 0) 'p': confidence,
      };

  static LearnedArtist? fromJson(Object? o) {
    if (o is! Map) return null;
    final name = o['n']?.toString() ?? '';
    if (name.isEmpty) return null;
    final c = o['c']?.toString() ?? '';
    final g = (o['g'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
    return LearnedArtist(name, c.isEmpty ? null : c, g,
        source: o['s']?.toString(),
        confidence: (o['p'] as num?)?.toDouble() ?? 0);
  }
}

/// One artist as a public source describes it. [genres] are as the source
/// spells them, with how strongly it stands behind each (0..1).
class SourceArtist {
  final String name;
  final String? country;
  final Map<String, double> genres;
  const SourceArtist(this.name, this.country, this.genres);
}

/// What the lookup found for an artist, in the app's own genre names.
class ArtistFind {
  /// The name the sources know the artist by; null when only guessed.
  final String? name;
  final String? country;
  final List<String> genres;
  final String? source;
  final double confidence;

  /// False when a source couldn't be reached, so "nothing found" may only
  /// mean "couldn't ask".
  final bool complete;
  const ArtistFind(this.country, this.genres,
      {this.name, this.source, this.confidence = 0, this.complete = true});
}

/// The artists YouTube Music lists as similar to the first of [names] it
/// has. Null when it has none of them; throws when it can't be reached.
typedef SimilarArtists = Future<({String name, List<String> similar})?> Function(
    List<String> names);

/// Looks an artist up in MusicBrainz, YouTube Music and Wikidata, and
/// weighs the answers against each other.
class ArtistLookup {
  static const userAgent = 'ZYPMusic/1.0 (https://github.com/BENJAMINDARKO)';
  final http.Client _client;

  /// YouTube Music's similar artists; set once its client is ready.
  SimilarArtists? similarArtists;

  /// The app's spelling of a genre, or '' when it isn't a genre it knows.
  final String Function(String) genreOf;

  /// What the built-in list says about an artist, or null.
  final ({String? country, List<String> genres})? Function(String name)? curated;

  /// The wait between MusicBrainz requests, which allows one a second.
  final Duration gap;

  ArtistLookup({
    http.Client? client,
    this.similarArtists,
    this.genreOf = _asIs,
    this.curated,
    this.gap = const Duration(milliseconds: 1100),
  }) : _client = client ?? http.Client();

  static String _asIs(String g) => g;

  /// Looks up [names], the spellings to try, best first ("Earth, Wind &
  /// Fire" before "Earth").
  Future<ArtistFind> find(List<String> names) async {
    var complete = true;
    Future<T?> ask<T>(String source, Future<T?> Function() question) async {
      try {
        return await question();
      } catch (e) {
        complete = false;
        AppLogger.log('$source did not answer for ${names.first}: $e', name: 'ArtistLookup');
        return null;
      }
    }

    final youTube = similarArtists;
    final wiki = ask('Wikidata', () => wikidata(names));
    final (mb, yt) = await (
      ask('MusicBrainz', () => musicBrainz(names)),
      ask('YouTube Music', () async => youTube == null ? null : await youTube(names)),
    ).wait;
    var found = weigh(names, musicBrainz: mb ?? const [], similar: yt);
    if (found.genres.isEmpty || found.country == null || found.confidence < sure) {
      found = weigh(names,
          musicBrainz: mb ?? const [], similar: yt, wikidata: await wiki);
    }
    return ArtistFind(found.country, found.genres,
        name: found.name,
        source: found.source,
        confidence: found.confidence,
        complete: complete);
  }

  static const double sure = 0.6;

  /// Puts the sources together. MusicBrainz, matched by name, counts most.
  /// Similar artists say which of several namesakes is meant, back up its
  /// genres, and speak alone only when most of them agree.
  ArtistFind weigh(
    List<String> names, {
    List<SourceArtist> musicBrainz = const [],
    ({String name, List<String> similar})? similar,
    SourceArtist? wikidata,
  }) {
    final (:genres, :countries, :known) = _neighbours(similar);
    final around = genres;
    Map<String, double> ours(SourceArtist a) {
      final out = <String, double>{};
      a.genres.forEach((raw, w) {
        final g = genreOf(raw);
        if (g.isNotEmpty) out[g] = max(out[g] ?? 0, w);
      });
      return out;
    }

    double fit(SourceArtist a) {
      final g = ours(a);
      var f = g.isEmpty ? 0.0 : 0.5;
      for (final e in g.entries) {
        f += e.value * (around[e.key] ?? 0);
      }
      // Less than having genres at all: a namesake nobody has tagged must not
      // win on its country alone.
      return f + 0.4 * (countries[a.country] ?? 0);
    }

    // The fullest spelling that matches wins; among namesakes, the one
    // whose neighbours look like it. Ties keep MusicBrainz's own order.
    SourceArtist? mb;
    for (final n in names) {
      final same = musicBrainz.where((a) => sameName(a.name, n));
      for (final a in same) {
        if (mb == null || fit(a) > fit(mb) + 0.01) mb = a;
      }
      if (mb != null) break;
    }

    final total = <String, double>{};
    void add(Map<String, double> g, double weight) => g.forEach(
        (k, v) => total[k] = (total[k] ?? 0) + v * weight);
    final mbGenres = mb == null ? const <String, double>{} : ours(mb);
    final wikiGenres = wikidata == null ? const <String, double>{} : ours(wikidata);
    add(mbGenres, 1.0);
    add(wikiGenres, 0.5);
    final top = around.values.fold(0.0, max);
    // On their own, neighbours need to be several and to agree.
    final trustNeighbours = known >= 3 && top >= 0.4;
    if (mbGenres.isNotEmpty || wikiGenres.isNotEmpty) {
      around.forEach((k, v) {
        if (total.containsKey(k) || (trustNeighbours && v >= 0.5)) {
          total[k] = (total[k] ?? 0) + v * 0.6;
        }
      });
    } else if (trustNeighbours) {
      add(around, 0.6);
    }
    final ranked = total.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final best = ranked.isEmpty ? 0.0 : ranked.first.value;
    final picked = [
      for (final e in ranked)
        if (e.value >= best * 0.25) e.key,
    ].take(5).toList();

    final near = countries.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final country = mb?.country ??
        wikidata?.country ??
        (known >= 3 && near.isNotEmpty && near.first.value >= 0.6 ? near.first.key : null);
    final sources = [
      if (mbGenres.isNotEmpty) 'musicbrainz',
      if (wikiGenres.isNotEmpty) 'wikidata',
      if (picked.any(around.containsKey)) 'youtube',
    ];
    return ArtistFind(
      country,
      picked,
      name: mb?.name ?? wikidata?.name ?? similar?.name,
      source: sources.isEmpty ? null : sources.join('+'),
      confidence: picked.isEmpty
          ? 0
          : min(1.0, 0.3 * sources.length + (mbGenres.isNotEmpty ? 0.3 : 0) + 0.2 * top),
    );
  }

  /// The genres and countries of the similar artists the built-in list has,
  /// each as the share of them that has it.
  ({Map<String, double> genres, Map<String?, double> countries, int known}) _neighbours(
      ({String name, List<String> similar})? found) {
    final genres = <String, double>{}, countries = <String?, double>{};
    final count = <String, int>{};
    var known = 0;
    for (final n in found?.similar ?? const <String>[]) {
      if (sameName(n, found!.name)) continue;
      final a = curated?.call(n);
      if (a == null || a.genres.isEmpty) continue;
      known++;
      for (final (i, g) in a.genres.indexed) {
        genres[g] = (genres[g] ?? 0) + 1 / (1 + 0.4 * i);
        count[g] = (count[g] ?? 0) + 1;
      }
      if (a.country != null) countries[a.country] = (countries[a.country] ?? 0) + 1;
    }
    genres.removeWhere((g, _) => count[g]! < 2);
    return (
      genres: genres.map((k, v) => MapEntry(k, v / known)),
      countries: countries.map((k, v) => MapEntry(k, v / known)),
      known: known,
    );
  }

  /// Same artist name, whatever the case, accents, hyphens and spaces.
  static bool sameName(String a, String b) {
    final x = artistKey(a).replaceAll(' ', '');
    return x.isNotEmpty && x == artistKey(b).replaceAll(' ', '');
  }

  // ---- MusicBrainz ----

  static final _waiting = <Completer<void>>[];
  static bool _gateRunning = false;

  /// Waits for a turn to ask MusicBrainz. The newest question goes first:
  /// it is about the song that is playing.
  Future<void> _turn() {
    final me = Completer<void>();
    _waiting.add(me);
    if (!_gateRunning) {
      _gateRunning = true;
      unawaited(() async {
        while (_waiting.isNotEmpty) {
          _waiting.removeLast().complete();
          await Future<void>.delayed(gap);
        }
        _gateRunning = false;
      }());
    }
    return me.future;
  }

  static const _tries = 4;

  /// The artists MusicBrainz has under one of [names]. It often answers
  /// "busy" (503), so it is asked again a few times, a little later each time.
  Future<List<SourceArtist>> musicBrainz(List<String> names) async {
    final query = [
      for (final n in names) 'artist:"${_quoted(n)}" OR alias:"${_quoted(n)}"',
    ].join(' OR ');
    final uri = Uri.parse('https://musicbrainz.org/ws/2/artist/'
        '?query=${Uri.encodeQueryComponent(query)}&fmt=json&limit=10');
    for (var attempt = 1;; attempt++) {
      await _turn();
      Object problem;
      try {
        final r = await _client.get(uri, headers: {'User-Agent': userAgent})
            .timeout(const Duration(seconds: 10));
        if (r.statusCode == 200) return parseMusicBrainz(utf8.decode(r.bodyBytes), names);
        problem = 'HTTP ${r.statusCode}';
      } on FormatException {
        rethrow;
      } catch (e) {
        problem = e;
      }
      if (attempt == _tries) throw Exception('MusicBrainz: $problem');
      await Future<void>.delayed(gap * (attempt * 0.5));
    }
  }

  static String _quoted(String n) => n.replaceAll(r'\', ' ').replaceAll('"', '');

  /// The artists in [body] called one of [names], by name or alias.
  static List<SourceArtist> parseMusicBrainz(String body, List<String> names) {
    final artists = (jsonDecode(body) as Map?)?['artists'] as List? ?? const [];
    final out = <SourceArtist>[];
    for (final a in artists.whereType<Map>()) {
      final own = a['name']?.toString() ?? '';
      final known = [
        own,
        for (final x in (a['aliases'] as List? ?? const []).whereType<Map>())
          x['name']?.toString() ?? '',
      ];
      String? hit;
      for (final n in names) {
        if (known.any((k) => sameName(k, n))) {
          hit = n;
          break;
        }
      }
      if (hit == null) continue;
      final counts = <String, num>{
        for (final t in (a['tags'] as List? ?? const []).whereType<Map>())
          if (((t['count'] as num?) ?? 0) > 0)
            t['name'].toString().trim(): t['count'] as num,
      };
      final most = counts.values.fold<num>(1, max);
      final c = a['country']?.toString() ?? '';
      out.add(SourceArtist(hit, c.length == 2 ? c.toUpperCase() : null,
          counts.map((k, v) => MapEntry(k, v / most))));
    }
    return out;
  }

  // ---- Wikidata ----

  Future<SourceArtist?> wikidata(List<String> names) async {
    for (final n in names) {
      final uri = Uri.parse('https://query.wikidata.org/sparql?format=json&query='
          '${Uri.encodeQueryComponent(wikidataQuery(n))}');
      final r = await _client.get(uri, headers: {
        'User-Agent': userAgent,
        'Accept': 'application/sparql-results+json',
      }).timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
      final found = parseWikidata(utf8.decode(r.bodyBytes), n);
      if (found != null) return found;
    }
    return null;
  }

  /// A musician or band labelled exactly [artist] in English, with its
  /// country code and genre names.
  static String wikidataQuery(String artist) {
    final name = artist.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
    return """
SELECT ?item ?iso (GROUP_CONCAT(DISTINCT ?gl; separator="|") AS ?genres) WHERE {
  ?item rdfs:label "$name"@en .
  { ?item wdt:P106/wdt:P279* wd:Q639669 } UNION { ?item wdt:P31/wdt:P279* wd:Q215380 }
  UNION { ?item wdt:P106 wd:Q177220 } UNION { ?item wdt:P106 wd:Q2252262 } UNION { ?item wdt:P106 wd:Q753110 }
  OPTIONAL { { ?item wdt:P27 ?c } UNION { ?item wdt:P495 ?c } UNION { ?item wdt:P740/wdt:P17 ?c } ?c wdt:P297 ?iso . }
  OPTIONAL { ?item wdt:P136 ?g . ?g rdfs:label ?gl . FILTER(LANG(?gl) = "en") }
} GROUP BY ?item ?iso LIMIT 3""";
  }

  static SourceArtist? parseWikidata(String body, String artist) {
    final rows = ((jsonDecode(body) as Map?)?['results'] as Map?)?['bindings'] as List?;
    if (rows == null || rows.isEmpty) return null;
    String value(Map row, String k) => ((row[k] as Map?)?['value'] ?? '').toString();
    // The row with the most genres is the main entity, not a namesake.
    Map? best;
    for (final r in rows.whereType<Map>()) {
      if (best == null || value(r, 'genres').length > value(best, 'genres').length) best = r;
    }
    if (best == null) return null;
    final iso = value(best, 'iso');
    final genres = value(best, 'genres').split('|').map((g) => g.trim()).where((g) => g.isNotEmpty);
    final country = iso.length == 2 ? iso.toUpperCase() : null;
    if (country == null && genres.isEmpty) return null;
    return SourceArtist(artist, country, {for (final g in genres) g: 1.0});
  }
}

/// Artist suggestions waiting to reach Supabase. Each is saved before it is
/// sent, so nothing is lost offline.
class SuggestionOutbox {
  static const _key = 'artist_suggestions_pending';

  final SharedPreferences _prefs;

  /// Sends one row; returns the HTTP status, or null when the server
  /// couldn't be reached.
  final Future<int?> Function(Map<String, dynamic> row) _post;
  Future<void> _busy = Future<void>.value();

  SuggestionOutbox(this._prefs, {Future<int?> Function(Map<String, dynamic>)? post})
      : _post = post ?? GenreFeedbackService().postRow;

  /// Keep a row for later only when the server couldn't be reached or
  /// failed itself; a refusal won't change on retry.
  static bool keepForRetry(int? status) => status == null || status >= 500;

  List<Map<String, dynamic>> _read() {
    try {
      return (jsonDecode(_prefs.getString(_key) ?? '[]') as List)
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList();
    } catch (_) {
      return [];
    }
  }

  int get pending => _read().length;

  /// Queues [artist] for Supabase. An artist with no genres is never sent:
  /// the table refuses those rows.
  Future<bool> add(LearnedArtist artist) {
    if (artist.genres.isEmpty) return Future.value(false);
    return _serial(() async {
      final rows = _read()
        ..add(GenreFeedbackService.artistRow(
          artistName: artist.name,
          genres: artist.genres,
          country: artist.country,
        ));
      await _prefs.setString(_key, jsonEncode(rows));
      return true;
    });
  }

  Future<void> flush() => _serial(() async {
        final rows = _read();
        if (rows.isEmpty) return;
        final left = <Map<String, dynamic>>[];
        for (final row in rows) {
          int? status;
          try {
            status = await _post(row);
          } catch (_) {
            status = null;
          }
          if (keepForRetry(status)) left.add(row);
        }
        await _prefs.setString(_key, jsonEncode(left));
      });

  Future<T> _serial<T>(Future<T> Function() task) {
    final done = _busy.then((_) => task());
    _busy = done.then((_) {}, onError: (_) {});
    return done;
  }
}

/// How a lookup ended. [failed] means a source couldn't be reached and the
/// artist may well be known there; [unknown] means every source answered
/// and none has a genre.
enum ArtistAnswer { known, unknown, failed }

/// Quietly learns artists the built-in list doesn't know. When one plays,
/// its country and genres are looked up, kept on this device so Auto DJ can
/// use them at once, and suggested to Supabase so the shared list grows.
class ArtistLearner {
  static const _learnedKey = 'learned_artists';

  final SharedPreferences _prefs;
  final ArtistLookup _lookup;
  final SuggestionOutbox outbox;

  /// Whether the built-in list already has this artist key.
  final bool Function(String key) _matrixKnows;

  /// Adds learned artists to the live matrix (never over a built-in one).
  final void Function(Iterable<LearnedArtist>) _mergeIntoMatrix;

  /// The app's spelling of a genre, or '' for anything else.
  final String Function(String) _normalizeGenre;

  /// When to ask again after a source couldn't be reached.
  final List<Duration> _retryAfter;

  /// Told about each artist learned, however long the lookup took.
  void Function(LearnedArtist artist)? onLearned;

  final _learned = <String, LearnedArtist>{};
  final _asking = <String, Future<ArtistAnswer>>{};
  final _unknown = <String>{};
  final _retries = <String, int>{};

  ArtistLearner({
    required SharedPreferences prefs,
    required bool Function(String key) matrixKnows,
    required void Function(Iterable<LearnedArtist>) mergeIntoMatrix,
    required String Function(String) normalizeGenre,
    ArtistLookup? lookup,
    SuggestionOutbox? outbox,
    List<Duration> retryAfter = const [
      Duration(seconds: 20),
      Duration(minutes: 2),
      Duration(minutes: 10),
    ],
  })  : _prefs = prefs,
        _matrixKnows = matrixKnows,
        _mergeIntoMatrix = mergeIntoMatrix,
        _normalizeGenre = normalizeGenre,
        _lookup = lookup ?? ArtistLookup(),
        outbox = outbox ?? SuggestionOutbox(prefs),
        _retryAfter = retryAfter;

  int get learnedCount => _learned.length;

  /// Reads artists learned earlier, merges them into the matrix and sends
  /// any suggestions still waiting.
  void start() {
    try {
      final o = jsonDecode(_prefs.getString(_learnedKey) ?? '{}') as Map;
      for (final e in o.values) {
        final a = LearnedArtist.fromJson(e);
        if (a == null) continue;
        // Filed again under today's name and genre rules: older versions
        // kept any tag, "seen live" included, as a genre.
        _learned[artistKey(a.name)] = LearnedArtist(
            a.name, a.country, _clean(a.genres),
            source: a.source, confidence: a.confidence);
      }
    } catch (_) {}
    remerge();
    unawaited(outbox.flush());
  }

  /// Merges the learned artists over a freshly loaded matrix.
  void remerge() => _mergeIntoMatrix(_learned.values);

  List<String> _clean(Iterable<String> genres) =>
      {for (final g in genres) _normalizeGenre(g)}.where((g) => g.isNotEmpty).take(5).toList();

  /// [author]'s spellings to look up, best first: the whole credit when it
  /// could be one act ("Earth, Wind & Fire"), then the first name in it.
  static List<String> namesIn(String? author) {
    final lead = leadArtist(author);
    final whole = cleanArtistName(author)
        .replaceAll(
            RegExp(r'\s[(\[]?(?:feat\.?|ft\.?|featuring)\s.*$', caseSensitive: false), '')
        .trim();
    return [if (artistKey(whole) != artistKey(lead)) whole, lead];
  }

  bool _isKnown(String name) {
    final key = artistKey(name);
    if (_matrixKnows(key)) return true;
    final mine = _learned[key];
    return mine != null && mine.genres.isNotEmpty && mine.source != null;
  }

  /// Looks [author] up unless it is known already. Asked twice at once, the
  /// same lookup answers both. A failed one is tried again later by itself.
  Future<ArtistAnswer> lookUp(String? author) {
    final names = namesIn(author);
    final key = artistKey(names.last);
    if (key.isEmpty || key == 'various artists' || key.endsWith(' topic')) {
      return Future.value(ArtistAnswer.failed); // a channel, not an artist
    }
    if (names.any(_isKnown)) return Future.value(ArtistAnswer.known);
    if (_unknown.contains(key)) return Future.value(ArtistAnswer.unknown);
    return _asking[key] ??= _ask(names, key).whenComplete(() {
      _asking.remove(key);
    });
  }

  Future<ArtistAnswer> _ask(List<String> names, String key) async {
    ArtistFind found;
    try {
      found = await _lookup.find(names);
    } catch (e) {
      AppLogger.log('Lookup of ${names.last} failed: $e', name: 'ArtistLearner');
      found = const ArtistFind(null, [], complete: false);
    }
    final genres = _clean(found.genres);
    if (genres.isEmpty) {
      // One saved earlier is still better than none.
      if (names.any((n) => _learned[artistKey(n)]?.genres.isNotEmpty ?? false)) {
        return ArtistAnswer.known;
      }
      if (found.complete) {
        _unknown.add(key);
        return ArtistAnswer.unknown;
      }
      _retryLater(names, key);
      return ArtistAnswer.failed;
    }
    final name = names.firstWhere(
        (n) => found.name != null && ArtistLookup.sameName(n, found.name!),
        orElse: () => names.last);
    if (_learned[artistKey(name)]?.isUsers ?? false) return ArtistAnswer.known;
    await _keep(LearnedArtist(name, found.country, genres,
        source: found.source ?? 'lookup', confidence: found.confidence));
    return ArtistAnswer.known;
  }

  void _retryLater(List<String> names, String key) {
    final n = _retries[key] ?? 0;
    if (n >= _retryAfter.length) return; // until it plays again
    _retries[key] = n + 1;
    Timer(_retryAfter[n], () => unawaited(lookUp(names.first)));
  }

  /// Saves what the listener said about an artist. No lookup replaces it.
  Future<void> saveAnswer(String? author, List<String> genres, String? country) =>
      _keep(LearnedArtist(leadArtist(author), country, genres,
          source: LearnedArtist.fromUser, confidence: 1));

  Future<void> _keep(LearnedArtist a) async {
    final key = artistKey(a.name);
    _learned[key] = a;
    _unknown.remove(key);
    _retries.remove(key);
    _mergeIntoMatrix([a]);
    AppLogger.log('Learned ${a.name}: ${a.country} ${a.genres} (${a.source})',
        name: 'ArtistLearner');
    onLearned?.call(a);
    await _prefs.setString(
        _learnedKey, jsonEncode({for (final e in _learned.entries) e.key: e.value.toJson()}));
    if (await outbox.add(a)) unawaited(outbox.flush());
  }

  /// The app's spelling of [genre]: the normalisation table, then a genre
  /// of the same name. '' when it is neither, as with "seen live".
  static String normalizeGenreWith(
    String genre, {
    required String? Function(String) table,
    required Iterable<String> knownGenres,
  }) {
    final g = genre.trim();
    if (g.isEmpty) return '';
    final mapped = table(g);
    if (mapped != null) return mapped;
    final lower = g.toLowerCase();
    for (final k in knownGenres) {
      if (k.toLowerCase() == lower) return k;
    }
    return '';
  }
}

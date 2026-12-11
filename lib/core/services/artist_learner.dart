import 'dart:async';
import 'dart:collection';
import 'dart:convert';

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
  const LearnedArtist(this.name, this.country, this.genres);

  Map<String, dynamic> toJson() => {'n': name, 'c': country ?? '', 'g': genres};

  static LearnedArtist? fromJson(Object? o) {
    if (o is! Map) return null;
    final name = o['n']?.toString() ?? '';
    if (name.isEmpty) return null;
    final c = o['c']?.toString() ?? '';
    final g = (o['g'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
    return LearnedArtist(name, c.isEmpty ? null : c, g);
  }
}

/// What a public lookup found for an artist.
class ArtistFind {
  final String? country;
  final List<String> genres;
  const ArtistFind(this.country, this.genres);
}

/// Public lookups for an artist's country and genres: Wikidata, then MusicBrainz.
class ArtistLookup {
  static const userAgent = 'ZYPMusic/1.0 (https://github.com/BENJAMINDARKO)';
  final http.Client _client;
  ArtistLookup({http.Client? client}) : _client = client ?? http.Client();

  /// Wikidata first, then MusicBrainz; the first that finds anything wins.
  Future<ArtistFind?> find(String artist) async {
    try {
      final w = await wikidata(artist);
      if (w != null) return w;
    } catch (_) {}
    try {
      return await musicBrainz(artist);
    } catch (_) {
      return null;
    }
  }

  Future<ArtistFind?> wikidata(String artist) async {
    final uri = Uri.parse('https://query.wikidata.org/sparql?format=json&query='
        '${Uri.encodeQueryComponent(wikidataQuery(artist))}');
    final r = await _client.get(uri, headers: {
      'User-Agent': userAgent,
      'Accept': 'application/sparql-results+json',
    }).timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) return null;
    return parseWikidata(utf8.decode(r.bodyBytes));
  }

  Future<ArtistFind?> musicBrainz(String artist) async {
    final q = Uri.encodeQueryComponent('artist:"${artist.replaceAll('"', '')}"');
    final uri = Uri.parse('https://musicbrainz.org/ws/2/artist/?query=$q&fmt=json&limit=3');
    final r = await _client
        .get(uri, headers: {'User-Agent': userAgent})
        .timeout(const Duration(seconds: 15));
    if (r.statusCode != 200) return null;
    return parseMusicBrainz(utf8.decode(r.bodyBytes), artist);
  }

  /// A musician or band labelled exactly [artist] in English, with its
  /// country code and genre names.
  static String wikidataQuery(String artist) {
    final name = artist.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
    return '''
SELECT ?item ?iso (GROUP_CONCAT(DISTINCT ?gl; separator="|") AS ?genres) WHERE {
  ?item rdfs:label "$name"@en .
  { ?item wdt:P106/wdt:P279* wd:Q639669 } UNION { ?item wdt:P31/wdt:P279* wd:Q215380 }
  UNION { ?item wdt:P106 wd:Q177220 } UNION { ?item wdt:P106 wd:Q2252262 } UNION { ?item wdt:P106 wd:Q753110 }
  OPTIONAL { { ?item wdt:P27 ?c } UNION { ?item wdt:P495 ?c } UNION { ?item wdt:P740/wdt:P17 ?c } ?c wdt:P297 ?iso . }
  OPTIONAL { ?item wdt:P136 ?g . ?g rdfs:label ?gl . FILTER(LANG(?gl) = "en") }
} GROUP BY ?item ?iso LIMIT 3''';
  }

  static ArtistFind? parseWikidata(String body) {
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
    final genres = value(best, 'genres').split('|').map((g) => g.trim()).where((g) => g.isNotEmpty).toList();
    final country = iso.length == 2 ? iso.toUpperCase() : null;
    if (country == null && genres.isEmpty) return null;
    return ArtistFind(country, genres);
  }

  static ArtistFind? parseMusicBrainz(String body, String artist) {
    final artists = (jsonDecode(body) as Map?)?['artists'] as List?;
    if (artists == null) return null;
    final want = artist.trim().toLowerCase();
    final hit = artists.whereType<Map>().where((a) =>
        ((a['score'] as num?) ?? 0) >= 90 && a['name']?.toString().trim().toLowerCase() == want);
    if (hit.isEmpty) return null;
    final tags = (hit.first['tags'] as List?)?.whereType<Map>().toList() ?? <Map>[];
    tags.sort((a, b) => ((b['count'] as num?) ?? 0).compareTo((a['count'] as num?) ?? 0));
    final genres = tags.map((t) => t['name']?.toString().trim() ?? '').where((g) => g.isNotEmpty).take(5).toList();
    final c = hit.first['country']?.toString() ?? '';
    final country = c.length == 2 ? c.toUpperCase() : null;
    if (country == null && genres.isEmpty) return null;
    return ArtistFind(country, genres);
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

/// Quietly learns artists the matrix doesn't know. When one plays, its
/// country and genres are looked up in the background, kept on this device
/// so the DJ can use them at once, and suggested to Supabase so the shared
/// matrix grows.
class ArtistLearner {
  static const _learnedKey = 'learned_artists';

  final SharedPreferences _prefs;
  final ArtistLookup _lookup;
  final SuggestionOutbox outbox;

  /// Whether the loaded matrix already has this artist key.
  final bool Function(String key) _matrixKnows;

  /// Adds learned artists to the live matrix (only ones it lacks).
  final void Function(Iterable<LearnedArtist>) _mergeIntoMatrix;

  /// Maps a raw genre name to the matrix's spelling.
  final String Function(String) _normalizeGenre;
  final Duration _gap;

  final _learned = LinkedHashMap<String, LearnedArtist>();
  final _tried = <String>{};
  final _queue = Queue<String>();
  bool _working = false;

  ArtistLearner({
    required SharedPreferences prefs,
    required bool Function(String key) matrixKnows,
    required void Function(Iterable<LearnedArtist>) mergeIntoMatrix,
    required String Function(String) normalizeGenre,
    ArtistLookup? lookup,
    SuggestionOutbox? outbox,
    Duration gap = const Duration(milliseconds: 1100),
  })  : _prefs = prefs,
        _matrixKnows = matrixKnows,
        _mergeIntoMatrix = mergeIntoMatrix,
        _normalizeGenre = normalizeGenre,
        _lookup = lookup ?? ArtistLookup(),
        outbox = outbox ?? SuggestionOutbox(prefs),
        _gap = gap;

  static String keyOf(String artist) => normalise(cleanArtistName(artist));

  int get learnedCount => _learned.length;

  /// Reads artists learned earlier, merges them into the matrix and sends
  /// any suggestions still waiting.
  void start() {
    try {
      final o = jsonDecode(_prefs.getString(_learnedKey) ?? '{}') as Map;
      for (final e in o.entries) {
        final a = LearnedArtist.fromJson(e.value);
        if (a != null) _learned[e.key.toString()] = a;
      }
    } catch (_) {}
    remerge();
    unawaited(outbox.flush());
  }

  /// Merges the learned artists over a freshly loaded matrix.
  void remerge() => _mergeIntoMatrix(_learned.values);

  /// Called when a song starts. Unknown artists are looked up once per run.
  void notePlayed(String? author) {
    final name = leadName(author);
    final k = keyOf(name);
    // "X - Topic" is X once the suffix is cleaned off; anything still
    // ending in "topic" is a channel, not an artist.
    if (k.isEmpty || k == 'various artists' || k.endsWith(' topic')) return;
    if (!_tried.add(k)) return;
    if (_matrixKnows(k) || _learned.containsKey(k)) return;
    _queue.add(name);
    if (!_working) unawaited(_work());
  }

  Future<void> _work() async {
    _working = true;
    try {
      while (_queue.isNotEmpty) {
        await learn(_queue.removeFirst());
        await Future<void>.delayed(_gap); // MusicBrainz allows one request a second
      }
    } finally {
      _working = false;
    }
  }

  /// Looks [artist] up and keeps what it finds.
  Future<LearnedArtist?> learn(String artist) async {
    final found = await _lookup.find(artist);
    if (found == null) return null;
    final genres = <String>[];
    for (final g in found.genres) {
      final n = _normalizeGenre(g);
      if (n.isNotEmpty && !genres.contains(n)) genres.add(n);
      if (genres.length == 5) break;
    }
    final a = LearnedArtist(artist, found.country, genres);
    _learned[keyOf(artist)] = a;
    await _prefs.setString(
        _learnedKey, jsonEncode({for (final e in _learned.entries) e.key: e.value.toJson()}));
    _mergeIntoMatrix([a]);
    AppLogger.log('Learned $artist: ${a.country} $genres', name: 'ArtistLearner');
    if (await outbox.add(a)) unawaited(outbox.flush());
    return a;
  }

  /// The first credited artist, as written ("Kweku Smoke feat. X" → "Kweku Smoke").
  static String leadName(String? author) {
    final cleaned = cleanArtistName(author).trim();
    if (cleaned.isEmpty) return '';
    return cleaned
        .split(RegExp(r'\s*(?:,|&|\+|/|\s[xX]\s|\b(?:feat\.?|ft\.?|featuring|with)\s)\s*',
            caseSensitive: false))
        .first
        .trim();
  }

  /// The matrix spelling of [genre]: the normalisation table, then a
  /// proximity-matrix genre of the same name, else Title Case.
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
    return g
        .split(RegExp(r'\s+'))
        .map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1))
        .join(' ');
  }
}

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/app_logger.dart';
import '../utils/normalise.dart';
import 'genre_families.dart';
import 'genre_feedback_service.dart';

/// An artist's country and genres, as learned on this device.
class LearnedArtist {
  final String name;
  final String? country;
  final List<String> genres;

  /// Where it came from: the sources that agreed, or [fromUser] for an
  /// answer given up to 1.6.0, when the app still asked. Null for
  /// artists saved up to 1.5.0, which are looked up again when they play.
  final String? source;

  /// How sure the lookup was, 0..1.
  final double confidence;

  /// Whether its sources were weighed against each other. Up to 1.6.0 any one
  /// was enough, and those artists are looked up once more when they play.
  final bool checked;
  const LearnedArtist(this.name, this.country, this.genres,
      {this.source, this.confidence = 0, this.checked = false});

  static const fromUser = 'user';
  bool get isUsers => source == fromUser;

  Map<String, dynamic> toJson() => {
        'n': name,
        'c': country ?? '',
        'g': genres,
        if (source != null) 's': source,
        if (confidence > 0) 'p': confidence,
        if (checked) 'a': true,
      };

  static LearnedArtist? fromJson(Object? o) {
    if (o is! Map) return null;
    final name = o['n']?.toString() ?? '';
    if (name.isEmpty) return null;
    final c = o['c']?.toString() ?? '';
    final g = (o['g'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
    return LearnedArtist(name, c.isEmpty ? null : c, g,
        source: o['s']?.toString(),
        confidence: (o['p'] as num?)?.toDouble() ?? 0,
        checked: o['a'] == true);
  }
}

/// One artist as a public source describes it. [genres] are as the source
/// spells them, with how strongly it stands behind each (0..1).
class SourceArtist {
  final String name;
  final String? country;
  final Map<String, double> genres;

  /// Found by the song that is playing, so not a namesake.
  final bool bySong;
  const SourceArtist(this.name, this.country, this.genres, {this.bySong = false});
}

/// Similar artists' genres and countries, each as the share that has it, and
/// how many of them the built-in list knows.
class _Around {
  final Map<String, double> genres;
  final Map<String, double> countries;
  final int known;
  const _Around(this.genres, this.countries, this.known);

  /// Whether they are enough, and agree enough, to say something.
  bool get telling => known >= 3 && genres.values.any((v) => v >= 0.4);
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

  /// Whether two sources gave it, so that it may be suggested to others.
  final bool agreed;
  const ArtistFind(this.country, this.genres,
      {this.name,
      this.source,
      this.confidence = 0,
      this.complete = true,
      this.agreed = true});
}

/// The artists a service lists as similar to one. [bySong] is true when it was
/// found by the song that is playing, so it can't be a namesake.
typedef Similar = ({String name, List<String> similar, bool bySong});

/// YouTube Music's similar artists for the first of [names] it has, preferring
/// the one who made [title]. Null when it has none of them; throws when it
/// can't be reached.
typedef SimilarArtists = Future<Similar?> Function(List<String> names, {String? title});

/// Looks an artist up in MusicBrainz, Wikidata, YouTube Music, Deezer and
/// Apple's catalogue, and keeps only what they bear out between them.
/// The last three look for the song that is playing, since names are shared:
/// there are three artists called Fido. Only the artist's name and the song's
/// title are ever sent.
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
  /// Fire" before "Earth"). [title] is a song of theirs. [nearby] is the
  /// country the listener's songs around it come from: it only chooses
  /// between namesakes.
  Future<ArtistFind> find(List<String> names, {String? title, String? nearby}) async {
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

    final song = title == null ? null : songTitle(title, names);
    final youTube = similarArtists;
    final (mb, wiki, yt, dz, sold) = await (
      ask('MusicBrainz', () => musicBrainz(names)),
      ask('Wikidata', () => wikidata(names)),
      ask('YouTube Music', () async => youTube == null ? null : await youTube(names, title: song)),
      ask('Deezer', () => deezer(names, title: song)),
      ask('Apple', () => apple(names, title: song)),
    ).wait;
    final found = weigh(names,
        musicBrainz: mb ?? const [],
        wikidata: wiki,
        similar: yt,
        deezer: dz,
        apple: sold,
        nearby: nearby);
    return ArtistFind(found.country, found.genres,
        name: found.name,
        source: found.source,
        confidence: found.confidence,
        complete: complete,
        agreed: found.agreed);
  }

  /// Puts the sources together. A genre counts only when two of them give it,
  /// or one close to it, or when the artists similar to the one who made the
  /// song have it. Those that found the artist by the song outrank those that
  /// only know the name, which may mean someone else.
  ArtistFind weigh(
    List<String> names, {
    List<SourceArtist> musicBrainz = const [],
    SourceArtist? wikidata,
    Similar? similar,
    Similar? deezer,
    SourceArtist? apple,
    String? nearby,
  }) {
    var yt = _neighbours(similar), dz = _neighbours(deezer);
    var sold = apple == null ? const <String, double>{} : _ours(apple);

    // What the song itself leads to settles who is meant.
    final certain = {
      if (similar?.bySong ?? false) ...yt.genres.keys,
      if (deezer?.bySong ?? false) ...dz.genres.keys,
      if (apple?.bySong ?? false) ...sold.keys,
    };
    bool stranger(Iterable<String> genres) =>
        certain.isNotEmpty && genres.isNotEmpty && !_close(genres, certain);
    if (!(similar?.bySong ?? false) && stranger(yt.genres.keys)) yt = _nobody;
    if (!(deezer?.bySong ?? false) && stranger(dz.genres.keys)) dz = _nobody;
    if (!(apple?.bySong ?? false) && stranger(sold.keys)) sold = const {};

    final around = _together(yt, dz);
    final near = around.countries.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    // Where the artist is from, when several neighbours nearly all agree.
    final home = around.known >= 4 && near.isNotEmpty && near.first.value >= 0.75
        ? near.first.key
        : null;

    double fit(SourceArtist a) {
      final g = _ours(a);
      var f = g.isEmpty ? 0.0 : 0.5;
      for (final e in g.entries) {
        f += e.value * max(around.genres[e.key] ?? 0, sold[e.key] ?? 0);
      }
      // Less than having genres at all: a namesake nobody has tagged must not
      // win on its country alone.
      f += 0.4 * (around.countries[a.country] ?? 0);
      return nearby != null && a.country == nearby ? f + 0.2 : f;
    }

    /// Someone else of the same name: nothing about them fits the rest.
    bool namesake(SourceArtist a) =>
        stranger(_ours(a).keys) ||
        home != null &&
            a.country != null &&
            !around.countries.containsKey(a.country) &&
            !_close(_ours(a).keys, around.genres.keys);

    // The fullest spelling that matches wins; among namesakes, the one
    // whose neighbours look like it. Ties keep MusicBrainz's own order.
    SourceArtist? mb;
    for (final n in names) {
      for (final a in musicBrainz) {
        if (!sameName(a.name, n) || namesake(a)) continue;
        if (mb == null || fit(a) > fit(mb) + 0.01) mb = a;
      }
      if (mb != null) break;
    }
    final wiki = wikidata == null || namesake(wikidata) ? null : wikidata;

    final voices = <String, Map<String, double>>{
      'musicbrainz': mb == null ? const {} : _ours(mb),
      'wikidata': wiki == null ? const {} : _ours(wiki),
      'youtube': yt.telling ? yt.genres : const {},
      'deezer': dz.telling ? dz.genres : const {},
      'apple': sold,
    }..removeWhere((_, g) => g.isEmpty);
    // Similar artists are several witnesses in one. Measured on 179 known
    // artists, found by the song they were right 97 times in 100 on their
    // own, Apple's shelves 85, and the two that go by name 88 and 91.
    final witnesses = {
      if (similar?.bySong ?? false) 'youtube',
      if (deezer?.bySong ?? false) 'deezer',
    };
    final weights = {
      'musicbrainz': 0.8,
      'apple': 0.6,
      'wikidata': 0.5,
      for (final s in const ['youtube', 'deezer']) s: witnesses.contains(s) ? 1.0 : 0.6,
    };

    final total = <String, double>{};
    final agreed = <String>{};
    for (final MapEntry(key: source, value: genres) in voices.entries) {
      for (final MapEntry(key: g, value: v) in genres.entries) {
        total[g] = (total[g] ?? 0) + v * weights[source]!;
        for (final other in voices.entries) {
          if (other.key != source && _close([g], other.value.keys)) {
            agreed.addAll([source, other.key]);
          }
        }
      }
    }
    bool believed(String g) =>
        voices.values.where((v) => _close([g], v.keys)).length > 1 ||
        voices.entries.any((v) => witnesses.contains(v.key) && (v.value[g] ?? 0) >= 0.25);
    total.removeWhere((g, _) => !believed(g));
    final ranked = total.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final best = ranked.isEmpty ? 0.0 : ranked.first.value;
    final picked = [
      for (final e in ranked)
        if (e.value >= best * 0.25) e.key,
    ].take(5).toList();

    return ArtistFind(
      mb?.country ??
          wiki?.country ??
          (around.known >= 3 && near.isNotEmpty && near.first.value >= 0.6
              ? near.first.key
              : null),
      picked,
      name: mb?.name ?? wiki?.name ?? apple?.name ?? similar?.name ?? deezer?.name,
      source: picked.isEmpty
          ? null
          : voices.keys.where(agreed.isEmpty ? witnesses.contains : agreed.contains).join('+'),
      confidence: picked.isEmpty
          ? 0
          : min(1.0, 0.25 * max(1, agreed.length) + (certain.isEmpty ? 0 : 0.2)),
      agreed: agreed.isNotEmpty,
    );
  }

  Map<String, double> _ours(SourceArtist a) {
    final out = <String, double>{};
    a.genres.forEach((raw, w) {
      final g = genreOf(raw);
      if (g.isNotEmpty) out[g] = max(out[g] ?? 0, w);
    });
    return out;
  }

  /// Whether the two have a genre in common, or genres of one family.
  static bool _close(Iterable<String> a, Iterable<String> b) =>
      a.any(b.toSet().contains) ||
      familiesOf(a).toSet().intersection(familiesOf(b).toSet()).isNotEmpty;

  static const _Around _nobody = _Around({}, {}, 0);

  /// The genres and countries of the similar artists the built-in list has,
  /// each as the share of them that has it.
  _Around _neighbours(Similar? found) {
    final genres = <String, double>{};
    final countries = <String, double>{};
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
      if (a.country case final c?) countries[c] = (countries[c] ?? 0) + 1;
    }
    genres.removeWhere((g, _) => count[g]! < 2);
    return _Around(genres.map((k, v) => MapEntry(k, v / known)),
        countries.map((k, v) => MapEntry(k, v / known)), known);
  }

  /// Both services' neighbours as one, by how many each knows.
  static _Around _together(_Around a, _Around b) {
    final known = a.known + b.known;
    Map<String, double> mix(Map<String, double> x, Map<String, double> y) => {
          for (final k in {...x.keys, ...y.keys})
            k: ((x[k] ?? 0) * a.known + (y[k] ?? 0) * b.known) / known,
        };
    return known == 0
        ? _nobody
        : _Around(mix(a.genres, b.genres), mix(a.countries, b.countries), known);
  }

  /// Same artist name, whatever the case, accents, hyphens and spaces.
  static bool sameName(String a, String b) {
    final x = artistKey(a).replaceAll(' ', '');
    return x.isNotEmpty && x == artistKey(b).replaceAll(' ', '');
  }

  /// [title] without what uploads add to it: "Lasmid - Friday Night (Official
  /// Video)" by Lasmid is "Friday Night".
  static String songTitle(String title, List<String> names) {
    var t = title
        .replaceAll(RegExp(r'\s*[(\[][^)\]]*[)\]]'), '')
        .replaceAll(RegExp(r'\s+(?:feat\.?|ft\.?|featuring)\s.*$', caseSensitive: false), '')
        .replaceAll(
            RegExp(r'\s*\|.*$|\s+official\s+(?:music\s+)?(?:video|audio).*$', caseSensitive: false),
            '')
        .trim();
    final dash = RegExp(r'\s+[-–—]\s+').firstMatch(t);
    if (dash != null && names.any((n) => sameName(leadArtist(t.substring(0, dash.start)), n))) {
      t = t.substring(dash.end).trim();
    }
    return t;
  }

  /// Whether [found] by [artist] is the song [title] by [name].
  static bool sameSong(String title, String name, Object? found, Object? artist) =>
      artistKey(title).isNotEmpty &&
      sameName(leadArtist(artist?.toString()), name) &&
      sameName(songTitle(found?.toString() ?? '', [name]), title);

  Future<Object?> _json(Uri uri) async {
    final r = await _client.get(uri).timeout(const Duration(seconds: 10));
    if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
    return jsonDecode(utf8.decode(r.bodyBytes));
  }

  // ---- Deezer ----

  /// The artists Deezer lists as related to the first of [names] it has. By
  /// name alone, only when a single artist there has it. Free, without a key.
  Future<Similar?> deezer(List<String> names, {String? title}) async {
    Future<List<Map>> ask(String path, Map<String, String> query) async {
      final body = await _json(Uri.https('api.deezer.com', path, query));
      // It reports its limit as an error inside a good answer.
      if (body is! Map || body['error'] != null) throw Exception('${body is Map ? body['error'] : body}');
      return (body['data'] as List? ?? const []).whereType<Map>().toList();
    }

    Future<Similar> related(String name, Object? id, {required bool bySong}) async => (
          name: name,
          similar: [
            for (final a in await ask('/artist/$id/related', {'limit': '20'})) '${a['name']}',
          ],
          bySong: bySong,
        );

    for (final n in names) {
      if (title != null && title.isNotEmpty) {
        for (final s in await ask('/search', {'q': '$n $title', 'limit': '15'})) {
          final artist = s['artist'];
          if (artist is Map && sameSong(title, n, s['title'], artist['name'])) {
            return related(n, artist['id'], bySong: true);
          }
        }
      }
      final same = [
        for (final a in await ask('/search/artist', {'q': n, 'limit': '15'}))
          if (sameName('${a['name']}', n)) a,
      ];
      if (same.length == 1) return related(n, same.single['id'], bySong: false);
    }
    return null;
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
    final body = await musicBrainzBody(Uri.parse('https://musicbrainz.org/ws/2/artist/'
        '?query=${Uri.encodeQueryComponent(query)}&fmt=json&limit=10'));
    return body == null ? const [] : parseMusicBrainz(body, names);
  }

  /// MusicBrainz's answer to [uri], waiting for a turn; null when it has
  /// nothing there.
  Future<String?> musicBrainzBody(Uri uri) async {
    for (var attempt = 1;; attempt++) {
      await _turn();
      Object problem;
      try {
        final r = await _client.get(uri, headers: {'User-Agent': userAgent})
            .timeout(const Duration(seconds: 10));
        if (r.statusCode == 200) return utf8.decode(r.bodyBytes);
        if (r.statusCode == 404) return null;
        problem = 'HTTP ${r.statusCode}';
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

  // ---- Apple ----

  /// The genres of the songs Apple sells by the first of [names] it has, in
  /// the app's own names: by the artist who made [title] when it has that.
  /// Free, and needs no key. Everyone asks the same shop, Ghana's, so the
  /// request says nothing about the listener.
  Future<SourceArtist?> apple(List<String> names, {String? title}) async {
    Future<List<Map>> ask(String path, Map<String, String> query) async {
      final body = await _json(
          Uri.https('itunes.apple.com', path, {...query, 'entity': 'song', 'country': 'GH'}));
      return ((body as Map?)?['results'] as List? ?? const []).whereType<Map>().toList();
    }

    for (final n in names) {
      if (title != null && title.isNotEmpty) {
        for (final s in await ask('/search', {'term': '$n $title', 'limit': '10'})) {
          if (!sameSong(title, n, s['trackName'], s['artistName'])) continue;
          final id = s['artistId'];
          final songs = await ask('/lookup', {'id': '$id', 'limit': '50'});
          final genres = _filed(
              songs.where((x) => x['artistId'] == id && x['primaryGenreName'] != null && x['trackName'] != null));
          if (genres != null) return SourceArtist(n, null, genres, bySong: true);
          break;
        }
      }
      final found = parseApple(
          await ask('/search', {'term': n, 'attribute': 'artistTerm', 'limit': '50'}), n);
      if (found != null) return found;
    }
    return null;
  }

  /// The songs Apple sells by [artist], with the names on each: by the one who
  /// made [title] when it has that, and none when several share the name.
  Future<List<({String title, String artist})>> songsBy(String artist, {String? title}) async {
    final body = await _json(Uri.https('itunes.apple.com', '/search', {
      'term': artist,
      'attribute': 'artistTerm',
      'entity': 'song',
      'country': 'GH',
      'limit': '200',
    }));
    final byId = <Object?, List<Map>>{};
    for (final s in ((body as Map?)?['results'] as List? ?? const []).whereType<Map>()) {
      if (sameName(leadArtist(s['artistName']?.toString()), artist)) {
        (byId[s['artistId']] ??= []).add(s);
      }
    }
    final theirs = byId.values
            .where((songs) =>
                title != null &&
                songs.any((s) => sameSong(title, artist, s['trackName'], s['artistName'])))
            .firstOrNull ??
        (byId.length == 1 ? byId.values.single : const <Map>[]);
    return [
      for (final s in theirs) (title: '${s['trackName']}', artist: '${s['artistName']}'),
    ];
  }

  /// What [artist]'s songs in [results] are filed under, most common first.
  /// Null when several artists share the name and none stands out.
  SourceArtist? parseApple(List<Map> results, String artist) {
    final songs =
        results.where((s) => sameName(s['artistName']?.toString() ?? '', artist));
    final byArtist = <Object?, List<Map>>{};
    for (final s in songs) {
      (byArtist[s['artistId']] ??= []).add(s);
    }
    if (byArtist.isEmpty) return null;
    final theirs = byArtist.values.reduce((a, b) => b.length > a.length ? b : a);
    if (theirs.length < 3 || theirs.length < songs.length * 0.6) return null;
    final genres = _filed(theirs);
    return genres == null ? null : SourceArtist(artist, null, genres);
  }

  /// The genres of [songs], each against the most common. Null when too many
  /// are only filed under "Worldwide" or "African".
  Map<String, double>? _filed(Iterable<Map> songs) {
    final count = <String, int>{};
    var all = 0, telling = 0;
    for (final s in songs) {
      all++;
      final g = _appleGenre(s['primaryGenreName']?.toString() ?? '');
      if (g.isEmpty) continue;
      telling++;
      count[g] = (count[g] ?? 0) + 1;
    }
    if (telling == 0 || telling < all * 0.4) return null;
    final ranked = count.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final most = ranked.first.value;
    return {
      for (final e in ranked)
        if (e.value >= most * 0.25) e.key: e.value / most,
    };
  }

  static const _appleNames = {
    'afro-beat': 'Afrobeats',
    'afro-pop': 'Afrobeats',
    'christian': 'Gospel',
    'contemporary gospel': 'Gospel',
    'african dancehall': 'Dancehall',
    'modern dancehall': 'Dancehall',
  };

  /// Apple's genre in the app's spelling: "Hip-Hop/Rap" is Hip-Hop.
  String _appleGenre(String raw) {
    final name = _appleNames[raw.toLowerCase()] ?? raw;
    for (final part in [name, ...name.split('/')]) {
      final g = genreOf(part.trim());
      if (g.isNotEmpty) return g;
    }
    return '';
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
            source: a.source, confidence: a.confidence, checked: a.checked);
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
    return mine != null && mine.genres.isNotEmpty && (mine.checked || mine.isUsers);
  }

  /// Looks [author] up unless it is known already. Asked twice at once, the
  /// same lookup answers both. A failed one is tried again later by itself.
  /// [title] is the song playing, and [nearby] the country of the listener's
  /// songs around it; both only help to tell namesakes apart.
  Future<ArtistAnswer> lookUp(String? author, {String? title, String? nearby}) {
    final names = namesIn(author);
    final key = artistKey(names.last);
    if (key.isEmpty || key == 'various artists' || key.endsWith(' topic')) {
      return Future.value(ArtistAnswer.failed); // a channel, not an artist
    }
    if (names.any(_isKnown)) return Future.value(ArtistAnswer.known);
    if (_unknown.contains(key)) return Future.value(ArtistAnswer.unknown);
    return _asking[key] ??= _ask(names, key, title, nearby).whenComplete(() {
      _asking.remove(key);
    });
  }

  Future<ArtistAnswer> _ask(
      List<String> names, String key, String? title, String? nearby) async {
    ArtistFind found;
    try {
      found = await _lookup.find(names, title: title, nearby: nearby);
    } catch (e) {
      AppLogger.log('Lookup of ${names.last} failed: $e', name: 'ArtistLearner');
      found = const ArtistFind(null, [], complete: false);
    }
    final genres = _clean(found.genres);
    if (genres.isEmpty) {
      if (found.complete) {
        // Nothing bears it out: no genre is better than a wrong one.
        await _forget(names);
        _unknown.add(key);
        return ArtistAnswer.unknown;
      }
      _retryLater(names, key, title, nearby);
      return ArtistAnswer.failed;
    }
    final name = names.firstWhere(
        (n) => found.name != null && ArtistLookup.sameName(n, found.name!),
        orElse: () => names.last);
    if (_learned[artistKey(name)]?.isUsers ?? false) return ArtistAnswer.known;
    await _keep(LearnedArtist(name, found.country, genres,
        source: found.source ?? 'lookup', confidence: found.confidence, checked: true),
        suggest: found.agreed);
    return ArtistAnswer.known;
  }

  void _retryLater(List<String> names, String key, String? title, String? nearby) {
    final n = _retries[key] ?? 0;
    if (n >= _retryAfter.length) return; // until it plays again
    _retries[key] = n + 1;
    Timer(_retryAfter[n], () => unawaited(lookUp(names.first, title: title, nearby: nearby)));
  }

  Future<void> _keep(LearnedArtist a, {required bool suggest}) async {
    final key = artistKey(a.name);
    final old = _learned[key];
    _learned[key] = a;
    _unknown.remove(key);
    _retries.remove(key);
    _mergeIntoMatrix([a]);
    AppLogger.log('Learned ${a.name}: ${a.country} ${a.genres} (${a.source})',
        name: 'ArtistLearner');
    onLearned?.call(a);
    await _save();
    // One that only turned out to be right was suggested before.
    if (!suggest || old?.country == a.country && listEquals(old?.genres, a.genres)) return;
    if (await outbox.add(a)) unawaited(outbox.flush());
  }

  /// Takes back what was learned about [names] from too little.
  Future<void> _forget(List<String> names) async {
    final gone = [
      for (final n in names) ?_learned.remove(artistKey(n)),
    ];
    if (gone.isEmpty) return;
    _mergeIntoMatrix([for (final a in gone) LearnedArtist(a.name, null, const [])]);
    await _save();
  }

  Future<void> _save() => _prefs.setString(
      _learnedKey, jsonEncode({for (final e in _learned.entries) e.key: e.value.toJson()}));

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

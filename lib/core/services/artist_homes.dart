import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/app_logger.dart';
import '../utils/normalise.dart';
import 'artist_learner.dart';
import 'recap_insights.dart' show RecapInsights;

/// An artist to place, with songs of theirs that were played.
typedef HomeQuestion = ({String name, List<String> titles});

/// Finds out where the artists in the listening history come from, and keeps
/// the answers on this phone.
///
/// Names are shared, so an artist is first found through one of their songs.
/// That gives their Deezer id, and Wikidata and MusicBrainz are asked about
/// exactly that id. Measured on 137 artists: 143 of 147 answers right. When
/// neither has the id, a name counts only if every MusicBrainz artist with it
/// is from one country (73 of 76), and similar artists only if nine in ten
/// are from one (33 of 33). Otherwise the country stays unknown.
///
/// Only artist names and song titles are sent.
class ArtistHomes {
  static const _key = 'artist_homes';
  static const _askAgain = Duration(days: 30);
  static const batch = 20;

  final SharedPreferences _prefs;
  final ArtistLookup _lookup;
  final http.Client _client;

  /// The country the app is sure of for an artist, to read similar artists by.
  /// A likely one doesn't count, or one guess would lead to the next.
  final String? Function(String name) _known;

  /// Told of all answers, by artist key: [sure] came from an artist's id.
  final void Function({
    required Map<String, String> sure,
    required Map<String, String> likely,
  }) _use;

  /// Goes up now and then while answers come in.
  final ValueNotifier<int> found = ValueNotifier(0);
  final Duration gap;

  final _sure = <String, String>{};
  final _likely = <String, String>{};
  final _missed = <String, int>{};

  /// How many artists are still to be looked up; 0 when idle.
  final ValueNotifier<int> left = ValueNotifier(0);
  bool _running = false;

  ArtistHomes({
    required SharedPreferences prefs,
    required ArtistLookup lookup,
    required String? Function(String name) known,
    required void Function({
      required Map<String, String> sure,
      required Map<String, String> likely,
    }) use,
    http.Client? client,
    this.gap = const Duration(milliseconds: 150),
  })  : _prefs = prefs,
        _lookup = lookup,
        _known = known,
        _use = use,
        _client = client ?? http.Client();

  /// Reads the answers saved earlier.
  void start() {
    try {
      final o = jsonDecode(_prefs.getString(_key) ?? '{}') as Map;
      void read(String part, Map<String, String> into) =>
          (o[part] as Map?)?.forEach((k, v) => into['$k'] = '$v');
      read('sure', _sure);
      read('likely', _likely);
      (o['missed'] as Map?)?.forEach((k, v) => _missed['$k'] = v as int);
    } catch (e) {
      AppLogger.log('Saved homes unreadable: $e', name: 'ArtistHomes');
    }
    _use(sure: _sure, likely: _likely);
  }

  /// The artists of [plays] with their most played songs, most played first.
  static List<HomeQuestion> questionsFrom(Iterable<Map<String, dynamic>> plays) {
    final count = <String, int>{};
    final songs = <String, Map<String, int>>{};
    for (final r in plays) {
      final a = ((r['artist_name'] as String?) ?? '').trim();
      if (a.isEmpty || a.toLowerCase() == 'unknown') continue;
      count[a] = (count[a] ?? 0) + 1;
      final t = (r['title'] as String?)?.trim() ?? '';
      if (t.isNotEmpty) {
        final s = songs[a] ??= {};
        s[t] = (s[t] ?? 0) + 1;
      }
    }
    final names = count.keys.toList()
      ..sort((a, b) => count[b]!.compareTo(count[a]!));
    return [
      for (final n in names)
        (
          name: n,
          titles: ((songs[n]?.entries.toList() ?? [])
                ..sort((a, b) => b.value.compareTo(a.value)))
              .take(2)
              .map((e) => e.key)
              .toList(),
        ),
    ];
  }

  bool _due(String name, int now) {
    final k = artistKey(name);
    if (k.isEmpty || _sure.containsKey(k)) return false;
    final missed = _missed[k];
    return missed == null || now - missed > _askAgain.inMilliseconds;
  }

  /// Looks up everyone in [asked] who hasn't been. Those without a country
  /// go first. Stops when the services can't be reached; what was found is
  /// kept, and the next call goes on from there.
  Future<void> learn(List<HomeQuestion> asked) async {
    if (_running) return;
    _running = true;
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      final due = [for (final q in asked) if (_due(q.name, now)) q];
      final todo = [
        for (final q in due) if (_known(q.name) == null) q,
        for (final q in due) if (_known(q.name) != null) q,
      ];
      var told = DateTime.now();
      var news = false;
      for (var i = 0; i < todo.length; i += batch) {
        left.value = todo.length - i;
        final before = _sure.length + _likely.length;
        if (!await _place(todo.skip(i).take(batch).toList(), now)) break;
        await _save();
        news = news || _sure.length + _likely.length > before;
        if (news && DateTime.now().difference(told).inSeconds >= 45) {
          told = DateTime.now();
          news = false;
          found.value++;
        }
      }
      if (news) found.value++;
    } catch (e) {
      AppLogger.log('Looking up homes stopped: $e', name: 'ArtistHomes');
    } finally {
      left.value = 0;
      _running = false;
    }
  }

  /// Places one batch. False when it couldn't be asked about at all.
  Future<bool> _place(List<HomeQuestion> some, int now) async {
    final ids = <String, String>{}; // Deezer id → artist key
    final names = <String, String>{}; // artist key → name
    for (final q in some) {
      final key = artistKey(q.name);
      names[key] = q.name;
      try {
        final id = await _deezerId(q);
        if (id != null) ids[id] = key;
      } catch (e) {
        AppLogger.log('Deezer did not answer: $e', name: 'ArtistHomes');
        return false;
      }
    }

    var complete = true;
    Future<Map<String, String>> ask(
        String who, Future<Map<String, String>> Function() question) async {
      try {
        return await question();
      } catch (e) {
        complete = false;
        AppLogger.log('$who did not answer: $e', name: 'ArtistHomes');
        return const {};
      }
    }

    if (ids.isNotEmpty) {
      final (wiki, mb) = await (
        ask('Wikidata', () => _wikidata(ids.keys)),
        ask('MusicBrainz', () => _byLink(ids.keys)),
      ).wait;
      ids.forEach((id, key) {
        final c = mb[id] ?? wiki[id];
        if (c != null) _sure[key] = c;
      });
    }

    var open = names.keys.where((k) => !_sure.containsKey(k)).toList();
    if (open.isNotEmpty) {
      final byName = await ask(
          'MusicBrainz', () => _byName([for (final k in open) names[k]!]));
      _likely.addAll(byName);
      open = open.where((k) => !_likely.containsKey(k)).toList();
    }
    final idOf = {for (final e in ids.entries) e.value: e.key};
    for (final k in open) {
      final id = idOf[k];
      if (id == null) continue;
      try {
        final c = homeOfMost([
          for (final a in await _deezer('/artist/$id/related', {'limit': '30'}))
            if (artistKey('${a['name']}') != k) ?_known('${a['name']}'),
        ]);
        if (c != null) _likely[k] = c;
      } catch (e) {
        complete = false;
      }
    }
    for (final k in names.keys) {
      if (_sure.containsKey(k)) {
        _missed.remove(k);
        _likely.remove(k);
      } else if (complete) {
        _missed[k] = now;
      }
    }
    _use(sure: _sure, likely: _likely);
    return true;
  }

  Future<void> _save() => _prefs.setString(
      _key, jsonEncode({'sure': _sure, 'likely': _likely, 'missed': _missed}));

  /// Where nine in ten of at least five similar artists come from.
  @visibleForTesting
  static String? homeOfMost(List<String> countries) {
    if (countries.length < 5) return null;
    final n = <String, int>{};
    for (final c in countries) {
      n[c] = (n[c] ?? 0) + 1;
    }
    final top = n.entries.reduce((a, b) => b.value > a.value ? b : a);
    return top.value >= countries.length * 0.9 ? top.key : null;
  }

  static String? _real(Object? code) {
    final c = '${code ?? ''}'.toUpperCase();
    return RecapInsights.countryName(c) == null ? null : c;
  }

  // ---- Deezer ----

  Future<List<Map>> _deezer(String path, Map<String, String> query) async {
    for (var attempt = 1;; attempt++) {
      await Future<void>.delayed(gap);
      final r = await _client
          .get(Uri.https('api.deezer.com', path, query))
          .timeout(const Duration(seconds: 12));
      if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
      final body = jsonDecode(utf8.decode(r.bodyBytes));
      if (body is Map && body['error'] == null) {
        return (body['data'] as List? ?? const []).whereType<Map>().toList();
      }
      // It allows 50 questions in 5 seconds, and says so in a good answer.
      if (attempt == 3) throw Exception('${body is Map ? body['error'] : body}');
      await Future<void>.delayed(gap * 20);
    }
  }

  /// The Deezer id of the artist who made one of the songs.
  Future<String?> _deezerId(HomeQuestion q) async {
    for (final t in q.titles) {
      final title = ArtistLookup.songTitle(t, [q.name]);
      if (artistKey(title).isEmpty) continue;
      for (final s in await _deezer('/search', {'q': '${q.name} $title', 'limit': '6'})) {
        final a = s['artist'];
        if (a is Map && ArtistLookup.sameSong(title, q.name, s['title'], a['name'])) {
          return '${a['id']}';
        }
      }
    }
    return null;
  }

  // ---- By id ----

  Future<Map<String, String>> _wikidata(Iterable<String> ids) async {
    final query = '''
SELECT ?id (GROUP_CONCAT(DISTINCT ?a;separator=",") AS ?citizen) (GROUP_CONCAT(DISTINCT ?b;separator=",") AS ?origin) (GROUP_CONCAT(DISTINCT ?c;separator=",") AS ?formed) (GROUP_CONCAT(DISTINCT ?d;separator=",") AS ?born) WHERE {
  VALUES ?id { ${ids.map((i) => '"$i"').join(' ')} } ?item wdt:P2722 ?id .
  OPTIONAL { ?item wdt:P27/wdt:P297 ?a } OPTIONAL { ?item wdt:P495/wdt:P297 ?b }
  OPTIONAL { ?item wdt:P740/wdt:P17/wdt:P297 ?c } OPTIONAL { ?item wdt:P19/wdt:P17/wdt:P297 ?d }
} GROUP BY ?id''';
    final r = await _client.post(Uri.https('query.wikidata.org', '/sparql'), headers: {
      'User-Agent': ArtistLookup.userAgent,
      'Accept': 'application/sparql-results+json',
    }, body: {
      'query': query
    }).timeout(const Duration(seconds: 30));
    if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
    return parseWikidata(utf8.decode(r.bodyBytes));
  }

  /// Country by Deezer id. Where someone is a citizen of several, the one they
  /// were born in; when that doesn't settle it, none.
  @visibleForTesting
  static Map<String, String> parseWikidata(String body) {
    final out = <String, String>{};
    final rows = ((jsonDecode(body) as Map)['results'] as Map)['bindings'] as List;
    for (final row in rows.whereType<Map>()) {
      String text(String k) => '${(row[k] as Map?)?['value'] ?? ''}';
      List<String> codes(String k) =>
          text(k).split(',').where((c) => c.isNotEmpty).toList();
      final citizen = codes('citizen'), born = codes('born');
      final c = [
        codes('origin'),
        codes('formed'),
        citizen,
        if (citizen.isEmpty || born.any(citizen.contains)) born,
      ].where((l) => l.length == 1).firstOrNull?.first;
      if (_real(c) case final code?) out[text('id')] = code;
    }
    return out;
  }

  static const _page = 'https://www.deezer.com/artist/';

  Future<Map<String, String>> _byLink(Iterable<String> ids) async {
    final body = await _lookup.musicBrainzBody(Uri.parse(
        'https://musicbrainz.org/ws/2/url?${ids.map((i) => 'resource=${Uri.encodeQueryComponent('$_page$i')}').join('&')}'
        '&inc=artist-rels&fmt=json'));
    return body == null ? const {} : parseLinks(body);
  }

  @visibleForTesting
  static Map<String, String> parseLinks(String body) {
    final o = jsonDecode(body) as Map;
    final out = <String, String>{};
    // One link is answered on its own, several in a list.
    for (final u in (o['urls'] as List? ?? [o]).whereType<Map>()) {
      final id = '${u['resource'] ?? ''}'.split('/').last;
      final homes = {
        for (final rel in (u['relations'] as List? ?? const []).whereType<Map>())
          ?_real((rel['artist'] as Map?)?['country']),
      };
      if (homes.length == 1) out[id] = homes.single;
    }
    return out;
  }

  // ---- By name ----

  Future<Map<String, String>> _byName(List<String> names) async {
    final out = <String, String>{};
    for (var i = 0; i < names.length; i += 10) {
      final some = names.skip(i).take(10).toList();
      String q(String n) => '"${n.replaceAll(RegExp(r'["\\]'), ' ')}"';
      final body = await _lookup.musicBrainzBody(
          Uri.https('musicbrainz.org', '/ws/2/artist/', {
        'query': some.map((n) => 'artist:${q(n)} OR alias:${q(n)}').join(' OR '),
        'fmt': 'json',
        'limit': '100',
      }));
      if (body != null) out.addAll(parseNames(body, some));
    }
    return out;
  }

  /// Country by artist key, for names whose every bearer is from one.
  @visibleForTesting
  static Map<String, String> parseNames(String body, List<String> names) {
    final homes = <String, Set<String?>>{};
    for (final a in ((jsonDecode(body) as Map)['artists'] as List? ?? const []).whereType<Map>()) {
      final own = [
        '${a['name']}',
        for (final x in (a['aliases'] as List? ?? const []).whereType<Map>()) '${x['name']}',
      ];
      for (final n in names) {
        if (own.any((o) => ArtistLookup.sameName(o, n))) {
          homes.putIfAbsent(artistKey(n), () => {}).add(_real(a['country']));
        }
      }
    }
    return {
      for (final MapEntry(:key, :value) in homes.entries)
        if (value.length == 1 && value.single != null) key: value.single!,
    };
  }
}

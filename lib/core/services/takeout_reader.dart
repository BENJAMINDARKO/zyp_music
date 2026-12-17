import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

/// One song heard on YouTube or YouTube Music, as Google Takeout keeps it.
class TakeoutPlay {
  final String trackId;
  final String title;
  final String artist;

  /// UTC milliseconds.
  final int startedAt;

  /// Played in YouTube Music, rather than a song video in YouTube.
  final bool music;

  const TakeoutPlay({
    required this.trackId,
    required this.title,
    required this.artist,
    required this.startedAt,
    required this.music,
  });
}

/// What a Takeout file holds, sorted out before anything is written.
class TakeoutScan {
  /// Played in YouTube Music, oldest first.
  final List<TakeoutPlay> music;

  /// Song videos (a "- Topic" channel) played in YouTube, oldest first.
  final List<TakeoutPlay> youtubeSongs;

  /// Left out: followed by another song within [TakeoutReader.skipGap].
  final int skips;

  /// Left out: removed from YouTube, so no title or artist is known.
  final int unavailable;

  /// Left out: other YouTube videos, posts and ads.
  final int other;

  const TakeoutScan({
    required this.music,
    required this.youtubeSongs,
    required this.skips,
    required this.unavailable,
    required this.other,
  });

  List<TakeoutPlay> plays({required bool withYoutube}) =>
      withYoutube ? [...music, ...youtubeSongs] : music;
}

/// Why a file could not be read.
class TakeoutFormatException implements Exception {
  final String message;
  const TakeoutFormatException(this.message);
  @override
  String toString() => message;
}

/// Reads a Google Takeout export of YouTube history: the zip as it comes,
/// or the watch history JSON on its own. Pure, so it can run off the main
/// isolate.
abstract final class TakeoutReader {
  /// A song left this soon for the next was skipped, not heard.
  static const skipGap = Duration(seconds: 30);

  static const htmlHelp =
      'This is the HTML version of your history. On takeout.google.com, '
      'under YouTube and YouTube Music, choose "Multiple formats" and set '
      'history to JSON, then export again.';

  static const notHistory = "This file doesn't hold a YouTube watch history. "
      'Pick the zip from Google Takeout, or watch-history.json inside it.';

  /// For [compute]: `(bytes, dropSkips)`.
  static TakeoutScan readMessage((Uint8List, bool) m) =>
      read(m.$1, dropSkips: m.$2);

  static TakeoutScan read(Uint8List bytes, {bool dropSkips = true}) {
    final List<Object?> entries;
    if (_isZip(bytes)) {
      entries = _fromZip(bytes);
    } else {
      final text = _text(bytes);
      if (_looksHtml(text)) throw const TakeoutFormatException(htmlHelp);
      final list = _history(text);
      if (list == null) throw const TakeoutFormatException(notHistory);
      entries = list;
    }
    return scan(entries, dropSkips: dropSkips);
  }

  static bool _isZip(Uint8List b) =>
      b.length > 4 && b[0] == 0x50 && b[1] == 0x4B && b[2] == 0x03 && b[3] == 0x04;

  static String _text(Uint8List b) => utf8.decode(b, allowMalformed: true);

  static bool _looksHtml(String text) {
    final head = text.trimLeft();
    final start = head.substring(0, head.length < 200 ? head.length : 200)
        .toLowerCase();
    return start.startsWith('<!doctype html') || start.startsWith('<html');
  }

  /// The watch history in [text], found by its shape, not its name: names
  /// change with the account's language.
  static List<Object?>? _history(String text) {
    final head = text.trimLeft();
    if (!head.startsWith('[')) return null;
    final Object? v;
    try {
      v = jsonDecode(head);
    } on FormatException {
      return null;
    }
    if (v is! List) return null;
    final linked = v.take(50).where(
        (e) => e is Map && e['time'] is String && e['titleUrl'] is String);
    return linked.isEmpty ? null : v;
  }

  static List<Object?> _fromZip(Uint8List bytes) {
    final Archive zip;
    try {
      zip = ZipDecoder().decodeBytes(bytes);
    } catch (_) {
      throw const TakeoutFormatException(notHistory);
    }
    var sawHtml = false;
    // The biggest file is the watch history; searches are smaller.
    final files = zip.files.where((f) => f.isFile).toList()
      ..sort((a, b) => b.size.compareTo(a.size));
    for (final f in files) {
      final name = f.name.toLowerCase();
      if (name.endsWith('.html')) {
        sawHtml = true;
        continue;
      }
      if (!name.endsWith('.json')) continue;
      final list = _history(_text(f.content));
      // Search history also has time and titleUrl; its links go to search.
      if (list != null && _watched(list)) return list;
    }
    throw TakeoutFormatException(sawHtml ? htmlHelp : notHistory);
  }

  static bool _watched(List<Object?> list) => list.take(200).any((e) =>
      e is Map && _videoId(e['titleUrl']) != null);

  static String? _videoId(Object? url) {
    if (url is! String) return null;
    final u = Uri.tryParse(url);
    if (u == null || !u.path.endsWith('/watch')) return null;
    final v = u.queryParameters['v'];
    return v == null || v.isEmpty ? null : v;
  }

  static bool _isMusic(Map e) {
    if (e['header'] == 'YouTube Music') return true;
    final u = Uri.tryParse(e['titleUrl'] as String? ?? '');
    return u?.host == 'music.youtube.com';
  }

  static String? _channel(Map e) {
    final s = e['subtitles'];
    if (s is! List || s.isEmpty || s.first is! Map) return null;
    final n = (s.first as Map)['name'];
    return n is String && n.trim().isNotEmpty ? n.trim() : null;
  }

  static const _topic = ' - Topic';

  /// Sorts [entries] into songs to add and what to leave out.
  static TakeoutScan scan(List<Object?> entries, {bool dropSkips = true}) {
    final kept = <({Map e, String id, int at, bool music, String artist})>[];
    var unavailable = 0, other = 0;
    for (final e in entries) {
      if (e is! Map) continue;
      final id = _videoId(e['titleUrl']);
      final time = e['time'];
      final at = time is String ? DateTime.tryParse(time) : null;
      // Ads carry details; posts, searches and lost videos have no song id.
      if (id == null || at == null || e['details'] != null) {
        other++;
        continue;
      }
      final music = _isMusic(e);
      final channel = _channel(e);
      if (!music && (channel == null || !channel.endsWith(_topic))) {
        other++;
        continue;
      }
      if (channel == null) {
        unavailable++;
        continue;
      }
      final artist = channel.endsWith(_topic)
          ? channel.substring(0, channel.length - _topic.length).trim()
          : channel;
      kept.add((
        e: e,
        id: id,
        at: at.toUtc().millisecondsSinceEpoch,
        music: music,
        artist: artist,
      ));
    }
    kept.sort((a, b) => a.at.compareTo(b.at));

    final strip = _wording(entries);
    final music = <TakeoutPlay>[], youtube = <TakeoutPlay>[];
    final seen = <String>{};
    var skips = 0;
    final gap = skipGap.inMilliseconds;
    for (var i = 0; i < kept.length; i++) {
      final k = kept[i];
      if (!seen.add('${k.id} ${k.at}')) continue;
      if (dropSkips && i + 1 < kept.length && kept[i + 1].at - k.at < gap) {
        skips++;
        continue;
      }
      final play = TakeoutPlay(
        trackId: k.id,
        title: strip(k.e['title'] as String? ?? ''),
        artist: k.artist,
        startedAt: k.at,
        music: k.music,
      );
      (k.music ? music : youtube).add(play);
    }
    return TakeoutScan(
      music: music,
      youtubeSongs: youtube,
      skips: skips,
      unavailable: unavailable,
      other: other,
    );
  }

  /// What Takeout wraps every title in, in the account's language
  /// ("Watched …"). A video since removed has its link for a title, which
  /// shows the wording exactly; failing that, it is the words every watched
  /// title shares at both ends.
  static String Function(String) _wording(List<Object?> entries) {
    final titles = <String>[];
    final around = <String, int>{};
    for (final e in entries) {
      if (e is! Map || _videoId(e['titleUrl']) == null) continue;
      final t = e['title'];
      if (t is! String) continue;
      titles.add(t);
      final url = e['titleUrl'] as String;
      final at = t.indexOf(url);
      if (at >= 0) {
        final key = '${t.substring(0, at)}\u0000${t.substring(at + url.length)}';
        around[key] = (around[key] ?? 0) + 1;
      }
    }
    String pre, post;
    if (around.isNotEmpty) {
      final best = around.entries.reduce((a, b) => b.value > a.value ? b : a).key;
      final parts = best.split('\u0000');
      pre = parts[0];
      post = parts[1];
    } else if (titles.isNotEmpty && titles.every((t) => t.startsWith('Watched '))) {
      pre = 'Watched ';
      post = '';
    } else if (titles.length < 2) {
      pre = post = '';
    } else {
      pre = post = titles.first;
      for (final t in titles.skip(1)) {
        var i = 0;
        while (i < pre.length && i < t.length && pre[i] == t[i]) {
          i++;
        }
        pre = pre.substring(0, i);
        var j = 0;
        while (j < post.length &&
            j < t.length &&
            post[post.length - 1 - j] == t[t.length - 1 - j]) {
          j++;
        }
        post = post.substring(post.length - j);
        if (pre.isEmpty && post.isEmpty) break;
      }
      // Only whole words: two songs may start alike.
      final p = pre.lastIndexOf(RegExp(r'\s'));
      pre = p < 0 ? '' : pre.substring(0, p + 1);
      final q = post.indexOf(RegExp(r'\s'));
      post = q < 0 ? '' : post.substring(q);
    }
    return (t) {
      var s = t;
      if (pre.isNotEmpty && s.startsWith(pre)) s = s.substring(pre.length);
      if (post.isNotEmpty && s.endsWith(post)) {
        s = s.substring(0, s.length - post.length);
      }
      s = s.trim();
      return s.isEmpty ? t.trim() : s;
    };
  }
}

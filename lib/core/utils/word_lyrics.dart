import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;

import 'lyrics_match.dart';

String lrcTime(int ms, [String open = '[', String close = ']']) {
  if (ms < 0) ms = 0;
  String two(int n) => n.toString().padLeft(2, '0');
  return '$open${two(ms ~/ 60000)}:${two(ms ~/ 1000 % 60)}.${two(ms % 1000 ~/ 10)}$close';
}

int? _ttmlTime(String? s) {
  if (s == null) return null;
  var seconds = 0.0;
  for (final part in s.replaceAll('s', '').split(':')) {
    final n = double.tryParse(part);
    if (n == null) return null;
    seconds = seconds * 60 + n;
  }
  return (seconds * 1000).round();
}

/// TTML lyrics as LRC with word times, singers and background vocals, and the
/// song's length in them. Null when they hold no timed lines.
({String lrc, Duration? length})? ttmlToLrc(String ttml) {
  final body = RegExp(r'<body([^>]*)>(.*)</body>', dotAll: true).firstMatch(ttml);
  if (body == null) return null;
  final out = StringBuffer();
  for (final p in html.parseFragment(body[2]!).querySelectorAll('p')) {
    final start = _ttmlTime(p.attributes['begin']);
    if (start == null) continue;
    final singer = p.attributes['ttm:agent'];
    final lead = _words(p, background: false);
    if (lead.text.isNotEmpty) {
      out.writeln('${lrcTime(start)}${singer == null ? '' : '$singer: '}${lead.text}');
    } else if (p.querySelector('span') == null && p.text.trim().isNotEmpty) {
      out.writeln('${lrcTime(start)}${singer == null ? '' : '$singer: '}${p.text.trim()}');
    }
    for (final bg in p.querySelectorAll('span')) {
      if (bg.attributes['ttm:role'] != 'x-bg') continue;
      final w = _words(bg, background: true);
      if (w.text.isNotEmpty) {
        out.writeln('${lrcTime(w.start ?? start)}[bg: ${w.text}]');
      }
    }
  }
  final lrc = out.toString();
  if (!isSyncedLyrics(lrc)) return null;
  final ms = _ttmlTime(RegExp(r'dur="([^"]+)"').firstMatch(body[1]!)?[1]);
  return (lrc: lrc, length: ms == null ? null : Duration(milliseconds: ms));
}

({String text, int? start}) _words(Element line, {required bool background}) {
  final out = StringBuffer();
  int? first, end;
  for (final node in line.nodes) {
    if (node is Text) {
      if (out.isNotEmpty && node.text.startsWith(RegExp(r'\s'))) out.write(' ');
      continue;
    }
    if (node is! Element || node.attributes['ttm:role'] != null) continue;
    final start = _ttmlTime(node.attributes['begin']);
    if (start == null) continue;
    first ??= start;
    end = _ttmlTime(node.attributes['end']);
    out.write('${lrcTime(start, '<', '>')}${node.text}');
  }
  final text = out.toString().trimRight();
  return (
    text: text.isEmpty || end == null ? text : '$text${lrcTime(end, '<', '>')}',
    start: first,
  );
}

final _fileLine = RegExp(
    r'^- text: [^\n]*\n  start_ms: (\d+)\n(?:  end_ms: (\d+)\n)?  words:\n((?:  (?:- | {2})[^\n]*\n?)+)',
    multiLine: true);
final _fileWord = RegExp(r'- text: ([^\n]*)\n\s+start_ms: (\d+)');

/// [synced] with LrcLib's word times put in. A line keeps them only where they
/// start when the line does. Null when fewer than 7 lines in 10 do: the word
/// times then belong to something else.
String? withWordTimes(String synced, String lyricsfile) {
  final timed = <({int start, int? end, List<({int start, String text})> words})>[
    for (final m in _fileLine.allMatches(lyricsfile))
      (
        start: int.parse(m[1]!),
        end: int.tryParse(m[2] ?? ''),
        words: [
          for (final w in _fileWord.allMatches(m[3]!))
            (start: int.parse(w[2]!), text: _yamlText(w[1]!)),
        ],
      ),
  ];
  final tag = RegExp(r'^\[(\d{2}):(\d{2})\.(\d{2,3})\]\s*(.*)$');
  var sung = 0, fitted = 0;
  final out = <String>[];
  for (final line in synced.split('\n')) {
    final m = tag.firstMatch(line.trim());
    if (m == null || m[4]!.isEmpty) {
      out.add(line);
      continue;
    }
    sung++;
    final at = int.parse(m[1]!) * 60000 +
        int.parse(m[2]!) * 1000 +
        int.parse(m[3]!.padRight(3, '0'));
    final fit = timed
        .where((t) =>
            (t.start - at).abs() <= 700 &&
            t.words.isNotEmpty &&
            lyricWords(t.words.map((w) => w.text).join()).join() ==
                lyricWords(m[4]!).join())
        .firstOrNull;
    if (fit == null) {
      out.add(line);
      continue;
    }
    fitted++;
    final end = fit.end;
    out.add('${line.trim().substring(0, line.trim().indexOf(']') + 1)}'
        '${fit.words.map((w) => '${lrcTime(w.start, '<', '>')}${w.text}').join()}'
        '${end == null ? '' : lrcTime(end, '<', '>')}');
  }
  return sung > 0 && fitted >= sung * 0.7 ? out.join('\n') : null;
}

String _yamlText(String s) {
  if (s.length > 1 && s.startsWith("'") && s.endsWith("'")) {
    return s.substring(1, s.length - 1).replaceAll("''", "'");
  }
  if (s.length > 1 && s.startsWith('"') && s.endsWith('"')) {
    return s.substring(1, s.length - 1).replaceAll(r'\"', '"').replaceAll(r'\\', r'\');
  }
  return s;
}

final _tags = RegExp(r'\[(?:\d{2}:[\d.]+|re:[^\]]*)\]|<\d{2}:[\d.]+>|\[bg:|(?:^|(?<=\]))v\d+:',
    multiLine: true);

/// The words of [lyrics] alone, for comparing two copies.
List<String> lyricWords(String lyrics) => lyrics
    .replaceAll(_tags, ' ')
    .toLowerCase()
    .replaceAll(RegExp("['’‘]"), '')
    .split(RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true))
    .where((w) => w.isNotEmpty)
    .toList();

/// Whether [a] and [b] are the words of one song.
bool sameWords(String a, String b) {
  final x = lyricWords(a).toSet(), y = lyricWords(b).toSet();
  if (x.isEmpty || y.isEmpty) return false;
  final smaller = x.length < y.length ? x.length : y.length;
  return x.intersection(y).length >= smaller * 0.6;
}

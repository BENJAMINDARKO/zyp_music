import '../../domain/entities/lyric_line.dart';
import 'lyrics_match.dart';

final _lineTag = RegExp(r'^\s*\[(\d{2}):(\d{2})\.(\d{2,3})\](.*)$');
final _wordTag = RegExp(r'<(\d{2}):(\d{2})\.(\d{2,3})>([^<]*)');
final _singerTag = RegExp(r'^(v\d+|[MFD]):\s*');
final _bgTag = RegExp(r'^\[bg:\s*(.*)\]\s*$');

Duration _time(Match m) => Duration(
      minutes: int.parse(m[1]!),
      seconds: int.parse(m[2]!),
      milliseconds: int.parse(m[3]!.padRight(3, '0')),
    );

/// The lines of [text]. Synced lyrics may carry word times
/// (`<00:18.03>Jump `), a singer (`v1:`) and background vocals (`[bg: ...]`).
/// A line without word times has them worked out from its length.
List<LyricLine> parseLyrics(String text) {
  if (!isSyncedLyrics(text)) {
    return [
      for (final l in text.split('\n'))
        if (l.trim().isNotEmpty) LyricLine(time: Duration.zero, words: l.trim()),
    ];
  }
  final raw = <({Duration time, String body, String? singer, bool background})>[];
  for (final l in text.split('\n')) {
    final m = _lineTag.firstMatch(l);
    if (m == null) continue;
    var body = m[4]!.trim();
    final bg = _bgTag.firstMatch(body);
    if (bg != null) body = bg[1]!;
    final who = _singerTag.firstMatch(body);
    if (who != null) body = body.substring(who.end);
    final bare = body.replaceAll(RegExp(r'<[\d:.]+>'), '').trim();
    raw.add((
      time: _time(m),
      body: body,
      singer: who?[1],
      background: bg != null || RegExp(r'^\([^()]*\)$').hasMatch(bare),
    ));
  }
  raw.sort((a, b) => a.time.compareTo(b.time));

  final out = <LyricLine>[];
  for (final (i, r) in raw.indexed) {
    final next = i + 1 < raw.length ? raw[i + 1].time : null;
    final words = _timed(r.body) ?? estimateWords(r.body, r.time, next);
    final echo = r.background ? 0 : _echoAt(words);
    LyricLine line(Duration time, List<LyricWord> timed, bool background) =>
        LyricLine(
          time: time,
          words: timed.map((w) => w.text).join().trim(),
          timed: timed,
          singer: r.singer,
          background: background,
        );
    if (echo == 0) {
      out.add(line(r.time, words, r.background));
    } else {
      out.add(line(r.time, words.sublist(0, echo), false));
      out.add(line(words[echo].start, words.sublist(echo), true));
    }
  }
  return out;
}

/// Where the background vocals in brackets at the end of a line start, or 0.
int _echoAt(List<LyricWord> words) {
  for (var i = words.length - 1; i > 0; i--) {
    if (!words[i].text.startsWith('(')) continue;
    final tail = words.sublist(i).map((w) => w.text).join().trim();
    return RegExp(r'^\([^()]*\)$').hasMatch(tail) ? i : 0;
  }
  return 0;
}

List<LyricWord>? _timed(String body) {
  final tags = _wordTag.allMatches(body).toList();
  if (tags.isEmpty) return null;
  final out = <LyricWord>[];
  for (final (i, m) in tags.indexed) {
    if (m[4]!.trim().isEmpty) continue; // only marks where the last one ends
    final start = _time(m);
    final end = i + 1 < tags.length
        ? _time(tags[i + 1])
        : start + const Duration(milliseconds: 400);
    out.add(LyricWord(start, end < start ? start : end,
        out.isEmpty ? m[4]!.trimLeft() : m[4]!));
  }
  return out.isEmpty ? null : out;
}

/// Word times for a line that only has its own: shared out by word length,
/// at singing speed at the slowest, and done before the [next] line.
List<LyricWord> estimateWords(String line, Duration start, Duration? next) {
  final words = RegExp(r'\S+\s*').allMatches(line).map((m) => m[0]!).toList();
  if (words.isEmpty) return const [];
  final weights = [for (final w in words) w.trim().length + 2];
  final total = weights.reduce((a, b) => a + b);
  var ms = total * 75;
  if (next != null) {
    final gap = (next - start).inMilliseconds;
    if (gap < ms) ms = gap < 0 ? 0 : gap;
  }
  var done = 0;
  return [
    for (final (i, w) in words.indexed)
      LyricWord(
        start + Duration(milliseconds: ms * done ~/ total),
        start + Duration(milliseconds: ms * (done += weights[i]) ~/ total),
        w,
      ),
  ];
}

enum LyricSide { left, center, right }

/// Which side each singer's lines go on: the first on the left, the second on
/// the right, and so on in turn. Lines sung together (v1000, D) go in the
/// middle; background vocals and voices outside the credits (v2000) go left.
Map<String, LyricSide> singerSides(List<LyricLine> lines) {
  final sides = <String, LyricSide>{};
  var leads = 0;
  for (final l in lines) {
    final s = l.singer;
    if (s == null || l.background || sides.containsKey(s)) continue;
    sides[s] = switch (s) {
      'v1000' || 'D' => LyricSide.center,
      'v2000' => LyricSide.left,
      _ => leads++ % 2 == 0 ? LyricSide.left : LyricSide.right,
    };
  }
  // One singer alone has nobody to face.
  if (leads < 2) return {for (final s in sides.keys) s: LyricSide.left};
  return sides;
}

import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/core/utils/lyrics_parser.dart';

void main() {
  test('reads word times, singers and background vocals', () {
    final l = parseLyrics('[re:zyp]\n'
        '[00:18.03]v1: <00:18.03>Jump <00:18.20>in<00:18.45>\n'
        '[00:18.54][bg: <00:18.54>(Hah, <00:19.07>hah)<00:19.34>]\n'
        '[00:20.65]v2: <00:20.65>Smoking<00:21.00>\n');
    expect(l.map((x) => x.words), ['Jump in', '(Hah, hah)', 'Smoking']);
    expect(l.map((x) => x.singer), ['v1', null, 'v2']);
    expect(l.map((x) => x.background), [false, true, false]);
    expect(l.first.timed.last.start, const Duration(milliseconds: 18200));
    expect(l.first.end, const Duration(milliseconds: 18450));
  });

  test('a line with only its own time fills before the next one', () {
    final l = parseLyrics('[00:01.00]Hello from the other side\n[00:02.00](side)\n');
    expect(l.first.timed, hasLength(5));
    expect(l.first.timed.first.start, const Duration(seconds: 1));
    expect(l.first.end, const Duration(seconds: 2));
    expect(l.first.words, 'Hello from the other side');
    expect(l.last.background, isTrue);
  });

  test('a long gap does not stretch the words', () {
    final l = parseLyrics('[00:01.00]Hello\n[01:00.00]Again\n');
    expect(l.first.end, lessThan(const Duration(seconds: 3)));
  });

  test('plain lyrics have no times', () {
    final l = parseLyrics('one\n\ntwo');
    expect(l.map((x) => x.words), ['one', 'two']);
    expect(l.first.timed, isEmpty);
  });

  test('brackets at the end of a line become background vocals', () {
    final l = parseLyrics(
        '[00:01.00]Why you do me so? (What I do?)\n[00:09.00](Oh) my (oh) love\n');
    expect(l.map((x) => x.words),
        ['Why you do me so?', '(What I do?)', '(Oh) my (oh) love']);
    expect(l.map((x) => x.background), [false, true, false]);
    expect(l[1].time, greaterThan(l[0].time));
  });

  test('two singers face each other; one alone stays left', () {
    final duet = parseLyrics('[00:01.00]v1: a\n[00:02.00]v2: b\n'
        '[00:03.00]v1000: c\n[00:04.00]v2000: d\n');
    expect(singerSides(duet), {
      'v1': LyricSide.left,
      'v2': LyricSide.right,
      'v1000': LyricSide.center,
      'v2000': LyricSide.left,
    });
    expect(singerSides(parseLyrics('[00:01.00]v2: a\n[00:02.00]v1000: b\n')),
        {'v2': LyricSide.left, 'v1000': LyricSide.left});
  });
}

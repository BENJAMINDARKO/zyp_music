import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/core/services/listening_story.dart';
import 'package:zyp_music/core/services/listening_summary.dart';
import 'package:zyp_music/core/services/story_script.dart';
import 'package:zyp_music/core/services/story_wire.dart';
import 'package:zyp_music/ui/motion/thread_film.dart';
import 'package:zyp_music/ui/motion/thread_look.dart';

StoryScript _script(StoryStyle style, int n) {
  const artists = ['Band A', 'Band B', 'Band C', 'Band D'];
  const genres = ['Highlife', 'Amapiano', 'Gospel', null];
  return StoryScript(
    'Made-up period',
    [
      for (final (i, key) in const [
        'Song number 1',
        'Band B',
        '12 pm',
        '21 of 38',
        'Conscious Hip-Hop',
        'A Very Long Song Title That Goes On',
      ].indexed)
        StoryBeat(
          name: ['First song', 'On repeat', 'Your hour', 'Kept', 'Top genre', 'Where next'][i],
          lead: 'Lead words for slide $i',
          key: key,
          tail: 'A longer tail sentence that wraps onto a second line.',
          figure: i == 1
              ? const PetalsFigure(3, StorySong(id: 'cover', title: 'Song', artist: 'Band B'))
              : null,
          notes: i == 1 ? const ['Next in line', 'One, 3', 'Two, 2'] : const [],
        ),
    ],
    const StoryBeat(name: 'End', lead: 'That was it', key: 'The Ending', tail: '9 songs.'),
    style: style,
    tempo: 112,
    days: [
      for (var i = 0; i < n; i++)
        StoryDay(n == 7 ? ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][i] : '${i + 1}',
            i % 5 == 3 ? 0 : (i * 7) % 13 + 1,
            song: StorySong(
                id: 'song$i', title: 'Song number $i (Official Video)', artist: artists[i % 4]),
            genre: genres[i % 4],
            genres: [
              for (var k = 0; k < 3; k++)
                if ((i + k) % 4 != 3) ['Highlife', 'Amapiano', 'Gospel'][(i + k) % 3],
            ],
            artist: artists[(i ~/ 2) % 4],
            bpm: 90.0 + i),
    ],
    artists: [for (final (i, a) in artists.indexed) (label: a, plays: 90 - i * 10)],
    genres: const [
      (label: 'Highlife', plays: 80),
      (label: 'Amapiano', plays: 60),
      (label: 'Gospel', plays: 30),
    ],
    persona: 'Night Owl',
  );
}

void main() {
  test('weeks, months and years take turns between their three looks', () {
    final weeks = {
      for (var i = 0; i < 3; i++)
        StoryStyle.of(RecapPeriod.week, DateTime(2026, 12, 7 + 7 * i)),
    };
    expect(weeks, StoryStyle.weekly.toSet());
    final months = {
      for (var m = 1; m <= 3; m++) StoryStyle.of(RecapPeriod.month, DateTime(2026, m)),
    };
    expect(months, StoryStyle.monthly.toSet());
    expect([for (var y = 2026; y < 2029; y++) StoryStyle.of(RecapPeriod.year, DateTime(y))],
        [StoryStyle.thread, StoryStyle.spotlight, StoryStyle.neon]);
  });

  test('every look keeps its words and thread readable', () {
    double contrast(Color a, Color b) {
      final x = a.computeLuminance() + 0.05, y = b.computeLuminance() + 0.05;
      return x > y ? x / y : y / x;
    }

    for (final style in StoryStyle.values) {
      final look = ThreadLook.of(style);
      for (final room in [...look.rooms, look.night]) {
        // The lightest any pattern makes the wall behind the words.
        final wall = Color.lerp(room, Colors.white, 0.09)!;
        expect(contrast(const Color(0xFFFFF6E3), wall), greaterThan(4.5), reason: '$style $room');
        expect(contrast(look.thread, wall), greaterThan(3), reason: '$style $room');
      }
    }
  });

  test('the style and days survive the trip to the video engine', () {
    final s = StoryWire.unpack(StoryWire.pack(_script(StoryStyle.filmStrip, 31)));
    expect(s.style, StoryStyle.filmStrip);
    expect(s.days, hasLength(31));
    expect(s.days[2].song?.artist, 'Band C');
    expect(s.tempo, 112);
    expect(s.persona, 'Night Owl');
    expect(s.genres.first.label, 'Highlife');
    expect(s.days[4].artist, 'Band C');
  });

  test('the last sheet reads left to right and leaves no hole', () {
    for (var n = 1; n <= 16; n++) {
      final film = ThreadFilm(
          script: StoryScript('x', [
            for (var i = 0; i < n; i++)
              StoryBeat(name: '$i', lead: 'a', key: 'b', tail: 'c'),
          ], const StoryBeat(name: 'e', lead: 'a', key: 'b', tail: 'c')),
          size: const Size(1080, 2340), top: 200, bottom: 160);
      final at = film.places;
      expect(at, hasLength(n));
      for (var i = 1; i < n; i++) {
        final sameRow = (at[i].top - at[i - 1].top).abs() < 0.01;
        expect(sameRow ? at[i].left > at[i - 1].left : at[i].top > at[i - 1].top, isTrue);
      }
      final block = at.reduce((a, b) => a.expandToInclude(b));
      final filled = at.fold<double>(0, (sum, r) => sum + r.width * r.height);
      expect(filled, closeTo(block.width * block.height, 1), reason: '$n slides');
    }
  });

  test('slides tapped past are drawn on the last sheet', () {
    final c = StoryClock(5);
    for (var i = 0; i < 5; i++) {
      c.next();
      c.advance(0.1);
    }
    for (var f = 0; f < 600; f++) {
      c.advance(1 / 60);
    }
    expect(c.atEnd, isTrue);
    for (var i = 0; i < 5; i++) {
      expect(c.shownFor(i), greaterThan(5), reason: 'slide $i');
    }
  });

  testWidgets('every look draws every slide, moving or still', (t) async {
    final out = Platform.environment['STORY_PNG_DIR'];
    // Pictures to look at need real letters, not the test font's blocks.
    final font = Platform.environment['STORY_FONT'];
    if (out != null && font != null) {
      await t.runAsync(() async {
        final loader = FontLoader('StoryLook');
        for (final f in font.split(',')) {
          loader.addFont(File(f).readAsBytes().then((b) => ByteData.sublistView(b)));
        }
        await loader.load();
      });
      ThreadFilm.fontFamily = 'StoryLook';
    }
    // A stand-in cover for the slide that has one.
    final cover = await t.runAsync(() {
      final rec = ui.PictureRecorder();
      Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 64, 64),
          Paint()..shader = ui.Gradient.linear(Offset.zero, const Offset(64, 64), const [Color(0xFF8E44AD), Color(0xFFF39C12)]));
      return rec.endRecording().toImage(64, 64);
    });
    for (final style in StoryStyle.values) {
      final n = StoryStyle.weekly.contains(style)
          ? 7
          : StoryStyle.yearly.contains(style)
              ? 12
              : 31;
      final script = _script(style, n);
      for (final size in const [Size(1080, 2340), Size(1080, 1920)]) {
        final film = ThreadFilm(
            script: script, size: size, top: 200, bottom: 160, seed: 5, covers: {'cover': cover!});
        final clock = StoryClock(script.beats.length);
        var shotMove = false;
        // Through the whole film, a frame every half second.
        for (var f = 0; f < 200; f++) {
          clock.advance(0.5);
          final mid = clock.moving && (clock.camera % 1 - 0.5).abs() < 0.2 && !shotMove;
          if (mid) shotMove = true;
          if (out != null && size.height == 2340 && (mid || const {2, 30, 199}.contains(f))) {
            await t.runAsync(() async {
              final img = await film.render(clock);
              final png = await img.toByteData(format: ui.ImageByteFormat.png);
              await File('$out/${style.name}_${mid ? 'move' : 'f$f'}.png').writeAsBytes(png!.buffer.asUint8List());
              img.dispose();
            });
            continue;
          }
          final rec = ui.PictureRecorder();
          film.paint(Canvas(rec), clock);
          rec.endRecording().dispose();
        }
        expect(clock.atEnd, isTrue);
        if (out != null && size.height == 1920) {
          await t.runAsync(() async {
            final file = ThreadFilm.forFile(
                script: script, size: size, covers: const {}, seed: 5);
            final img = await file.render(StoryClock.still(script.beats.length, script.beats.length));
            final png = await img.toByteData(format: ui.ImageByteFormat.png);
            await File('$out/${style.name}_file.png').writeAsBytes(png!.buffer.asUint8List());
            img.dispose();
          });
        }
        if (out != null && size.height == 2340) {
          await t.runAsync(() async {
            for (final at in [1, 4, script.beats.length]) {
              final img = await film.render(StoryClock.still(script.beats.length, at));
              final png = await img.toByteData(format: ui.ImageByteFormat.png);
              await File('$out/${style.name}_$at.png')
                  .writeAsBytes(png!.buffer.asUint8List());
              img.dispose();
            }
          });
        }
      }
    }
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/ui/widgets/synced_lyrics_widget.dart';

void main() {
  const duet = '[00:06.00]v1: <00:06.00>Left <00:06.50>side<00:07.00>\n'
      '[00:07.00][bg: <00:07.00>(ooh)<00:07.50>]\n'
      '[00:08.00]v2: <00:08.00>Right <00:08.50>side<00:09.00>\n'
      '[00:20.00]v1: <00:20.00>Again<00:21.00>\n';

  Future<void> show(WidgetTester tester, int ms,
      {String lyrics = duet,
      bool karaoke = false,
      bool playing = false,
      Size size = const Size(360, 480)}) async {
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: SizedBox.fromSize(
          size: size,
          child: SyncedLyricsWidget(
            lyricsText: lyrics,
            position: Duration(milliseconds: ms),
            karaokeMode: karaoke,
            playing: playing,
          ),
        ),
      ),
    ));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  testWidgets('two singers face each other, background vocals on the left',
      (tester) async {
    await show(tester, 0);
    final box = tester.getRect(find.byType(SyncedLyricsWidget));
    expect(tester.getRect(find.text('Left side')).left, lessThan(box.left + 30));
    expect(tester.getRect(find.text('(ooh)')).left, lessThan(box.left + 30));
    expect(tester.getRect(find.text('Right side')).right,
        greaterThan(box.right - 30));
  });

  testWidgets('karaoke works before the first line, in gaps and at the end',
      (tester) async {
    for (final ms in [0, 6200, 8200, 12000, 20500, 60000]) {
      await show(tester, ms, karaoke: true);
      expect(tester.takeException(), isNull, reason: '$ms');
    }
    await show(tester, 0, karaoke: true);
    expect(find.text('Left side'), findsOneWidget);
    await show(tester, 8200, karaoke: true);
    expect(find.text('Left side'), findsOneWidget);
    expect(find.text('Again'), findsOneWidget);
  });

  testWidgets('a very long karaoke line fits a small window', (tester) async {
    final long = List.filled(30, 'everything').join(' ');
    await show(tester, 1500,
        lyrics: '[00:01.00]$long\n[00:09.00]$long',
        karaoke: true,
        size: const Size(300, 220));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the song moves on between position updates', (tester) async {
    await show(tester, 7800, playing: true, karaoke: true);
    expect(find.text('(ooh)'), findsNothing); // the second singer's turn
  });

  testWidgets('a new song starts from its first line', (tester) async {
    final many = [
      for (var i = 10; i < 60; i++) '[00:$i.00]Line $i',
    ].join('\n');
    await show(tester, 50500, lyrics: many);
    expect(find.text('Line 50'), findsOneWidget);
    await show(tester, 0, lyrics: many.replaceAll('Line', 'New'));
    expect(find.text('New 10'), findsOneWidget);
  });

  testWidgets('plain lyrics are shown whole', (tester) async {
    await show(tester, 0, lyrics: 'one\ntwo');
    expect(find.textContaining('two'), findsOneWidget);
  });

  // A DJ mix plays songs a little faster or slower than usual.
  for (final (told, name) in [(1.08, 'follows'), (1.0, 'recovers when told the wrong speed for')]) {
    testWidgets('$name a song sped up or slowed down', (tester) async {
      for (final real in [1.08, 0.92]) {
        // One line every 100 ms: the lit line says where the clock is.
        final lines = [
          for (var i = 0; i < 400; i++)
            '[00:${(i ~/ 10).toString().padLeft(2, '0')}.${i % 10}0]L$i',
        ].join('\n');
        final position = ValueNotifier(Duration.zero);
        await tester.pumpWidget(MaterialApp(
          home: ValueListenableBuilder(
            valueListenable: position,
            builder: (_, pos, __) => SyncedLyricsWidget(
              key: ValueKey(real),
              lyricsText: lines,
              position: pos,
              playing: true,
              karaokeMode: true,
              speed: told == 1.0 ? 1.0 : real,
            ),
          ),
        ));
        for (var ms = 0; ms <= 20000; ms += 20) {
          if (ms % 200 == 0) position.value = Duration(milliseconds: (ms * real).round());
          await tester.pump(const Duration(milliseconds: 20));
        }
        final at = (20000 * real / 100).round();
        final near = [
          for (var i = at - 1; i <= at + 1; i++) ...find.text('L$i').evaluate(),
        ];
        expect(near, isNotEmpty, reason: '$real at line $at');
        await tester.pumpWidget(const SizedBox());
      }
    });
  }
}

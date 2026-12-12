import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/ui/widgets/release_notes.dart';

void main() {
  Future<String> shown(WidgetTester tester, String notes) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: SingleChildScrollView(child: ReleaseNotes(notes))),
    ));
    return tester
        .widgetList<RichText>(find.byType(RichText))
        .map((t) => t.text.toPlainText())
        .join('\n');
  }

  testWidgets('signs are drawn, not printed', (tester) async {
    final text = await shown(tester,
        '#### Added\r\n- **About page**: Shows `x` and a [link](https://a.b)\r\n\r\nA 5 * 3 line');
    expect(text, 'Added\n•  \nAbout page: Shows x and a link\nA 5 * 3 line');
  });

  testWidgets('every entry in the changelog reads cleanly', (tester) async {
    final text = await shown(tester, File('CHANGELOG.md').readAsStringSync());
    expect(text, isNot(contains('**')));
    expect(text, isNot(contains('##')));
    expect(text, isNot(contains('`')));
  });

  testWidgets('a heading without signs is still a heading', (tester) async {
    await shown(tester, 'Equalizer\n• Flat: leaves songs alone\n• More');
    final heading = tester.widget<Text>(find.text('Equalizer'));
    expect(heading.style!.fontWeight, FontWeight.w600);
  });
}

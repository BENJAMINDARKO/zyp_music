import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/ui/motion/zyp_mark.dart';
import 'package:zyp_music/ui/widgets/zyp_logo.dart';

void main() {
  tearDown(() => ZypBrand.clock = DateTime.now);

  String assetOf(WidgetTester t) {
    final loader = t.widget<SvgPicture>(find.byType(SvgPicture)).bytesLoader;
    return (loader as SvgAssetLoader).assetName;
  }

  Widget app(Widget child) => MaterialApp(
    home: Center(
      child: Row(mainAxisSize: MainAxisSize.min, children: [child]),
    ),
  );

  test('the Christmas logo shows all through December, every year', () {
    for (final (date, christmas) in [
      (DateTime(2026, 11, 30, 23, 59), false),
      (DateTime(2026, 12, 1), true),
      (DateTime(2026, 12, 24, 18), true),
      (DateTime(2026, 12, 31, 23, 59), true),
      (DateTime(2027, 1, 1), false),
      (DateTime(2030, 12, 1), true),
      (DateTime(2027, 6, 15), false),
    ]) {
      ZypBrand.clock = () => date;
      expect(ZypBrand.isChristmas, christmas, reason: '$date');
    }
  });

  testWidgets('the mark wears the hat in December without taking more room', (
    t,
  ) async {
    ZypBrand.clock = () => DateTime(2026, 11, 20);
    await t.pumpWidget(app(const ZypMark(height: 20)));
    expect(assetOf(t), ZypBrand.mark);
    final usual = t.getSize(find.byType(ZypMark));

    ZypBrand.clock = () => DateTime(2026, 12, 1);
    await t.pumpWidget(app(const ZypMark(height: 20, key: ValueKey('x'))));
    expect(assetOf(t), ZypBrand.christmasMark);
    expect(t.getSize(find.byType(ZypMark)), usual);
  });

  testWidgets('the icon is the Christmas one in December', (t) async {
    ZypBrand.clock = () => DateTime(2026, 12, 10);
    await t.pumpWidget(app(const ZypIcon(size: 88)));
    expect(assetOf(t), ZypBrand.christmasIcon);
    ZypBrand.clock = () => DateTime(2027, 1, 2);
    await t.pumpWidget(app(const ZypIcon(size: 88, key: ValueKey('y'))));
    expect(assetOf(t), ZypBrand.icon);
  });

  test('the mark painted into pictures has the hat only in December', () async {
    Future<int> redPixels(bool christmas) async {
      final rec = ui.PictureRecorder();
      paintZypMark(Canvas(rec), const Offset(0, 60), 40, christmas: christmas);
      final img = await rec.endRecording().toImage(120, 110);
      final data = (await img.toByteData())!;
      var n = 0;
      for (var i = 0; i < data.lengthInBytes; i += 4) {
        final r = data.getUint8(i),
            g = data.getUint8(i + 1),
            b = data.getUint8(i + 2);
        if (r > 180 && g < 90 && b < 90) n++;
      }
      return n;
    }

    expect(await redPixels(false), 0);
    expect(await redPixels(true), greaterThan(20));
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zyp_music/ui/widgets/library/detail_page.dart';
import 'package:zyp_music/ui/widgets/measure_height.dart';

void main() {
  testWidgets('the last row scrolls clear of what covers the page',
      (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const covered = 172.0;
    await tester.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(
          size: Size(360, 780),
          padding: EdgeInsets.only(top: 24, bottom: covered),
        ),
        child: DetailPage(
          title: 'Album',
          header: const DetailHeader(
            imageUrl: null,
            title: 'A long album name that runs over more than one line',
            details: Text('2023'),
            actions: [],
          ),
          slivers: [
            SliverList.builder(
              itemCount: 16,
              itemBuilder: (_, i) => SizedBox(height: 64, child: Text('row $i')),
            ),
          ],
        ),
      ),
    ));
    expect(find.text('Album'), findsNothing);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(find.text('Album'), findsOneWidget, reason: 'title is in the bar');
    final last = tester.getRect(
        find.ancestor(of: find.text('row 15'), matching: find.byType(SizedBox)).first);
    expect(last.bottom, lessThanOrEqualTo(780 - covered));
  });

  testWidgets('height changes are reported', (tester) async {
    final heights = <double>[];
    for (final h in [172.0, 172.0, 96.0]) {
      await tester.pumpWidget(Align(
        child: MeasureHeight(onChange: heights.add, child: SizedBox(height: h)),
      ));
    }
    expect(heights, [172, 96]);
  });
}

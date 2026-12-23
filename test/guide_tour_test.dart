import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zyp_music/ui/widgets/guide_tour.dart';

void main() {
  late List<GlobalKey> keys;
  late BuildContext page;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Guide.forgetLeft();
    keys = List.generate(3, (_) => GlobalKey());
  });

  /// Icons at the top, bottom and right edge; [hidden] ones are left out.
  Future<void> pump(WidgetTester tester,
      {Set<int> hidden = const {}, double textScale = 1}) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Builder(builder: (context) {
        page = context;
        const at = [Alignment.topLeft, Alignment.bottomCenter, Alignment.bottomRight];
        return Scaffold(
          body: Stack(children: [
            for (var i = 0; i < 3; i++)
              if (!hidden.contains(i))
                Align(
                  alignment: at[i],
                  child: SizedBox(key: keys[i], width: 48, height: 48),
                ),
          ]),
        );
      }),
    ));
  }

  Future<void> offer(WidgetTester tester, [String part = 'a']) async {
    Guide.offer(page, part, [
      for (var i = 0; i < 3; i++) GuideStep(keys[i], 'Tool $i', 'What $i does.'),
    ]);
    await tester.pumpAndSettle();
  }

  testWidgets('goes through every step, then never comes back', (tester) async {
    await pump(tester);
    await offer(tester);
    expect(find.text('Tool 0'), findsOneWidget);
    expect(find.text('1 of 3'), findsOneWidget);
    // Below a target at the top, above one at the bottom, and on screen.
    expect(tester.getTopLeft(find.text('Tool 0')).dy, greaterThan(48));
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.text('Next')).dy, lessThan(640 - 48));
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(tester.getBottomRight(find.text('Got it')).dx, lessThan(360));
    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(find.text('Tool 2'), findsNothing);

    Guide.forgetLeft(); // As if the app was started again.
    await offer(tester);
    expect(find.text('Tool 0'), findsNothing);
    await offer(tester, 'b');
    expect(find.text('Tool 0'), findsOneWidget);
  });

  testWidgets('skipping turns off every part', (tester) async {
    await pump(tester);
    await offer(tester);
    await tester.tap(find.text('Skip guide'));
    await tester.pumpAndSettle();
    await offer(tester, 'b');
    expect(find.text('Tool 0'), findsNothing);
  });

  testWidgets('back goes a step back, then leaves it for the next launch',
      (tester) async {
    await pump(tester);
    await offer(tester);
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Tool 0'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Tool 0'), findsNothing);
    await offer(tester);
    expect(find.text('Tool 0'), findsNothing);
    Guide.forgetLeft();
    await offer(tester);
    expect(find.text('Tool 0'), findsOneWidget);
  });

  testWidgets('leaves out what is not on screen', (tester) async {
    await pump(tester, hidden: {0});
    await offer(tester);
    expect(find.text('Tool 1'), findsOneWidget);
    expect(find.text('1 of 2'), findsOneWidget);
  });

  testWidgets('fits with large text', (tester) async {
    await pump(tester, textScale: 2);
    await offer(tester);
    expect(tester.takeException(), isNull);
    expect(tester.getBottomRight(find.text('Next')).dx, lessThan(360));
  });
}

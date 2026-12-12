import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zyp_music/presentation/providers/equalizer_provider.dart';
import 'package:zyp_music/ui/screens/equalizer_screen.dart';
import 'package:zyp_music/ui/widgets/eq_graph.dart';

void main() {
  late EqualizerProvider eq;

  Future<void> open(WidgetTester tester, Size size, {double text = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    eq = EqualizerProvider(activeDevice: () async => 'speaker');
    addTearDown(eq.dispose);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: eq,
      child: MaterialApp(
        theme: ThemeData.dark(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(text)),
          child: child!,
        ),
        home: const EqualizerScreen(),
      ),
    ));
  }

  testWidgets('fits small, large-text and sideways screens', (tester) async {
    await open(tester, const Size(320, 568));
    expect(tester.takeException(), isNull);
    await open(tester, const Size(360, 780), text: 1.5);
    expect(tester.takeException(), isNull);
    await open(tester, const Size(780, 360));
    expect(tester.takeException(), isNull);
  });

  testWidgets('presets, bands and saving work', (tester) async {
    await open(tester, const Size(360, 780));
    await tester.tap(find.text('Flat'));
    await tester.pump();
    expect(eq.activeName, 'Flat');
    expect(find.text('The song as it was made'), findsOneWidget);

    // The last band is on screen and moves with a finger, alone.
    final graph = tester.getRect(find.byType(EqGraph));
    await tester.dragFrom(
        Offset(graph.right - 5, graph.center.dy), const Offset(0, -60));
    await tester.pump();
    expect(eq.settings.bandGains.last, greaterThan(2));
    expect(eq.settings.bandGains.take(15), everyElement(0));
    expect(find.textContaining('16k Hz'), findsOneWidget);

    await tester.tap(find.text('Save as preset'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Mine');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(eq.activeName, 'Mine');

    await tester.tap(find.text('Delete preset'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(eq.savedPresets, isEmpty);
    await tester.tap(find.text('Undo'));
    expect(eq.savedPresets.single.name, 'Mine');
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('nothing animates when a preset is picked', (tester) async {
    await open(tester, const Size(360, 780));
    await tester.tap(find.text('Vocals'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pump(const Duration(seconds: 1));
  });
}

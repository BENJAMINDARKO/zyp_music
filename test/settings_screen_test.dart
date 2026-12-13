import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:zyp_music/presentation/providers/equalizer_provider.dart';
import 'package:zyp_music/presentation/providers/miniplayer_visibility_provider.dart';
import 'package:zyp_music/presentation/providers/settings_provider.dart';
import 'package:zyp_music/core/theme/app_theme.dart';
import 'package:zyp_music/ui/screens/settings_screen.dart';
import 'package:zyp_music/ui/widgets/bottom_player.dart';
import 'package:zyp_music/ui/widgets/custom_audio_seekbar.dart';

void main() {
  late SettingsProvider settings;

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(360, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
        appName: 'ZYP', packageName: 'zyp', version: '9.8.7', buildNumber: '1', buildSignature: '');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        (_) async => null);
    messenger.setMockMethodCallHandler(
        const MethodChannel('flutter.baseflow.com/permissions/methods'),
        (_) async => 0);
    settings = SettingsProvider();
    await settings.load();
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: settings),
        ChangeNotifierProvider(create: (_) => EqualizerProvider()),
        ChangeNotifierProvider.value(value: MiniplayerVisibilityProvider()),
      ],
      child: const MaterialApp(home: SettingsScreen()),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> tab(WidgetTester tester, String name) async {
    await tester.ensureVisible(find.text(name).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text(name).first);
    await tester.pumpAndSettle();
  }

  testWidgets('every tab shows its settings', (tester) async {
    await open(tester);
    const tabs = {
      'Look': ['Colour from artwork', 'Light progress bar', 'Progress bar style'],
      'Home': ['Your region', 'Only artists from my region', 'Artists and genres', 'Songs you like', 'New from your artists', 'Moods and genres'],
      'Playback': ['Audio quality', 'Preferred format', 'Songs to load ahead', 'Keep playing in the background'],
      'Storage': ['Download quality', 'Export folder', 'Albums and playlists', 'Clear loaded songs', 'Erase all app data'],
      'Accounts': ['YouTube account', 'ListenBrainz', 'Scrobble after'],
      'About': ['Version 9.8.7', 'Check for updates', 'Share app logs'],
    };
    for (final MapEntry(key: name, value: rows) in tabs.entries) {
      await tab(tester, name);
      for (final row in rows) {
        expect(find.text(row), findsWidgets, reason: '$name: $row');
      }
      expect(tester.takeException(), isNull, reason: name);
    }
  });

  testWidgets('a picked option is saved and shown', (tester) async {
    await open(tester);
    await tab(tester, 'Storage');
    await tester.tap(find.text('Same as playback'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Low (about 48 kbps)'));
    await tester.pumpAndSettle();
    expect(settings.downloadQuality, 'yt48');
    expect(find.text('Low'), findsOneWidget);

    await tester.tap(find.text('Separate files'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('One ZIP file'));
    await tester.pumpAndSettle();
    expect(settings.exportAsZip, isTrue);
  });

  testWidgets('erasing everything asks first', (tester) async {
    var erased = false;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('com.benjamindarko.monochrome/system'), (c) async {
      erased = erased || c.method == 'clearAppData';
      return null;
    });
    await open(tester);
    await tab(tester, 'Storage');
    await tester.tap(find.byTooltip('Erase all app data'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(erased, isFalse);
  });

  testWidgets('the light progress bar is light in every style', (tester) async {
    for (final style in SeekbarStyle.values) {
      await tester.pumpWidget(MaterialApp(
        home: Center(
          child: CustomAudioSeekbar(
            value: 0.5,
            style: style,
            activeColor: ZypColors.accent,
            invertColor: true,
            onChanged: (_) {},
          ),
        ),
      ));
      final paint = tester.widgetList<CustomPaint>(find.byType(CustomPaint)).map(
          (p) => p.painter).whereType<CustomPainter>().last;
      final log = _ColorLog();
      paint.paint(log, const Size(200, 40));
      expect(log.colors, isNot(contains(ZypColors.accent.toARGB32())), reason: style.name);
    }
  });

  test('the mini player outline follows the colour settings', () {
    const dark = Color(0xFF200010);
    Color of(bool light, Color? tint) =>
        PrismCapsuleProgressPainter.colorFor(light: light, tint: tint);
    expect(of(true, dark), ZypColors.text);
    expect(of(false, null), ZypColors.accent);
    expect(HSLColor.fromColor(of(false, dark)).lightness, closeTo(0.55, 0.01));
  });
}

/// Records the colours a painter uses.
class _ColorLog implements Canvas {
  final colors = <int>{};
  @override
  dynamic noSuchMethod(Invocation i) {
    for (final a in i.positionalArguments) {
      if (a is Paint && a.shader == null) colors.add(a.color.toARGB32());
    }
    return null;
  }
}

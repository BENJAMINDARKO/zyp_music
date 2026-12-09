import 'package:flutter/material.dart';

/// ZYP suite palette. Each colour has one job.
class ZypColors {
  /// Window background, inputs.
  static const ground = Color(0xFF0B0E13);

  /// Bars, sheets, dialogs, the mini player.
  static const panel = Color(0xFF10141A);

  /// Pressed and hover fills, tonal buttons, chips.
  static const raised = Color(0xFF171C24);
  static const raised2 = Color(0xFF1E2530);

  /// Dividers and control borders.
  static const line = Color(0xFF222933);
  static const lineStrong = Color(0xFF323C4B);

  /// Track of a switch that is off.
  static const controlOff = Color(0xFF37414F);

  /// Primary, secondary and quiet text.
  static const text = Color(0xFFE8ECF2);
  static const text2 = Color(0xFFA9B3C2);
  static const text3 = Color(0xFF8490A2);

  /// Brand, primary action, selection, what is playing.
  static const accent = Color(0xFF19B5F5);

  /// Text and icons that sit on the accent.
  static const onAccent = Color(0xFF03151F);

  /// Tint behind what is playing or selected.
  static const accentSoft = Color(0x2419B5F5);

  /// Destructive confirm. Nothing else is red.
  static const live = Color(0xFFFF4D3D);
  static const onLive = Color(0xFF1B0502);

  /// Error text and destructive labels.
  static const liveText = Color(0xFFFF8376);

  /// Tint behind an error row or notice.
  static const liveSoft = Color(0x24FF4D3D);

  /// Completed, downloaded, connected.
  static const ok = Color(0xFF3FCF8E);

  /// Needs attention: retrying, missing, offline.
  static const warn = Color(0xFFF2B544);
}

/// Corner radii used across the app.
class ZypRadius {
  /// Status chips, thumbnails.
  static const chip = 5.0;

  /// Buttons, inputs, selects.
  static const control = 7.0;

  /// List rows, tiles.
  static const row = 8.0;

  /// Artwork and other media.
  static const media = 10.0;

  /// Cards.
  static const surface = 12.0;

  /// Sheets and dialogs.
  static const sheet = 16.0;
}

class AppTheme {
  static ThemeData get darkTheme {
    const scheme = ColorScheme(
      brightness: Brightness.dark,
      primary: ZypColors.accent,
      onPrimary: ZypColors.onAccent,
      primaryContainer: ZypColors.raised2,
      onPrimaryContainer: ZypColors.text,
      secondary: ZypColors.accent,
      onSecondary: ZypColors.onAccent,
      secondaryContainer: ZypColors.raised2,
      onSecondaryContainer: ZypColors.text,
      tertiary: ZypColors.ok,
      onTertiary: ZypColors.onAccent,
      error: ZypColors.live,
      onError: ZypColors.onLive,
      surface: ZypColors.ground,
      onSurface: ZypColors.text,
      onSurfaceVariant: ZypColors.text2,
      surfaceContainerLowest: ZypColors.ground,
      surfaceContainerLow: ZypColors.panel,
      surfaceContainer: ZypColors.panel,
      surfaceContainerHigh: ZypColors.raised,
      surfaceContainerHighest: ZypColors.raised2,
      outline: ZypColors.lineStrong,
      outlineVariant: ZypColors.line,
      shadow: Colors.black,
      scrim: Colors.black,
      inverseSurface: ZypColors.text,
      onInverseSurface: ZypColors.ground,
      inversePrimary: ZypColors.accent,
      surfaceTint: Colors.transparent,
    );

    const controlShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(ZypRadius.control)),
    );
    const surfaceShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(ZypRadius.surface)),
      side: BorderSide(color: ZypColors.line),
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
    );

    return base.copyWith(
      primaryColor: ZypColors.accent,
      scaffoldBackgroundColor: ZypColors.ground,
      canvasColor: ZypColors.ground,
      dividerColor: ZypColors.line,
      splashFactory: InkRipple.splashFactory,
      splashColor: ZypColors.raised2,
      highlightColor: ZypColors.raised,
      textTheme: base.textTheme.apply(
        bodyColor: ZypColors.text,
        displayColor: ZypColors.text,
      ).copyWith(
        titleLarge: const TextStyle(
          color: ZypColors.text,
          fontWeight: FontWeight.w700,
          fontSize: 20,
        ),
        titleMedium: const TextStyle(
          color: ZypColors.text,
          fontWeight: FontWeight.w600,
          fontSize: 16,
        ),
        bodyLarge: const TextStyle(color: ZypColors.text, fontSize: 15),
        bodyMedium: const TextStyle(color: ZypColors.text2, fontSize: 15),
        bodySmall: const TextStyle(color: ZypColors.text3, fontSize: 13),
        labelLarge: const TextStyle(
          color: ZypColors.text,
          fontWeight: FontWeight.w600,
          fontSize: 14,
        ),
      ),
      iconTheme: const IconThemeData(color: ZypColors.text),
      appBarTheme: const AppBarTheme(
        backgroundColor: ZypColors.ground,
        foregroundColor: ZypColors.text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: ZypColors.text,
          fontWeight: FontWeight.w700,
          fontSize: 18,
        ),
      ),
      cardTheme: const CardThemeData(
        color: ZypColors.panel,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: surfaceShape,
      ),
      dividerTheme: const DividerThemeData(
        color: ZypColors.line,
        thickness: 1,
        space: 1,
      ),
      listTileTheme: const ListTileThemeData(
        iconColor: ZypColors.text2,
        textColor: ZypColors.text,
        shape: controlShape,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: ZypColors.accent,
          foregroundColor: ZypColors.onAccent,
          disabledBackgroundColor: ZypColors.raised,
          disabledForegroundColor: ZypColors.text3,
          minimumSize: const Size(48, 48),
          shape: controlShape,
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: ZypColors.accent,
          foregroundColor: ZypColors.onAccent,
          disabledBackgroundColor: ZypColors.raised,
          disabledForegroundColor: ZypColors.text3,
          elevation: 0,
          minimumSize: const Size(48, 48),
          shape: controlShape,
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: ZypColors.text,
          side: const BorderSide(color: ZypColors.lineStrong),
          minimumSize: const Size(48, 48),
          shape: controlShape,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: ZypColors.accent,
          minimumSize: const Size(48, 48),
          shape: controlShape,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(foregroundColor: ZypColors.text),
      ),
      floatingActionButtonTheme: const FloatingActionButtonThemeData(
        backgroundColor: ZypColors.accent,
        foregroundColor: ZypColors.onAccent,
        elevation: 0,
        focusElevation: 0,
        hoverElevation: 0,
        highlightElevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(ZypRadius.sheet)),
        ),
      ),
      inputDecorationTheme: const InputDecorationTheme(
        filled: true,
        fillColor: ZypColors.panel,
        hintStyle: TextStyle(color: ZypColors.text3),
        labelStyle: TextStyle(color: ZypColors.text2),
        contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(ZypRadius.control)),
          borderSide: BorderSide(color: ZypColors.line),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(ZypRadius.control)),
          borderSide: BorderSide(color: ZypColors.line),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(ZypRadius.control)),
          borderSide: BorderSide(color: ZypColors.accent, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(ZypRadius.control)),
          borderSide: BorderSide(color: ZypColors.live),
        ),
      ),
      textSelectionTheme: const TextSelectionThemeData(
        cursorColor: ZypColors.accent,
        selectionColor: Color(0x5219B5F5),
        selectionHandleColor: ZypColors.accent,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? ZypColors.onAccent
              : ZypColors.text,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? ZypColors.accent
              : ZypColors.controlOff,
        ),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? ZypColors.accent
              : Colors.transparent,
        ),
        checkColor: const WidgetStatePropertyAll(ZypColors.onAccent),
        side: const BorderSide(color: ZypColors.lineStrong, width: 1.5),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? ZypColors.accent
              : ZypColors.text3,
        ),
      ),
      sliderTheme: const SliderThemeData(
        activeTrackColor: ZypColors.accent,
        inactiveTrackColor: ZypColors.raised2,
        thumbColor: ZypColors.text,
        overlayColor: Color(0x1F19B5F5),
        trackHeight: 3,
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: ZypColors.accent,
        linearTrackColor: ZypColors.raised2,
        circularTrackColor: Colors.transparent,
      ),
      chipTheme: const ChipThemeData(
        backgroundColor: ZypColors.raised,
        selectedColor: ZypColors.accentSoft,
        disabledColor: ZypColors.panel,
        side: BorderSide(color: ZypColors.line),
        labelStyle: TextStyle(color: ZypColors.text, fontSize: 13),
        secondaryLabelStyle: TextStyle(color: ZypColors.accent, fontSize: 13),
        checkmarkColor: ZypColors.accent,
        shape: controlShape,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: ZypColors.panel,
        surfaceTintColor: Colors.transparent,
        indicatorColor: ZypColors.accentSoft,
        elevation: 0,
        height: 68,
        iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(
            color: s.contains(WidgetState.selected)
                ? ZypColors.accent
                : ZypColors.text2,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (s) => TextStyle(
            fontSize: 12,
            fontWeight: s.contains(WidgetState.selected)
                ? FontWeight.w600
                : FontWeight.w500,
            color: s.contains(WidgetState.selected)
                ? ZypColors.text
                : ZypColors.text2,
          ),
        ),
      ),
      navigationRailTheme: const NavigationRailThemeData(
        backgroundColor: ZypColors.panel,
        indicatorColor: ZypColors.accentSoft,
        selectedIconTheme: IconThemeData(color: ZypColors.accent),
        unselectedIconTheme: IconThemeData(color: ZypColors.text2),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: ZypColors.panel,
        modalBackgroundColor: ZypColors.panel,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        modalElevation: 0,
        dragHandleColor: ZypColors.lineStrong,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(ZypRadius.sheet),
          ),
        ),
      ),
      dialogTheme: const DialogThemeData(
        backgroundColor: ZypColors.panel,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(ZypRadius.sheet)),
          side: BorderSide(color: ZypColors.line),
        ),
        titleTextStyle: TextStyle(
          color: ZypColors.text,
          fontWeight: FontWeight.w700,
          fontSize: 18,
        ),
        contentTextStyle: TextStyle(color: ZypColors.text2, fontSize: 14),
      ),
      popupMenuTheme: const PopupMenuThemeData(
        color: ZypColors.raised,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: surfaceShape,
        textStyle: TextStyle(color: ZypColors.text, fontSize: 14),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: ZypColors.raised2,
        contentTextStyle: TextStyle(color: ZypColors.text, fontSize: 14),
        actionTextColor: ZypColors.accent,
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(ZypRadius.control)),
          side: BorderSide(color: ZypColors.lineStrong),
        ),
      ),
      tabBarTheme: const TabBarThemeData(
        labelColor: ZypColors.text,
        unselectedLabelColor: ZypColors.text3,
        indicatorColor: ZypColors.accent,
        dividerColor: ZypColors.line,
      ),
      tooltipTheme: const TooltipThemeData(
        decoration: BoxDecoration(
          color: ZypColors.raised2,
          borderRadius: BorderRadius.all(Radius.circular(6)),
        ),
        textStyle: TextStyle(color: ZypColors.text, fontSize: 12),
      ),
    );
  }
}

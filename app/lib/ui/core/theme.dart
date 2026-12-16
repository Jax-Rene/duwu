import 'package:flutter/material.dart';

/// Restrained archival paper (Light) and OLED carbon (Dark) visual tokens.
class GuiwuColors extends ThemeExtension<GuiwuColors> {
  const GuiwuColors({
    required this.canvas,
    required this.surface,
    required this.surfaceSubtle,
    required this.photoStage,
    required this.ink,
    required this.inkSecondary,
    required this.inkTertiary,
    required this.hairline,
    required this.actionBg,
    required this.actionFg,
    required this.sage,
    required this.ochre,
    required this.crimson,
    required this.chartBars,
    required this.isDark,
  });

  final Color canvas;
  final Color surface;
  final Color surfaceSubtle;
  final Color photoStage;
  final Color ink;
  final Color inkSecondary;
  final Color inkTertiary;
  final Color hairline;
  final Color actionBg;
  final Color actionFg;
  final Color sage;
  final Color ochre;
  final Color crimson;
  final List<Color> chartBars;
  final bool isDark;

  static const light = GuiwuColors(
    canvas: Color(0xFFF6F6F3),
    surface: Color(0xFFFFFFFF),
    surfaceSubtle: Color(0xFFEFEFEB),
    photoStage: Color(0xFFF3F3F1),
    ink: Color(0xFF171715),
    inkSecondary: Color(0xFF6E6E69),
    inkTertiary: Color(0xFF9D9D96),
    hairline: Color(0x14171715),
    actionBg: Color(0xFF171715),
    actionFg: Color(0xFFFAFAF8),
    sage: Color(0xFF386B4E),
    ochre: Color(0xFFB56928),
    crimson: Color(0xFFB44335),
    chartBars: [
      Color(0xFF232320),
      Color(0xFF575752),
      Color(0xFF85857E),
      Color(0xFFAEAEA6),
      Color(0xFFD0D0C8),
    ],
    isDark: false,
  );

  static const dark = GuiwuColors(
    canvas: Color(0xFF0E0E10),
    surface: Color(0xFF18181B),
    surfaceSubtle: Color(0xFF222226),
    photoStage: Color(0xFFECECE9),
    ink: Color(0xFFF2F2EE),
    inkSecondary: Color(0xFF92928C),
    inkTertiary: Color(0xFF5E5E59),
    hairline: Color(0x16FFFFFF),
    actionBg: Color(0xFFF2F2EE),
    actionFg: Color(0xFF121214),
    sage: Color(0xFF67A882),
    ochre: Color(0xFFD99552),
    crimson: Color(0xFFDF6B5D),
    chartBars: [
      Color(0xFFE8E8E3),
      Color(0xFFA6A69F),
      Color(0xFF75756F),
      Color(0xFF4D4D48),
      Color(0xFF32322F),
    ],
    isDark: true,
  );

  @override
  GuiwuColors copyWith({bool? isDark}) => (isDark ?? this.isDark) ? dark : light;

  @override
  GuiwuColors lerp(ThemeExtension<GuiwuColors>? other, double t) {
    if (other is! GuiwuColors) return this;
    return t < 0.5 ? this : other;
  }
}

extension GuiwuThemeContext on BuildContext {
  GuiwuColors get g => Theme.of(this).extension<GuiwuColors>() ?? GuiwuColors.light;
}

class GuiwuTheme {
  static ThemeData build(bool dark) {
    final c = dark ? GuiwuColors.dark : GuiwuColors.light;
    final base = ThemeData(
      useMaterial3: true,
      brightness: dark ? Brightness.dark : Brightness.light,
      scaffoldBackgroundColor: c.canvas,
      colorScheme: ColorScheme(
        brightness: dark ? Brightness.dark : Brightness.light,
        primary: c.actionBg,
        onPrimary: c.actionFg,
        secondary: c.inkSecondary,
        onSecondary: c.surface,
        error: c.crimson,
        onError: Colors.white,
        surface: c.surface,
        onSurface: c.ink,
      ),
      splashFactory: InkSparkle.splashFactory,
      dividerColor: c.hairline,
      extensions: [c],
    );

    return base.copyWith(
      appBarTheme: AppBarTheme(
        backgroundColor: c.canvas,
        foregroundColor: c.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      textTheme: base.textTheme.apply(
        bodyColor: c.ink,
        displayColor: c.ink,
      ),
    );
  }
}

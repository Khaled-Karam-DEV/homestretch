import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Every colour. The app is a street: paving round a road, and paint on it.
abstract final class Tone {
  static const tarmac = Color(0xFF45484D), tarmacDark = Color(0xFF393C41);
  static const ink = Color(0xFF26282B), quiet = Color(0xFF55575A);
  static const paving = Color(0xFFDAD7CE), kerb = Color(0xFFB9B5A9);
  static const stone = Color(0xFFEFECE4), shade = Color(0xFFA8A396);
  static const paint = Color(0xFFF6F4ED);
  static const yellow = Color(0xFFF4C414);
  static const van = Color(0xFF1F7A55), done = Color(0xFF14603F);
  static const red = Color(0xFF9E2F20);
  static const field = Color(0xFFC6CDB4), sea = Color(0xFFAFC7CC);
}

abstract final class Gap {
  static const s = 8.0, m = 16.0, l = 24.0;
  static const radius = BorderRadius.all(Radius.circular(4));

  /// The smallest thing a thumb can hit while standing in the rain.
  static const touch = 52.0;
}

/// Overpass is one variable file, so its weight is set on the axis as well.
TextStyle face(double size, int weight, {Color color = Tone.ink, double height = 1.3}) => TextStyle(
  fontFamily: 'Overpass',
  fontSize: size,
  height: height,
  letterSpacing: 0,
  color: color,
  fontWeight: FontWeight.values[weight ~/ 100 - 1],
  fontVariations: [FontVariation('wght', weight.toDouble())],
);

/// The phone's own clock and battery: no band behind them, and in a colour that can be read.
SystemUiOverlayStyle barOn({required bool dark}) => (dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark)
    .copyWith(statusBarColor: Colors.transparent, systemNavigationBarColor: Colors.transparent);

/// Who uses the keyboard sees where they are: a thick edge, on every button.
WidgetStateProperty<BorderSide?> focusRing(Color color, {BorderSide? otherwise}) => WidgetStateProperty.resolveWith(
  (s) => s.contains(WidgetState.focused) ? BorderSide(color: color, width: 4) : otherwise,
);

/// For buttons on tarmac.
final onDark = ButtonStyle(foregroundColor: const WidgetStatePropertyAll(Tone.paint), side: focusRing(Tone.paint));

final homestretchTheme = ThemeData(
  useMaterial3: true,
  fontFamily: 'Overpass',
  scaffoldBackgroundColor: Tone.paving,
  colorScheme: ColorScheme.fromSeed(
    seedColor: Tone.tarmac,
    surface: Tone.paving,
    onSurface: Tone.ink,
    primary: Tone.ink,
    error: Tone.red,
  ),
  textTheme: TextTheme(
    headlineLarge: face(38, 800, height: 1.08),
    headlineMedium: face(26, 800, height: 1.15),
    titleMedium: face(18, 700),
    bodyLarge: face(17, 500, height: 1.4),
    bodyMedium: face(16, 500, height: 1.4),
    bodySmall: face(14, 500, color: Tone.quiet),
    labelLarge: face(17, 700),
  ),
  dialogTheme: DialogThemeData(
    backgroundColor: Tone.paving,
    titleTextStyle: face(22, 800, height: 1.2),
    contentTextStyle: face(16, 500, height: 1.4),
    shape: const RoundedRectangleBorder(borderRadius: Gap.radius),
  ),
  focusColor: Tone.ink.withValues(alpha: .2),
  iconButtonTheme: IconButtonThemeData(style: ButtonStyle(side: focusRing(Tone.ink))),
  splashFactory: InkSparkle.splashFactory,
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      backgroundColor: Tone.yellow,
      foregroundColor: Tone.ink,
      disabledBackgroundColor: Tone.kerb,
      disabledForegroundColor: Tone.ink,
      textStyle: face(18, 800),
      minimumSize: const Size(64, Gap.touch),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      shape: const RoundedRectangleBorder(borderRadius: Gap.radius),
    ).copyWith(side: focusRing(Tone.ink)),
  ),
  textButtonTheme: TextButtonThemeData(
    style: TextButton.styleFrom(
      foregroundColor: Tone.ink,
      textStyle: face(16, 700),
      minimumSize: const Size(48, 48),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      shape: const RoundedRectangleBorder(borderRadius: Gap.radius),
    ).copyWith(side: focusRing(Tone.ink)),
  ),
  outlinedButtonTheme: OutlinedButtonThemeData(
    style:
        OutlinedButton.styleFrom(
          foregroundColor: Tone.ink,
          textStyle: face(17, 700),
          side: const BorderSide(color: Tone.ink, width: 2),
          minimumSize: const Size(64, Gap.touch),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: const RoundedRectangleBorder(borderRadius: Gap.radius),
        ).copyWith(
          side: focusRing(Tone.ink, otherwise: const BorderSide(color: Tone.ink, width: 2)),
        ),
  ),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: Tone.stone,
    labelStyle: face(16, 500, color: Tone.quiet),
    errorStyle: face(14, 600, color: Tone.red),
    border: const OutlineInputBorder(
      borderRadius: Gap.radius,
      borderSide: BorderSide(color: Tone.quiet),
    ),
    enabledBorder: const OutlineInputBorder(
      borderRadius: Gap.radius,
      borderSide: BorderSide(color: Tone.quiet),
    ),
    focusedBorder: const OutlineInputBorder(
      borderRadius: Gap.radius,
      borderSide: BorderSide(color: Tone.ink, width: 2),
    ),
  ),
);

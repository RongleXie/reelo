import 'package:flutter/material.dart';

const reeloAccent = Color(0xFFFF4568);
const reeloBackground = Color(0xFF090B0F);
const reeloSurface = Color(0xFF16191F);
const reeloSurfaceRaised = Color(0xFF1D2028);
const reeloInk = Color(0xFFF5F3F7);
const reeloMuted = Color(0xFF9EA3AF);

final reeloTheme = ThemeData(
  useMaterial3: true,
  brightness: Brightness.dark,
  fontFamily: 'NotoSansSC',
  scaffoldBackgroundColor: reeloBackground,
  colorScheme: const ColorScheme.dark(
    primary: reeloAccent,
    onPrimary: reeloBackground,
    surface: reeloSurface,
    onSurface: reeloInk,
    onSurfaceVariant: reeloMuted,
    primaryContainer: Color(0xFF47202D),
    onPrimaryContainer: Color(0xFFFFD9E1),
    secondary: Color(0xFFD4D6DD),
    onSecondary: Color(0xFF16191F),
    secondaryContainer: Color(0xFF252931),
    onSecondaryContainer: Color(0xFFF0F1F4),
    tertiary: Color(0xFFB6BDCD),
    outline: Color(0xFF383C45),
    outlineVariant: Color(0xFF252931),
    surfaceContainerHighest: reeloSurfaceRaised,
    surfaceTint: Colors.transparent,
  ),
  textTheme: ThemeData.dark().textTheme
      .copyWith(
        displaySmall: const TextStyle(
          fontSize: 32,
          fontWeight: FontWeight.w700,
          height: 1.2,
        ),
        headlineMedium: const TextStyle(
          fontSize: 26,
          fontWeight: FontWeight.w700,
          height: 1.25,
        ),
        headlineSmall: const TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          height: 1.3,
        ),
        titleLarge: const TextStyle(
          fontSize: 18,
          fontWeight: FontWeight.w700,
          height: 1.35,
        ),
        titleMedium: const TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          height: 1.4,
        ),
        bodyLarge: const TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w400,
          height: 1.55,
        ),
        bodyMedium: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w400,
          height: 1.5,
        ),
        labelLarge: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
      )
      .apply(
        fontFamily: 'NotoSansSC',
        bodyColor: const Color(0xFFF3F2F7),
        displayColor: const Color(0xFFF3F2F7),
      ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      minimumSize: const Size(44, 46),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
  ),
  outlinedButtonTheme: OutlinedButtonThemeData(
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(44, 46),
      foregroundColor: const Color(0xFFE8E9ED),
      side: const BorderSide(color: Color(0xFF353941)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
  ),
  textButtonTheme: TextButtonThemeData(
    style: TextButton.styleFrom(
      minimumSize: const Size(44, 44),
      foregroundColor: const Color(0xFFE8E9ED),
    ),
  ),
  iconButtonTheme: IconButtonThemeData(
    style: IconButton.styleFrom(
      minimumSize: const Size(44, 44),
      foregroundColor: const Color(0xFFE8E9ED),
    ),
  ),
  tabBarTheme: const TabBarThemeData(
    labelColor: Colors.white,
    unselectedLabelColor: Color(0xFF9499A5),
    indicatorColor: reeloAccent,
    dividerColor: Color(0xFF252931),
    labelStyle: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
    unselectedLabelStyle: TextStyle(fontSize: 14),
  ),
  sliderTheme: const SliderThemeData(
    trackHeight: 3,
    activeTrackColor: reeloAccent,
    inactiveTrackColor: Color(0xFF30343D),
    thumbColor: Colors.white,
    thumbShape: RoundSliderThumbShape(enabledThumbRadius: 5),
    overlayShape: RoundSliderOverlayShape(overlayRadius: 18),
  ),
  cardTheme: CardThemeData(
    color: reeloSurface,
    elevation: 0,
    margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(18)),
      side: BorderSide(color: Color(0x142F3540)),
    ),
  ),
  dividerColor: const Color(0xFF252931),
  inputDecorationTheme: InputDecorationTheme(
    filled: true,
    fillColor: reeloSurface,
    hintStyle: const TextStyle(color: Color(0xFF9296A6), fontSize: 13),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: Color(0xFF252931)),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: Color(0xFF252931)),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: reeloAccent),
    ),
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
  ),
  chipTheme: ChipThemeData(
    backgroundColor: reeloSurface,
    selectedColor: reeloAccent.withValues(alpha: 0.16),
    side: BorderSide.none,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    labelStyle: const TextStyle(fontSize: 12, color: Color(0xFFF3F2F7)),
    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
  ),
);

final reeloLightTheme = ThemeData(
  useMaterial3: true,
  fontFamily: 'NotoSansSC',
  scaffoldBackgroundColor: const Color(0xFFF6F6F9),
  colorScheme: const ColorScheme.light(
    primary: Color(0xFFCB1E4A),
    onPrimary: Colors.white,
    surface: Colors.white,
    onSurface: Color(0xFF171520),
    onSurfaceVariant: Color(0xFF615D69),
    secondary: Color(0xFF6B4656),
    outline: Color(0xFF928894),
    outlineVariant: Color(0xFFE6E4EB),
    surfaceContainerHighest: Color(0xFFECEAF0),
  ),
  dividerColor: const Color(0xFFE6E4EB),
  progressIndicatorTheme: const ProgressIndicatorThemeData(
    linearTrackColor: Color(0xFFECEAF0),
  ),
  textTheme: reeloTheme.textTheme.apply(
    bodyColor: const Color(0xFF191721),
    displayColor: const Color(0xFF191721),
  ),
  filledButtonTheme: reeloTheme.filledButtonTheme,
  inputDecorationTheme: reeloTheme.inputDecorationTheme.copyWith(
    fillColor: Colors.white,
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: const BorderSide(color: Color(0xFFE6E4EB)),
    ),
    hintStyle: const TextStyle(color: Color(0xFF6B6675)),
  ),
);

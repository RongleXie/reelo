import 'package:flutter/material.dart';

const reeloAccent = Color(0xFFFF3B6B);
const reeloBackground = Color(0xFF0C0D12);
const reeloSurface = Color(0xFF191B25);

final reeloTheme = ThemeData(
  useMaterial3: true,
  brightness: Brightness.dark,
  scaffoldBackgroundColor: reeloBackground,
  colorScheme: ColorScheme.fromSeed(
    seedColor: reeloAccent,
    brightness: Brightness.dark,
    primary: reeloAccent,
    onPrimary: Colors.white,
    surface: reeloSurface,
  ),
  textTheme: ThemeData.dark().textTheme.apply(
    bodyColor: const Color(0xFFF3F2F7),
    displayColor: const Color(0xFFF3F2F7),
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      minimumSize: const Size(48, 52),
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 16),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
    ),
  ),
);

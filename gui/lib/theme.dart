//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'package:flutter/material.dart';

class DaqiaoTheme {
  DaqiaoTheme._();

  static const Color googleBlue = Color(0xFF4285F4);
  static const Color googleRed = Color(0xFFEA4335);
  static const Color googleYellow = Color(0xFFFBBC05);
  static const Color googleGreen = Color(0xFF34A853);

  static const List<Color> googleColors = [
    googleBlue,
    googleRed,
    googleYellow,
    googleGreen,
  ];

  static ThemeData dark() {
    final scheme = ColorScheme.fromSeed(
      seedColor: googleBlue,
      brightness: Brightness.dark,
    ).copyWith(
      primary: const Color(0xFFA8C7FA),
      onPrimary: const Color(0xFF062E6F),
      primaryContainer: const Color(0xFF174EA6),
      onPrimaryContainer: const Color(0xFFD3E3FD),
      secondary: const Color(0xFFB6C7E5),
      onSecondary: const Color(0xFF1B2B44),
      secondaryContainer: const Color(0xFF2C3A4F),
      onSecondaryContainer: const Color(0xFFD6E3F7),
      tertiary: const Color(0xFFF2CC8F),
      onTertiary: const Color(0xFF432C00),
      tertiaryContainer: const Color(0xFF5E4300),
      onTertiaryContainer: const Color(0xFFFFE1A8),
      surface: const Color(0xFF0B0D10),
      surfaceContainerLowest: const Color(0xFF050608),
      surfaceContainerLow: const Color(0xFF111318),
      surfaceContainer: const Color(0xFF171A1F),
      surfaceContainerHigh: const Color(0xFF1E2127),
      surfaceContainerHighest: const Color(0xFF262A31),
      outline: const Color(0xFF8E9199),
      outlineVariant: const Color(0xFF3A3E46),
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      fontFamily: 'GoogleSansFlex',
      scaffoldBackgroundColor: Colors.black,
    );

    return base.copyWith(
      textTheme: base.textTheme.apply(
        bodyColor: scheme.onSurface,
        displayColor: scheme.onSurface,
      ),
      iconTheme: IconThemeData(color: scheme.onSurfaceVariant),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHighest.withOpacity(0.5),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.outlineVariant.withOpacity(0.4)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
        labelStyle: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12),
        hintStyle: TextStyle(
          color: scheme.onSurfaceVariant.withOpacity(0.6),
          fontSize: 12,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 40),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 24),
          textStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.1,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 40),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 24),
          side: BorderSide(color: scheme.outlineVariant),
          textStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.1,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 40),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          textStyle: const TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.1,
          ),
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.surfaceContainerHighest,
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withOpacity(0.4),
        space: 1,
      ),
    );
  }
}

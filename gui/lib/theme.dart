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

  static TextStyle _font(
    double size,
    double lineHeight, {
    double weight = 400,
    double tracking = 0,
  }) {
    return TextStyle(
      fontFamily: 'GoogleSansFlex',
      // Google Sans Flex has no CJK glyphs; name the bundled Noto CJK
      // families so Japanese and Chinese render instead of tofu boxes.
      fontFamilyFallback: const [
        'Noto Sans CJK JP',
        'Noto Sans CJK SC',
        'Noto Sans CJK',
      ],
      fontSize: size,
      height: lineHeight / size,
      letterSpacing: tracking,
      fontWeight: _closestWeight(weight),
      fontVariations: [
        FontVariation('wght', weight),
        FontVariation('opsz', size.clamp(17, 144)),
      ],
    );
  }

  /// `fontWeight` still matters for widgets that inspect it, so map the
  /// variable axis onto the nearest static bucket.
  static FontWeight _closestWeight(double weight) {
    if (weight <= 250) return FontWeight.w200;
    if (weight <= 350) return FontWeight.w300;
    if (weight < 450) return FontWeight.w400;
    if (weight < 550) return FontWeight.w500;
    if (weight < 650) return FontWeight.w600;
    if (weight < 750) return FontWeight.w700;
    return FontWeight.w800;
  }

  static TextTheme _textTheme() {
    return TextTheme(
      displayLarge: _font(56, 62, weight: 400, tracking: -0.5),
      displayMedium: _font(45, 52, weight: 400, tracking: -0.4),
      displaySmall: _font(36, 44, weight: 400, tracking: -0.3),
      headlineLarge: _font(32, 40, weight: 400, tracking: -0.2),
      headlineMedium: _font(28, 36, weight: 400, tracking: -0.2),
      headlineSmall: _font(24, 32, weight: 400),
      titleLarge: _font(22, 28, weight: 500),
      titleMedium: _font(16, 24, weight: 500, tracking: 0.1),
      titleSmall: _font(14, 20, weight: 500, tracking: 0.1),
      bodyLarge: _font(16, 24, weight: 400, tracking: 0.3),
      bodyMedium: _font(14, 20, weight: 400, tracking: 0.2),
      bodySmall: _font(12, 16, weight: 400, tracking: 0.3),
      labelLarge: _font(14, 20, weight: 500, tracking: 0.1),
      labelMedium: _font(12, 16, weight: 500, tracking: 0.4),
      labelSmall: _font(11, 16, weight: 500, tracking: 0.4),
    );
  }

  static ThemeData dark() {
    final scheme =
        ColorScheme.fromSeed(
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

    final textTheme = _textTheme();
    final labelLarge = textTheme.labelLarge!;

    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      fontFamily: 'GoogleSansFlex',
      scaffoldBackgroundColor: Colors.black,
    );

    final filledButton = FilledButton.styleFrom(
      minimumSize: const Size(64, 40),
      maximumSize: const Size(double.infinity, 56),
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 24),
      textStyle: labelLarge,
    );

    final outlinedButton = OutlinedButton.styleFrom(
      minimumSize: const Size(64, 40),
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 24),
      side: BorderSide(color: scheme.outlineVariant),
      textStyle: labelLarge,
    );

    final textButton = TextButton.styleFrom(
      minimumSize: const Size(48, 40),
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      textStyle: labelLarge,
    );

    return base.copyWith(
      textTheme: textTheme.apply(
        bodyColor: scheme.onSurface,
        displayColor: scheme.onSurface,
      ),
      iconTheme: IconThemeData(color: scheme.onSurfaceVariant),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 13,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.4),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
        labelStyle: textTheme.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
        hintStyle: textTheme.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(style: filledButton),
      outlinedButtonTheme: OutlinedButtonThemeData(style: outlinedButton),
      textButtonTheme: TextButtonThemeData(style: textButton),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          minimumSize: const Size(64, 40),
          shape: const StadiumBorder(),
          padding: const EdgeInsets.symmetric(horizontal: 24),
          backgroundColor: scheme.surfaceContainerHigh,
          foregroundColor: scheme.onSurface,
          elevation: 0,
          textStyle: labelLarge,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(40, 40),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          visualDensity: VisualDensity.compact,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          textStyle: WidgetStatePropertyAll(textTheme.labelLarge),
          minimumSize: const WidgetStatePropertyAll(Size(48, 40)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 16),
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        labelStyle: textTheme.labelLarge?.copyWith(color: scheme.onSurface),
        backgroundColor: scheme.surfaceContainerHigh,
        selectedColor: scheme.secondaryContainer,
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.6)),
        shape: const StadiumBorder(),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      ),
      cardTheme: CardThemeData(
        color: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.4)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        titleTextStyle: textTheme.headlineSmall?.copyWith(
          color: scheme.onSurface,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: scheme.surfaceContainerHigh,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: scheme.surfaceContainerHighest,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: scheme.onSurface,
        ),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        insetPadding: const EdgeInsets.all(16),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: scheme.onSurfaceVariant,
        titleTextStyle: textTheme.bodyLarge?.copyWith(color: scheme.onSurface),
        subtitleTextStyle: textTheme.bodyMedium?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.onPrimary
              : scheme.outline,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.surfaceContainerHighest,
        ),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 4,
        activeTrackColor: scheme.primary,
        inactiveTrackColor: scheme.surfaceContainerHighest,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.surfaceContainerHighest,
        circularTrackColor: Colors.transparent,
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withValues(alpha: 0.4),
        space: 1,
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: textTheme.bodySmall?.copyWith(color: scheme.onSurface),
        waitDuration: const Duration(milliseconds: 500),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStatePropertyAll(
          scheme.onSurfaceVariant.withValues(alpha: 0.4),
        ),
        radius: const Radius.circular(4),
        thickness: const WidgetStatePropertyAll(4),
      ),
      splashFactory: InkSparkle.splashFactory,
    );
  }
}

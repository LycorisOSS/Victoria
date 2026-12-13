//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'daemon_config.dart';

class DisplayScaleConfig {
  /// Explicit base DPI override (0 = Auto based on physical resolution).
  final int displayDpi;

  /// Android-style display size multiplier (0.85 .. 1.45).
  final double displayScale;

  /// Android-style font size multiplier (0.85 .. 1.45).
  final double fontScale;

  const DisplayScaleConfig({
    this.displayDpi = 0,
    this.displayScale = 1.0,
    this.fontScale = 1.0,
  });

  static const List<double> displayScaleSteps = [0.85, 1.0, 1.15, 1.30, 1.45];
  static const List<double> fontScaleSteps = [0.85, 1.0, 1.15, 1.30, 1.45];
  static const List<int> dpiPresets = [0, 160, 240, 320, 360, 420, 480];

  bool get isDefault =>
      displayDpi == 0 &&
      (displayScale - 1.0).abs() < 0.001 &&
      (fontScale - 1.0).abs() < 0.001;

  DisplayScaleConfig copyWith({
    int? displayDpi,
    double? displayScale,
    double? fontScale,
  }) {
    return DisplayScaleConfig(
      displayDpi: displayDpi ?? this.displayDpi,
      displayScale: (displayScale ?? this.displayScale).clamp(0.75, 1.60),
      fontScale: (fontScale ?? this.fontScale).clamp(0.75, 1.60),
    );
  }

  /// Android-style baseline DPI bucket from the physical display short side.
  static int recommendedDpiForPhysicalSize(Size physicalSize) {
    final shortSide = math.min(physicalSize.width, physicalSize.height);
    if (shortSide >= 2160) return 640; // 4K (xxxhdpi)
    if (shortSide >= 1440) return 560; // 1440p
    if (shortSide >= 1080) return 420; // 1080p (Android 420dpi)
    if (shortSide >= 900) return 360; // 900p
    if (shortSide >= 720) return 320; // 720p (xhdpi)
    if (shortSide >= 600) return 240; // 1024x600 (hdpi)
    return 160; // 800x480 / 480x480 / 480x320 (mdpi)
  }

  /// Effective logical DPI for the given physical screen size.
  int effectiveDpiFor(Size physicalSize) {
    final base = displayDpi > 0
        ? displayDpi
        : recommendedDpiForPhysicalSize(physicalSize);
    return (base * displayScale).round().clamp(120, 640);
  }

  /// Scale ratio to apply on top of Flutter's reported `devicePixelRatio`.
  double uiScaleRatioFor(MediaQueryData media) {
    final physicalSize = Size(
      media.size.width * media.devicePixelRatio,
      media.size.height * media.devicePixelRatio,
    );
    final targetDpr = effectiveDpiFor(physicalSize) / 160.0;
    final ratio = targetDpr / media.devicePixelRatio;
    // Avoid micro-scaling when already essentially 1.0x.
    if ((ratio - 1.0).abs() < 0.02) return 1.0;
    return ratio.clamp(0.5, 4.0);
  }

  static String scaleLabel(double scale) {
    if (scale <= 0.90) return 'Small';
    if (scale <= 1.07) return 'Default';
    if (scale <= 1.22) return 'Large';
    if (scale <= 1.37) return 'Larger';
    return 'Largest';
  }

  static int nearestStepIndex(List<double> steps, double value) {
    var bestIdx = 0;
    var bestDist = (steps[0] - value).abs();
    for (var i = 1; i < steps.length; i++) {
      final d = (steps[i] - value).abs();
      if (d < bestDist) {
        bestDist = d;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  @override
  bool operator ==(Object other) {
    return other is DisplayScaleConfig &&
        other.displayDpi == displayDpi &&
        (other.displayScale - displayScale).abs() < 0.001 &&
        (other.fontScale - fontScale).abs() < 0.001;
  }

  @override
  int get hashCode => Object.hash(
    displayDpi,
    displayScale.toStringAsFixed(2),
    fontScale.toStringAsFixed(2),
  );
}

String? _displayScaleFilePath() {
  final home = Platform.environment['HOME'] ?? '';
  if (home.isEmpty) return null;
  return '$home/.config/daqiao/.display-scale';
}

DisplayScaleConfig loadDisplayScaleConfig({DisplaySettings? fallback}) {
  final base = fallback ?? loadDisplaySettings();
  var dpi = base.displayDpi;
  var displayScale = base.displayScale;
  var fontScale = base.fontScale;

  if (!Platform.environment.containsKey('FLUTTER_TEST')) {
    final path = _displayScaleFilePath();
    if (path != null) {
      try {
        final file = File(path);
        if (file.existsSync()) {
          for (final rawLine in file.readAsLinesSync()) {
            final idx = rawLine.indexOf('=');
            if (idx <= 0) continue;
            final k = rawLine.substring(0, idx).trim();
            final v = rawLine.substring(idx + 1).trim();
            if (k == 'display_dpi') {
              final parsed = int.tryParse(v);
              if (parsed != null &&
                  (parsed == 0 || (parsed >= 120 && parsed <= 640))) {
                dpi = parsed;
              }
            } else if (k == 'display_scale') {
              final parsed = double.tryParse(v);
              if (parsed != null && parsed >= 0.75 && parsed <= 1.60) {
                displayScale = parsed;
              }
            } else if (k == 'font_scale') {
              final parsed = double.tryParse(v);
              if (parsed != null && parsed >= 0.75 && parsed <= 1.60) {
                fontScale = parsed;
              }
            }
          }
        }
      } catch (_) {}
    }
  }

  return DisplayScaleConfig(
    displayDpi: dpi,
    displayScale: displayScale,
    fontScale: fontScale,
  );
}

void saveDisplayScaleConfig(DisplayScaleConfig config) {
  if (Platform.environment.containsKey('FLUTTER_TEST')) return;
  final path = _displayScaleFilePath();
  if (path == null) return;
  try {
    final file = File(path);
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(
      'display_dpi=${config.displayDpi}\n'
      'display_scale=${config.displayScale.toStringAsFixed(2)}\n'
      'font_scale=${config.fontScale.toStringAsFixed(2)}\n',
    );
  } catch (_) {}
}

class DisplayScaleScope
    extends InheritedNotifier<ValueNotifier<DisplayScaleConfig>> {
  const DisplayScaleScope({
    super.key,
    required ValueNotifier<DisplayScaleConfig> super.notifier,
    required super.child,
  });

  static ValueNotifier<DisplayScaleConfig>? maybeNotifierOf(
    BuildContext context,
  ) {
    return context
        .dependOnInheritedWidgetOfExactType<DisplayScaleScope>()
        ?.notifier;
  }

  static DisplayScaleConfig of(BuildContext context) {
    return maybeNotifierOf(context)?.value ?? const DisplayScaleConfig();
  }
}

/// Applies Android-style DPI display scaling and font scaling to [child].
class DisplayScaleViewport extends StatelessWidget {
  final DisplayScaleConfig config;
  final Widget child;

  const DisplayScaleViewport({
    super.key,
    required this.config,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final ratio = config.uiScaleRatioFor(media);
    final textScaler = TextScaler.linear(config.fontScale);

    if (ratio == 1.0) {
      return MediaQuery(
        data: media.copyWith(textScaler: textScaler),
        child: child,
      );
    }

    final logicalSize = Size(
      media.size.width / ratio,
      media.size.height / ratio,
    );
    final effectiveDpr = media.devicePixelRatio * ratio;
    final scaledMedia = media.copyWith(
      size: logicalSize,
      devicePixelRatio: effectiveDpr,
      padding: media.padding / ratio,
      viewPadding: media.viewPadding / ratio,
      viewInsets: media.viewInsets / ratio,
      textScaler: textScaler,
    );

    return ClipRect(
      child: Transform.scale(
        scale: ratio,
        alignment: Alignment.topLeft,
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: logicalSize.width,
          maxWidth: logicalSize.width,
          minHeight: logicalSize.height,
          maxHeight: logicalSize.height,
          child: MediaQuery(data: scaledMedia, child: child),
        ),
      ),
    );
  }
}

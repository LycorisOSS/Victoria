//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

Color extractDominantAlbumColor(
  Uint8List rgbaBytes, {
  Color fallback = const Color(0xFF1A1D24),
}) {
  if (rgbaBytes.length < 4) return fallback;
  double rSum = 0;
  double gSum = 0;
  double bSum = 0;
  double weightSum = 0;

  for (var i = 0; i + 3 < rgbaBytes.length; i += 4) {
    final a = rgbaBytes[i + 3];
    if (a < 128) continue;
    final r = rgbaBytes[i].toDouble();
    final g = rgbaBytes[i + 1].toDouble();
    final b = rgbaBytes[i + 2].toDouble();

    final maxC = r > g ? (r > b ? r : b) : (g > b ? g : b);
    final minC = r < g ? (r < b ? r : b) : (g < b ? g : b);
    final saturation = maxC > 0 ? (maxC - minC) / maxC : 0.0;
    // Prefer colorful pixels over washed-out white/black borders.
    final weight = 0.25 + saturation * 2.0;

    rSum += r * weight;
    gSum += g * weight;
    bSum += b * weight;
    weightSum += weight;
  }

  if (weightSum <= 0) return fallback;
  final raw = Color.fromARGB(
    255,
    (rSum / weightSum).round().clamp(0, 255),
    (gSum / weightSum).round().clamp(0, 255),
    (bSum / weightSum).round().clamp(0, 255),
  );
  // Keep luminance capped so white ambient clock/text remains legible.
  final hsl = HSLColor.fromColor(raw);
  return hsl
      .withLightness(hsl.lightness.clamp(0.14, 0.34))
      .withSaturation(hsl.saturation.clamp(0.20, 0.78))
      .toColor();
}

Color extractRearEdgeAlbumColor(
  Uint8List rgbaBytes,
  int width,
  int height, {
  Color fallback = const Color(0xFF1A1D24),
}) {
  if (rgbaBytes.length < 4 || width <= 0 || height <= 0) return fallback;
  final startX = (width * 0.62).floor().clamp(0, width - 1);
  double rSum = 0;
  double gSum = 0;
  double bSum = 0;
  double weightSum = 0;

  for (var y = 0; y < height; y++) {
    for (var x = startX; x < width; x++) {
      final i = (y * width + x) * 4;
      if (i + 3 >= rgbaBytes.length) break;
      final a = rgbaBytes[i + 3];
      if (a < 128) continue;
      final r = rgbaBytes[i].toDouble();
      final g = rgbaBytes[i + 1].toDouble();
      final b = rgbaBytes[i + 2].toDouble();

      final maxC = r > g ? (r > b ? r : b) : (g > b ? g : b);
      final minC = r < g ? (r < b ? r : b) : (g < b ? g : b);
      final saturation = maxC > 0 ? (maxC - minC) / maxC : 0.0;
      final weight = 0.35 + saturation * 1.8;

      rSum += r * weight;
      gSum += g * weight;
      bSum += b * weight;
      weightSum += weight;
    }
  }

  if (weightSum <= 0) {
    return extractDominantAlbumColor(rgbaBytes, fallback: fallback);
  }
  final raw = Color.fromARGB(
    255,
    (rSum / weightSum).round().clamp(0, 255),
    (gSum / weightSum).round().clamp(0, 255),
    (bSum / weightSum).round().clamp(0, 255),
  );
  final hsl = HSLColor.fromColor(raw);
  return hsl
      .withLightness(hsl.lightness.clamp(0.11, 0.28))
      .withSaturation(hsl.saturation.clamp(0.16, 0.72))
      .toColor();
}

Future<Color?> fetchRearEdgeAlbumColor(
  String url, {
  Color fallback = const Color(0xFF1A1D24),
}) {
  if (url.isEmpty) return Future.value(null);
  final completer = Completer<Color?>();
  final provider = ResizeImage(NetworkImage(url), width: 24, height: 24);
  final stream = provider.resolve(const ImageConfiguration());
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (ImageInfo info, bool _) async {
      stream.removeListener(listener);
      try {
        final byteData = await info.image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        if (byteData == null) {
          if (!completer.isCompleted) completer.complete(null);
          return;
        }
        final color = extractRearEdgeAlbumColor(
          byteData.buffer.asUint8List(),
          info.image.width,
          info.image.height,
          fallback: fallback,
        );
        if (!completer.isCompleted) completer.complete(color);
      } catch (_) {
        if (!completer.isCompleted) completer.complete(null);
      } finally {
        info.dispose();
      }
    },
    onError: (_, __) {
      stream.removeListener(listener);
      if (!completer.isCompleted) completer.complete(null);
    },
  );
  stream.addListener(listener);
  return completer.future.timeout(
    const Duration(seconds: 4),
    onTimeout: () => null,
  );
}

Future<Color?> fetchDominantAlbumColor(
  String url, {
  Color fallback = const Color(0xFF1A1D24),
}) {
  if (url.isEmpty) return Future.value(null);
  final completer = Completer<Color?>();
  final provider = ResizeImage(NetworkImage(url), width: 24, height: 24);
  final stream = provider.resolve(const ImageConfiguration());
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (ImageInfo info, bool _) async {
      stream.removeListener(listener);
      try {
        final byteData = await info.image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        if (byteData == null) {
          if (!completer.isCompleted) completer.complete(null);
          return;
        }
        final color = extractDominantAlbumColor(
          byteData.buffer.asUint8List(),
          fallback: fallback,
        );
        if (!completer.isCompleted) completer.complete(color);
      } catch (_) {
        if (!completer.isCompleted) completer.complete(null);
      } finally {
        info.dispose();
      }
    },
    onError: (_, __) {
      stream.removeListener(listener);
      if (!completer.isCompleted) completer.complete(null);
    },
  );
  stream.addListener(listener);
  return completer.future;
}

class AlbumWallpaperView extends StatefulWidget {
  final String imageUrl;
  final Widget overlayContent;

  const AlbumWallpaperView({
    super.key,
    required this.imageUrl,
    required this.overlayContent,
  });

  @override
  State<AlbumWallpaperView> createState() => _AlbumWallpaperViewState();
}

class _AlbumWallpaperViewState extends State<AlbumWallpaperView> {
  static const Color _defaultBg = Color(0xFF1A1D24);
  Color _dominantColor = _defaultBg;
  ImageStream? _sampleStream;
  ImageStreamListener? _sampleListener;

  @override
  void initState() {
    super.initState();
    _resolveColor(widget.imageUrl);
  }

  @override
  void didUpdateWidget(covariant AlbumWallpaperView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl) {
      _resolveColor(widget.imageUrl);
    }
  }

  @override
  void dispose() {
    _detachSampleListener();
    super.dispose();
  }

  void _detachSampleListener() {
    if (_sampleStream != null && _sampleListener != null) {
      _sampleStream!.removeListener(_sampleListener!);
    }
    _sampleStream = null;
    _sampleListener = null;
  }

  void _resolveColor(String url) {
    _detachSampleListener();
    if (url.isEmpty) {
      if (mounted) setState(() => _dominantColor = _defaultBg);
      return;
    }
    final provider = ResizeImage(NetworkImage(url), width: 24, height: 24);
    final stream = provider.resolve(const ImageConfiguration());
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (ImageInfo info, bool _) async {
        stream.removeListener(listener);
        try {
          final byteData = await info.image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          if (byteData == null || !mounted || url != widget.imageUrl) return;
          final color = extractDominantAlbumColor(
            byteData.buffer.asUint8List(),
            fallback: _defaultBg,
          );
          if (mounted && url == widget.imageUrl) {
            setState(() => _dominantColor = color);
          }
        } catch (_) {
        } finally {
          info.dispose();
        }
      },
      onError: (_, __) {
        stream.removeListener(listener);
        if (mounted && url == widget.imageUrl) {
          setState(() => _dominantColor = _defaultBg);
        }
      },
    );
    _sampleStream = stream;
    _sampleListener = listener;
    stream.addListener(listener);
  }

  @override
  Widget build(BuildContext context) {
    final edgeColor =
        Color.lerp(_dominantColor, Colors.black, 0.45) ?? Colors.black;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        gradient: RadialGradient(
          center: Alignment.center,
          radius: 0.95,
          colors: [_dominantColor, edgeColor],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: RepaintBoundary(
              child: Container(
                width: 224,
                height: 224,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(22),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.35),
                      blurRadius: 14,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Image.network(
                  widget.imageUrl,
                  fit: BoxFit.cover,
                  cacheWidth: 320,
                  gaplessPlayback: true,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.42),
                  Colors.black.withValues(alpha: 0.16),
                  Colors.black.withValues(alpha: 0.56),
                ],
              ),
            ),
          ),
          widget.overlayContent,
        ],
      ),
    );
  }
}

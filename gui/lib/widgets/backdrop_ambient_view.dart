//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'package:flutter/material.dart';

import '../services/backdrop_service.dart';

class BackdropAmbientView extends StatefulWidget {
  final Widget? overlayContent;

  const BackdropAmbientView({
    super.key,
    this.overlayContent,
  });

  @override
  State<BackdropAmbientView> createState() => _BackdropAmbientViewState();
}

class _BackdropAmbientViewState extends State<BackdropAmbientView> {
  final BackdropService _service = BackdropService();
  List<BackdropPhoto> _photos = const [];
  int _index = 0;
  Timer? _cycleTimer;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    _loadPhotos();
    _cycleTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (!mounted || _photos.isEmpty || !TickerMode.of(context)) return;
      setState(() => _index = (_index + 1) % _photos.length);
    });
    _refreshTimer = Timer.periodic(const Duration(hours: 2), (_) {
      _loadPhotos();
    });
  }

  Future<void> _loadPhotos() async {
    final items = await _service.fetchPhotos();
    if (!mounted || items.isEmpty) return;
    setState(() {
      _photos = items;
      _index = _index % items.length;
    });
  }

  void _nextPhoto() {
    if (_photos.isEmpty) return;
    setState(() => _index = (_index + 1) % _photos.length);
  }

  @override
  void dispose() {
    _cycleTimer?.cancel();
    _refreshTimer?.cancel();
    _service.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_photos.isEmpty) {
      final scheme = Theme.of(context).colorScheme;
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [scheme.surfaceContainerLow, scheme.surfaceContainerLowest],
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (widget.overlayContent != null)
              RepaintBoundary(child: widget.overlayContent!),
          ],
        ),
      );
    }

    final photo = _photos[_index % _photos.length];

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _nextPhoto,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 900),
                switchInCurve: Curves.easeInOut,
                switchOutCurve: Curves.easeInOut,
                layoutBuilder: (currentChild, previousChildren) {
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      ...previousChildren,
                      if (currentChild != null) currentChild,
                    ],
                  );
                },
                child: SizedBox.expand(
                  key: ValueKey(photo.url),
                  child: Image.network(
                    photo.url,
                    fit: BoxFit.cover,
                    cacheWidth: 1024,
                    filterQuality: FilterQuality.low,
                    errorBuilder: (_, __, ___) =>
                        const ColoredBox(color: Colors.black),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 120,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.55),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            height: 160,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.65),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (widget.overlayContent != null)
            RepaintBoundary(child: widget.overlayContent!),
        ],
      ),
    );
  }
}

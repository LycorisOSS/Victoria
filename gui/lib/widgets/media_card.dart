//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../models/assistant_state.dart';
import '../services/daemon_client.dart';

class MediaCardWidget extends StatefulWidget {
  final DaemonService daemonService;

  const MediaCardWidget({super.key, required this.daemonService});

  @override
  State<MediaCardWidget> createState() => _MediaCardWidgetState();
}

class _MediaCardWidgetState extends State<MediaCardWidget>
    with SingleTickerProviderStateMixin {
  late AnimationController _rotationController;
  late MediaState _media;
  StreamSubscription<MediaState>? _mediaSubscription;

  @override
  void initState() {
    super.initState();
    _media = widget.daemonService.currentMedia;
    _rotationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    );

    if (_media.isPlaying) {
      _rotationController.repeat();
    }

    _mediaSubscription = widget.daemonService.mediaEvents.listen((media) {
      if (mounted) {
        setState(() {
          _media = media;
        });
        if (media.isPlaying) {
          if (!_rotationController.isAnimating) {
            _rotationController.repeat();
          }
        } else {
          _rotationController.stop();
        }
      }
    });
  }

  @override
  void dispose() {
    _mediaSubscription?.cancel();
    _rotationController.dispose();
    super.dispose();
  }

  String _formatDuration(int ms) {
    final totalSec = ms ~/ 1000;
    final minutes = totalSec ~/ 60;
    final seconds = totalSec % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final progress = (_media.durationMs > 0)
        ? (_media.progressMs / _media.durationMs).clamp(0.0, 1.0)
        : 0.0;

    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Vinyl Record Disc
          AnimatedBuilder(
            animation: _rotationController,
            builder: (context, child) {
              return Transform.rotate(
                angle: _rotationController.value * 2 * math.pi,
                child: child,
              );
            },
            child: Container(
              width: 130,
              height: 130,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const RadialGradient(
                  colors: [
                    Color(0xFF1DB954), // Spotify Green center
                    Color(0xFF121212),
                    Color(0xFF242424),
                    Colors.black,
                  ],
                  stops: [0.25, 0.55, 0.85, 1.0],
                ),
                boxShadow: [
                  BoxShadow(
                    color: _media.isPlaying
                        ? const Color(0xFF1DB954).withOpacity(0.35)
                        : Colors.transparent,
                    blurRadius: 24,
                    spreadRadius: 2,
                  ),
                ],
              ),
              child: const Center(
                child: Icon(
                  Icons.music_note,
                  color: Colors.white,
                  size: 32,
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),

          // Track Title
          Text(
            _media.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 18,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(height: 4),

          // Artist
          Text(
            _media.artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withOpacity(0.6),
              fontSize: 13,
            ),
          ),
          const SizedBox(height: 14),

          // Progress Bar
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 48.0),
            child: Column(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: progress,
                    backgroundColor: Colors.white.withOpacity(0.15),
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      Color(0xFF1DB954),
                    ),
                    minHeight: 4,
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _formatDuration(_media.progressMs),
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.4),
                        fontSize: 11,
                      ),
                    ),
                    Text(
                      _formatDuration(_media.durationMs),
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.4),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),

          // Play/Pause Control Buttons
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                icon: const Icon(Icons.skip_previous, color: Colors.white),
                iconSize: 26,
                onPressed: () {
                  widget.daemonService.simulateMediaToggle();
                },
              ),
              const SizedBox(width: 12),
              GestureDetector(
                onTap: () {
                  widget.daemonService.simulateMediaToggle();
                },
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color(0xFF1DB954),
                  ),
                  child: Icon(
                    _media.isPlaying ? Icons.pause : Icons.play_arrow,
                    color: Colors.black,
                    size: 26,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              IconButton(
                icon: const Icon(Icons.skip_next, color: Colors.white),
                iconSize: 26,
                onPressed: () {
                  widget.daemonService.simulateMediaToggle();
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

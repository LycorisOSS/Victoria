//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../models/assistant_state.dart';

class GlowingAssistantBorder extends StatefulWidget {
  final AssistantState state;
  final double cornerRadius;
  final Widget child;

  const GlowingAssistantBorder({
    super.key,
    required this.state,
    this.cornerRadius = 32.0,
    required this.child,
  });

  @override
  State<GlowingAssistantBorder> createState() => _GlowingAssistantBorderState();
}

class _GlowingAssistantBorderState extends State<GlowingAssistantBorder>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  static const List<Color> _googleColors = [
    Color(0xFF4285F4), // Blue
    Color(0xFFEA4335), // Red
    Color(0xFFFBBC05), // Yellow
    Color(0xFF34A853), // Green
    Color(0xFF4285F4), // Wrap to Blue for seamless loop
  ];

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3000),
    );
    if (widget.state != AssistantState.idle) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant GlowingAssistantBorder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.state != widget.state) {
      switch (widget.state) {
        case AssistantState.idle:
          _controller.stop();
          _controller.reset();
          return;
        case AssistantState.listening:
          _controller.duration = const Duration(milliseconds: 2400);
          break;
        case AssistantState.thinking:
          _controller.duration = const Duration(milliseconds: 1000);
          break;
        case AssistantState.speaking:
          _controller.duration = const Duration(milliseconds: 1800);
          break;
      }
      _controller.repeat();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Keep one stable element tree across states so the page subtree is not
    // rebuilt from scratch every time the assistant starts listening.
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return CustomPaint(
          foregroundPainter: widget.state == AssistantState.idle
              ? null
              : _WearOSGlowPainter(
                  animationValue: _controller.value,
                  state: widget.state,
                  cornerRadius: widget.cornerRadius,
                  colors: _googleColors,
                ),
          child: child,
        );
      },
      child: RepaintBoundary(child: widget.child),
    );
  }
}

class _WearOSGlowPainter extends CustomPainter {
  final double animationValue;
  final AssistantState state;
  final double cornerRadius;
  final List<Color> colors;

  _WearOSGlowPainter({
    required this.animationValue,
    required this.state,
    required this.cornerRadius,
    required this.colors,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width == 0 || size.height == 0 || state == AssistantState.idle) return;

    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(
      rect.deflate(4.0),
      Radius.circular(cornerRadius),
    );

    // Dynamic brightness & pulse based on state
    final double pulse = math.sin(animationValue * 2 * math.pi);
    double baseOpacity;
    double strokeWidth;

    switch (state) {
      case AssistantState.idle:
        return;
      case AssistantState.listening:
        baseOpacity = 0.85 + 0.15 * pulse.abs();
        strokeWidth = 4.0 + 1.0 * pulse.abs();
        break;
      case AssistantState.thinking:
        baseOpacity = 1.0;
        strokeWidth = 4.5;
        break;
      case AssistantState.speaking:
        baseOpacity = 0.80 + 0.20 * pulse.abs();
        strokeWidth = 3.5 + 1.5 * pulse.abs();
        break;
    }

    final rotationAngle = animationValue * 2 * math.pi;

    final gradient = SweepGradient(
      colors: colors,
      startAngle: 0.0,
      endAngle: 2 * math.pi,
      transform: GradientRotation(rotationAngle),
    );

    final shader = gradient.createShader(rect);

    // Multi-pass hardware-accelerated beam glow (Zero GPU MaskFilter blur overhead)
    // Layer 1: Wide outer soft halo
    final haloPaint = Paint()
      ..shader = shader
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth * 2.4
      ..color = Colors.white.withOpacity(baseOpacity * 0.25);
    canvas.drawRRect(rrect, haloPaint);

    // Layer 2: Mid bloom beam
    final midPaint = Paint()
      ..shader = shader
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth * 1.5
      ..color = Colors.white.withOpacity(baseOpacity * 0.45);
    canvas.drawRRect(rrect, midPaint);

    // Layer 3: Sharp core beam
    final corePaint = Paint()
      ..shader = shader
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = Colors.white.withOpacity(baseOpacity);
    canvas.drawRRect(rrect, corePaint);
  }

  @override
  bool shouldRepaint(covariant _WearOSGlowPainter oldDelegate) {
    return oldDelegate.animationValue != animationValue ||
        oldDelegate.state != state;
  }
}

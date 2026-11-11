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
    with TickerProviderStateMixin {
  static const _rotationPeriod = Duration(milliseconds: 6000);
  static const _pulsePeriod = Duration(milliseconds: 2400);
  static const _fadeDuration = Duration(milliseconds: 420);

  late final AnimationController _rotation;
  late final AnimationController _pulse;
  late final AnimationController _fade;
  late final Listenable _repaint;
  AssistantState _lastActiveState = AssistantState.listening;

  @override
  void initState() {
    super.initState();
    _rotation = AnimationController(vsync: this, duration: _rotationPeriod);
    _pulse = AnimationController(vsync: this, duration: _pulsePeriod);
    _fade = AnimationController(vsync: this, duration: _fadeDuration);
    _repaint = Listenable.merge([_rotation, _pulse, _fade]);
    _fade.addStatusListener(_onFadeStatus);

    if (widget.state != AssistantState.idle) {
      _lastActiveState = widget.state;
      _fade.value = 1.0;
      _rotation.repeat();
      _pulse.repeat();
    }
  }

  void _onFadeStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed &&
        widget.state == AssistantState.idle) {
      _rotation.stop();
      _pulse.stop();
    }
  }

  @override
  void didUpdateWidget(covariant GlowingAssistantBorder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.state != AssistantState.idle) {
      _lastActiveState = widget.state;
    }
    if (oldWidget.state == widget.state) return;

    if (widget.state == AssistantState.idle) {
      _fade.reverse();
      return;
    }

    if (!_rotation.isAnimating) _rotation.repeat();
    if (!_pulse.isAnimating) _pulse.repeat();
    _fade.forward();
  }

  @override
  void dispose() {
    _fade.removeStatusListener(_onFadeStatus);
    _rotation.dispose();
    _pulse.dispose();
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Keep one stable element tree across states so the page subtree is not
    // rebuilt from scratch every time the assistant starts listening.
    return AnimatedBuilder(
      animation: _repaint,
      builder: (context, child) {
        return CustomPaint(
          foregroundPainter: _AssistantGlowPainter(
            rotation: _rotation.value,
            pulse: _pulse.value,
            intensity: _fade.value,
            state: widget.state == AssistantState.idle
                ? _lastActiveState
                : widget.state,
            cornerRadius: widget.cornerRadius,
          ),
          child: child,
        );
      },
      child: RepaintBoundary(child: widget.child),
    );
  }
}

class _AssistantGlowPainter extends CustomPainter {
  final double rotation;
  final double pulse;
  final double intensity;
  final AssistantState state;
  final double cornerRadius;

  _AssistantGlowPainter({
    required this.rotation,
    required this.pulse,
    required this.intensity,
    required this.state,
    required this.cornerRadius,
  });

  static const _blue = Color(0xFF4285F4);
  static const _red = Color(0xFFEA4335);
  static const _yellow = Color(0xFFFBBC05);
  static const _green = Color(0xFF34A853);

  // Duplicated stops keep each brand color readable while blending softly
  // through the gaps, instead of a hard four-color stripe.
  static const _colors = <Color>[
    _blue,
    _blue,
    _red,
    _red,
    _yellow,
    _yellow,
    _green,
    _green,
    _blue,
  ];
  static const _stops = <double>[
    0.0,
    0.08,
    0.30,
    0.38,
    0.54,
    0.62,
    0.78,
    0.86,
    1.0,
  ];

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || intensity <= 0.001) {
      return;
    }
    if (state == AssistantState.idle) return;

    final breath = 0.5 + 0.5 * math.sin(pulse * 2 * math.pi);
    final angle = rotation * 2 * math.pi;

    double baseAlpha = 0.0;
    double haloAlpha = 0.0;
    double glint = 0.0;
    double coreWidth = 0.0;
    double secondaryGlint = 0.0;

    switch (state) {
      case AssistantState.idle:
        return;
      case AssistantState.listening:
        baseAlpha = 0.80 + 0.12 * breath;
        haloAlpha = 0.16 + 0.10 * breath;
        glint = 0.50 + 0.25 * breath;
        secondaryGlint = 0.12;
        coreWidth = 3.0 + 0.7 * breath;
        break;
      case AssistantState.thinking:
        baseAlpha = 0.92;
        haloAlpha = 0.22;
        glint = 0.62;
        secondaryGlint = 0.38;
        coreWidth = 3.3;
        break;
      case AssistantState.speaking:
        baseAlpha = 0.76 + 0.10 * breath;
        haloAlpha = 0.14 + 0.08 * breath;
        glint = 0.30 + 0.16 * breath;
        secondaryGlint = 0.10;
        coreWidth = 2.7 + 0.5 * breath;
        break;
    }

    baseAlpha *= intensity;
    haloAlpha *= intensity;
    glint *= intensity;
    secondaryGlint *= intensity;

    final rect = Offset.zero & size;
    final outer = RRect.fromRectAndRadius(
      rect.deflate(6.0),
      Radius.circular(math.max(cornerRadius - 6.0, 10.0)),
    );
    final inner = RRect.fromRectAndRadius(
      rect.deflate(10.0),
      Radius.circular(math.max(cornerRadius - 10.0, 8.0)),
    );

    final paint = Paint()..style = PaintingStyle.stroke;

    // Wide ambient halo.
    paint
      ..shader = _sweepShader(rect, angle, haloAlpha)
      ..strokeWidth = coreWidth * 3.0;
    canvas.drawRRect(outer, paint);

    // Mid bloom.
    paint
      ..shader = _sweepShader(rect, angle, baseAlpha * 0.42)
      ..strokeWidth = coreWidth * 1.7;
    canvas.drawRRect(outer, paint);

    // Crisp color ring.
    paint
      ..shader = _sweepShader(rect, angle, baseAlpha)
      ..strokeWidth = coreWidth;
    canvas.drawRRect(outer, paint);

    // Traveling Assistant glint.
    paint
      ..shader = _glintShader(
        rect,
        angle + 0.65,
        glint,
        secondaryGlint,
      )
      ..strokeWidth = coreWidth * 1.05;
    canvas.drawRRect(outer, paint);

    // Faint inner hairline for depth.
    paint
      ..shader = null
      ..color = Colors.white.withValues(alpha: 0.10 * intensity)
      ..strokeWidth = 1.0;
    canvas.drawRRect(inner, paint);
  }

  Shader _sweepShader(Rect rect, double angle, double alpha) {
    return SweepGradient(
      colors: [for (final color in _colors) color.withValues(alpha: alpha)],
      stops: _stops,
      transform: GradientRotation(angle),
    ).createShader(rect);
  }

  Shader _glintShader(
    Rect rect,
    double angle,
    double primaryAlpha,
    double secondaryAlpha,
  ) {
    final clear = Colors.white.withValues(alpha: 0.0);
    return SweepGradient(
      colors: [
        clear,
        Colors.white.withValues(alpha: primaryAlpha),
        clear,
        clear,
        Colors.white.withValues(alpha: secondaryAlpha),
        clear,
      ],
      stops: const [0.0, 0.055, 0.13, 0.46, 0.53, 0.61],
      transform: GradientRotation(angle),
    ).createShader(rect);
  }

  @override
  bool shouldRepaint(covariant _AssistantGlowPainter oldDelegate) {
    return oldDelegate.rotation != rotation ||
        oldDelegate.pulse != pulse ||
        oldDelegate.intensity != intensity ||
        oldDelegate.state != state ||
        oldDelegate.cornerRadius != cornerRadius;
  }
}

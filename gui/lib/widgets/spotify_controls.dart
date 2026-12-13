//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

part of 'spotify.dart';

class _SquigglySeekBar extends StatefulWidget {
  final double value;
  final bool isPlaying;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  const _SquigglySeekBar({
    required this.value,
    required this.isPlaying,
    this.onChanged,
    this.onChangeEnd,
  });

  @override
  State<_SquigglySeekBar> createState() => _SquigglySeekBarState();
}

class _SquigglySeekBarState extends State<_SquigglySeekBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _phaseController;
  double? _dragValue;

  @override
  void initState() {
    super.initState();
    _phaseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    if (widget.isPlaying) {
      _phaseController.repeat();
    }
  }

  @override
  void didUpdateWidget(_SquigglySeekBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying != oldWidget.isPlaying) {
      if (widget.isPlaying) {
        _phaseController.repeat();
      } else {
        _phaseController.stop();
      }
    }
  }

  @override
  void dispose() {
    _phaseController.dispose();
    super.dispose();
  }

  double _fractionForLocalDx(double dx, double width) {
    const pad = 8.0;
    final usable = (width - pad * 2).clamp(1.0, double.infinity);
    return ((dx - pad) / usable).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onChanged != null;
    final shown = (_dragValue ?? widget.value).clamp(0.0, 1.0);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return Semantics(
          slider: true,
          enabled: enabled,
          label: 'Seek playback',
          value: '${(shown * 100).round()}%',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: !enabled
                ? null
                : (details) {
                    final v = _fractionForLocalDx(
                      details.localPosition.dx,
                      width,
                    );
                    widget.onChanged?.call(v);
                    widget.onChangeEnd?.call(v);
                  },
            onHorizontalDragStart: !enabled
                ? null
                : (details) {
                    final v = _fractionForLocalDx(
                      details.localPosition.dx,
                      width,
                    );
                    setState(() => _dragValue = v);
                    widget.onChanged?.call(v);
                  },
            onHorizontalDragUpdate: !enabled
                ? null
                : (details) {
                    final v = _fractionForLocalDx(
                      details.localPosition.dx,
                      width,
                    );
                    setState(() => _dragValue = v);
                    widget.onChanged?.call(v);
                  },
            onHorizontalDragEnd: !enabled
                ? null
                : (_) {
                    final v = _dragValue ?? shown;
                    setState(() => _dragValue = null);
                    widget.onChangeEnd?.call(v);
                  },
            child: SizedBox(
              height: 48,
              child: RepaintBoundary(
                child: CustomPaint(
                  size: Size(width, 48),
                  painter: _SquigglySeekBarPainter(
                    value: shown,
                    phaseAnimation: _phaseController,
                    amplitude: widget.isPlaying ? 3.2 : 0.0,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SquigglySeekBarPainter extends CustomPainter {
  static final Paint _inactivePaint = Paint()
    ..color = Colors.white.withValues(alpha: 0.28)
    ..strokeWidth = 3.5
    ..strokeCap = StrokeCap.round
    ..style = PaintingStyle.stroke;

  static final Paint _activePaint = Paint()
    ..color = Colors.white
    ..strokeWidth = 3.5
    ..strokeCap = StrokeCap.round
    ..style = PaintingStyle.stroke;

  static final Paint _thumbPaint = Paint()
    ..color = Colors.white
    ..style = PaintingStyle.fill;

  final double value;
  final Animation<double> phaseAnimation;
  final double amplitude;

  _SquigglySeekBarPainter({
    required this.value,
    required this.phaseAnimation,
    required this.amplitude,
  }) : super(repaint: phaseAnimation);

  @override
  void paint(Canvas canvas, Size size) {
    final phase = phaseAnimation.value * 2 * math.pi;
    const pad = 8.0;
    final startX = pad;
    final endX = size.width - pad;
    final trackWidth = (endX - startX).clamp(1.0, double.infinity);
    final thumbX = startX + trackWidth * value;
    final centerY = size.height / 2;

    if (thumbX < endX - 6) {
      canvas.drawLine(
        Offset(thumbX + 6, centerY),
        Offset(endX, centerY),
        _inactivePaint,
      );
    }

    if (thumbX > startX + 2) {
      final path = Path();
      final activeEnd = (thumbX - 5).clamp(startX, endX);
      const wavelength = 24.0;
      for (double x = startX; x <= activeEnd; x += 4.0) {
        final y =
            centerY +
            amplitude *
                math.sin(((x - startX) / wavelength) * 2 * math.pi - phase);
        if (x == startX) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(path, _activePaint);
    }

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(thumbX, centerY), width: 5, height: 18),
        const Radius.circular(3),
      ),
      _thumbPaint,
    );
  }

  @override
  bool shouldRepaint(_SquigglySeekBarPainter oldDelegate) {
    return oldDelegate.value != value ||
        oldDelegate.phaseAnimation != phaseAnimation ||
        oldDelegate.amplitude != amplitude;
  }
}

class _SpotifyPressable extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;

  const _SpotifyPressable({required this.child, this.onTap});

  @override
  State<_SpotifyPressable> createState() => _SpotifyPressableState();
}

class _SpotifyPressableState extends State<_SpotifyPressable> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: widget.onTap != null,
      child: AnimatedScale(
        scale: _pressed ? 0.96 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOutCubic,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onHighlightChanged: widget.onTap == null
                ? null
                : (highlighted) {
                    if (_pressed != highlighted) {
                      setState(() => _pressed = highlighted);
                    }
                  },
            onTap: widget.onTap,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class _LyricLineItem extends StatelessWidget {
  final String text;
  final bool isActive;
  final double targetOpacity;
  final double targetDy;
  final VoidCallback? onTap;

  const _LyricLineItem({
    required this.text,
    required this.isActive,
    required this.targetOpacity,
    required this.targetDy,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final inactiveAlpha = targetOpacity.clamp(0.24, 0.95);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 72),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(end: isActive ? 1.0 : 0.0),
                duration: const Duration(milliseconds: 360),
                curve: Curves.easeOutBack,
                builder: (context, t, _) {
                  final scale = 0.93 + 0.12 * t;
                  final dy = targetDy * (1.0 - t);
                  final alpha = (inactiveAlpha + (1.0 - inactiveAlpha) * t)
                      .clamp(0.24, 1.0);
                  return Transform(
                    alignment: Alignment.centerLeft,
                    transform: Matrix4.translationValues(0.0, dy, 0.0)
                      ..scaleByDouble(scale, scale, 1.0, 1.0),
                    child: Text(
                      text,
                      style: TextStyle(
                        fontFamily: 'GoogleSansFlex',
                        fontSize: 30,
                        height: 1.28,
                        color: Colors.white.withValues(alpha: alpha),
                        fontWeight: isActive
                            ? FontWeight.w800
                            : FontWeight.w600,
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

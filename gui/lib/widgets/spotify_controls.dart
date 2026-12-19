//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

part of 'spotify.dart';

class _SquigglySeekBar extends StatefulWidget {
  final double value;
  final bool isPlaying;
  final double height;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;

  const _SquigglySeekBar({
    required this.value,
    required this.isPlaying,
    this.height = 40,
    this.onChanged,
    this.onChangeEnd,
  });

  @override
  State<_SquigglySeekBar> createState() => _SquigglySeekBarState();
}

class _SquigglySeekBarState extends State<_SquigglySeekBar> {
  double? _dragValue;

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
              height: widget.height,
              child: RepaintBoundary(
                child: CustomPaint(
                  size: Size(width, widget.height),
                  painter: _PillSeekBarPainter(
                    value: shown,
                    isDragging: _dragValue != null,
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

class _PillSeekBarPainter extends CustomPainter {
  static final Paint _inactivePaint = Paint()
    ..color = Colors.white.withValues(alpha: 0.24)
    ..style = PaintingStyle.fill;

  static final Paint _activePaint = Paint()
    ..color = Colors.white.withValues(alpha: 0.95)
    ..style = PaintingStyle.fill;

  static final Paint _thumbShadowPaint = Paint()
    ..color = Colors.black.withValues(alpha: 0.35)
    ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.0);

  static final Paint _thumbPaint = Paint()
    ..color = Colors.white
    ..style = PaintingStyle.fill;

  final double value;
  final bool isDragging;

  const _PillSeekBarPainter({required this.value, required this.isDragging});

  @override
  void paint(Canvas canvas, Size size) {
    const pad = 10.0;
    final startX = pad;
    final endX = size.width - pad;
    final trackWidth = (endX - startX).clamp(1.0, double.infinity);
    final thumbX = startX + trackWidth * value;
    final centerY = size.height / 2;
    final trackHeight = isDragging ? 8.0 : 6.0;
    final trackRadius = Radius.circular(trackHeight / 2);

    // Full capsule background track (Apple Music / Material pill style)
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(
          startX,
          centerY - trackHeight / 2,
          endX,
          centerY + trackHeight / 2,
        ),
        trackRadius,
      ),
      _inactivePaint,
    );

    // Filled capsule progress track
    if (thumbX > startX + 0.5) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTRB(
            startX,
            centerY - trackHeight / 2,
            thumbX,
            centerY + trackHeight / 2,
          ),
          trackRadius,
        ),
        _activePaint,
      );
    }

    // Circular thumb indicator matching the Material volume slider
    final thumbRadius = isDragging ? 8.5 : 6.5;
    canvas.drawCircle(
      Offset(thumbX, centerY + 1),
      thumbRadius,
      _thumbShadowPaint,
    );
    canvas.drawCircle(Offset(thumbX, centerY), thumbRadius, _thumbPaint);
  }

  @override
  bool shouldRepaint(_PillSeekBarPainter oldDelegate) {
    return oldDelegate.value != value || oldDelegate.isDragging != isDragging;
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
  final double fontSize;
  final double minHeight;
  final VoidCallback? onTap;

  const _LyricLineItem({
    required this.text,
    required this.isActive,
    required this.targetOpacity,
    required this.targetDy,
    this.fontSize = 24,
    this.minHeight = 56,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final textColor = Colors.white.withValues(
      alpha: isActive ? 1.0 : targetOpacity.clamp(0.28, 0.72),
    );
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TweenAnimationBuilder<double>(
                tween: Tween<double>(end: isActive ? 1.0 : 0.0),
                duration: const Duration(milliseconds: 340),
                curve: Curves.easeOutBack,
                child: Text(
                  text,
                  style: TextStyle(
                    fontFamily: 'GoogleSansFlex',
                    fontSize: fontSize,
                    height: 1.24,
                    color: textColor,
                    fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
                  ),
                ),
                builder: (context, t, child) {
                  final scale = 0.94 + 0.08 * t;
                  final dy = targetDy * (1.0 - t);
                  return Transform(
                    alignment: Alignment.centerLeft,
                    transform: Matrix4.translationValues(0.0, dy, 0.0)
                      ..scaleByDouble(scale, scale, 1.0, 1.0),
                    child: child,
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

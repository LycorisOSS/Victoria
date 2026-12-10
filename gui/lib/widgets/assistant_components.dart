//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

part of 'assistant_screen.dart';

class _GlassPill extends StatelessWidget {
  final Widget child;
  final IconData? icon;
  final Color? iconColor;
  final VoidCallback? onTap;

  const _GlassPill({
    required this.child,
    this.icon,
    this.iconColor,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = BorderRadius.circular(24);
    final content = ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 14, color: iconColor ?? scheme.onSurfaceVariant),
              const SizedBox(width: 6),
            ],
            Flexible(child: child),
          ],
        ),
      ),
    );

    final pill = Material(
      color: scheme.surfaceContainerHigh.withValues(alpha: 0.92),
      shape: RoundedRectangleBorder(
        borderRadius: radius,
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: onTap == null
          ? content
          : InkWell(onTap: onTap, borderRadius: radius, child: content),
    );

    if (onTap == null) return pill;
    return Semantics(button: true, child: pill);
  }
}

class _TimerPill extends StatefulWidget {
  final DaemonService daemonService;
  final VoidCallback onTap;

  const _TimerPill({required this.daemonService, required this.onTap});

  @override
  State<_TimerPill> createState() => _TimerPillState();
}

class _TimerPillState extends State<_TimerPill> {
  late List<ActiveTimer> _timers;
  StreamSubscription<List<ActiveTimer>>? _subscription;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _timers = widget.daemonService.timers;
    _subscription = widget.daemonService.timerEvents.listen((timers) {
      if (!mounted) return;
      setState(() => _timers = timers);
      _syncTicker();
    });
    _syncTicker();
  }

  void _syncTicker() {
    if (_timers.isEmpty) {
      _ticker?.cancel();
      _ticker = null;
      return;
    }
    _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && TickerMode.of(context)) setState(() {});
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _ticker?.cancel();
    super.dispose();
  }

  String _formatRemaining(int seconds) => _formatTimerRemaining(seconds);

  @override
  Widget build(BuildContext context) {
    if (_timers.isEmpty) return const SizedBox.shrink();

    var nearest = _timers.first;
    for (final timer in _timers) {
      if (timer.triggerAtEpoch < nearest.triggerAtEpoch) {
        nearest = timer;
      }
    }

    final remaining = nearest.remainingSeconds(DateTime.now());
    final extra = _timers.length > 1 ? '  +${_timers.length - 1}' : '';

    return RepaintBoundary(
      child: _GlassPill(
        icon: Icons.timer_outlined,
        iconColor: DaqiaoTheme.googleYellow,
        onTap: widget.onTap,
        child: Text(
          '${_formatRemaining(remaining)}$extra',
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: Theme.of(context).colorScheme.onSurface.withValues(
              alpha: 0.92,
            ),
            fontWeight: FontWeight.w600,
            letterSpacing: 0.4,
            fontFeatures: const [ui.FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

String _formatTimerRemaining(int seconds) {
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  final secs = seconds % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = secs.toString().padLeft(2, '0');
  if (hours > 0) {
    return '${hours.toString().padLeft(2, '0')}:$mm:$ss';
  }
  return '$mm:$ss';
}

class _TimerSheet extends StatefulWidget {
  final DaemonService daemonService;

  const _TimerSheet({required this.daemonService});

  @override
  State<_TimerSheet> createState() => _TimerSheetState();
}

class _TimerSheetState extends State<_TimerSheet> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && TickerMode.of(context)) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return StreamBuilder<List<ActiveTimer>>(
      stream: widget.daemonService.timerEvents,
      initialData: widget.daemonService.timers,
      builder: (context, snapshot) {
        final timers = snapshot.data ?? const <ActiveTimer>[];
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Timers',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final minutes in const [1, 5, 10, 15, 30])
                      ActionChip(
                        avatar: const Icon(Icons.add, size: 16),
                        label: Text('$minutes min'),
                        onPressed: () =>
                            widget.daemonService.setTimer(minutes * 60),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                if (timers.isEmpty)
                  Text(
                    'No active timers',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  )
                else
                  for (final timer in timers)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.timer_outlined,
                        color: DaqiaoTheme.googleYellow,
                      ),
                      title: Text(timer.label),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _formatTimerRemaining(
                              timer.remainingSeconds(DateTime.now()),
                            ),
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontFeatures: const [
                                ui.FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close, size: 18),
                            tooltip: 'Cancel',
                            onPressed: () =>
                                widget.daemonService.cancelTimer(timer.id),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _AmbientClock extends StatefulWidget {
  final String language;

  const _AmbientClock({required this.language});

  @override
  State<_AmbientClock> createState() => _AmbientClockState();
}

class _AmbientClockState extends State<_AmbientClock> {
  late DateTime _now;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    _scheduleTick();
  }

  void _scheduleTick() {
    _timer?.cancel();
    final now = DateTime.now();
    final nextMinute = DateTime(
      now.year,
      now.month,
      now.day,
      now.hour,
      now.minute + 1,
    );
    _timer = Timer(nextMinute.difference(now), () {
      if (!mounted) return;
      setState(() => _now = DateTime.now());
      _scheduleTick();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String _formatTime(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  String _formatDate(DateTime dt) {
    final isVi = widget.language == 'vi-VN';
    const viDays = [
      'Thứ Hai',
      'Thứ Ba',
      'Thứ Tư',
      'Thứ Năm',
      'Thứ Sáu',
      'Thứ Bảy',
      'Chủ Nhật',
    ];
    const enDays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const enMonths = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];

    final weekday = dt.weekday - 1;
    if (isVi) {
      return '${viDays[weekday]}, ${dt.day} thg ${dt.month}';
    }
    return '${enDays[weekday]}, ${enMonths[dt.month - 1]} ${dt.day}';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _formatTime(_now),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 72,
            fontWeight: FontWeight.w300,
            letterSpacing: -2.5,
            height: 0.95,
            shadows: [
              Shadow(
                color: Colors.black87,
                offset: Offset(0, 1),
                blurRadius: 2,
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Text(
          _formatDate(_now),
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.9),
            fontSize: 15,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.2,
            shadows: const [
              Shadow(
                color: Colors.black87,
                offset: Offset(0, 1),
                blurRadius: 2,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ListeningWaveform extends StatefulWidget {
  const _ListeningWaveform();

  @override
  State<_ListeningWaveform> createState() => _ListeningWaveformState();
}

class _ListeningWaveformState extends State<_ListeningWaveform>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        size: const Size(72, 40),
        painter: _WaveformPainter(_controller),
      ),
    );
  }
}

class _WaveformPainter extends CustomPainter {
  final Animation<double> animation;

  _WaveformPainter(this.animation) : super(repaint: animation);

  static const _barCount = 7;
  static const _barWidth = 4.5;
  static const _gap = 5.0;

  @override
  void paint(Canvas canvas, Size size) {
    final totalWidth = _barCount * _barWidth + (_barCount - 1) * _gap;
    final startX = (size.width - totalWidth) / 2;
    final progress = animation.value;
    final rect = Offset.zero & size;

    final colors = DaqiaoTheme.googleColors;
    final glowShader = LinearGradient(
      colors: [for (final color in colors) color.withValues(alpha: 0.14)],
      stops: const [0.0, 0.34, 0.66, 1.0],
    ).createShader(rect);
    final coreShader = LinearGradient(
      colors: colors,
      stops: const [0.0, 0.34, 0.66, 1.0],
    ).createShader(rect);

    final glowPaint = Paint()
      ..style = PaintingStyle.fill
      ..shader = glowShader;
    final corePaint = Paint()
      ..style = PaintingStyle.fill
      ..shader = coreShader;

    for (var i = 0; i < _barCount; i++) {
      final phase = progress * 2 * math.pi + i * 0.62;
      final energy = 0.24 + 0.64 * (0.5 + 0.5 * math.sin(phase));
      final height = size.height * energy;
      final x = startX + i * (_barWidth + _gap);
      final radius = Radius.circular(_barWidth / 2);

      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            x - 2.0,
            (size.height - height) / 2 - 2.0,
            _barWidth + 4.0,
            height + 4.0,
          ),
          Radius.circular((_barWidth + 4.0) / 2),
        ),
        glowPaint,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, (size.height - height) / 2, _barWidth, height),
          radius,
        ),
        corePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) {
    return oldDelegate.animation != animation;
  }
}

class _ConnectionPill extends StatelessWidget {
  final DaemonService daemonService;

  const _ConnectionPill({required this.daemonService});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: daemonService.connection,
      builder: (context, connected, _) {
        return _GlassPill(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: connected
                      ? DaqiaoTheme.googleGreen
                      : DaqiaoTheme.googleYellow,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                connected ? 'Connected' : 'Standalone',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.75),
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.3,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

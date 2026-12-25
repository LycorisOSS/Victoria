//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Google Nest Hub-style weather report card with animated weather artwork,
/// an hourly temperature spline curve, and a 5-day forecast footer.
class WeatherForecastCard extends StatefulWidget {
  final Map<String, dynamic> card;
  final bool compact;

  const WeatherForecastCard({
    super.key,
    required this.card,
    this.compact = false,
  });

  @override
  State<WeatherForecastCard> createState() => _WeatherForecastCardState();
}

class _WeatherForecastCardState extends State<WeatherForecastCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _floatCtrl;
  int _selectedDay = 0;
  int _selectedHour = 0;

  @override
  void initState() {
    super.initState();
    _selectedDay = (widget.card['highlight_day'] as num?)?.toInt() ?? 0;
    _floatCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3200),
    )..repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant WeatherForecastCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.card != widget.card) {
      _selectedDay = (widget.card['highlight_day'] as num?)?.toInt() ?? 0;
      _selectedHour = 0;
    }
  }

  @override
  void dispose() {
    _floatCtrl.dispose();
    super.dispose();
  }

  static ({IconData icon, Color color}) _wmoVisual(int code) {
    if (code == 0) {
      return (icon: Icons.wb_sunny_rounded, color: const Color(0xFFFFD54F));
    }
    if (code <= 2) {
      return (icon: Icons.wb_cloudy_rounded, color: const Color(0xFFFFE082));
    }
    if (code == 3) {
      return (icon: Icons.cloud_rounded, color: const Color(0xFFD7E2EE));
    }
    if (code == 45 || code == 48) {
      return (icon: Icons.foggy, color: const Color(0xFFCFD8DC));
    }
    if (code >= 71 && code <= 77) {
      return (icon: Icons.ac_unit_rounded, color: const Color(0xFF9BE7FF));
    }
    if (code >= 95) {
      return (icon: Icons.thunderstorm_rounded, color: const Color(0xFFFFCA68));
    }
    return (icon: Icons.water_drop_rounded, color: const Color(0xFF7CC4FF));
  }

  static List<Color> _nestSkyGradient(int code) {
    if (code == 0 || code == 1) {
      return const [Color(0xFF1A73E8), Color(0xFF1B4F9C), Color(0xFF13294B)];
    }
    if (code == 2) {
      return const [Color(0xFF2B6CB0), Color(0xFF1E3A5F), Color(0xFF132238)];
    }
    if (code >= 95) {
      return const [Color(0xFF322659), Color(0xFF1F2342), Color(0xFF121626)];
    }
    if (code >= 51 && code <= 82) {
      return const [Color(0xFF2A4A6F), Color(0xFF1C304B), Color(0xFF121C2B)];
    }
    return const [Color(0xFF334E68), Color(0xFF1F3247), Color(0xFF141E2B)];
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final card = widget.card;
    final compact = widget.compact;

    final location = (card['location'] as String?) ?? 'Weather';
    final unit = (card['unit'] as String?) ?? '°C';
    final highlightDay = (card['highlight_day'] as num?)?.toInt() ?? 0;
    final current = card['current'] is Map
        ? Map<String, dynamic>.from(card['current'] as Map)
        : const <String, dynamic>{};
    final rawDays = card['days'] is List ? (card['days'] as List) : const [];
    final days = rawDays
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
    final rawHourly = card['hourly'] is List
        ? (card['hourly'] as List)
        : const [];
    final hourly = rawHourly
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .take(6)
        .toList();

    final curTemp = (current['temp'] as num?)?.round() ?? 0;
    final curHumidity = (current['humidity'] as num?)?.toInt() ?? 0;
    final curWind = (current['wind'] as num?)?.round() ?? 0;
    final windUnit = (current['wind_unit'] as String?) ?? 'km/h';
    final curCode = (current['weather_code'] as num?)?.toInt() ?? 0;
    final curCond = (current['condition'] as String?) ?? '';

    final clampedDay = days.isEmpty
        ? 0
        : _selectedDay.clamp(0, days.length - 1);
    final clampedHour = hourly.isEmpty
        ? 0
        : _selectedHour.clamp(0, hourly.length - 1);
    final activeDay = days.isNotEmpty ? days[clampedDay] : null;
    final activeHour = hourly.isNotEmpty ? hourly[clampedHour] : null;

    // Hero adapts smoothly to whichever day pill or hour point the user taps.
    final int heroTemp;
    final int heroCode;
    final String heroCond;
    final String heroSubline;
    if (clampedDay > 0 && activeDay != null) {
      heroTemp = (activeDay['high'] as num?)?.round() ?? curTemp;
      heroCode = (activeDay['weather_code'] as num?)?.toInt() ?? curCode;
      heroCond = (activeDay['condition'] as String?) ?? curCond;
      final rainP = (activeDay['rain_prob'] as num?)?.toInt() ?? 0;
      final dLbl = (activeDay['label'] as String?) ?? '';
      heroSubline = '$dLbl  •  Rain $rainP%';
    } else if (clampedHour > 0 && activeHour != null) {
      heroTemp = (activeHour['temp'] as num?)?.round() ?? curTemp;
      heroCode = (activeHour['weather_code'] as num?)?.toInt() ?? curCode;
      heroCond = curCond;
      final rainP = (activeHour['rain_prob'] as num?)?.toInt() ?? 0;
      final hLbl = (activeHour['time'] as String?) ?? '';
      heroSubline = '$hLbl  •  Rain $rainP%';
    } else {
      heroTemp = curTemp;
      heroCode = curCode;
      heroCond = curCond;
      heroSubline = '$curHumidity%  •  $curWind $windUnit';
    }

    final todayHigh = activeDay != null
        ? (activeDay['high'] as num?)?.round() ?? curTemp
        : curTemp;
    final todayLow = activeDay != null
        ? (activeDay['low'] as num?)?.round() ?? curTemp
        : curTemp;

    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      builder: (context, progress, child) {
        return Opacity(
          opacity: progress,
          child: Transform.translate(
            offset: Offset(0, (1.0 - progress) * 16),
            child: child,
          ),
        );
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: _nestSkyGradient(heroCode),
          ),
          borderRadius: BorderRadius.circular(compact ? 20 : 24),
          boxShadow: const [
            BoxShadow(
              color: Color(0x44000000),
              blurRadius: 18,
              offset: Offset(0, 8),
            ),
          ],
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.14),
            width: 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            compact ? 16 : 22,
            compact ? 14 : 18,
            compact ? 16 : 22,
            compact ? 12 : 16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top Nest-style hero section: Location + Big Temp + Floating Weather Art
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.location_on_rounded,
                              size: 14,
                              color: Color(0xFFD6E6FF),
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                location,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.1,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AnimatedSwitcher(
                              duration: const Duration(milliseconds: 220),
                              child: Text(
                                '$heroTemp°',
                                key: ValueKey(
                                  'temp_${clampedDay}_$clampedHour',
                                ),
                                style: TextStyle(
                                  fontSize: compact ? 44 : 58,
                                  height: 1.02,
                                  fontWeight: FontWeight.w300,
                                  color: Colors.white,
                                  letterSpacing: -1.5,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Padding(
                                padding: EdgeInsets.only(top: compact ? 4 : 8),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    if (heroCond.isNotEmpty)
                                      Text(
                                        _capitalize(heroCond),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              color: const Color(0xFFF0F6FF),
                                              fontWeight: FontWeight.w500,
                                            ),
                                      ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'H: $todayHigh$unit  L: $todayLow$unit',
                                      style: theme.textTheme.labelMedium
                                          ?.copyWith(
                                            color: const Color(0xFFCDE0FA),
                                          ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      heroSubline,
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            color: const Color(0xFFA9C4E8),
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  AnimatedBuilder(
                    animation: _floatCtrl,
                    builder: (context, child) {
                      final dy = math.sin(_floatCtrl.value * math.pi) * -4.0;
                      return Transform.translate(
                        offset: Offset(0, dy),
                        child: child,
                      );
                    },
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 260),
                      child: _NestWeatherArtwork(
                        key: ValueKey('art_$heroCode'),
                        code: heroCode,
                        size: compact ? 58 : 74,
                      ),
                    ),
                  ),
                ],
              ),

              // Hourly temperature spline curve (Google Nest Hub signature)
              if (hourly.length >= 2) ...[
                SizedBox(height: compact ? 10 : 14),
                _buildHourlyCurveSection(
                  context,
                  hourly,
                  compact,
                  selectedHour: clampedHour,
                ),
              ],

              // 5-day frosted forecast strip
              if (days.isNotEmpty) ...[
                SizedBox(height: compact ? 10 : 14),
                Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: compact ? 6 : 8,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.08),
                    ),
                  ),
                  child: Row(
                    children: [
                      for (var i = 0; i < days.length; i++)
                        Expanded(
                          child: _buildDayPill(
                            context,
                            days[i],
                            isHighlighted: i == clampedDay,
                            compact: compact,
                            onTap: () {
                              setState(() {
                                _selectedDay = i;
                                _selectedHour = 0;
                              });
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHourlyCurveSection(
    BuildContext context,
    List<Map<String, dynamic>> hourly,
    bool compact, {
    required int selectedHour,
  }) {
    final theme = Theme.of(context);
    final temps = hourly
        .map((s) => (s['temp'] as num?)?.toDouble() ?? 0.0)
        .toList();

    return Container(
      padding: EdgeInsets.fromLTRB(8, compact ? 8 : 10, 8, compact ? 6 : 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Temperature labels aligned above each curve point
          Row(
            children: [
              for (var i = 0; i < hourly.length; i++)
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      setState(() {
                        _selectedDay = 0;
                        _selectedHour = i;
                      });
                    },
                    child: Text(
                      '${temps[i].round()}°',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: i == selectedHour
                            ? Colors.white
                            : const Color(0xFFDCE9FC),
                        fontWeight: i == selectedHour
                            ? FontWeight.w700
                            : FontWeight.w500,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 2),
          // Animated smooth cubic Bézier curve
          SizedBox(
            height: compact ? 28 : 34,
            width: double.infinity,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0.0, end: 1.0),
              duration: const Duration(milliseconds: 650),
              curve: Curves.easeOutCubic,
              builder: (context, reveal, _) {
                return CustomPaint(
                  painter: _HourlyTempCurvePainter(
                    temps: temps,
                    reveal: reveal,
                    selectedIndex: selectedHour,
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 4),
          // Tappable icons + hour labels
          Row(
            children: [
              for (var i = 0; i < hourly.length; i++)
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () {
                      setState(() {
                        _selectedDay = 0;
                        _selectedHour = i;
                      });
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _wmoVisual(
                              (hourly[i]['weather_code'] as num?)?.toInt() ?? 0,
                            ).icon,
                            size: compact ? 14 : 16,
                            color: _wmoVisual(
                              (hourly[i]['weather_code'] as num?)?.toInt() ?? 0,
                            ).color,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            (hourly[i]['time'] as String?) ?? '',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 10,
                              color: i == selectedHour
                                  ? Colors.white
                                  : const Color(0xFFB7CEEC),
                              fontWeight: i == selectedHour
                                  ? FontWeight.w700
                                  : FontWeight.w400,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDayPill(
    BuildContext context,
    Map<String, dynamic> day, {
    required bool isHighlighted,
    required bool compact,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    final label = (day['label'] as String?) ?? '';
    final hi = (day['high'] as num?)?.round() ?? 0;
    final lo = (day['low'] as num?)?.round() ?? 0;
    final code = (day['weather_code'] as num?)?.toInt() ?? 0;
    final rainProb = (day['rain_prob'] as num?)?.toInt() ?? 0;
    final vis = _wmoVisual(code);

    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: EdgeInsets.symmetric(horizontal: 4, vertical: compact ? 5 : 7),
        decoration: BoxDecoration(
          color: isHighlighted
              ? Colors.white.withValues(alpha: 0.20)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          border: isHighlighted
              ? Border.all(color: Colors.white.withValues(alpha: 0.28))
              : null,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: isHighlighted ? Colors.white : const Color(0xFFC8DAF2),
                fontWeight: isHighlighted ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            SizedBox(height: compact ? 3 : 5),
            Icon(vis.icon, color: vis.color, size: compact ? 17 : 20),
            SizedBox(height: compact ? 2 : 4),
            Text(
              rainProb >= 15 ? '$rainProb%' : ' ',
              style: theme.textTheme.labelSmall?.copyWith(
                fontSize: 9.5,
                color: const Color(0xFF90CAF9),
              ),
            ),
            const SizedBox(height: 1),
            Text(
              '$hi° / $lo°',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _capitalize(String s) {
    if (s.isEmpty) return s;
    return s[0].toUpperCase() + s.substring(1);
  }
}

/// Layered glowing Nest Hub-style weather illustration.
class _NestWeatherArtwork extends StatelessWidget {
  final int code;
  final double size;

  const _NestWeatherArtwork({
    super.key,
    required this.code,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    final isSunny = code <= 1;
    final isPartlyCloudy = code == 2;
    final isStorm = code >= 95;
    final isSnow = code >= 71 && code <= 77;
    final isRain = !isStorm && !isSnow && code >= 51;

    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Ambient glow halo
          Container(
            width: size * 0.88,
            height: size * 0.88,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: RadialGradient(
                colors: [
                  (isSunny || isPartlyCloudy
                          ? const Color(0xFFFFD54F)
                          : isStorm
                          ? const Color(0xFFFFB74D)
                          : const Color(0xFF81D4FA))
                      .withValues(alpha: 0.34),
                  Colors.transparent,
                ],
              ),
            ),
          ),
          if (isSunny)
            Container(
              width: size * 0.56,
              height: size * 0.56,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFFFFF176), Color(0xFFFFB300)],
                ),
              ),
            )
          else if (isPartlyCloudy) ...[
            Positioned(
              top: size * 0.12,
              right: size * 0.12,
              child: Container(
                width: size * 0.44,
                height: size * 0.44,
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFFFFF176), Color(0xFFFFB300)],
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: size * 0.14,
              left: size * 0.08,
              child: Icon(
                Icons.cloud_rounded,
                size: size * 0.64,
                color: Colors.white.withValues(alpha: 0.94),
              ),
            ),
          ] else if (isStorm) ...[
            Positioned(
              top: size * 0.10,
              child: Icon(
                Icons.cloud_rounded,
                size: size * 0.66,
                color: const Color(0xFFDDE6F2),
              ),
            ),
            Positioned(
              bottom: size * 0.06,
              child: Icon(
                Icons.bolt_rounded,
                size: size * 0.38,
                color: const Color(0xFFFFD54F),
              ),
            ),
          ] else if (isRain) ...[
            Positioned(
              top: size * 0.08,
              child: Icon(
                Icons.cloud_rounded,
                size: size * 0.64,
                color: const Color(0xFFE3EEF9),
              ),
            ),
            Positioned(
              bottom: size * 0.08,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.water_drop_rounded,
                    size: size * 0.18,
                    color: const Color(0xFF7CC4FF),
                  ),
                  SizedBox(width: size * 0.05),
                  Icon(
                    Icons.water_drop_rounded,
                    size: size * 0.21,
                    color: const Color(0xFF4FC3F7),
                  ),
                  SizedBox(width: size * 0.05),
                  Icon(
                    Icons.water_drop_rounded,
                    size: size * 0.18,
                    color: const Color(0xFF7CC4FF),
                  ),
                ],
              ),
            ),
          ] else if (isSnow)
            Icon(
              Icons.ac_unit_rounded,
              size: size * 0.64,
              color: const Color(0xFFB3E5FC),
            )
          else
            Icon(
              Icons.cloud_rounded,
              size: size * 0.68,
              color: const Color(0xFFE1EAF4),
            ),
        ],
      ),
    );
  }
}

class _HourlyTempCurvePainter extends CustomPainter {
  final List<double> temps;
  final double reveal;
  final int selectedIndex;

  const _HourlyTempCurvePainter({
    required this.temps,
    required this.reveal,
    this.selectedIndex = 0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (temps.length < 2 || size.width <= 0 || size.height <= 0) return;

    final minT = temps.reduce(math.min);
    final maxT = temps.reduce(math.max);
    final span = math.max(1.0, maxT - minT);

    final colW = size.width / temps.length;
    final padY = 6.0;
    final usableH = math.max(4.0, size.height - padY * 2);

    final points = <Offset>[];
    for (var i = 0; i < temps.length; i++) {
      final x = colW * (i + 0.5);
      final norm = (temps[i] - minT) / span;
      final y = size.height - padY - norm * usableH;
      points.add(Offset(x, y));
    }

    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 0; i < points.length - 1; i++) {
      final p0 = points[i];
      final p1 = points[i + 1];
      final midX = (p0.dx + p1.dx) / 2.0;
      path.cubicTo(midX, p0.dy, midX, p1.dy, p1.dx, p1.dy);
    }

    canvas.save();
    canvas.clipRect(
      Rect.fromLTWH(0, 0, size.width * reveal.clamp(0.0, 1.0), size.height),
    );

    // Soft area fill beneath the temperature spline
    final fillPath = Path.from(path)
      ..lineTo(points.last.dx, size.height)
      ..lineTo(points.first.dx, size.height)
      ..close();
    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          const Color(0xFFFFD54F).withValues(alpha: 0.30),
          const Color(0xFFFFD54F).withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawPath(fillPath, fillPaint);

    // Crisp Nest yellow-gold curve line
    final linePaint = Paint()
      ..color = const Color(0xFFFFD54F)
      ..strokeWidth = 2.4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(path, linePaint);

    // Points along the curve (larger ring on current hour)
    final dotFill = Paint()..color = Colors.white;
    final dotHalo = Paint()
      ..color = const Color(0xFFFFD54F).withValues(alpha: 0.45);
    for (var i = 0; i < points.length; i++) {
      if (i == selectedIndex) {
        canvas.drawCircle(points[i], 5.5, dotHalo);
        canvas.drawCircle(points[i], 3.2, dotFill);
      } else {
        canvas.drawCircle(points[i], 2.4, dotFill);
      }
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _HourlyTempCurvePainter oldDelegate) {
    return oldDelegate.reveal != reveal ||
        oldDelegate.temps != temps ||
        oldDelegate.selectedIndex != selectedIndex;
  }
}

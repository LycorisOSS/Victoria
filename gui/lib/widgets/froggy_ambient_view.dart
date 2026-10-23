import 'dart:async';
import 'dart:math';
import 'package:flare_flutter/flare_actor.dart';
import 'package:flutter/material.dart';

import '../models/weather_data.dart';
import '../services/froggy_catalog.dart';
import '../services/weather_service.dart';

class FroggyAmbientView extends StatefulWidget {
  final WeatherService? weatherService;
  final Widget? overlayContent;
  final VoidCallback? onTap;

  const FroggyAmbientView({
    super.key,
    this.weatherService,
    this.overlayContent,
    this.onTap,
  });

  @override
  State<FroggyAmbientView> createState() => _FroggyAmbientViewState();
}

class _FroggyAmbientViewState extends State<FroggyAmbientView> {
  int _sceneIndex = 0;
  WeatherData? _weather;
  Timer? _weatherPollTimer;
  late final WeatherService _weatherService;

  @override
  void initState() {
    super.initState();
    _weatherService = widget.weatherService ?? WeatherService();
    _loadInitialWeather();

    _weatherPollTimer = Timer.periodic(const Duration(minutes: 30), (_) {
      _refreshWeather();
    });
  }

  void _loadInitialWeather() async {
    final w = await _weatherService.fetchWeather();
    if (mounted) {
      setState(() => _weather = w);
    }
  }

  void _refreshWeather() async {
    final w = await _weatherService.fetchWeather();
    if (mounted) {
      setState(() => _weather = w);
    }
  }

  void _cycleScene() {
    setState(() {
      _sceneIndex = (_sceneIndex + 1) % FroggyCatalog.scenes.length;
    });
    widget.onTap?.call();
  }

  double _calculateNightDimFactor(DateTime time, DayPart dayPart) {
    if (dayPart == DayPart.night) {
      final hour = time.hour;
      if (hour >= 22 || hour < 6) {
        return 0.40;
      }
      return 0.20;
    } else if (dayPart == DayPart.sunset) {
      return 0.10;
    }
    return 0.0;
  }

  @override
  void dispose() {
    _weatherPollTimer?.cancel();
    if (widget.weatherService == null) {
      _weatherService.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scene = FroggyCatalog.scenes[_sceneIndex];
    final now = _weather?.localTime ?? DateTime.now();
    final dayPart = _weather?.dayPart ?? dayPartFor(now, null, null);
    final condition = _weather?.condition ?? WeatherCondition.sunny;

    final assets = FroggyCatalog.resolve(
      scene: scene,
      dayPart: dayPart,
      condition: condition,
    );

    final dimFactor = _calculateNightDimFactor(now, dayPart);

    return GestureDetector(
      onDoubleTap: _cycleScene,
      behavior: HitTestBehavior.opaque,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Image.asset(
            assets.background,
            fit: BoxFit.cover,
            filterQuality: FilterQuality.medium,
            errorBuilder: (_, __, ___) => const ColoredBox(color: Colors.black),
          ),
          _LoopingFrog(
            key: ValueKey(assets.frog),
            asset: assets.frog,
            animationName: 'idle',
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
                      Colors.black.withOpacity(0.55),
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
                      Colors.black.withOpacity(0.65),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_weather != null)
            Positioned(
              top: 28,
              left: 28,
              child: Row(
                children: [
                  const Icon(
                    Icons.wb_sunny_outlined,
                    size: 16,
                    color: Colors.white70,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    '${_weather!.temperatureC.round()}\u00b0C \u2022 ${_weather!.description}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      shadows: [
                        Shadow(color: Colors.black87, blurRadius: 4),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (widget.overlayContent != null)
            widget.overlayContent!,
          if (dimFactor > 0.0)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: Colors.black.withOpacity(dimFactor),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _LoopingFrog extends StatefulWidget {
  final String asset;
  final String animationName;

  const _LoopingFrog({
    super.key,
    required this.asset,
    required this.animationName,
  });

  @override
  State<_LoopingFrog> createState() => _LoopingFrogState();
}

class _LoopingFrogState extends State<_LoopingFrog> {
  static final Random _rng = Random();
  String? _currentAnim;
  Timer? _pauseTimer;

  @override
  void initState() {
    super.initState();
    _currentAnim = widget.animationName;
  }

  void _scheduleNextLoop() {
    _pauseTimer?.cancel();
    final delayMs = 2500 + _rng.nextInt(6500);
    _pauseTimer = Timer(Duration(milliseconds: delayMs), () {
      if (!mounted) return;
      setState(() => _currentAnim = widget.animationName);
    });
  }

  void _onAnimationCompleted(String name) {
    if (!mounted) return;
    setState(() => _currentAnim = null);
    _scheduleNextLoop();
  }

  @override
  void dispose() {
    _pauseTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FlareActor(
      widget.asset,
      alignment: Alignment.center,
      fit: BoxFit.cover,
      animation: _currentAnim,
      callback: _onAnimationCompleted,
    );
  }
}

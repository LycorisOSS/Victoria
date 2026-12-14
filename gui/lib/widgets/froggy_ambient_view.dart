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

class _FroggyAmbientViewState extends State<FroggyAmbientView>
    with SingleTickerProviderStateMixin {
  int _sceneIndex = 0;
  int _animationIndex = 0;
  int _playToken = 0;
  WeatherData? _weather;
  Timer? _weatherPollTimer;
  late final WeatherService _weatherService;

  late final AnimationController _bounceController;
  late final Animation<double> _bounceAnimation;

  @override
  void initState() {
    super.initState();
    _weatherService = widget.weatherService ?? WeatherService.fromConfig();
    _loadInitialWeather();

    _bounceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 320),
    );
    _bounceAnimation = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.0,
          end: 1.09,
        ).chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 35,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.09,
          end: 1.0,
        ).chain(CurveTween(curve: Curves.elasticOut)),
        weight: 65,
      ),
    ]).animate(_bounceController);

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

  void _onFrogTapped(List<String> availableAnims) {
    if (_bounceController.isAnimating) {
      _bounceController.reset();
    }
    _bounceController.forward();

    setState(() {
      _playToken++;
      if (availableAnims.length > 1) {
        _animationIndex = (_animationIndex + 1) % availableAnims.length;
      } else {
        _animationIndex = 0;
      }
    });
    widget.onTap?.call();
  }

  void _cycleScene() {
    setState(() {
      _sceneIndex = (_sceneIndex + 1) % FroggyCatalog.scenes.length;
      _animationIndex = 0;
    });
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

  int _backgroundCacheExtent(BuildContext context) {
    final media = MediaQuery.of(context);
    final longest = (media.size.longestSide * media.devicePixelRatio).round();
    return min(max(longest, 480), 960);
  }

  String _weatherText() {
    final weather = _weather;
    if (weather == null) return '';

    final unit = _weatherService.temperatureUnit;
    final current = weather.temperatureC.round();
    final high = weather.tempMaxC?.round();
    final low = weather.tempMinC?.round();
    final range = high != null && low != null ? ' · $high°/$low°' : '';
    return '$current$unit • ${weather.description}$range';
  }

  IconData _weatherIcon(WeatherCondition condition) {
    switch (condition) {
      case WeatherCondition.sunny:
        return Icons.wb_sunny_outlined;
      case WeatherCondition.cloudy:
        return Icons.cloud_outlined;
      case WeatherCondition.hazy:
        return Icons.blur_on;
      case WeatherCondition.rainy:
        return Icons.water_drop_outlined;
      case WeatherCondition.snowy:
        return Icons.ac_unit;
    }
  }

  @override
  void dispose() {
    _bounceController.dispose();
    _weatherPollTimer?.cancel();
    if (widget.weatherService == null) {
      _weatherService.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scene = FroggyCatalog.scenes[_sceneIndex];
    final now = DateTime.now();
    final dayPart = _weather?.dayPart ?? dayPartFor(now, null, null);
    final condition = _weather?.condition ?? WeatherCondition.sunny;

    final assets = FroggyCatalog.resolve(
      scene: scene,
      dayPart: dayPart,
      condition: condition,
    );

    final animName = assets.availableAnimations.isNotEmpty
        ? assets.availableAnimations[_animationIndex %
              assets.availableAnimations.length]
        : 'Hero-Action';

    final dimFactor = _calculateNightDimFactor(now, dayPart);
    final cacheExtent = _backgroundCacheExtent(context);

    return GestureDetector(
      onTap: () => _onFrogTapped(assets.availableAnimations),
      onDoubleTap: _cycleScene,
      behavior: HitTestBehavior.opaque,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: RepaintBoundary(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 500),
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
                  key: ValueKey(assets.background),
                  child: Image.asset(
                    assets.background,
                    fit: BoxFit.cover,
                    cacheWidth: cacheExtent,
                    cacheHeight: cacheExtent,
                    filterQuality: FilterQuality.low,
                    gaplessPlayback: true,
                    errorBuilder: (_, __, ___) =>
                        const ColoredBox(color: Colors.black),
                  ),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: RepaintBoundary(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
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
                  key: ValueKey(assets.frog),
                  child: ScaleTransition(
                    scale: _bounceAnimation,
                    child: _LoopingFrog(
                      asset: assets.frog,
                      animationName: animName,
                      playToken: _playToken,
                      onCompleted: () {
                        if (_animationIndex != 0 && mounted) {
                          setState(() => _animationIndex = 0);
                        }
                      },
                    ),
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
          if (dimFactor > 0.0)
            Positioned.fill(
              child: IgnorePointer(
                child: ColoredBox(
                  color: Colors.black.withValues(alpha: dimFactor),
                ),
              ),
            ),
          if (_weather != null)
            Positioned(
              top: 56,
              left: 28,
              child: RepaintBoundary(
                child: Row(
                  children: [
                    Icon(
                      _weatherIcon(_weather!.condition),
                      size: 16,
                      color: Colors.white70,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _weatherText(),
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        shadows: [
                          Shadow(
                            color: Colors.black87,
                            offset: Offset(0, 1),
                            blurRadius: 2,
                          ),
                        ],
                      ),
                    ),
                  ],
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

class _LoopingFrog extends StatefulWidget {
  final String asset;
  final String animationName;
  final int playToken;
  final VoidCallback? onCompleted;

  const _LoopingFrog({
    required this.asset,
    required this.animationName,
    this.playToken = 0,
    this.onCompleted,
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

  @override
  void didUpdateWidget(covariant _LoopingFrog oldWidget) {
    super.didUpdateWidget(oldWidget);
    final assetChanged = oldWidget.asset != widget.asset;
    final tokenChanged = oldWidget.playToken != widget.playToken;
    final animationChanged = oldWidget.animationName != widget.animationName;

    if (assetChanged || tokenChanged) {
      _pauseTimer?.cancel();
      _pauseTimer = null;
      setState(() => _currentAnim = widget.animationName);
    } else if (animationChanged && !(_pauseTimer?.isActive ?? false)) {
      setState(() => _currentAnim = widget.animationName);
    }
  }

  void _scheduleNextLoop() {
    _pauseTimer?.cancel();
    final delayMs = 3000 + _rng.nextInt(5000);
    _pauseTimer = Timer(Duration(milliseconds: delayMs), () {
      _pauseTimer = null;
      if (!mounted) return;
      setState(() => _currentAnim = widget.animationName);
    });
  }

  void _onAnimationCompleted(String name) {
    if (!mounted) return;
    widget.onCompleted?.call();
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
    // TickerMode does not reach the Flare render object, which schedules its
    // own frame callbacks, so pause it explicitly when the page is hidden.
    return FlareActor(
      widget.asset,
      alignment: Alignment.center,
      // Match the background BoxFit.cover so the frog stays registered.
      fit: BoxFit.cover,
      animation: _currentAnim,
      callback: _onAnimationCompleted,
      shouldClip: false,
      isPaused: !TickerMode.valuesOf(context).enabled || _currentAnim == null,
      frameRateLimit: 30,
    );
  }
}

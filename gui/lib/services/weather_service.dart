import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/weather_data.dart';
import 'daemon_config.dart';

class WeatherService {
  final HttpClient _httpClient;
  final double latitude;
  final double longitude;
  final String units;
  final bool useIpLocation;
  double? _resolvedLat;
  double? _resolvedLon;
  String? _resolvedCity;
  bool _ipLookedUp = false;
  Future<void>? _ipResolveFuture;
  WeatherData? _cachedWeather;

  WeatherService({
    HttpClient? client,
    this.latitude = 21.0285,
    this.longitude = 105.8542,
    this.units = 'metric',
    this.useIpLocation = true,
  }) : _httpClient = client ?? HttpClient() {
    _httpClient.connectionTimeout = const Duration(seconds: 10);
  }

  factory WeatherService.fromConfig() {
    final settings = loadWeatherSettings();
    final isDefaultCoords = (settings.latitude - 21.0285).abs() < 0.001 &&
        (settings.longitude - 105.8542).abs() < 0.001;
    return WeatherService(
      latitude: settings.latitude,
      longitude: settings.longitude,
      units: settings.units,
      useIpLocation: isDefaultCoords,
    );
  }

  String get temperatureUnit => units == 'imperial' ? '°F' : '°C';
  String? get cityName => _resolvedCity;

  WeatherData? get cachedWeather => _cachedWeather;

  Future<void> _resolveLocationFromIp() {
    if (!useIpLocation || _ipLookedUp) return Future.value();
    final inflight = _ipResolveFuture;
    if (inflight != null) return inflight;
    final future = _doResolveLocationFromIp().whenComplete(() {
      _ipResolveFuture = null;
    });
    _ipResolveFuture = future;
    return future;
  }

  Future<void> _doResolveLocationFromIp() async {
    _ipLookedUp = true;
    try {
      final req = await _httpClient
          .getUrl(Uri.parse('https://ipwho.is/'))
          .timeout(const Duration(seconds: 5));
      final resp = await req.close().timeout(const Duration(seconds: 5));
      if (resp.statusCode != 200) {
        await resp.drain<void>();
        return;
      }
      final body = await resp
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 5));
      final json = jsonDecode(body);
      if (json is Map<String, dynamic> && json['success'] == true) {
        final lat = (json['latitude'] as num?)?.toDouble();
        final lon = (json['longitude'] as num?)?.toDouble();
        final city = json['city'] as String?;
        if (lat != null && lon != null) {
          _resolvedLat = lat;
          _resolvedLon = lon;
          _resolvedCity = (city != null && city.isNotEmpty) ? city : null;
          debugPrint(
            '[INFO] IP weather location: ${_resolvedCity ?? "unknown"} ($lat, $lon)',
          );
        }
      }
    } catch (_) {}
  }

  Future<WeatherData?> fetchWeather() async {
    try {
      await _resolveLocationFromIp();
      final lat = _resolvedLat ?? latitude;
      final lon = _resolvedLon ?? longitude;
      final uri = Uri.parse('https://api.open-meteo.com/v1/forecast').replace(
        queryParameters: {
          'latitude': lat.toStringAsFixed(4),
          'longitude': lon.toStringAsFixed(4),
          'current': 'weather_code,temperature_2m',
          'daily':
              'weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset',
          'timezone': 'auto',
          'forecast_days': '1',
          'temperature_unit': units == 'imperial' ? 'fahrenheit' : 'celsius',
        },
      );

      final request =
          await _httpClient.getUrl(uri).timeout(const Duration(seconds: 10));
      final response = await request.close().timeout(
            const Duration(seconds: 10),
          );

      if (response.statusCode != 200) {
        await response.drain<void>();
        return _cachedWeather;
      }

      final body = await response
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 10));
      final json = jsonDecode(body) as Map<String, dynamic>;
      final current = json['current'] as Map<String, dynamic>?;
      if (current == null) {
        return _cachedWeather;
      }

      final code = (current['weather_code'] as num?)?.toInt();
      final temperature = (current['temperature_2m'] as num?)?.toDouble();
      if (code == null || temperature == null) {
        return _cachedWeather;
      }

      final daily = json['daily'] as Map<String, dynamic>?;

      final data = WeatherData(
        condition: conditionFromWmo(code),
        weatherCode: code,
        temperatureC: temperature,
        tempMaxC: _firstDouble(daily?['temperature_2m_max']),
        tempMinC: _firstDouble(daily?['temperature_2m_min']),
        sunrise: _firstDateTime(daily?['sunrise']),
        sunset: _firstDateTime(daily?['sunset']),
        utcOffsetSeconds: (json['utc_offset_seconds'] as num?)?.toInt(),
        fetchedAt: DateTime.now(),
      );

      _cachedWeather = data;
      return data;
    } catch (_) {
      return _cachedWeather;
    }
  }

  static double? _firstDouble(dynamic list) {
    if (list is List && list.isNotEmpty && list.first is num) {
      return (list.first as num).toDouble();
    }
    return null;
  }

  static DateTime? _firstDateTime(dynamic list) {
    if (list is List && list.isNotEmpty && list.first is String) {
      return DateTime.tryParse(list.first as String);
    }
    return null;
  }

  void dispose() {
    _httpClient.close();
  }
}

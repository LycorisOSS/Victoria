import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/weather_data.dart';

class WeatherService {
  final HttpClient _httpClient;
  WeatherData? _cachedWeather;

  WeatherService({HttpClient? client}) : _httpClient = client ?? HttpClient() {
    _httpClient.connectionTimeout = const Duration(seconds: 10);
  }

  WeatherData? get cachedWeather => _cachedWeather;

  Future<WeatherData> fetchWeather({
    double latitude = 21.0285,
    double longitude = 105.8542,
  }) async {
    try {
      final uri = Uri.parse('https://api.open-meteo.com/v1/forecast').replace(
        queryParameters: {
          'latitude': latitude.toStringAsFixed(4),
          'longitude': longitude.toStringAsFixed(4),
          'current': 'weather_code,temperature_2m',
          'daily': 'weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset',
          'timezone': 'auto',
          'forecast_days': '1',
        },
      );

      final request = await _httpClient.getUrl(uri);
      final response = await request.close().timeout(const Duration(seconds: 10));

      if (response.statusCode != 200) {
        return _fallbackWeather();
      }

      final body = await response.transform(utf8.decoder).join();
      final json = jsonDecode(body) as Map<String, dynamic>;
      final current = json['current'] as Map<String, dynamic>?;
      if (current == null) {
        return _fallbackWeather();
      }

      final daily = json['daily'] as Map<String, dynamic>?;
      final code = (current['weather_code'] as num?)?.toInt() ?? 0;

      final data = WeatherData(
        condition: conditionFromWmo(code),
        weatherCode: code,
        temperatureC: (current['temperature_2m'] as num?)?.toDouble() ?? 25.0,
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
      return _fallbackWeather();
    }
  }

  WeatherData _fallbackWeather() {
    if (_cachedWeather != null) {
      return _cachedWeather!;
    }
    final now = DateTime.now();
    return WeatherData(
      condition: WeatherCondition.sunny,
      weatherCode: 0,
      temperatureC: 26.0,
      tempMaxC: 30.0,
      tempMinC: 22.0,
      sunrise: DateTime(now.year, now.month, now.day, 6, 0),
      sunset: DateTime(now.year, now.month, now.day, 18, 0),
      utcOffsetSeconds: null,
      fetchedAt: now,
    );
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

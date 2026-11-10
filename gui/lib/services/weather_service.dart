import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/weather_data.dart';
import 'daemon_config.dart';

class WeatherService {
  final HttpClient _httpClient;
  final double latitude;
  final double longitude;
  final String units;
  WeatherData? _cachedWeather;

  WeatherService({
    HttpClient? client,
    this.latitude = 21.0285,
    this.longitude = 105.8542,
    this.units = 'metric',
  }) : _httpClient = client ?? HttpClient() {
    _httpClient.connectionTimeout = const Duration(seconds: 10);
  }

  factory WeatherService.fromConfig() {
    final settings = loadWeatherSettings();
    return WeatherService(
      latitude: settings.latitude,
      longitude: settings.longitude,
      units: settings.units,
    );
  }

  String get temperatureUnit => units == 'imperial' ? '°F' : '°C';

  WeatherData? get cachedWeather => _cachedWeather;

  Future<WeatherData?> fetchWeather() async {
    try {
      final uri = Uri.parse('https://api.open-meteo.com/v1/forecast').replace(
        queryParameters: {
          'latitude': latitude.toStringAsFixed(4),
          'longitude': longitude.toStringAsFixed(4),
          'current': 'weather_code,temperature_2m',
          'daily': 'weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset',
          'timezone': 'auto',
          'forecast_days': '1',
          'temperature_unit': units == 'imperial' ? 'fahrenheit' : 'celsius',
        },
      );

      final request = await _httpClient.getUrl(uri);
      final response = await request.close().timeout(const Duration(seconds: 10));

      if (response.statusCode != 200) {
        return _cachedWeather;
      }

      final body = await response.transform(utf8.decoder).join();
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

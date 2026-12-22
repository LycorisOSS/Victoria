enum WeatherCondition { sunny, cloudy, hazy, rainy, snowy }

enum DayPart { morning, day, sunset, night }

extension WeatherConditionExt on WeatherCondition {
  String get asset => name;
}

extension DayPartExt on DayPart {
  String get asset => name;
}

class WeatherData {
  final WeatherCondition condition;
  final int weatherCode;
  final double temperatureC;
  final double? tempMaxC;
  final double? tempMinC;
  final DateTime? sunrise;
  final DateTime? sunset;
  final int? utcOffsetSeconds;
  final DateTime fetchedAt;

  const WeatherData({
    required this.condition,
    required this.weatherCode,
    required this.temperatureC,
    this.tempMaxC,
    this.tempMinC,
    this.sunrise,
    this.sunset,
    this.utcOffsetSeconds,
    required this.fetchedAt,
  });

  DateTime get localTime {
    if (utcOffsetSeconds != null) {
      return DateTime.now().toUtc().add(Duration(seconds: utcOffsetSeconds!));
    }
    return DateTime.now();
  }

  DayPart get dayPart => dayPartFor(localTime, sunrise, sunset);

  bool get isStale =>
      DateTime.now().difference(fetchedAt) > const Duration(hours: 2);

  String get description => wmoDescription(weatherCode);

  Map<String, dynamic> toJson() => {
        'condition': condition.name,
        'weatherCode': weatherCode,
        'temperatureC': temperatureC,
        'tempMaxC': tempMaxC,
        'tempMinC': tempMinC,
        'sunrise': sunrise?.toIso8601String(),
        'sunset': sunset?.toIso8601String(),
        'utcOffsetSeconds': utcOffsetSeconds,
        'fetchedAt': fetchedAt.toIso8601String(),
      };

  factory WeatherData.fromJson(Map<String, dynamic> json) => WeatherData(
        condition: WeatherCondition.values.byName(
          json['condition'] as String? ?? 'sunny',
        ),
        weatherCode: (json['weatherCode'] as num?)?.toInt() ?? 0,
        temperatureC: (json['temperatureC'] as num?)?.toDouble() ?? 25.0,
        tempMaxC: (json['tempMaxC'] as num?)?.toDouble(),
        tempMinC: (json['tempMinC'] as num?)?.toDouble(),
        sunrise:
            json['sunrise'] != null ? DateTime.tryParse(json['sunrise']) : null,
        sunset:
            json['sunset'] != null ? DateTime.tryParse(json['sunset']) : null,
        utcOffsetSeconds: (json['utcOffsetSeconds'] as num?)?.toInt(),
        fetchedAt: json['fetchedAt'] != null
            ? DateTime.parse(json['fetchedAt'] as String)
            : DateTime.now(),
      );
}

WeatherCondition conditionFromWmo(int code) {
  if (code <= 1) return WeatherCondition.sunny;
  if (code <= 3) return WeatherCondition.cloudy;
  if (code == 45 || code == 48) return WeatherCondition.hazy;
  if (code >= 71 && code <= 77) return WeatherCondition.snowy;
  if (code == 85 || code == 86) return WeatherCondition.snowy;
  if (code >= 51 && code <= 67) return WeatherCondition.rainy;
  if (code >= 80 && code <= 82) return WeatherCondition.rainy;
  if (code >= 95) return WeatherCondition.rainy;
  return WeatherCondition.cloudy;
}

String wmoDescription(int code) {
  switch (code) {
    case 0:
      return 'Clear';
    case 1:
      return 'Mainly clear';
    case 2:
      return 'Partly cloudy';
    case 3:
      return 'Overcast';
    case 45:
    case 48:
      return 'Hazy';
    case 51:
    case 53:
    case 55:
      return 'Drizzle';
    case 61:
    case 63:
    case 65:
      return 'Rain';
    case 71:
    case 73:
    case 75:
      return 'Snow';
    case 80:
    case 81:
    case 82:
      return 'Showers';
    case 95:
    case 96:
    case 99:
      return 'Thunderstorm';
    default:
      return 'Clear';
  }
}

DateTime _wallClockUtc(DateTime d) =>
    DateTime.utc(d.year, d.month, d.day, d.hour, d.minute, d.second);

DayPart dayPartFor(DateTime now, DateTime? sunrise, DateTime? sunset) {
  final wallNow = _wallClockUtc(now);
  if (sunrise != null && sunset != null) {
    final wallSunrise = _wallClockUtc(sunrise);
    final wallSunset = _wallClockUtc(sunset);
    final morningEnd = wallSunrise.add(const Duration(minutes: 150));
    final sunsetStart = wallSunset.subtract(const Duration(hours: 1));
    final sunsetEnd = wallSunset.add(const Duration(minutes: 30));
    if (wallNow.isBefore(wallSunrise)) return DayPart.night;
    if (wallNow.isBefore(morningEnd)) return DayPart.morning;
    if (wallNow.isBefore(sunsetStart)) return DayPart.day;
    if (wallNow.isBefore(sunsetEnd)) return DayPart.sunset;
    return DayPart.night;
  }
  final h = wallNow.hour;
  if (h >= 5 && h < 9) return DayPart.morning;
  if (h >= 9 && h < 17) return DayPart.day;
  if (h >= 17 && h < 19) return DayPart.sunset;
  return DayPart.night;
}

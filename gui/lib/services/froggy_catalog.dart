import '../models/weather_data.dart';

class FroggySceneAssets {
  final String background;
  final String frog;

  const FroggySceneAssets({
    required this.background,
    required this.frog,
  });
}

class FroggyCatalog {
  static const List<String> scenes = ['fields', 'hill', 'mushroom'];

  static FroggySceneAssets resolve({
    required String scene,
    required DayPart dayPart,
    required WeatherCondition condition,
  }) {
    final validScene = scenes.contains(scene) ? scene : 'fields';
    final bgPath = 'assets/froggy/${validScene}_${dayPart.asset}_${condition.asset}_bg.webp';
    final frogPath = 'assets/froggy/${validScene}_${dayPart.asset}_${condition.asset}_frog.flr';

    return FroggySceneAssets(
      background: bgPath,
      frog: frogPath,
    );
  }
}

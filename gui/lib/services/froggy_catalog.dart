import '../models/weather_data.dart';

class FroggySceneAssets {
  final String background;
  final String frog;
  final List<String> availableAnimations;

  const FroggySceneAssets({
    required this.background,
    required this.frog,
    this.availableAnimations = const ['Hero-Action'],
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
    final bgPath =
        'assets/froggy/${validScene}_${dayPart.asset}_${condition.asset}_bg.webp';
    final frogPath =
        'assets/froggy/${validScene}_${dayPart.asset}_${condition.asset}_frog.flr';

    List<String> anims = const ['Hero-Action'];
    if (condition == WeatherCondition.sunny) {
      if (validScene == 'fields' && dayPart == DayPart.morning) {
        anims = const [
          'Hero-Action',
          'Sub-Action 01',
          'Sub-Action 02',
          'Sub-Action 03',
        ];
      } else if (validScene == 'fields' && dayPart == DayPart.day) {
        anims = const ['Hero-Action', 'Sub-Action 01'];
      } else if (validScene == 'fields') {
        anims = const ['Hero-Action', 'Sub-Action 01', 'Sub-Action 02'];
      } else if (validScene == 'hill' && dayPart == DayPart.day) {
        anims = const [
          'Hero-Action',
          'Sub-Action 01',
          'Sub-Action 02',
          'Sub-Action 03',
        ];
      } else if (validScene == 'hill') {
        anims = const ['Hero-Action', 'Sub-Action 01', 'Sub-Action 02'];
      } else if (validScene == 'mushroom' &&
          (dayPart == DayPart.day || dayPart == DayPart.sunset)) {
        anims = const [
          'Hero-Action',
          'Sub-Action 01',
          'Sub-Action 02',
          'Sub-Action 03',
        ];
      } else if (validScene == 'mushroom') {
        anims = const ['Hero-Action', 'Sub-Action 01', 'Sub-Action 02'];
      }
    }

    return FroggySceneAssets(
      background: bgPath,
      frog: frogPath,
      availableAnimations: anims,
    );
  }
}

import 'package:dart_mappable/dart_mappable.dart';

part 'preferences.mapper.dart';

@MappableClass()
class Preferences with PreferencesMappable {
  const Preferences({
    this.grid = true,
    this.solid = false,
    this.webRtc = false,
    this.highFrameRate = false,
    this.software = false,
    this.spoiler = 0,
    this.sexual = 0,
    this.violence = 0,
    this.content = true,
    this.technical = true,
    this.sensitive = false,
    this.wine = false,
    this.japanese = true,
    this.dxvk = true,
    this.gamescope = false,
    this.protonPath = '',
    this.sync = true,
  });
  final bool grid,
      solid,
      webRtc,
      highFrameRate,
      software,
      content,
      technical,
      sensitive,
      wine,
      japanese,
      dxvk,
      gamescope,
      sync;
  final int spoiler, sexual, violence;
  final String protonPath;
}

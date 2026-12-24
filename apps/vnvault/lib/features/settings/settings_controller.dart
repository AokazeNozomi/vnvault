import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/profile.dart';
import '../connections/connection_controller.dart';

part 'settings_controller.g.dart';

@Riverpod(keepAlive: true)
class Settings extends _$Settings {
  @override
  Preferences build() => ref.watch(connectionProvider).preferences;
  // Multiple controls can fire before Flutter rebuilds their callbacks.
  void update(Preferences Function(Preferences current) change) {
    final value = change(state);
    if (state == value) return;
    state = value;
    final connection = ref.read(connectionProvider);
    connection.track(() => connection.database.save(value));
  }
}

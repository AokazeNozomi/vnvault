import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/preferences.dart';
import '../connections/connection_controller.dart';
import '../library/library_repository.dart';

part 'settings_controller.g.dart';

@Riverpod(keepAlive: true)
class Settings extends _$Settings {
  @override
  Preferences build() => ref.watch(connectionProvider).preferences;

  // Multiple controls can fire before Flutter rebuilds their callbacks.
  Future<void> update(Preferences Function(Preferences current) change) async {
    final value = change(state);
    if (state == value) return;
    final connection = ref.read(connectionProvider);
    final database = ref.read(libraryDatabaseProvider);
    state = value;
    connection.preferences = value;
    try {
      await connection.track(() => database.save(value));
    } on Object {
      // Keep UI responsive and avoid unhandled async errors during teardown.
    }
  }
}

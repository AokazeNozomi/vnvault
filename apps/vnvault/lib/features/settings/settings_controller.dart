import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/preferences.dart';
import '../../core/stores.dart';
import '../connections/connection_controller.dart';

part 'settings_controller.g.dart';

@Riverpod(keepAlive: true)
PreferencesStore preferencesStore(Ref ref) =>
    throw StateError('No server selected');

@Riverpod(keepAlive: true)
class Settings extends _$Settings {
  @override
  Preferences build() => ref.watch(connectionProvider).preferences;

  // Multiple controls can fire before Flutter rebuilds their callbacks.
  Future<void> update(Preferences Function(Preferences current) change) async {
    if (!ref.mounted) return;
    final connection = ref.read(connectionProvider);
    if (connection.closed) return;
    final value = change(state);
    if (state == value) return;
    final store = ref.read(preferencesStoreProvider);
    state = value;
    connection.preferences = value;
    try {
      await connection.track(() => store.save(value));
    } on Object {
      // Keep UI responsive and avoid unhandled async errors during teardown.
    }
  }
}

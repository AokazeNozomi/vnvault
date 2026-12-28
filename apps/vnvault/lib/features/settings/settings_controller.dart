import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/preferences.dart';
import '../../core/session_providers.dart';
import '../../core/stores.dart';
import '../connections/connection_controller.dart';

part 'settings_controller.g.dart';

@Riverpod(keepAlive: true)
PreferencesStore preferencesStore(Ref ref) =>
    throw StateError('No server selected');

@Riverpod(keepAlive: true)
class Settings extends _$Settings {
  @override
  Preferences build() {
    final isPrivate = ref.watch(isPrivateVaultProvider);
    final hasServer = ref.watch(hasServerConnectionProvider);
    if (isPrivate) {
      return hasServer
          ? ref.watch(connectionProvider).preferences
          : (ref.watch(initialPreferencesProvider) ?? const Preferences());
    }
    if (!hasServer) {
      return ref.watch(initialPreferencesProvider) ?? const Preferences();
    }
    if (ref.watch(optionalLocalWorkspaceDatabaseProvider) != null) {
      return ref.watch(initialPreferencesProvider) ??
          ref.watch(connectionProvider).preferences;
    }
    return ref.watch(connectionProvider).preferences;
  }

  // Multiple controls can fire before Flutter rebuilds their callbacks.
  Future<void> update(Preferences Function(Preferences current) change) async {
    if (!ref.mounted) return;
    final isPrivate = ref.read(isPrivateVaultProvider);
    final hasServer = ref.read(hasServerConnectionProvider);
    final connection = hasServer ? ref.read(connectionProvider) : null;
    if (connection != null && connection.closed) return;
    final value = change(state);
    if (state == value) return;
    // Private Vault must NEVER read or write LocalWorkspaceDatabase.
    final PreferencesStore? localDb = isPrivate
        ? null
        : ref.read(optionalLocalWorkspaceDatabaseProvider);
    final PreferencesStore store = localDb ?? ref.read(preferencesStoreProvider);
    state = value;
    connection?.preferences = value;
    try {
      await (connection == null
          ? store.save(value)
          : connection.track(() => store.save(value)));
    } on Object {
      // Keep UI responsive and avoid unhandled async errors during teardown.
    }
  }
}

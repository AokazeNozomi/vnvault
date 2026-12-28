import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/core/local_workspace_database.dart';
import 'package:vnvault/core/preferences.dart';
import 'package:vnvault/core/session_providers.dart';
import 'package:vnvault/core/theme.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/settings/settings_controller.dart';
import 'package:vnvault/features/settings/settings_view.dart';
import 'package:vnvault/i18n/strings.g.dart';

import '../../support/admin_console_harness.dart';
import '../../support/fakes.dart';

void main() {
  test(
    'Private Vault persists settings strictly to preferencesStoreProvider and never LocalWorkspaceDatabase',
    () async {
      final vaultStore = FakeLibraryDatabase();
      final localDb = LocalWorkspaceDatabase.memory();
      addTearDown(localDb.close);
      final connection = FakeLibraryConnection(preferences: const Preferences());

      final container = ProviderContainer(
        overrides: [
          isPrivateVaultProvider.overrideWithValue(true),
          hasServerConnectionProvider.overrideWithValue(true),
          connectionProvider.overrideWithValue(connection),
          preferencesStoreProvider.overrideWithValue(vaultStore),
          optionalLocalWorkspaceDatabaseProvider.overrideWithValue(localDb),
        ],
      );
      addTearDown(container.dispose);

      await container
          .read(settingsProvider.notifier)
          .update((p) => p.copyWith(theme: ThemePreference.light, spoiler: 2));

      expect(vaultStore.saved, hasLength(1));
      expect(vaultStore.saved.single.theme, ThemePreference.light);
      expect(vaultStore.saved.single.spoiler, 2);
      expect((await localDb.preferences()).theme, ThemePreference.dark);
      expect((await localDb.preferences()).spoiler, 0);
    },
  );

  test(
    'Standard session persists settings to LocalWorkspaceDatabase and syncs connection preferences',
    () async {
      final fallbackStore = FakeLibraryDatabase();
      final localDb = LocalWorkspaceDatabase.memory();
      addTearDown(localDb.close);
      final connection = FakeLibraryConnection(preferences: const Preferences());

      final container = ProviderContainer(
        overrides: [
          isPrivateVaultProvider.overrideWithValue(false),
          hasServerConnectionProvider.overrideWithValue(true),
          connectionProvider.overrideWithValue(connection),
          preferencesStoreProvider.overrideWithValue(fallbackStore),
          optionalLocalWorkspaceDatabaseProvider.overrideWithValue(localDb),
        ],
      );
      addTearDown(container.dispose);

      await container
          .read(settingsProvider.notifier)
          .update((p) => p.copyWith(theme: ThemePreference.system, solid: true));

      final savedLocal = await localDb.preferences();
      expect(savedLocal.theme, ThemePreference.system);
      expect(savedLocal.solid, isTrue);
      expect(connection.preferences.theme, ThemePreference.system);
      expect(fallbackStore.saved, isEmpty);

      // Recreate the container as a fresh native startup connected to a server
      // whose stale library.sqlite still holds default preferences.
      final freshConnection = FakeLibraryConnection(
        preferences: const Preferences(),
      );
      final reloaded = ProviderContainer(
        overrides: [
          isPrivateVaultProvider.overrideWithValue(false),
          hasServerConnectionProvider.overrideWithValue(true),
          connectionProvider.overrideWithValue(freshConnection),
          optionalLocalWorkspaceDatabaseProvider.overrideWithValue(localDb),
          initialPreferencesProvider.overrideWithValue(savedLocal),
        ],
      );
      addTearDown(reloaded.dispose);
      expect(reloaded.read(settingsProvider).theme, ThemePreference.system);
      expect(reloaded.read(settingsProvider).solid, isTrue);
    },
  );

  testWidgets('SettingsView hides Server (Admin) for non-admin and disconnected sessions', (
    tester,
  ) async {
    final player = ConsoleHarness(isWeb: true, isAdmin: false);
    await player.pump(tester, SettingsView(onDisconnect: () async {}));
    expect(find.text(t.general.toUpperCase()), findsOneWidget);
    expect(find.text(t.appearance), findsOneWidget);
    expect(find.text(t.contentAndSpoilers), findsOneWidget);
    expect(find.text(t.serverAdmin.toUpperCase()), findsNothing);
    expect(find.text(t.connectedStores), findsNothing);
    expect(find.text(t.devicesAndApiKeys), findsNothing);

    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.reset);
    final localDb = LocalWorkspaceDatabase.memory();
    addTearDown(localDb.close);
    await tester.pumpWidget(
      TranslationProvider(
        child: ProviderScope(
          key: const ValueKey('disconnected-scope'),
          overrides: [
            isWebPlatformProvider.overrideWithValue(false),
            hasServerConnectionProvider.overrideWithValue(false),
            isAdminProvider.overrideWithValue(false),
            isPrivateVaultProvider.overrideWithValue(false),
            gameRuntimeProvider.overrideWithValue(GameRuntime()),
            preferencesStoreProvider.overrideWithValue(localDb),
            optionalLocalWorkspaceDatabaseProvider.overrideWithValue(localDb),
          ],
          child: MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            home: Scaffold(body: SettingsView(onDisconnect: () async {})),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(t.serverAdmin.toUpperCase()), findsNothing);
    expect(find.text(t.notConnected), findsOneWidget);
    expect(find.text('Access token'), findsNothing);
  });

  testWidgets(
    'SettingsView shows Server (Admin) sections for Web admin and omits Devices & API Keys on native admin',
    (tester) async {
      final nativeAdmin = ConsoleHarness(isWeb: false, isAdmin: true);
      await nativeAdmin.pump(tester, SettingsView(onDisconnect: () async {}));
      await tester.scrollUntilVisible(
        find.text(t.serverAdmin.toUpperCase()),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(t.serverAdmin.toUpperCase()), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text(t.hostsAndSessions),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(t.connectedStores), findsOneWidget);
      expect(find.text(t.extensionsAndMetadata), findsOneWidget);
      expect(find.text(t.storage), findsOneWidget);
      expect(find.text(t.hostsAndSessions), findsOneWidget);
      expect(find.text(t.devicesAndApiKeys), findsNothing);

    final webAdmin = ConsoleHarness(isWeb: true, isAdmin: true);
    await webAdmin.pump(tester, SettingsView(onDisconnect: () async {}));
    await tester.scrollUntilVisible(
      find.text(t.devicesAndApiKeys),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text(t.devicesAndApiKeys), findsOneWidget);
    },
  );
}

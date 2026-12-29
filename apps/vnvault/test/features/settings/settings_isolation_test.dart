import 'dart:ui' show Tristate;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/core/local_workspace_database.dart';
import 'package:vnvault/core/preferences.dart';
import 'package:vnvault/core/session_providers.dart';
import 'package:vnvault/core/theme.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/settings/settings_chrome.dart';
import 'package:vnvault/features/settings/settings_controller.dart';
import 'package:vnvault/features/settings/settings_view.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault/ui/console_chrome.dart';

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

  testWidgets('SettingsView hides admin tabs for non-admin and disconnected sessions', (
    tester,
  ) async {
    final player = ConsoleHarness(isWeb: true, isAdmin: false);
    await player.pump(tester, SettingsView(onDisconnect: () async {}));
    expect(find.text(t.server.toUpperCase()), findsOneWidget);
    expect(find.text(t.appearance.toUpperCase()), findsOneWidget);
    expect(find.text(t.contentAndSpoilers.toUpperCase()), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-tab-stores')), findsNothing);
    expect(find.byKey(const ValueKey('settings-tab-extensions')), findsNothing);
    expect(find.byKey(const ValueKey('settings-tab-server')), findsNothing);
    expect(find.byKey(const ValueKey('settings-tab-security')), findsNothing);
    expect(find.byType(StatusBadge), findsNothing);
    expect(player.extensionCatalogCalls, 0);
    expect(player.extensionInvokeCalls, 0);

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
    expect(find.byKey(const ValueKey('settings-tab-stores')), findsNothing);
    expect(find.byKey(const ValueKey('settings-tab-security')), findsNothing);
    expect(find.text(t.notConnected), findsOneWidget);
    expect(find.text('Access token'), findsNothing);
    expect(find.byType(StatusBadge), findsNothing);
  });

  testWidgets(
    'SettingsView shows tabbed admin views cleanly, omits Security on native admin, and renders zero StatusBadge tags',
    (tester) async {
      final nativeAdmin = ConsoleHarness(isWeb: false, isAdmin: true);
      await nativeAdmin.pump(tester, SettingsView(onDisconnect: () async {}));
      expect(find.byKey(const ValueKey('settings-tab-general')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings-tab-stores')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings-tab-extensions')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings-tab-server')), findsOneWidget);
      expect(find.byKey(const ValueKey('settings-tab-security')), findsNothing);
      expect(find.byType(StatusBadge), findsNothing);

      await tapAndSettle(tester, find.byKey(const ValueKey('settings-tab-stores')));
      expect(find.text(t.noStoresInstalled), findsOneWidget);
      expect(find.byType(StatusBadge), findsNothing);

      await tapAndSettle(tester, find.byKey(const ValueKey('settings-tab-extensions')));
      expect(find.byKey(const ValueKey('ext-subtab-installed')), findsOneWidget);
      expect(find.byType(StatusBadge), findsNothing);

      await tapAndSettle(tester, find.byKey(const ValueKey('settings-tab-server')));
      expect(find.text(t.storage.toUpperCase()), findsOneWidget);
      expect(find.text(t.hostsAndSessions.toUpperCase()), findsOneWidget);
      expect(find.byType(StatusBadge), findsNothing);

      final webAdmin = ConsoleHarness(isWeb: true, isAdmin: true);
      await webAdmin.pump(tester, SettingsView(onDisconnect: () async {}));
      expect(find.byKey(const ValueKey('settings-tab-security')), findsOneWidget);
      await tapAndSettle(tester, find.byKey(const ValueKey('settings-tab-security')));
      expect(find.text(t.devicesAndApiKeys.toUpperCase()), findsOneWidget);
      expect(find.byType(StatusBadge), findsNothing);
    },
  );

  testWidgets('SettingsCard and SettingsSubTabBar use Material, SettingsRow wraps cleanly at 520px, and SettingsSegmentRow exposes Semantics', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    try {
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: 520,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      SettingsSubTabBar<int>(
                        items: const [
                          (0, 'Installed', ValueKey('sub-0')),
                          (1, 'Browse', ValueKey('sub-1')),
                        ],
                        selected: 0,
                        onSelected: (_) {},
                      ),
                      const SizedBox(height: 12),
                      SettingsCard(
                        children: [
                          SettingsRow(
                            title: 'Long extension name',
                            subtitle: '2.0.0 · Built-in',
                            actions: [
                              OutlinedButton(
                                onPressed: () {},
                                child: const Text('Disable'),
                              ),
                              OutlinedButton(
                                onPressed: () {},
                                child: const Text('API key'),
                              ),
                              OutlinedButton(
                                onPressed: () {},
                                child: const Text('Remove'),
                              ),
                            ],
                          ),
                          SettingsSegmentRow(
                            title: 'Theme',
                            labels: const ['Dark', 'Light', 'System'],
                            selectedIndex: 1,
                            onChanged: (_) {},
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        tester
            .widget<Material>(
              find
                  .descendant(
                    of: find.byType(SettingsSubTabBar<int>),
                    matching: find.byType(Material),
                  )
                  .first,
            )
            .color,
        AppColors.dark.surface,
      );
      expect(
        tester
            .widget<Material>(
              find
                  .descendant(
                    of: find.byType(SettingsCard),
                    matching: find.byType(Material),
                  )
                  .first,
            )
            .color,
        AppColors.dark.surface,
      );
      final lightSemantics = tester.getSemantics(find.text('Light'));
      expect(lightSemantics.flagsCollection.isSelected, Tristate.isTrue);
      expect(lightSemantics.flagsCollection.isButton, isTrue);
    } finally {
      handle.dispose();
    }
  });
}

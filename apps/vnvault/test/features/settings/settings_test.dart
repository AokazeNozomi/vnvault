import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/app/session_coordinator.dart';
import 'package:vnvault/core/preferences.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/library/library_repository.dart';
import 'package:vnvault/features/settings/settings_controller.dart';
import 'package:vnvault/features/settings/settings_view.dart';
import 'package:vnvault/features/work/work_repository.dart';
import 'package:vnvault/i18n/strings.g.dart';

import '../../support/fakes.dart';
import '../../support/test_folder.dart';

void main() {
  test('older profiles retain their transport and request 30 fps', () {
    final saved = PreferencesMapper.fromJson('{"webRtc":true}');
    expect(saved.webRtc, isTrue);
    expect(saved.highFrameRate, isFalse);
  });

  testWidgets('rapid changes and frame rate survive reconnect', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    final root = testFolder('vnvault-settings');
    Future<LibrarySession> open() => openLibrarySession(
      origin: Uri.parse('https://books.example'),
      root: root,
      key: '',
      runtime: GameRuntime(),
    );
    final session = (await tester.runAsync(open))!;
    final connection = session.connection;
    expect(connection.preferences.highFrameRate, isFalse);
    var closed = false;
    addTearDown(() async {
      if (!closed) await connection.close();
    });
    await tester.pumpWidget(
      TranslationProvider(
        child: ProviderScope(
          overrides: [
            connectionProvider.overrideWithValue(connection),
            gameRuntimeProvider.overrideWithValue(session.runtime),
            libraryDatabaseProvider.overrideWithValue(session.database),
            preferencesStoreProvider.overrideWithValue(session.database),
            workDatabaseProvider.overrideWithValue(session.jobs),
          ],
          child: MaterialApp(
            home: Scaffold(body: SettingsView(onDisconnect: () async {})),
          ),
        ),
      ),
    );
    // Both handlers belong to the same rendered frame when visible.
    final webRtc = find.text('Use WebRTC instead of WebSockets');
    await tester.tap(find.text('Reduce transparency'));
    await tester.ensureVisible(webRtc);
    await tester.pumpAndSettle();
    await tester.tap(webRtc);
    await tester.pumpAndSettle();
    final rate = find.text('Request 60 fps instead of 30');
    await tester.ensureVisible(rate);
    await tester.tap(rate);
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SettingsView)),
    );
    final current = container.read(settingsProvider);
    expect(current.solid, isTrue);
    expect(current.webRtc, isTrue);
    expect(current.highFrameRate, isTrue);
    expect(connection.preferences, current);
    container.invalidate(settingsProvider);
    expect(container.read(settingsProvider), current);
    await tester.pumpWidget(const SizedBox.shrink());
    final closing = connection.close().whenComplete(() => closed = true);
    for (var i = 0; i < 100 && !closed; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(closed, isTrue);
    await closing;
    await tester.runAsync(() async {
      final reopened = await open();
      try {
        expect(reopened.connection.preferences, current);
      } finally {
        await reopened.connection.close();
      }
    });
  });

  test(
    'Settings.update ignores updates after connection close or dispose',
    () async {
      final connection = FakeLibraryConnection(
        preferences: const Preferences(protonPath: '/initial'),
      );
      final database = FakeLibraryDatabase();
      final container = ProviderContainer(
        overrides: [
          connectionProvider.overrideWithValue(connection),
          preferencesStoreProvider.overrideWithValue(database),
        ],
      );
      expect(container.read(settingsProvider).protonPath, '/initial');
      connection.closedValue = true;
      await container
          .read(settingsProvider.notifier)
          .update((p) => p.copyWith(protonPath: '/after-close'));
      expect(container.read(settingsProvider).protonPath, '/initial');
      expect(database.saved, isEmpty);
      connection.closedValue = false;
      final update = container.read(settingsProvider.notifier).update;
      container.dispose();
      await update((p) => p.copyWith(protonPath: '/after-dispose'));
      expect(database.saved, isEmpty);
    },
  );

  testWidgets(
    'ProtonPathField defers flush on dispose within 400ms without mutating synchronously',
    (tester) async {
      final connection = FakeLibraryConnection(
        preferences: const Preferences(protonPath: ''),
      );
      final database = FakeLibraryDatabase();
      var syncDuringBuildOrDispose = false;
      final container = ProviderContainer(
        overrides: [
          connectionProvider.overrideWithValue(connection),
          preferencesStoreProvider.overrideWithValue(database),
        ],
      );
      addTearDown(container.dispose);

      // Edit and immediately unmount (tab switch) within the 400ms debounce window.
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: ProtonPathField(
                initialValue: '',
                label: 'Proton path',
                onCommit: (path) {
                  // Must run after widget teardown, never synchronously inside dispose().
                  if (tester.binding.schedulerPhase ==
                      SchedulerPhase.persistentCallbacks) {
                    syncDuringBuildOrDispose = true;
                  }
                  container
                      .read(settingsProvider.notifier)
                      .update((p) => p.copyWith(protonPath: path));
                },
              ),
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(TextFormField), '  /opt/proton  ');
      await tester.pump(const Duration(milliseconds: 100));
      expect(container.read(settingsProvider).protonPath, '');
      await tester.pumpWidget(const SizedBox.shrink());
      expect(syncDuringBuildOrDispose, isFalse);
      expect(container.read(settingsProvider).protonPath, '/opt/proton');
      expect(database.saved.single.protonPath, '/opt/proton');

      // Edit and immediately disconnect (connection closed + disposed) within 400ms.
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: ProtonPathField(
                initialValue: '/opt/proton',
                label: 'Proton path',
                onCommit: (path) {
                  container
                      .read(settingsProvider.notifier)
                      .update((p) => p.copyWith(protonPath: path));
                },
              ),
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(TextFormField), '/opt/proton-next');
      await tester.pump(const Duration(milliseconds: 100));
      connection.closedValue = true;
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(container.read(settingsProvider).protonPath, '/opt/proton');
      expect(database.saved, hasLength(1));
      expect(tester.takeException(), isNull);
    },
  );
}

import 'dart:io';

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
    final root = Directory.systemTemp.createTempSync('vnvault-settings');
    addTearDown(() => root.deleteSync(recursive: true));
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
            libraryDatabaseProvider.overrideWithValue(session.database),
            workDatabaseProvider.overrideWithValue(session.jobs),
          ],
          child: MaterialApp(
            home: Scaffold(body: SettingsView(onDisconnect: () async {})),
          ),
        ),
      ),
    );
    // Both handlers belong to the same rendered frame.
    await tester.tap(find.text('Reduce transparency'));
    await tester.tap(find.text('Use WebRTC instead of WebSockets'));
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
}

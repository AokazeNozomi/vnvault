import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/vault/vault_controller.dart';
import 'package:vnvault/features/vault/vault_guard_view.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault/main.dart';
import 'package:vnvault/ui/gamepad.dart';

import '../../support/fakes.dart';
import '../../support/native_pad.dart';
import '../../support/shortcuts.dart';
import '../../support/test_folder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final server = Uri.parse('https://library.invalid/');
  const token = 'fixture-token';
  const password = 'long fixture passphrase';
  late Directory temp;
  late GameRuntime runtime;
  late DiskVaultStorage disk;
  late VaultController vault;

  setUp(() async {
    temp = testFolder('vnvault-guard-');
    disk = DiskVaultStorage(temp);
    runtime = GameRuntime(
      private: true,
      linuxSupervisor: p.join(temp.path, 'vnvault-supervisor'),
    );
    vault = VaultController(
      runtime: runtime,
      storage: disk,
      onBeforeUnmount: () async {
        expect(vault.session, isNull);
        expect(runtime.locked, isTrue);
        disk.events.add('close');
        if (disk.busy) throw StateError('Pending writes');
      },
    );
  });

  tearDown(() async {
    disk.refuse = false;
    disk.busy = false;
    await vault.lock();
    vault.dispose();
  });

  testWidgets('pausing closes the session and resume cannot reopen it', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await vault.initialize(password, server: server, token: token);
    });
    await tester.pumpWidget(
      VaultGuard(
        controller: vault,
        onUnlock: () => fail('unexpected unlock'),
        child: const SizedBox(),
      ),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(vault.session, isNull);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(vault.session, isNull);
    expect(disk.events, ['mount', 'close', 'unmount']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('busy volume blocks the ordinary UI until retry succeeds', (
    tester,
  ) async {
    await tester.pumpWidget(
      TranslationProvider(
        child: VNVault(support: temp, storage: disk),
      ),
    );
    final controller = tester
        .widget<VaultGuard>(find.byType(VaultGuard))
        .controller;
    await tester.runAsync(() async {
      await controller.initialize(password, server: server, token: token);
    });
    disk.refuse = true;
    await sendCtrlShiftShortcut(tester, LogicalKeyboardKey.f12);
    await tester.pumpAndSettle();
    expect(controller.cleanupRequired, isTrue);
    expect(find.text('Open a library'), findsNothing);
    expect(
      find.textContaining('Files may still be accessible'),
      findsOneWidget,
    );
    expect(find.textContaining(server.host), findsNothing);
    expect(find.textContaining(token), findsNothing);
    expect(await tester.binding.handleRequestAppExit(), AppExitResponse.cancel);
    await tester.pumpAndSettle();
    expect(controller.cleanupRequired, isTrue);
    await sendCtrlShiftShortcut(tester, LogicalKeyboardKey.f9);
    await tester.pumpAndSettle();
    expect(find.text('Passphrase'), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
    disk.refuse = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(controller.cleanupRequired, isFalse);
    expect(find.text('Open a library'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    expect(await tester.binding.handleRequestAppExit(), AppExitResponse.exit);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'native D-pad and A trigger the hidden sequence without confirming a button',
    (tester) async {
      final pad = NativePad(tester);
      var reveals = 0;
      var confirmations = 0;
      await tester.pumpWidget(
        VaultGuard(
          controller: vault,
          onUnlock: () => reveals++,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Focus(
              autofocus: true,
              onKeyEvent: (_, event) {
                if (event.logicalKey == LogicalKeyboardKey.gameButtonA) {
                  confirmations++;
                }
                return KeyEventResult.handled;
              },
              child: const SizedBox(),
            ),
          ),
        ),
      );
      await tester.pump();
      for (final name in [
        'dpadUp',
        'dpadUp',
        'dpadDown',
        'dpadDown',
        'dpadLeft',
        'dpadRight',
        'dpadLeft',
        'dpadRight',
        'a',
      ]) {
        await pad.tap(name);
      }
      expect(reveals, 1);
      expect(confirmations, 0);
      await pad.tap('a');
      expect(confirmations, 1);
    },
    skip: !useNativeGamepad,
  );

  testWidgets(
    'the hidden keyboard sequence dispatches unlock without a visible control',
    (tester) async {
      var reveals = 0;
      var locks = 0;
      await tester.pumpWidget(
        VaultGuard(
          controller: vault,
          onLock: () => locks++,
          onUnlock: () => reveals++,
          child: const SizedBox(),
        ),
      );
      expect(reveals, 0);
      for (final key in [
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowUp,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowDown,
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.arrowRight,
        LogicalKeyboardKey.enter,
      ]) {
        await tester.sendKeyEvent(key);
      }
      expect(reveals, 1);
      await sendCtrlShiftShortcut(tester, LogicalKeyboardKey.f12);
      expect(locks, 1);
      await tester.pumpWidget(const SizedBox());
      expect(locks, 1);
    },
  );
}

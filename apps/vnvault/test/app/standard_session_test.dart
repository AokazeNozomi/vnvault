import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:vnvault/app/app_shell.dart';
import 'package:vnvault/app/session_coordinator.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/vault/unlock_view.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault/main.dart';

import '../support/fakes.dart';
import '../support/http.dart';
import '../support/shortcuts.dart';
import '../support/test_folder.dart';

class _Api {
  _Api(this.server) {
    server.listen(_handle);
  }
  final HttpServer server;
  final received = Completer<void>();
  final release = Completer<void>();
  final replied = Completer<void>();
  bool reject = false;
  Uri get origin => Uri.http('127.0.0.1:${server.port}', '/');

  Future<void> _handle(HttpRequest request) async {
    await request.drain<void>();
    if (!received.isCompleted) received.complete();
    await release.future;
    try {
      request.response.headers.contentType = ContentType.json;
      if (reject) {
        request.response.statusCode = HttpStatus.forbidden;
      } else {
        request.response.write(switch (request.uri.path) {
          '/api/rpc/library/profile' => jsonEncode('a' * 64),
          '/api/rpc/library/list' => '[]',
          '/api/rpc/play/hosts' => jsonEncode('[]'),
          _ => throw StateError('Unexpected request: ${request.uri.path}'),
        });
      }
      await request.response.close();
    } on SocketException {
      // A cancelled login can already have closed the connection.
    } finally {
      if (!replied.isCompleted) replied.complete();
    }
  }

  Future<void> connect(SessionCoordinator coordinator, String name) =>
      HttpOverrides.runWithHttpOverrides(
        () => coordinator.connectStandard(origin, 'test-token', name),
        LoopbackHttpOverrides(),
      );

  Future<void> close() async {
    if (!release.isCompleted) release.complete();
    await server.close(force: true);
  }
}

class _PausedWrite extends Fake implements File {
  _PausedWrite(this.file);
  final File file;
  final writing = Completer<void>();
  final release = Completer<void>();

  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) async {
    writing.complete();
    await release.future;
    return file.writeAsString(contents);
  }
}

Future<SessionCoordinator> _openCoordinator(Directory root) async {
  final coordinator = SessionCoordinator(
    support: root,
    storage: UnusedVaultStorage(),
    startupCheck: () async => true,
    autoRestore: false,
  );
  for (var i = 0; i < 100 && coordinator.startup != StartupStatus.ready; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(coordinator.startup, StartupStatus.ready);
  return coordinator;
}

Future<void> _waitForIO(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 200 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(ready(), isTrue);
}

void main() {
  const deadline = Duration(seconds: 10);
  late Directory root;
  late File last;
  late _Api first;
  late _Api second;

  setUp(() async {
    root = testFolder('vnvault-standard-');
    last = File(p.join(root.path, 'last-server'));
    first = _Api(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
    second = _Api(await HttpServer.bind(InternetAddress.loopbackIPv4, 0))
      ..release.complete();
  });

  tearDown(() async {
    await first.close();
    await second.close();
  });

  test(
    'a replaced login cannot overwrite a later connection or its profile',
    () async {
      final coordinator = await _openCoordinator(root);
      addTearDown(coordinator.dispose);
      final cancelled = first
          .connect(coordinator, 'First')
          .then<Object?>((_) => null, onError: (Object error) => error);
      await first.received.future.timeout(deadline);
      coordinator.showUnlockForm();
      expect(coordinator.screen, isA<UnlockScreen>());
      coordinator.conceal();
      expect(coordinator.screen, isA<LocalOnlyScreen>());
      await second.connect(coordinator, 'Second').timeout(deadline);
      expect(await cancelled.timeout(deadline), isNotNull);
      expect(first.release.isCompleted, isFalse);
      expect(await last.readAsString(), '${second.origin}\nSecond');
      final active = coordinator.standardSession!.connection;
      expect(active.origin, second.origin);
      first.release.complete();
      await first.replied.future.timeout(deadline);
      expect(coordinator.standardSession!.connection, same(active));
      expect(active.online, isTrue);
      expect(last.readAsStringSync(), '${second.origin}\nSecond');
      await coordinator.disconnect();
      expect(active.closed, isTrue);
      expect(coordinator.screen, isA<LocalOnlyScreen>());
    },
  );

  test(
    'exit drains authentication without waiting for a late response',
    () async {
      final coordinator = await _openCoordinator(root);
      addTearDown(coordinator.dispose);
      final pending = first
          .connect(coordinator, 'First')
          .then<Object?>((_) => null, onError: (Object error) => error);
      await first.received.future.timeout(deadline);
      await coordinator.exit().timeout(deadline);
      expect(await pending.timeout(deadline), isNotNull);
      first.release.complete();
      await first.replied.future.timeout(deadline);
      expect(await last.exists(), isFalse);
      expect(coordinator.standardSession, isNull);
    },
  );

  test(
    'a rejected login can retry and reconnect with an isolated runtime',
    () async {
      final coordinator = await _openCoordinator(root);
      addTearDown(coordinator.dispose);
      first.reject = true;
      first.release.complete();
      await expectLater(first.connect(coordinator, 'First'), throwsA(anything));
      expect(await last.exists(), isFalse);
      await second.connect(coordinator, 'Second').timeout(deadline);
      final active = coordinator.standardSession!.connection;
      final activeRuntime = coordinator.standardSession!.runtime;
      await coordinator.disconnect();
      expect(active.closed, isTrue);
      await coordinator.connectStandard(second.origin, '', 'Other');
      final reopenedRuntime = coordinator.standardSession!.runtime;
      expect(reopenedRuntime, isNot(same(activeRuntime)));
      expect(last.readAsStringSync(), '${second.origin}\nOther');
      await coordinator.disconnect();
    },
  );

  test(
    'disposing during a pending last-server write closes the adopted session',
    () async {
      final coordinator = await _openCoordinator(root);
      final paused = _PausedWrite(last);
      final zone = Zone.current;
      final connecting = IOOverrides.runZoned(
        () => coordinator.connectStandard(second.origin, '', 'Second'),
        createFile: (path) =>
            path == last.path ? paused : zone.run(() => File(path)),
      );
      await paused.writing.future.timeout(deadline);
      final active = coordinator.standardSession!.connection;
      coordinator.dispose();
      paused.release.complete();
      await connecting.timeout(deadline);
      await active.close().timeout(deadline);
      expect(active.closed, isTrue);
    },
  );

  testWidgets(
    'VNVault renders AppShell immediately in local-first mode and opens UnlockForm on shortcut',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        TranslationProvider(
          child: VNVault(support: root, storage: UnusedVaultStorage()),
        ),
      );
      await _waitForIO(tester, () => find.byType(AppShell).evaluate().isNotEmpty);
      expect(find.byType(AppShell), findsOneWidget);
      expect(find.text('Connect Server'), findsOneWidget);
      expect(find.text('Open offline'), findsNothing);
      final scope = ProviderScope.containerOf(
        tester.element(find.byType(AppShell)),
        listen: false,
      );
      expect(scope.read(gameRuntimeProvider).private, isFalse);
      await sendCtrlShiftShortcut(tester, LogicalKeyboardKey.f9);
      await tester.pumpAndSettle();
      expect(find.byType(UnlockForm), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(AppShell), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

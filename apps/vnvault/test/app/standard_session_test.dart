import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:vnvault/app/home.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/connections/connection_view.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/launcher/stream_controller.dart';
import 'package:vnvault/features/library/library_controller.dart';
import 'package:vnvault/features/vault/unlock_view.dart';
import 'package:vnvault/features/vault/vault_guard_view.dart';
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

  Future<void> connect(ConnectForm form, String name) =>
      HttpOverrides.runWithHttpOverrides(
        () => form.onConnect(origin, 'test-token', name),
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

Future<void> _show(WidgetTester tester, Directory root) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1280, 800);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    TranslationProvider(
      child: VNVault(support: root, storage: UnusedVaultStorage()),
    ),
  );
  await tester.pumpAndSettle();
}

ConnectForm _form(WidgetTester tester) =>
    tester.widget<ConnectForm>(find.byType(ConnectForm));

LibraryConnection _active(WidgetTester tester) => ProviderScope.containerOf(
  tester.element(find.byType(Home)),
  listen: false,
).read(connectionProvider);

Future<void> _waitForIO(WidgetTester tester, bool Function() ready) async {
  for (var i = 0; i < 200 && !ready(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(ready(), isTrue);
}

Future<void> _disconnect(WidgetTester tester) async {
  final active = _active(tester);
  if (active.online) {
    // Allow real loopback I/O to finish alongside Flutter's simulated clock.
    final scope = ProviderScope.containerOf(
      tester.element(find.byType(Home)),
      listen: false,
    );
    final hosts = tester.widget<FutureBuilder<List<StreamHost>>>(
      find.byType(FutureBuilder<List<StreamHost>>),
    );
    var loaded = false;
    unawaited(hosts.future!.then((_) => loaded = true));
    await _waitForIO(
      tester,
      () =>
          loaded &&
          scope.read(libraryProvider).asData?.value.refreshing == false,
    );
  }
  final closing = tester.widget<Home>(find.byType(Home)).onDisconnect();
  await _waitForIO(
    tester,
    () => find.text(active.origin.toString()).evaluate().isNotEmpty,
  );
  await closing;
  await tester.pumpAndSettle();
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

  testWidgets(
    'a replaced login cannot overwrite a later connection or its profile',
    (tester) async {
      await _show(tester, root);
      final original = _form(tester);
      late Future<Object?> cancelled;
      await tester.runAsync(() async {
        cancelled = first
            .connect(original, 'First')
            .then<Object?>((_) => null, onError: (Object error) => error);
        await first.received.future.timeout(deadline);
      });
      await sendCtrlShiftShortcut(tester, LogicalKeyboardKey.f9);
      await tester.pumpAndSettle();
      expect(find.byType(UnlockForm), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      final replacement = _form(tester);
      expect(replacement, isNot(same(original)));
      await tester.runAsync(() async {
        await second.connect(replacement, 'Second').timeout(deadline);
        expect(await cancelled.timeout(deadline), isNotNull);
        expect(first.release.isCompleted, isFalse);
        expect(await last.readAsString(), '${second.origin}\nSecond');
      });
      await tester.pump();
      final active = _active(tester);
      expect(active.origin, second.origin);
      await tester.runAsync(() async {
        first.release.complete();
        await first.replied.future.timeout(deadline);
      });
      await tester.pump();
      expect(_active(tester), same(active));
      expect(active.online, isTrue);
      expect(last.readAsStringSync(), '${second.origin}\nSecond');
      await _disconnect(tester);
      expect(active.closed, isTrue);
      expect(find.byType(ConnectForm), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'exit drains authentication without waiting for a late response',
    (tester) async {
      await _show(tester, root);
      final form = _form(tester);
      final exit = tester.widget<VaultGuard>(find.byType(VaultGuard)).onExit!;
      await tester.runAsync(() async {
        final pending = first
            .connect(form, 'First')
            .then<Object?>((_) => null, onError: (Object error) => error);
        await first.received.future.timeout(deadline);
        await exit().timeout(deadline);
        expect(await pending.timeout(deadline), isNotNull);
        first.release.complete();
        await first.replied.future.timeout(deadline);
        expect(await last.exists(), isFalse);
      });
      await tester.pumpAndSettle();
      expect(find.byType(Home), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'a rejected login can retry and reconnect with an isolated runtime',
    (tester) async {
      await _show(tester, root);
      final form = _form(tester);
      await tester.runAsync(() async {
        first.reject = true;
        first.release.complete();
        await expectLater(first.connect(form, 'First'), throwsA(anything));
        expect(await last.exists(), isFalse);
        await second.connect(form, 'Second').timeout(deadline);
      });
      await tester.pump();
      final active = _active(tester);
      final activeRuntime = ProviderScope.containerOf(
        tester.element(find.byType(Home)),
        listen: false,
      ).read(gameRuntimeProvider);
      await _disconnect(tester);
      expect(active.closed, isTrue);
      final next = _form(tester);
      await tester.runAsync(() => next.onConnect(second.origin, '', 'Other'));
      await tester.pump();
      final reopenedRuntime = ProviderScope.containerOf(
        tester.element(find.byType(Home)),
        listen: false,
      ).read(gameRuntimeProvider);
      expect(reopenedRuntime, isNot(same(activeRuntime)));
      expect(last.readAsStringSync(), '${second.origin}\nOther');
      await _disconnect(tester);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'disposing during a pending last-server write closes the adopted session',
    (tester) async {
      await _show(tester, root);
      final form = _form(tester);
      late Future<void> connecting;
      late _PausedWrite paused;
      await tester.runAsync(() async {
        paused = _PausedWrite(last);
        final zone = Zone.current;
        connecting = IOOverrides.runZoned(
          () => form.onConnect(second.origin, '', 'Second'),
          createFile: (path) =>
              path == last.path ? paused : zone.run(() => File(path)),
        );
        await paused.writing.future.timeout(deadline);
      });
      await tester.pump();
      final active = _active(tester);
      await tester.pumpWidget(const SizedBox());
      expect(active.closed, isTrue);
      var connectedDone = false;
      var closedDone = false;
      unawaited(connecting.whenComplete(() => connectedDone = true));
      unawaited(active.close().whenComplete(() => closedDone = true));
      paused.release.complete();
      await _waitForIO(tester, () => connectedDone && closedDone);
      await connecting.timeout(deadline);
      await active.close().timeout(deadline);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}

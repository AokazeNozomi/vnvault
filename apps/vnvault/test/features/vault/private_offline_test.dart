import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Title;
import 'package:path/path.dart' as p;
import 'package:vnvault/app/session_coordinator.dart';
import 'package:vnvault/core/preferences.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/launcher_controller.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/launcher/stream_controller.dart';
import 'package:vnvault/features/library/library_controller.dart';
import 'package:vnvault/features/library/library_repository.dart';
import 'package:vnvault/features/vault/unlock_view.dart';
import 'package:vnvault/features/vault/vault_controller.dart';
import 'package:vnvault/features/vault/vault_guard_view.dart';
import 'package:vnvault/features/work/work_repository.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault/main.dart';

import '../../support/http.dart';
import '../../support/shortcuts.dart';
import '../../support/test_folder.dart';

const _password = 'example passphrase';
const _token = 'fixture-login';

class _Volume implements VaultStorage {
  _Volume(this.root);
  final Directory root;
  File get config => File(p.join(root.path, 'connection.json'));
  bool exists = false;
  bool mounted = false;
  int opens = 0;

  @override
  Future<bool> configured() async => exists;

  @override
  Future<Directory> mount(String passphrase, {required bool initialize}) async {
    opens++;
    if (passphrase != _password || initialize == exists || mounted) {
      throw StateError('Cannot open');
    }
    exists = true;
    mounted = true;
    return root;
  }

  @override
  Future<void> unmount() async => mounted = false;
}

class _Process extends Fake implements GameProcess {
  @override
  Future<int> get exitCode => Future.value(0);
}

class _Runtime extends GameRuntime {
  _Runtime() : super(private: true);
  String? launched;
  @override
  Future<GameProcess> launch({
    required Directory directory,
    required String executable,
    required Directory prefix,
    LaunchProfile profile = const LaunchProfile(),
  }) async {
    if (locked) throw StateError('Locked');
    launched = p.join(directory.path, executable);
    return _Process();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late _Volume volume;
  late _Runtime runtime;
  late VaultController vault;
  LibrarySession? session;
  final origin = Uri.parse('https://example.invalid/library/');
  setUp(() async {
    temp = testFolder('vnvault-offline-');
    volume = _Volume(await Directory(p.join(temp.path, 'mounted')).create());
    runtime = _Runtime();
    vault = VaultController(
      runtime: runtime,
      storage: volume,
      onBeforeUnmount: () async {
        await session?.connection.close();
        session = null;
      },
    );
  });
  tearDown(() async {
    await vault.lock();
    vault.dispose();
  });

  Future<LibrarySession> open(VaultSession vaultSession) async =>
      session = await openLibrarySession(
        origin: vaultSession.server,
        root: vaultSession.root,
        key: vaultSession.token,
        private: true,
        runtime: runtime,
        attempt: ConnectionAttempt(),
      );

  test(
    'offline requires an existing volume, passphrase and saved address',
    () async {
      await expectLater(vault.unlockOffline(_password), throwsStateError);
      await expectLater(
        vault.unlock(_password, token: ''),
        throwsFormatException,
      );
      await expectLater(
        vault.initialize(_password, server: origin, token: ''),
        throwsFormatException,
      );
      await expectLater(vault.unlockOffline(''), throwsFormatException);
      expect(volume.opens, 0);
      await vault.initialize(_password, server: origin, token: _token);
      await vault.lock();
      expect(await volume.config.exists(), isFalse);
      await expectLater(vault.unlockOffline(_password), throwsStateError);
      expect(volume.mounted, isFalse);
      final session = await vault.unlock(
        _password,
        token: _token,
        newServer: origin,
      );
      await vault.saveServer(session);
      await vault.lock();
      await expectLater(
        vault.unlockOffline('wrong password'),
        throwsStateError,
      );
      expect(runtime.locked, isTrue);
      final offline = await vault.unlockOffline(_password);
      expect(offline.server, origin);
      expect(offline.token, isEmpty);
      await expectLater(vault.saveServer(offline), throwsStateError);
      await vault.lock();
      expect(volume.mounted, isFalse);
      expect(runtime.locked, isTrue);
    },
    skip: !GameRuntime.supported,
  );

  test(
    'offline play selects the same installation without a network request',
    () async {
      final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => api.close(force: true));
      final requests = <String>[];
      api.listen((request) async {
        requests.add(request.uri.path);
        await request.drain<void>();
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode('a' * 64));
        await request.response.close();
      });
      await HttpOverrides.runWithHttpOverrides(() async {
        final address = Uri.http('127.0.0.1:${api.port}', '/');
        final signedIn = await vault.initialize(
          _password,
          server: address,
          token: _token,
        );
        final online = await open(signedIn);
        expect(requests, ['/api/rpc/library/profile']);
        await vault.saveServer(signedIn);
        await online.database.replaceTitles([
          const Title(entry: 1, name: 'Orchid', folder: 'Orchid'),
        ]);
        final folder = await Directory(
          p.join(online.connection.home.path, 'games', '1', 'release-test'),
        ).create(recursive: true);
        final executable = await File(p.join(folder.path, 'read.exe')).create();
        await File(p.join(folder.parent.path, 'state.json')).writeAsString(
          jsonEncode({
            'current': {
              'folder': 'release-test',
              'build': 'a' * 64,
              'executable': 'read.exe',
            },
          }),
        );
        await vault.lock();
        requests.clear();
        final active = await vault.unlockOffline(_password);
        final offline = await open(active);
        expect(offline.connection.online, isFalse);
        expect(offline.connection.home.path, online.connection.home.path);
        await expectLater(
          offline.connection.client.library.list(offset: 0),
          throwsA(anything),
        );
        await expectLater(
          offline.connection.controlClient.play.hosts(),
          throwsA(anything),
        );
        await expectLater(
          offline.connection.artwork.load(address),
          throwsStateError,
        );
        await expectLater(
          offline.connection.installer.authorization(),
          throwsStateError,
        );
        final providers = ProviderContainer(
          overrides: [
            connectionProvider.overrideWithValue(offline.connection),
            libraryDatabaseProvider.overrideWithValue(offline.database),
            workDatabaseProvider.overrideWithValue(offline.jobs),
          ],
        );
        try {
          final cache = await providers.read(libraryProvider.future);
          expect(cache.stale, isTrue);
          final game = cache.novels.single;
          expect(game.installed, isTrue);
          final launcher = Launcher(
            offline.connection,
            runtime,
            offline.database,
            game,
            const Preferences(sync: true),
          );
          expect(
            await StreamHost.list(offline.connection, runtime: runtime),
            isEmpty,
          );
          await launcher.play();
          expect(runtime.launched, executable.path);
          await providers.read(libraryProvider.notifier).refresh();
        } finally {
          providers.dispose();
        }
        await vault.lock();
        expect(offline.connection.closed, isTrue);
        expect(runtime.locked, isTrue);
        expect(volume.mounted, isFalse);
        expect(requests, isEmpty);
      }, LoopbackHttpOverrides());
    },
    skip: !GameRuntime.supported,
  );

  testWidgets('only an explicit offline action can skip authentication', (
    tester,
  ) async {
    final actions = <UnlockAction>[];
    Future<void> render({required bool configured}) async {
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: UnlockForm(
              key: ValueKey(configured),
              configured: () async => configured,
              onCancel: () {},
              onUnlock: (action, server, token, passphrase) async {
                expect(server, isNull);
                expect(token, isEmpty);
                expect(passphrase, _password);
                actions.add(action);
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await render(configured: false);
    expect(find.text('Access token'), findsNothing);
    expect(find.text('Open offline'), findsNothing);
    expect(find.text('Change server address'), findsNothing);
    await render(configured: true);
    expect(find.text('Access token'), findsNothing);
    await tester.tap(find.text('Open offline'));
    await tester.pumpAndSettle();
    expect(actions, isEmpty);
    await tester.enterText(find.byType(TextField).last, _password);
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    expect(actions, isEmpty);
    await tester.enterText(find.byType(TextField).last, _password);
    await tester.tap(find.text('Open offline'));
    await tester.pumpAndSettle();
    expect(actions, [UnlockAction.offline]);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }, skip: !GameRuntime.supported);

  testWidgets('changing the encrypted server is explicit and waits for login', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    final standard = Directory(p.join(temp.path, 'standard'));
    await tester.runAsync(() async {
      await standard.create();
      final session = await vault.initialize(
        _password,
        server: origin,
        token: _token,
      );
      await vault.saveServer(session);
      await vault.lock();
    });
    await tester.pumpWidget(
      TranslationProvider(
        child: VNVault(support: standard, storage: volume),
      ),
    );
    expect(find.text('Change server address'), findsNothing);
    expect(find.text('Passphrase'), findsNothing);

    Future<UnlockForm> form() async {
      await sendCtrlShiftShortcut(tester, LogicalKeyboardKey.f9);
      await tester.pumpAndSettle();
      expect(find.text('Change server address'), findsOneWidget);
      expect(find.text('Open offline'), findsOneWidget);
      expect(find.text('Access token'), findsNothing);
      expect(find.textContaining(origin.host), findsNothing);
      await tester.tap(find.text('Change server address'));
      await tester.pumpAndSettle();
      expect(find.text('Open offline'), findsNothing);
      expect(find.text('Server address'), findsOneWidget);
      return tester.widget<UnlockForm>(find.byType(UnlockForm));
    }

    final first = await form();
    late Uri replacement;
    final controller = tester
        .widget<VaultGuard>(find.byType(VaultGuard))
        .controller;
    await tester.runAsync(() async {
      final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      replacement = Uri.http('127.0.0.1:${api.port}', '/');
      api.listen((request) async {
        await request.drain<void>();
        request.response.headers.contentType = ContentType.json;
        if (request.headers.value('authorization') == 'Bearer accepted') {
          request.response.write(
            request.uri.path == '/api/rpc/library/profile'
                ? jsonEncode('a' * 64)
                : '[]',
          );
        } else {
          request.response.statusCode = 403;
        }
        await request.response.close();
      });
      addTearDown(() => api.close(force: true));
      await HttpOverrides.runWithHttpOverrides(() async {
        await expectLater(
          first.onUnlock(
            UnlockAction.changeServer,
            replacement,
            'rejected',
            _password,
          ),
          throwsA(anything),
        );
        expect(volume.mounted, isFalse);
        expect(
          await volume.config.readAsString(),
          jsonEncode({'server': origin.toString()}),
        );
      }, LoopbackHttpOverrides());
    });
    await tester.pumpAndSettle();
    expect(find.text('All Games'), findsWidgets);
    final second = await form();
    await tester.runAsync(() async {
      await HttpOverrides.runWithHttpOverrides(() async {
        await second.onUnlock(
          UnlockAction.changeServer,
          replacement,
          'accepted',
          _password,
        );
        expect(controller.session?.server, replacement);
        expect(
          await volume.config.readAsString(),
          jsonEncode({'server': replacement.toString()}),
        );
        await controller.lock();
      }, LoopbackHttpOverrides());
    });
    await tester.pumpAndSettle();
    expect(find.text('All Games'), findsWidgets);
    expect(find.text('Change server address'), findsNothing);
    await sendCtrlShiftShortcut(tester, LogicalKeyboardKey.f9);
    await tester.pumpAndSettle();
    final offline = tester.widget<UnlockForm>(find.byType(UnlockForm));
    await tester.runAsync(() async {
      await offline.onUnlock(UnlockAction.offline, null, '', _password);
      expect(controller.session?.server, replacement);
      expect(controller.session?.token, isEmpty);
      await controller.lock();
    });
    await tester.pumpAndSettle();
    expect(volume.mounted, isFalse);
    // Private Vault must never write session tokens into standard support dir.
    expect(
      await tester.runAsync(
        () => Directory(p.join(standard.path, 'session-tokens')).exists(),
      ),
      isFalse,
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }, skip: !GameRuntime.supported);

  testWidgets('UnlockForm offers Retry when configured() fails', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          home: UnlockForm(
            configured: () async {
              if (++attempts == 1) throw StateError('biometric cancelled');
              return false;
            },
            onCancel: () {},
            onUnlock: (_, _, _, _) async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(attempts, 1);
    expect(find.text('Retry'), findsOneWidget);
    final disabledConnect = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Connect'),
    );
    expect(disabledConnect.onPressed, isNull);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
    expect(find.text('Retry'), findsNothing);
    final enabledConnect = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Connect'),
    );
    expect(enabledConnect.onPressed, isNotNull);
  });
}

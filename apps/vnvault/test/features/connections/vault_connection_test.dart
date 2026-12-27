import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vnvault/app/session_coordinator.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/runtime.dart';

import '../../support/test_folder.dart';

class _BusyRuntime extends GameRuntime {
  _BusyRuntime() : super(private: true);
  int attempts = 0;
  @override
  Future<void> stopAll() async {
    if (++attempts == 1) throw StateError('Still running');
    await super.stopAll();
  }
}

void main() {
  late Directory temp;
  setUp(() async {
    temp = testFolder('vnvault-connection-');
  });

  test('panic interrupts the live authentication request', () async {
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    final received = Completer<void>();
    api.listen((request) async {
      await request.drain<void>();
      received.complete();
      // Keep the response open until the client aborts it.
    });
    final attempt = ConnectionAttempt();
    final connection = LibraryConnection.open(
      origin: Uri.parse('http://127.0.0.1:${api.port}'),
      root: temp,
      key: 'sample',
      private: true,
      attempt: attempt,
    );
    await received.future.timeout(const Duration(seconds: 5));
    attempt.cancel();
    await expectLater(
      connection.timeout(const Duration(seconds: 4)),
      throwsA(isNot(isA<TimeoutException>())),
    );
  });

  test(
    'a failed process shutdown can be retried without accepting work',
    () async {
      final runtime = _BusyRuntime();
      final session = await LibraryConnection.open(
        origin: Uri.parse('https://library.invalid'),
        root: temp,
        key: '',
        private: true,
        stopRuntime: runtime.stopAll,
      );
      final closing = session.close();
      // Do not leave network image requests live while detaching a host
      // or waiting for the operating system to stop a game.
      expect(session.artwork.closed, isTrue);
      await expectLater(closing, throwsStateError);
      expect(session.closed, isTrue);
      await expectLater(session.track(() async {}), throwsStateError);
      final retry = session.close();
      expect(session.close(), same(retry));
      await retry;
      expect(runtime.attempts, 2);
      await session.close();
      expect(runtime.attempts, 2);
    },
  );

  test(
    'private databases cannot follow profile links outside the mount',
    () async {
      final root = await Directory(p.join(temp.path, 'mount')).create();
      final outside = await Directory(p.join(temp.path, 'outside')).create();
      Future<LibrarySession> open() => openLibrarySession(
        origin: Uri.parse('https://library.invalid'),
        root: root,
        key: '',
        private: true,
        runtime: GameRuntime(private: true),
      );
      final session = await open();
      await session.connection.close();
      final sidecar = Link(
        p.join(session.connection.home.path, 'work.sqlite-wal'),
      );
      await sidecar.create(p.join(outside.path, 'metadata'));
      await expectLater(open(), throwsStateError);
      await session.connection.home.delete(recursive: true);
      await Link(session.connection.home.path).create(outside.path);
      await expectLater(
        open(),
        throwsA(anyOf(isA<StateError>(), isA<FileSystemException>())),
      );
      expect(await outside.list().isEmpty, isTrue);
    },
    skip: !Platform.isLinux,
  );

  test(
    'close runs all remaining cleanups when an earlier cleanup throws and rethrows first error',
    () async {
      final ran = <String>[];
      var failFirst = true;
      final session = await LibraryConnection.open(
        origin: Uri.parse('https://library.invalid'),
        root: temp,
        key: '',
        private: true,
        prepareStores:
            (
              home, {
              required private,
              required inMemory,
              required registerCleanup,
            }) async {
              registerCleanup(() async {
                ran.add('first');
                if (failFirst) throw StateError('first-cleanup-failed');
              });
              registerCleanup(() async {
                ran.add('second');
              });
              registerCleanup(() async {
                ran.add('third');
                throw StateError('third-cleanup-failed');
              });
              return (await LibraryConnection.open(
                origin: Uri.parse('https://library.invalid'),
                root: temp,
                key: '',
                private: true,
                inMemory: true,
              )).preferences;
            },
      );
      await expectLater(
        session.close(),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'first-cleanup-failed',
          ),
        ),
      );
      // All three cleanups ran despite first and third throwing.
      expect(ran, ['first', 'second', 'third']);
      // Completed second cleanup must not rerun on retry.
      ran.clear();
      failFirst = false;
      await expectLater(
        session.close(),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            'third-cleanup-failed',
          ),
        ),
      );
      expect(ran, ['first', 'third']);
    },
  );

  test(
    'failed open runs all registered cleanups even when one throws',
    () async {
      final ran = <String>[];
      var storesPrepared = false;
      await expectLater(
        LibraryConnection.open(
          origin: Uri.parse('https://library.invalid'),
          root: temp,
          key: '',
          private: true,
          attempt: ConnectionAttempt(),
          prepareStores:
              (
                home, {
                required private,
                required inMemory,
                required registerCleanup,
              }) async {
                storesPrepared = true;
                registerCleanup(() async {
                  ran.add('a');
                  throw StateError('a-failed');
                });
                registerCleanup(() async {
                  ran.add('b');
                });
                return (await LibraryConnection.open(
                  origin: Uri.parse('https://library.invalid'),
                  root: temp,
                  key: '',
                  private: true,
                  inMemory: true,
                )).preferences;
              },
          verifyStorage: () async {
            if (storesPrepared) throw StateError('storage-lost');
          },
        ),
        throwsA(
          isA<StateError>().having((e) => e.message, 'message', 'a-failed'),
        ),
      );
      expect(ran, ['a', 'b']);
    },
  );
}

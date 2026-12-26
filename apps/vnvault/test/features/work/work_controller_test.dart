import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/library/library_controller.dart';
import 'package:vnvault/features/library/library_model.dart';
import 'package:vnvault/features/library/library_repository.dart';
import 'package:vnvault/features/work/work_controller.dart';
import 'package:vnvault/features/work/work_repository.dart';
import 'package:vnvault_client/installer.dart';
import 'package:vnvault_client/vnvault_client.dart';

import '../../support/fakes.dart';

class _FakeBuild extends Fake implements EndpointBuild {
  _FakeBuild(this.handler);
  final Future<String> Function(int id, String patch) handler;

  @override
  Future<String> manifest(int id, String patch) => handler(id, patch);
}

class _FakeInstaller extends Fake implements GameInstaller {
  _FakeInstaller(this.onInstall);
  final Future<File> Function({
    required String manifest,
    int? expectedId,
    String? expectedPatch,
    required bool Function() cancelled,
    required DownloadProgress onProgress,
  })
  onInstall;

  @override
  Future<File> install(
    String raw, {
    int? expectedId,
    String? expectedPatch,
    ExtraSaveFiles? extraSaveFiles,
    DownloadProgress? onProgress,
    bool Function()? cancelled,
  }) => onInstall(
    manifest: raw,
    expectedId: expectedId,
    expectedPatch: expectedPatch,
    cancelled: cancelled ?? () => false,
    onProgress: onProgress ?? (_, _) {},
  );
}

class _FakeClient extends Fake implements Client {
  _FakeClient(this.build);
  @override
  final EndpointBuild build;
}

class _FakeConnection extends FakeLibraryConnection {
  _FakeConnection({required Client client, required this._installer})
    : super(online: true, client: client);

  final GameInstaller _installer;
  @override
  GameInstaller get installer => _installer;

  final _busy = <int>{};

  @override
  bool busy(int id) => _busy.contains(id);

  @override
  Future<T> exclusive<T>(int id, Future<T> Function() operation) async {
    if (!_busy.add(id)) throw StateError('Game in use');
    try {
      return await operation();
    } finally {
      _busy.remove(id);
    }
  }
}

class _FakeLibrary extends Library {
  int refreshes = 0;

  @override
  Future<Catalog> build() async =>
      (novels: const <Novel>[], refreshing: false, stale: false);

  @override
  Future<void> refresh({
    bool local = false,
    bool metadataRefresh = false,
  }) async {
    refreshes++;
  }
}

Future<void> _waitUntil(bool Function() ready) async {
  for (var i = 0; i < 100 && !ready(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(ready(), isTrue);
}

void main() {
  late LibraryDatabase libraryDb;
  late WorkDatabase workDb;

  setUp(() {
    libraryDb = LibraryDatabase.memory();
    workDb = WorkDatabase.memory();
  });

  tearDown(() async {
    await workDb.close();
    await libraryDb.close();
  });

  ProviderContainer createContainer({
    required _FakeConnection connection,
    _FakeLibrary? library,
  }) {
    final container = ProviderContainer(
      overrides: [
        connectionProvider.overrideWithValue(connection),
        libraryDatabaseProvider.overrideWithValue(libraryDb),
        workDatabaseProvider.overrideWithValue(workDb),
        libraryProvider.overrideWith(() => library ?? _FakeLibrary()),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  test(
    'concurrent enqueue updates queue via watchAll while active runs',
    () async {
      final firstStarted = Completer<void>();
      final releaseFirst = Completer<void>();
      final installed = <int>[];
      final connection = _FakeConnection(
        client: _FakeClient(_FakeBuild((id, patch) async => 'manifest-$id')),
        installer: _FakeInstaller(({
          required manifest,
          expectedId,
          expectedPatch,
          required cancelled,
          required onProgress,
        }) async {
          if (expectedId == 1) {
            firstStarted.complete();
            await releaseFirst.future;
          }
          if (!cancelled()) installed.add(expectedId!);
          return File('installed-$expectedId');
        }),
      );
      final library = _FakeLibrary();
      final container = createContainer(
        connection: connection,
        library: library,
      );
      final controller = container.read(transfersControllerProvider.notifier);

      await controller.enqueue(entry: 1, title: 'First');
      await firstStarted.future.timeout(const Duration(seconds: 5));
      await controller.enqueue(entry: 2, title: 'Second', patch: 'en');
      await _waitUntil(
        () => container.read(transfersControllerProvider).queue.length == 2,
      );
      expect(container.read(transfersControllerProvider).active, 1);

      releaseFirst.complete();
      await _waitUntil(
        () => container.read(transfersControllerProvider).queue.isEmpty,
      );
      expect(installed, [1, 2]);
      expect(library.refreshes, 2);
      expect(container.read(transfersControllerProvider).failed, isFalse);
    },
  );

  test('cancelling active download lets queued task finish', () async {
    final firstStarted = Completer<void>();
    final releaseFirst = Completer<void>();
    final installed = <int>[];
    final connection = _FakeConnection(
      client: _FakeClient(_FakeBuild((id, patch) async => 'manifest-$id')),
      installer: _FakeInstaller(({
        required manifest,
        expectedId,
        expectedPatch,
        required cancelled,
        required onProgress,
      }) async {
        if (expectedId == 1) {
          firstStarted.complete();
          await releaseFirst.future;
        }
        if (!cancelled()) installed.add(expectedId!);
        return File('installed-$expectedId');
      }),
    );
    final container = createContainer(connection: connection);
    final controller = container.read(transfersControllerProvider.notifier);

    await controller.enqueue(entry: 1, title: 'First');
    await firstStarted.future.timeout(const Duration(seconds: 5));
    await controller.enqueue(entry: 2, title: 'Second');
    await _waitUntil(
      () => container.read(transfersControllerProvider).queue.length == 2,
    );

    await controller.cancel(1);
    releaseFirst.complete();
    await _waitUntil(
      () => container.read(transfersControllerProvider).queue.isEmpty,
    );
    expect(installed, [2]);
    expect(container.read(transfersControllerProvider).active, isNull);
  });

  test('cancel retains failed when another paused download remains', () async {
    final connection = _FakeConnection(
      client: _FakeClient(
        _FakeBuild((id, patch) async {
          if (id == 1) throw const SocketException('offline');
          return 'manifest-$id';
        }),
      ),
      installer: _FakeInstaller(
        ({
          required manifest,
          expectedId,
          expectedPatch,
          required cancelled,
          required onProgress,
        }) async => File('installed-$expectedId'),
      ),
    );
    await workDb.enqueue(
      const Download(
        entry: 2,
        title: 'Queued',
        patch: '',
        paused: false,
        saveRecovery: false,
      ),
    );
    final container = createContainer(connection: connection);
    container.read(transfersControllerProvider);
    final controller = container.read(transfersControllerProvider.notifier);

    await workDb.enqueue(
      const Download(
        entry: 1,
        title: 'Broken',
        patch: '',
        paused: true,
        saveRecovery: false,
      ),
    );
    await _waitUntil(
      () =>
          container.read(transfersControllerProvider).failed &&
          container.read(transfersControllerProvider).queue.isNotEmpty,
    );
    await controller.cancel(2);
    await _waitUntil(
      () => container.read(transfersControllerProvider).queue.length == 1,
    );
    expect(container.read(transfersControllerProvider).failed, isTrue);
    expect(container.read(transfersControllerProvider).queue.single.entry, 1);
    await controller.cancel(1);
    await _waitUntil(
      () => container.read(transfersControllerProvider).queue.isEmpty,
    );
    expect(container.read(transfersControllerProvider).failed, isFalse);
  });

  test(
    'error pauses task and SaveRecoveryRequired sets saveRecovery',
    () async {
      final connection = _FakeConnection(
        client: _FakeClient(_FakeBuild((id, patch) async => 'manifest-$id')),
        installer: _FakeInstaller(({
          required manifest,
          expectedId,
          expectedPatch,
          required cancelled,
          required onProgress,
        }) async {
          if (expectedId == 1) throw StateError('disk full');
          throw const SaveRecoveryRequired();
        }),
      );
      final container = createContainer(connection: connection);
      final controller = container.read(transfersControllerProvider.notifier);

      await controller.enqueue(entry: 1, title: 'Error Game');
      await _waitUntil(
        () =>
            container.read(transfersControllerProvider).failed &&
            container
                .read(transfersControllerProvider)
                .queue
                .any((d) => d.paused),
      );
      final first = container.read(transfersControllerProvider).queue.single;
      expect(first.paused, isTrue);
      expect(first.saveRecovery, isFalse);

      await controller.enqueue(entry: 2, title: 'Recovery Game');
      await _waitUntil(
        () =>
            container
                .read(transfersControllerProvider)
                .queue
                .where((d) => d.paused)
                .length ==
            2,
      );
      final second = container
          .read(transfersControllerProvider)
          .queue
          .firstWhere((d) => d.entry == 2);
      expect(second.paused, isTrue);
      expect(second.saveRecovery, isTrue);
      expect(container.read(transfersControllerProvider).failed, isTrue);
    },
  );
}

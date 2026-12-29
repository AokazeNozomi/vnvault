import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/library/library_controller.dart';
import 'package:vnvault/features/library/library_model.dart';
import 'package:vnvault/features/work/work_controller.dart';
import 'package:vnvault/features/work/work_repository.dart';
import 'package:vnvault_client/installer.dart';
import 'package:vnvault_client/vnvault_client.dart';

import '../../support/fakes.dart';
import '../../support/test_folder.dart';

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

void main() {
  late WorkDatabase workDb;

  setUp(() {
    workDb = WorkDatabase.memory();
  });

  tearDown(() async {
    await workDb.close();
  });

  ProviderContainer createContainer({
    required _FakeConnection connection,
    _FakeLibrary? library,
  }) {
    final container = ProviderContainer(
      overrides: [
        connectionProvider.overrideWithValue(connection),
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
      await until(
        () => container.read(transfersControllerProvider).queue.length == 2,
      );
      expect(container.read(transfersControllerProvider).active, 1);

      releaseFirst.complete();
      await until(
        () => container.read(transfersControllerProvider).queue.isEmpty,
      );
      expect(installed, [1, 2]);
      expect(library.refreshes, 2);
      expect(
        container.read(transfersControllerProvider).queue.any((d) => d.paused),
        isFalse,
      );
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
    await until(
      () => container.read(transfersControllerProvider).queue.length == 2,
    );

    await controller.cancel(1);
    releaseFirst.complete();
    await until(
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
    await until(
      () => container
          .read(transfersControllerProvider)
          .queue
          .any((d) => d.paused),
    );
    await controller.cancel(2);
    await until(
      () => container.read(transfersControllerProvider).queue.length == 1,
    );
    expect(
      container.read(transfersControllerProvider).queue.any((d) => d.paused),
      isTrue,
    );
    expect(container.read(transfersControllerProvider).queue.single.entry, 1);
    await controller.cancel(1);
    await until(
      () => container.read(transfersControllerProvider).queue.isEmpty,
    );
    expect(
      container.read(transfersControllerProvider).queue.any((d) => d.paused),
      isFalse,
    );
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
      await until(
        () => container
            .read(transfersControllerProvider)
            .queue
            .any((d) => d.paused),
      );
      final first = container.read(transfersControllerProvider).queue.single;
      expect(first.paused, isTrue);
      expect(first.saveRecovery, isFalse);

      await controller.enqueue(entry: 2, title: 'Recovery Game');
      await until(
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
    },
  );

  test(
    'cancelling and immediately re-enqueueing keeps the new row and runs it',
    () async {
      final firstStarted = Completer<void>();
      final releaseFirst = Completer<void>();
      final installedPatches = <String>[];
      var attempt = 0;
      final connection = _FakeConnection(
        client: _FakeClient(_FakeBuild((id, patch) async => 'manifest-$patch')),
        installer: _FakeInstaller(({
          required manifest,
          expectedId,
          expectedPatch,
          required cancelled,
          required onProgress,
        }) async {
          final current = ++attempt;
          if (current == 1) {
            firstStarted.complete();
            await releaseFirst.future;
          }
          if (!cancelled()) installedPatches.add(expectedPatch ?? '');
          return File('installed-$expectedId');
        }),
      );
      final library = _FakeLibrary();
      final container = createContainer(
        connection: connection,
        library: library,
      );
      final controller = container.read(transfersControllerProvider.notifier);

      await controller.enqueue(entry: 1, title: 'Novel', patch: 'old');
      await firstStarted.future.timeout(const Duration(seconds: 5));

      await controller.cancel(1);
      // Simulate immediate re-enqueue before the cancelled run exits exclusive().
      await workDb.enqueue(
        const Download(
          entry: 1,
          title: 'Novel',
          patch: 'new',
          paused: false,
          saveRecovery: false,
        ),
      );
      unawaited(controller.reconcile());
      // Now the cancelled first run returns; it must NOT delete the new SQLite row.
      releaseFirst.complete();

      await until(() => installedPatches.isNotEmpty);
      await until(
        () =>
            container.read(transfersControllerProvider).active == null &&
            container.read(transfersControllerProvider).queue.isEmpty,
      );
      expect(installedPatches, ['new']);
      expect(container.read(transfersControllerProvider).progress, isNull);
      expect(
        container.read(transfersControllerProvider).downloadedBytes,
        isNull,
      );
      expect(container.read(transfersControllerProvider).totalBytes, isNull);
      expect(library.refreshes, 1);
    },
  );

  test('transfers track downloadedBytes and totalBytes alongside progress', () async {
    final progressReported = Completer<void>();
    final release = Completer<void>();
    final connection = _FakeConnection(
      client: _FakeClient(_FakeBuild((id, patch) async => 'manifest-$id')),
      installer: _FakeInstaller(({
        required manifest,
        expectedId,
        expectedPatch,
        required cancelled,
        required onProgress,
      }) async {
        onProgress(512 * 1024, 2 * 1024 * 1024);
        progressReported.complete();
        await release.future;
        return File('installed-$expectedId');
      }),
    );
    final container = createContainer(connection: connection);
    final controller = container.read(transfersControllerProvider.notifier);

    await controller.enqueue(entry: 7, title: 'Sized Game');
    await progressReported.future.timeout(const Duration(seconds: 5));
    final mid = container.read(transfersControllerProvider);
    expect(mid.active, 7);
    expect(mid.progress, 0.25);
    expect(mid.downloadedBytes, 512 * 1024);
    expect(mid.totalBytes, 2 * 1024 * 1024);

    release.complete();
    await until(() => container.read(transfersControllerProvider).queue.isEmpty);
    final done = container.read(transfersControllerProvider);
    expect(done.active, isNull);
    expect(done.progress, isNull);
    expect(done.downloadedBytes, isNull);
    expect(done.totalBytes, isNull);
  });
}

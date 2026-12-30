import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:serverpod/serverpod.dart' show Session;
import 'package:test/test.dart';
import 'package:vnvault_client/validation.dart';
import 'package:vnvault_server/src/admin/auto_importer.dart';
import 'package:vnvault_server/src/admin/commands.dart';
import 'package:vnvault_server/src/admin/downloads.dart';
import 'package:vnvault_server/src/admin/inbox.dart';
import 'package:vnvault_server/src/admin/operations.dart';
import 'package:vnvault_server/src/admin/promoter.dart';
import 'package:vnvault_server/src/admin/staged_item_store.dart';
import 'package:vnvault_server/src/extensions/extensions.dart';
import 'package:vnvault_server/src/extensions/runtime/quickjs_worker.dart';
import 'package:vnvault_server/src/filesystem/safe_filesystem.dart';
import 'package:vnvault_server/src/generated/protocol.dart';
import 'package:vnvault_server/src/library/entry_source_store.dart';
import 'package:vnvault_server/src/library/scan.dart';
import 'package:vnvault_server/src/play/broker.dart';

import 'support/test_folder.dart';

class _FakeSession implements Session {
  @override
  Never noSuchMethod(Invocation invocation) => throw UnsupportedError('unused');
}

class _InMemoryStagedItemStore implements StagedItemRepository {
  _InMemoryStagedItemStore({this.onUpsert});

  final Future<void> Function(StagedItemRecord record)? onUpsert;
  final rows = <String, StagedItemRecord>{};
  final deleted = <String>[];

  @override
  Future<void> initialize() async {}

  @override
  Future<void> upsert(StagedItemRecord record) async {
    await onUpsert?.call(record);
    rows[record.jobId] = record;
  }

  @override
  Future<Map<String, StagedItemRecord>> findByJobIds(
    Iterable<String> jobIds,
  ) async => {
    for (final id in jobIds) id: ?rows[id],
  };

  @override
  Future<void> setAttentionReason(String jobId, String? reason) async {
    final existing = rows[jobId];
    if (existing == null) return;
    rows[jobId] = reason == null
        ? existing.copyWith(clearAttentionReason: true)
        : existing.copyWith(attentionReason: reason);
  }

  @override
  Future<void> delete(String jobId) async {
    deleted.add(jobId);
    rows.remove(jobId);
  }

  @override
  Future<int> countAttention() async =>
      rows.values.where((row) => row.attentionReason != null).length;
}

class _InMemoryEntrySourceStore implements EntrySourceRepository {
  final rows = <int, EntrySourceRecord>{};

  @override
  Future<void> initialize() async {}

  @override
  Future<void> upsert(EntrySourceRecord record) async {
    rows[record.entryId] = record;
  }

  @override
  Future<EntrySourceRecord?> findByEntryId(int entryId) async => rows[entryId];

  @override
  Future<Set<int>> findExistingEntryIds(Iterable<int> entryIds) async => {
    for (final id in entryIds)
      if (rows.containsKey(id)) id,
  };
}

List<int> _makeZip(Map<String, String> entries) {
  final archive = Archive();
  for (final entry in entries.entries) {
    archive.addFile(ArchiveFile.string(entry.key, entry.value));
  }
  return ZipEncoder().encode(archive);
}

void main() {
  final snapshot = 'a' * 64;

  group('hasLaunchableRelativePaths & hasLaunchableExecutable', () {
    test('excludes helpers and ignored folders while accepting valid game executables', () async {
      expect(
        hasLaunchableRelativePaths([
          'Unins000.exe',
          'setup.exe',
          'patcher.exe',
          'UnityCrashHandler64.exe',
          'redist/vcredist_x64.exe',
          '_commonredist/dxsetup.exe',
          'node_modules/tool/runner.exe',
          'plugins/helper.exe',
          'saves/game.exe',
          'readme.txt',
        ]),
        isFalse,
      );
      expect(hasLaunchableRelativePaths(['game.exe']), isTrue);
      expect(hasLaunchableRelativePaths(['bin/Story.EXE']), isTrue);
      expect(hasLaunchableRelativePaths(['Patchwork/Patchwork.exe']), isTrue);
      expect(hasLaunchableRelativePaths(['../escape.exe']), isFalse);
      expect(hasLaunchableRelativePaths(['COM1/game.exe']), isFalse);

      final helperOnlyDir = testFolder('vnvault-launch-helper-');
      await File('${helperOnlyDir.path}/setup.exe').create(recursive: true);
      await File('${helperOnlyDir.path}/redist/dxsetup.exe')
          .create(recursive: true);
      await File('${helperOnlyDir.path}/plugins/worker.exe')
          .create(recursive: true);
      await File('${helperOnlyDir.path}/readme.txt').create(recursive: true);
      expect(hasLaunchableExecutable(helperOnlyDir), isFalse);

      final gameDir = testFolder('vnvault-launch-game-');
      await File('${gameDir.path}/bin/play.exe').create(recursive: true);
      expect(hasLaunchableExecutable(gameDir), isTrue);

      final rootExeDir = testFolder('vnvault-launch-root-');
      await File('${rootExeDir.path}/game.exe').create(recursive: true);
      expect(hasLaunchableExecutable(rootExeDir), isTrue);

      final missingDir = Directory('${gameDir.path}/does-not-exist');
      expect(hasLaunchableExecutable(missingDir), isFalse);
    });
  });

  group('sanitizePromotionFolderName', () {
    test('strips forbidden chars, dots/spaces, avoids Windows reserved names and truncates safely', () {
      expect(
        sanitizePromotionFolderName(
          '  Foo: <Bar> / "Baz" | Q? * \x00  ',
          fallback: 'fallback',
        ),
        'Foo Bar Baz Q',
      );
      expect(sanitizePromotionFolderName('...My Game... ', fallback: 'fb'), 'My Game');
      expect(sanitizePromotionFolderName('CON', fallback: 'fb'), 'CON_game');
      expect(sanitizePromotionFolderName('lpt9.txt', fallback: 'fb'), 'lpt9_game.txt');
      expect(sanitizePromotionFolderName('nul', fallback: 'fb'), 'nul_game');
      expect(sanitizePromotionFolderName('...', fallback: 'Backup Title'), 'Backup Title');
      expect(sanitizePromotionFolderName(':::', fallback: '///'), 'game');

      final longName = sanitizePromotionFolderName('A' * 200, fallback: 'fb');
      expect(longName.length, lessThanOrEqualTo(120));
      expect(isPortableName(longName, maxLength: 120), isTrue);

      // Surrogate pair boundary check (emoji is 2 UTF-16 code units).
      final emojiName = sanitizePromotionFolderName('🎮' * 80, fallback: 'fb');
      expect(emojiName.length, lessThanOrEqualTo(120));
      expect(isPortableName(emojiName, maxLength: 120), isTrue);
    });
  });

  group('StoreInbox async lock queue', () {
    test('serializes concurrent check calls instead of failing with Inbox busy', () async {
      final root = Directory(
        await testFolder('vnvault-inbox-lock-').resolveSymbolicLinks(),
      );
      final library = await Directory('${root.path}/library').create();
      final inboxDir = await Directory('${root.path}/inbox').create();
      final inbox = StoreInbox(inboxDir, library);
      final bytes = _makeZip({'game.exe': 'ok'});
      final digest = sha256.convert(bytes).toString();
      final jobId = '1' * 32;
      await inbox.stage(jobId, () => false, (stage) async {
        final sub = await stage.createTemp('store-');
        return File('${sub.path}/$digest').writeAsBytes(bytes);
      });
      final described = await inbox.describeItem(jobId, digest);
      final stamp = described['stamp']! as String;

      final results = await Future.wait([
        inbox.check(jobId, digest, stamp, remove: false),
        inbox.check(jobId, digest, stamp, remove: false),
        inbox.check(jobId, digest, stamp, remove: false),
      ]);
      expect(results, [true, true, true]);
    });
  });

  group('AutoImporter', () {
    late Directory root;
    late Directory library;
    late Directory inboxDir;
    late StoreInbox inbox;
    late _InMemoryStagedItemStore store;
    late ScanCoordinator scans;

    setUp(() async {
      final temp = testFolder('vnvault-auto-import-');
      root = Directory(await temp.resolveSymbolicLinks());
      library = await Directory('${root.path}/library').create();
      inboxDir = await Directory('${root.path}/inbox').create();
      inbox = StoreInbox(inboxDir, library);
      store = _InMemoryStagedItemStore();
      scans = ScanCoordinator();
    });

    Future<Receipt> stageArchive(String jobId, List<int> bytes) =>
        inbox.stage(jobId, () => false, (stage) async {
          final sub = await stage.createTemp('store-');
          final digest = sha256.convert(bytes).toString();
          return File('${sub.path}/$digest').writeAsBytes(bytes);
        });

    Future<T> fakeWithSession<T>(Future<T> Function(Session session) action) =>
        action(_FakeSession());

    Purchase samplePurchase(String product) => (
      store: 'store-gog',
      account: 'default',
      product: product,
      snapshot: snapshot,
    );

    test('happy path promotes, imports, then deletes staged file and record only after importLibrary completes', () async {
      final jobId = 'a' * 32;
      final receipt = await stageArchive(
        jobId,
        _makeZip({'Wrapped/game.exe': 'MZ-game', 'Wrapped/data.bin': 'payload'}),
      );
      final stagedPath = '${inboxDir.path}/vnv-$jobId-${receipt.digest}';
      var stagedExistedDuringImport = false;
      var recordExistedDuringImport = false;
      var importCalls = 0;
      String? prewarmed;

      final importer = AutoImporter(
        inbox: inbox,
        libraryRoot: library,
        scans: scans,
        withSession: fakeWithSession,
        stagedStoreFor: (_) => store,
        importLibraryFn: (_, _) async {
          importCalls++;
          stagedExistedDuringImport = File(stagedPath).existsSync();
          recordExistedDuringImport = store.rows.containsKey(jobId);
          return 1;
        },
        prewarmBuild: (_, destination) async {
          prewarmed = destination;
        },
      );

      await importer.handleStaged(
        samplePurchase('12345'),
        jobId,
        receipt,
        title: 'My: Great/Game',
      );

      expect(importCalls, 1);
      expect(stagedExistedDuringImport, isTrue);
      expect(recordExistedDuringImport, isTrue);
      expect(
        await File('${library.path}/managed/My Great Game/game.exe')
            .readAsString(),
        'MZ-game',
      );
      expect(File(stagedPath).existsSync(), isFalse);
      expect(store.rows, isEmpty);
      expect(store.deleted, [jobId]);
      expect(prewarmed, 'managed/My Great Game');
    });

    test('patch/non-game archive leaves staged file intact and sets patchOrNonGame', () async {
      final jobId = 'b' * 32;
      final receipt = await stageArchive(
        jobId,
        _makeZip({
          'readme.txt': 'patch notes',
          'setup.exe': 'installer',
          'data/script.bin': 'patch',
        }),
      );
      final stagedPath = '${inboxDir.path}/vnv-$jobId-${receipt.digest}';
      var importCalls = 0;

      final importer = AutoImporter(
        inbox: inbox,
        libraryRoot: library,
        scans: scans,
        withSession: fakeWithSession,
        stagedStoreFor: (_) => store,
        importLibraryFn: (_, _) async {
          importCalls++;
          return 0;
        },
      );

      await importer.handleStaged(
        samplePurchase('999'),
        jobId,
        receipt,
        title: 'English Patch',
      );

      expect(importCalls, 0);
      expect(File(stagedPath).existsSync(), isTrue);
      expect(Directory('${library.path}/managed').existsSync(), isFalse);
      expect(store.rows[jobId]?.attentionReason, 'patchOrNonGame');
      expect(store.deleted, isEmpty);
    });

    test('existing destination leaves staged file intact and sets destinationExists', () async {
      final jobId = 'c' * 32;
      final existing = Directory('${library.path}/managed/Existing Game')
        ..createSync(recursive: true);
      final keep = await File('${existing.path}/keep.txt').writeAsString('stay');
      final receipt = await stageArchive(
        jobId,
        _makeZip({'game.exe': 'MZ-new'}),
      );
      final stagedPath = '${inboxDir.path}/vnv-$jobId-${receipt.digest}';

      final importer = AutoImporter(
        inbox: inbox,
        libraryRoot: library,
        scans: scans,
        withSession: fakeWithSession,
        stagedStoreFor: (_) => store,
        importLibraryFn: (_, _) async => 1,
      );

      await importer.handleStaged(
        samplePurchase('555'),
        jobId,
        receipt,
        title: 'Existing Game',
      );

      expect(await keep.readAsString(), 'stay');
      expect(File(stagedPath).existsSync(), isTrue);
      expect(store.rows[jobId]?.attentionReason, 'destinationExists');
      expect(store.deleted, isEmpty);
    });

    test('importLibrary failure leaves staged file intact and sets importFailed', () async {
      final jobId = 'd' * 32;
      final receipt = await stageArchive(
        jobId,
        _makeZip({'game.exe': 'MZ-game'}),
      );
      final stagedPath = '${inboxDir.path}/vnv-$jobId-${receipt.digest}';

      final importer = AutoImporter(
        inbox: inbox,
        libraryRoot: library,
        scans: scans,
        withSession: fakeWithSession,
        stagedStoreFor: (_) => store,
        importLibraryFn: (_, _) async => throw StateError('db offline'),
      );

      await importer.handleStaged(
        samplePurchase('777'),
        jobId,
        receipt,
        title: 'Broken Import',
      );

      expect(File(stagedPath).existsSync(), isTrue);
      expect(store.rows[jobId]?.attentionReason, 'importFailed');
      expect(store.deleted, isEmpty);
    });

    test('DownloadQueue passes title and invokes onStaged after completion', () async {
      final digest = sha256.convert(utf8.encode('ok')).toString();
      final receipt = (digest: digest, bytes: 2);
      final callbacks = <(String, String?, Receipt)>[];
      final queue = DownloadQueue(
        (_, _, _, {onProgress}) async => receipt,
        onStaged: (job, result) {
          callbacks.add((job.id, job.title, result));
        },
      );
      final jobs = queue.enqueue(
        'store-gog',
        ['111', '222'],
        snapshot,
        titles: const {'111': 'First Title'},
      );
      await Future.wait(jobs.map((job) => job.done));
      expect(callbacks, [
        (jobs[0].id, 'First Title', receipt),
        (jobs[1].id, null, receipt),
      ]);
      final jsonList = queue.jobs.toList();
      final firstJson = jsonList.singleWhere((row) => row['id'] == jobs[0].id);
      expect(firstJson['store'], 'store-gog');
      expect(firstJson['account'], 'default');
      expect(firstJson['productId'], '111');
      expect(firstJson['title'], 'First Title');
    });

    test('removeStaged and promoteStaged reject while AutoImporter.handleStaged is paused in upsert or importLibrary', () async {
      final jobId = 'e' * 32;
      final receipt = await stageArchive(
        jobId,
        _makeZip({'game.exe': 'MZ-game'}),
      );
      final described = await inbox.describeItem(jobId, receipt.digest);
      final stamp = described['stamp']! as String;

      final upsertEntered = Completer<void>();
      final releaseUpsert = Completer<void>();
      final importEntered = Completer<void>();
      final releaseImport = Completer<void>();

      final gatedStore = _InMemoryStagedItemStore(
        onUpsert: (_) async {
          upsertEntered.complete();
          await releaseUpsert.future;
        },
      );
      final importer = AutoImporter(
        inbox: inbox,
        libraryRoot: library,
        scans: scans,
        withSession: fakeWithSession,
        stagedStoreFor: (_) => gatedStore,
        importLibraryFn: (_, _) async {
          importEntered.complete();
          await releaseImport.future;
          throw StateError('stop after import pause');
        },
      );
      final service = AdminService(
        libraryRoot: library,
        inbox: inbox,
        extensions: Extensions(
          root: await Directory('${root.path}/ext').create(),
          bundled: await Directory('${root.path}/bundled').create(),
          worker: ExtensionWorker(''),
        ),
        broker: HostBroker('[]'),
        storageFn: (_) async => {'bytes': 100, 'freeBytes': 50},
        autoImporter: importer,
        stagedStoreFor: (_) => gatedStore,
      );

      final running = importer.handleStaged(
        samplePurchase('888'),
        jobId,
        receipt,
        title: 'Race Game',
      );
      await upsertEntered.future;
      expect(importer.isActive(jobId), isTrue);

      await expectLater(
        service.executeCommand(
          _FakeSession(),
          RemoveStagedCommand(id: jobId, sha256: receipt.digest, stamp: stamp),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'Download still active',
          ),
        ),
      );
      await expectLater(
        service.executeCommand(
          _FakeSession(),
          PromoteStagedCommand(
            id: jobId,
            sha256: receipt.digest,
            stamp: stamp,
            target: const PendingGamePromotion('Race Game'),
          ),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'Download still active',
          ),
        ),
      );

      // Duplicate concurrent handleStaged for the same jobId is ignored.
      await importer.handleStaged(
        samplePurchase('888'),
        jobId,
        receipt,
        title: 'Race Game',
      );

      releaseUpsert.complete();
      await importEntered.future;
      expect(importer.isActive(jobId), isTrue);

      await expectLater(
        service.executeCommand(
          _FakeSession(),
          RemoveStagedCommand(id: jobId, sha256: receipt.digest, stamp: stamp),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'Download still active',
          ),
        ),
      );
      await expectLater(
        service.executeCommand(
          _FakeSession(),
          PromoteStagedCommand(
            id: jobId,
            sha256: receipt.digest,
            stamp: stamp,
            target: const PendingGamePromotion('Race Game'),
          ),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'Download still active',
          ),
        ),
      );

      releaseImport.complete();
      await running;
      expect(importer.isActive(jobId), isFalse);

      // Once AutoImporter finishes (leaving the item staged), manual remove works.
      final removed = jsonDecode(
        await service.executeCommand(
          _FakeSession(),
          RemoveStagedCommand(id: jobId, sha256: receipt.digest, stamp: stamp),
        ),
      ) as Map<String, dynamic>;
      expect(removed['ok'], isTrue);
    });

    test('handleStaged invokes recordEntrySource after importLibrary and before inbox cleanup, and overview tracks importing jobs', () async {
      final zipBytes = _makeZip({'game.exe': 'MZ-game'});
      final events = <String>[];
      final importEntered = Completer<void>();
      final releaseImport = Completer<void>();
      final sourceStore = _InMemoryEntrySourceStore();
      var stagedExistedDuringRecord = false;
      var activeDuringRecord = false;

      final downloads = DownloadQueue(
        (_, id, cancelled, {onProgress}) => inbox.stage(id, cancelled, (stage) async {
          final sub = await stage.createTemp('store-');
          final digest = sha256.convert(zipBytes).toString();
          return File('${sub.path}/$digest').writeAsBytes(zipBytes);
        }),
      );
      final dlJob = downloads.enqueue('store-gog', ['12345'], snapshot).single;
      final receipt = (await dlJob.done)!;
      final stagedPath = '${inboxDir.path}/vnv-${dlJob.id}-${receipt.digest}';

      late final AutoImporter importer;
      importer = AutoImporter(
        inbox: inbox,
        libraryRoot: library,
        scans: scans,
        withSession: fakeWithSession,
        stagedStoreFor: (_) => store,
        importLibraryFn: (_, _) async {
          events.add('import');
          importEntered.complete();
          await releaseImport.future;
          return 1;
        },
        recordEntrySource: (_, destination, purchase) async {
          events.add('record:$destination:${purchase.store}:${purchase.product}');
          stagedExistedDuringRecord = File(stagedPath).existsSync();
          activeDuringRecord = importer.isActive(dlJob.id);
          await sourceStore.upsert(
            EntrySourceRecord(
              entryId: 42,
              store: purchase.store,
              account: purchase.account,
              productId: purchase.product,
            ),
          );
          throw StateError('best-effort failure must not block cleanup');
        },
      );

      final service = AdminService(
        libraryRoot: library,
        inbox: inbox,
        extensions: Extensions(
          root: await Directory('${root.path}/ext2').create(),
          bundled: await Directory('${root.path}/bundled2').create(),
          worker: ExtensionWorker(''),
        ),
        broker: HostBroker('[]'),
        downloads: downloads,
        storageFn: (_) async => {'bytes': 100, 'freeBytes': 50},
        autoImporter: importer,
        stagedStoreFor: (_) => store,
        entrySourceStoreFor: (_) => sourceStore,
      );

      final running = importer.handleStaged(
        samplePurchase('12345'),
        dlJob.id,
        receipt,
        title: 'Tracked Game',
      );
      await importEntered.future;

      final duringOverview =
          jsonDecode(await service.execute(_FakeSession(), 'overview', '{}'))
              as Map<String, dynamic>;
      final duringJob = (duringOverview['jobs'] as List)
          .cast<Map<String, dynamic>>()
          .singleWhere((row) => row['id'] == dlJob.id);
      expect(duringJob['state'], 'complete');
      expect(duringJob['importing'], isTrue);
      expect(duringOverview['downloadCount'], 1);

      releaseImport.complete();
      await running;

      expect(events, ['import', 'record:managed/Tracked Game:store-gog:12345']);
      expect(stagedExistedDuringRecord, isTrue);
      expect(activeDuringRecord, isTrue);
      expect(File(stagedPath).existsSync(), isFalse);
      expect(sourceStore.rows[42]?.productId, '12345');

      final afterOverview =
          jsonDecode(await service.execute(_FakeSession(), 'overview', '{}'))
              as Map<String, dynamic>;
      final afterJob = (afterOverview['jobs'] as List)
          .cast<Map<String, dynamic>>()
          .singleWhere((row) => row['id'] == dlJob.id);
      expect(afterJob.containsKey('importing'), isFalse);
      expect(afterOverview['downloadCount'], 0);
    });

    test('AdminService manual game promotion records entry source before deleting staged item row', () async {
      final jobId = '1' * 31 + 'a';
      final receipt = await stageArchive(
        jobId,
        _makeZip({'game.exe': 'MZ-game'}),
      );
      final described = await inbox.describeItem(jobId, receipt.digest);
      final stamp = described['stamp']! as String;
      await store.upsert(
        StagedItemRecord(
          jobId: jobId,
          sha256: receipt.digest,
          title: 'Manual Promote',
          store: 'store-steam',
          account: 'default',
          productId: '400',
        ),
      );
      final sourceStore = _InMemoryEntrySourceStore();
      var deletedBeforeRecord = false;
      final service = AdminService(
        libraryRoot: library,
        inbox: inbox,
        extensions: Extensions(
          root: await Directory('${root.path}/ext3').create(),
          bundled: await Directory('${root.path}/bundled3').create(),
          worker: ExtensionWorker(''),
        ),
        broker: HostBroker('[]'),
        storageFn: (_) async => {'bytes': 100, 'freeBytes': 50},
        stagedStoreFor: (_) => store,
        entrySourceStoreFor: (_) => sourceStore,
        importLibraryFn: (_, _) async => 1,
        findEntriesByDestination: (_, destination) async {
          deletedBeforeRecord = store.deleted.contains(jobId);
          return destination == 'managed/Manual Promote'
              ? [
                  LibraryEntry(
                    id: 77,
                    folder: destination,
                    executable: 'game.exe',
                    title: 'Manual Promote',
                  ),
                ]
              : const [];
        },
      );

      final result =
          jsonDecode(
                await service.executeCommand(
                  _FakeSession(),
                  PromoteStagedCommand(
                    id: jobId,
                    sha256: receipt.digest,
                    stamp: stamp,
                    target: const PendingGamePromotion('Manual Promote'),
                  ),
                ),
              )
              as Map<String, dynamic>;
      expect(result['ok'], isTrue);
      expect(deletedBeforeRecord, isFalse);
      expect(store.deleted, contains(jobId));
      expect(sourceStore.rows[77]?.store, 'store-steam');
      expect(sourceStore.rows[77]?.account, 'default');
      expect(sourceStore.rows[77]?.productId, '400');
    });
  });

  group('POSIX directory permission inheritance', () {
    test('derives safe directory and file modes from parent mode', () {
      expect(derivedDirectoryModeFromParent(0x5F8 /* 02770 */), 0x5F8);
      expect(derivedDirectoryModeFromParent(0x1F8 /* 00770 */), 0x1F8);
      expect(derivedDirectoryModeFromParent(0x5E8 /* 02750 */), 0x5E8);
      expect(derivedDirectoryModeFromParent(0x1ED /* 00755 */), 0x1ED);
      expect(derivedDirectoryModeFromParent(0x1C0 /* 00700 */), 0x1C0);
      expect(derivedDirectoryModeFromParent(0x3FF /* 01777 */), 0x1FD);
      expect(derivedDirectoryModeFromParent(0x9FF /* 04777 */), 0x1FD);
      expect(derivedDirectoryModeFromParent(0x5FF /* 02777 */), 0x5FD);

      expect(derivedFileModeFromDirectory(0x5F8 /* 02770 */), 0x1B0);
      expect(derivedFileModeFromDirectory(0x1F8 /* 00770 */), 0x1B0);
      expect(derivedFileModeFromDirectory(0x5E8 /* 02750 */), 0x1A0);
      expect(derivedFileModeFromDirectory(0x1ED /* 00755 */), 0x1A4);
      expect(derivedFileModeFromDirectory(0x1C0 /* 00700 */), 0x180);
      expect(derivedFileModeFromDirectory(0x5FD /* 02775 */), 0x1B4);
      expect(derivedFileModeFromDirectory(0x5FF /* 02777 */), 0x1B4);
    });

    Future<void> chmodMode(String octal, String targetPath) async {
      final res = await Process.run('chmod', [octal, '--', targetPath]);
      expect(res.exitCode, 0, reason: 'chmod $octal failed: ${res.stderr}');
    }

    Future<({StoreInbox inbox, String jobId, String digest, String stamp})>
    stageZip(Directory root, Map<String, String> files, String jobId) async {
      final library = Directory('${root.path}/library');
      final inboxDir = await Directory('${root.path}/inbox').create();
      final inbox = StoreInbox(inboxDir, library);
      final bytes = _makeZip(files);
      final digest = sha256.convert(bytes).toString();
      await inbox.stage(jobId, () => false, (stage) async {
        final sub = await stage.createTemp('store-');
        return File('${sub.path}/$digest').writeAsBytes(bytes);
      });
      final described = await inbox.describeItem(jobId, digest);
      return (
        inbox: inbox,
        jobId: jobId,
        digest: digest,
        stamp: described['stamp']! as String,
      );
    }

    test(
      'promoted game, nested subdir, and files inherit group rwx/rw and setgid from 2770 parent',
      () async {
        final root = Directory(
          await testFolder('vnvault-perm-game-').resolveSymbolicLinks(),
        );
        final library = await Directory('${root.path}/library').create();
        final managed = await Directory('${library.path}/managed').create();
        await chmodMode('2770', library.path);
        await chmodMode('2770', managed.path);
        final parentMode = (await FileStat.stat(managed.path)).mode & 0xFFF;

        final staged = await stageZip(root, {
          'game.exe': 'exe-data',
          'plugin/data.bin': 'plugin-data',
        }, 'a' * 32);
        await staged.inbox.promote(
          staged.jobId,
          staged.digest,
          staged.stamp,
          target: const GamePromotionTarget('Sample Game'),
        );

        final promotedDir = '${library.path}/managed/Sample Game';
        final nestedDir = '$promotedDir/plugin';
        final topMode = (await FileStat.stat(promotedDir)).mode & 0xFFF;
        final nestedMode = (await FileStat.stat(nestedDir)).mode & 0xFFF;
        final exeMode = (await FileStat.stat('$promotedDir/game.exe')).mode & 0xFFF;
        final binMode = (await FileStat.stat('$nestedDir/data.bin')).mode & 0xFFF;

        expect(topMode & 0x1FF, 0x1F8 /* 0770 */);
        expect(topMode & 0x400, parentMode & 0x400);
        expect(nestedMode & 0x1FF, 0x1F8 /* 0770 */);
        expect(nestedMode & 0x400, parentMode & 0x400);
        expect(exeMode, 0x1B0 /* 0660 */);
        expect(binMode, 0x1B0 /* 0660 */);
      },
      onPlatform: const {
        'windows': Skip('POSIX mode bits require Linux/macOS'),
      },
    );

    test(
      'ensureSafeDirectory creates missing managed/ with inherited 2770 mode',
      () async {
        final root = Directory(
          await testFolder('vnvault-perm-missing-').resolveSymbolicLinks(),
        );
        final library = await Directory('${root.path}/library').create();
        await chmodMode('2770', library.path);
        final libMode = (await FileStat.stat(library.path)).mode & 0xFFF;

        final staged = await stageZip(root, {
          'game.exe': 'exe-data',
        }, 'b' * 32);
        await staged.inbox.promote(
          staged.jobId,
          staged.digest,
          staged.stamp,
          target: const GamePromotionTarget('First Game'),
        );

        final managedMode =
            (await FileStat.stat('${library.path}/managed')).mode & 0xFFF;
        final promotedMode =
            (await FileStat.stat('${library.path}/managed/First Game')).mode &
            0xFFF;
        expect(managedMode & 0x1FF, 0x1F8 /* 0770 */);
        expect(managedMode & 0x400, libMode & 0x400);
        expect(promotedMode & 0x1FF, 0x1F8 /* 0770 */);
        expect(promotedMode & 0x400, libMode & 0x400);
      },
      onPlatform: const {
        'windows': Skip('POSIX mode bits require Linux/macOS'),
      },
    );

    test(
      'private 0700 parent does not widen promoted directory permissions',
      () async {
        final root = Directory(
          await testFolder('vnvault-perm-private-').resolveSymbolicLinks(),
        );
        final library = await Directory('${root.path}/library').create();
        final managed = await Directory('${library.path}/managed').create();
        await chmodMode('0700', library.path);
        await chmodMode('0700', managed.path);

        final staged = await stageZip(root, {
          'game.exe': 'exe-data',
        }, 'c' * 32);
        await staged.inbox.promote(
          staged.jobId,
          staged.digest,
          staged.stamp,
          target: const GamePromotionTarget('Private Game'),
        );

        final promotedMode =
            (await FileStat.stat('${library.path}/managed/Private Game')).mode &
            0xFFF;
        final exeMode =
            (await FileStat.stat('${library.path}/managed/Private Game/game.exe'))
                .mode &
            0xFFF;
        expect(promotedMode, 0x1C0 /* 0700 */);
        expect(exeMode, 0x180 /* 0600 */);
      },
      onPlatform: const {
        'windows': Skip('POSIX mode bits require Linux/macOS'),
      },
    );

    test(
      'promoted patch directory inherits 2770 mode from Patches parent',
      () async {
        final root = Directory(
          await testFolder('vnvault-perm-patch-').resolveSymbolicLinks(),
        );
        final library = await Directory('${root.path}/library').create();
        final patches = await Directory('${library.path}/Patches/Series/One')
            .create(recursive: true);
        await chmodMode('2770', library.path);
        await chmodMode('2770', '${library.path}/Patches');
        await chmodMode('2770', '${library.path}/Patches/Series');
        await chmodMode('2770', patches.path);
        final parentMode = (await FileStat.stat(patches.path)).mode & 0xFFF;

        final staged = await stageZip(root, {
          'overlay/data.bin': 'patch-bytes',
        }, 'd' * 32);
        await staged.inbox.promote(
          staged.jobId,
          staged.digest,
          staged.stamp,
          target: const PatchPromotionTarget(
            entryFolder: 'Series/One',
            targetName: 'english',
          ),
        );

        final patchDir = '${patches.path}/english';
        final patchMode = (await FileStat.stat(patchDir)).mode & 0xFFF;
        final dataMode = (await FileStat.stat('$patchDir/data.bin')).mode & 0xFFF;
        expect(patchMode & 0x1FF, 0x1F8 /* 0770 */);
        expect(patchMode & 0x400, parentMode & 0x400);
        expect(dataMode, 0x1B0 /* 0660 */);
      },
      onPlatform: const {
        'windows': Skip('POSIX mode bits require Linux/macOS'),
      },
    );
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:serverpod/serverpod.dart' show Session;
import 'package:test/test.dart';
import 'package:vnvault_client/validation.dart';
import 'package:vnvault_server/src/admin/commands.dart';
import 'package:vnvault_server/src/admin/downloads.dart';
import 'package:vnvault_server/src/admin/inbox.dart';
import 'package:vnvault_server/src/admin/operations.dart';
import 'package:vnvault_server/src/admin/promoter.dart';
import 'package:vnvault_server/src/builds/catalog.dart';
import 'package:vnvault_server/src/builds/patch.dart';
import 'package:vnvault_server/src/extensions/domain/types.dart';
import 'package:vnvault_server/src/extensions/extensions.dart';
import 'package:vnvault_server/src/extensions/runtime/quickjs_worker.dart';
import 'package:vnvault_server/src/filesystem/build_paths.dart';
import 'package:vnvault_server/src/filesystem/safe_filesystem.dart';
import 'package:vnvault_server/src/generated/protocol.dart';
import 'package:vnvault_server/src/play/broker.dart';

import 'support/test_folder.dart';

class _FakeSession implements Session {
  @override
  Never noSuchMethod(Invocation invocation) => throw UnsupportedError('unused');
}

void main() {
  final snapshot = 'a' * 64;
  final id = 'd' * 32;
  final digest = sha256.convert(utf8.encode('verified')).toString();
  final receipt = (digest: digest, bytes: 8);

  group('server download queue', () {
    test(
      'runs sequentially and retains reviewed snapshot on explicit retry',
      () async {
        final hold = Completer<void>();
        final starts = <String>[];
        final queue = DownloadQueue((purchase, _, _, {onProgress}) async {
          starts.add(purchase.product);
          expect(purchase.snapshot, snapshot);
          if (starts.length == 1) {
            await hold.future;
            throw StateError('secret upstream URL');
          }
          return receipt;
        });
        final jobs = queue.enqueue('store-test', ['one', 'two'], snapshot);
        expect(starts, ['one']);
        expect(queue.active(jobs.first.id), isTrue);
        expect(queue.jobs.map((row) => row['state']), ['queued', 'running']);
        expect(
          () => queue.enqueue('store-test', ['two'], snapshot),
          throwsStateError,
        );
        expect(() => queue.retry(jobs.first.id), throwsStateError);
        hold.complete();
        expect(await jobs.first.done, isNull);
        expect(await jobs.last.done, receipt);
        expect(queue.active(jobs.first.id), isFalse);
        expect(queue.jobs.last['state'], 'failed');
        expect(
          jsonEncode(queue.jobs.toList()),
          isNot(contains('secret upstream URL')),
        );
        expect(jsonEncode(queue.jobs.toList()), isNot(contains(snapshot)));
        final retry = queue.retry(jobs.first.id);
        expect(await retry.done, receipt);
        expect(retry.id, isNot(jobs.first.id));
        expect(starts, ['one', 'two', 'one']);
        expect(() => queue.retry(jobs.first.id), throwsStateError);
        expect(() => queue.retry(retry.id), throwsStateError);
      },
    );

    test('cancels queued items and signals the running transfer', () async {
      final resume = Completer<void>();
      final starts = <String>[];
      final queue = DownloadQueue((purchase, _, cancelled, {onProgress}) async {
        starts.add(purchase.product);
        await resume.future;
        if (cancelled()) throw StateError('Stopped');
        return receipt;
      });
      final jobs = queue.enqueue('store-test', ['a', 'b', 'c'], snapshot);
      queue.cancel(jobs[1].id);
      queue.cancel(jobs.first.id);
      expect(queue.jobs.map((j) => j['state']), [
        'queued',
        'cancelled',
        'cancelling',
      ]);
      expect(() => queue.cancel(jobs.first.id), throwsStateError);
      resume.complete();
      expect(await jobs.first.done, isNull);
      expect(await jobs.last.done, receipt);
      expect(starts, ['a', 'c']);
      expect(queue.jobs.last['canRetry'], isTrue);
      expect(() => queue.cancel(jobs.last.id), throwsStateError);
    });

    test(
      'a late cancellation never hides a successfully published artifact',
      () async {
        final publishing = Completer<Receipt>();
        final queue = DownloadQueue((_, _, _, {onProgress}) => publishing.future);
        final job = queue.enqueue('store-test', ['a'], snapshot).single;
        queue.cancel(job.id);
        publishing.complete(receipt);
        expect(await job.done, receipt);
        expect(queue.jobs.single['state'], 'complete');
        expect(queue.jobs.single['canRetry'], isFalse);
      },
    );

    test('bounds, validates and accepts a batch atomically', () async {
      final queue = DownloadQueue((_, _, _, {onProgress}) async => receipt);
      for (final invalid in <List<String>>[
        [],
        ['a', 'a'],
        ['ok', ''],
        ['b\n'],
        ['a' * 513],
        List.generate(101, (i) => '$i'),
      ]) {
        expect(
          () => queue.enqueue('store-test', invalid, snapshot),
          throwsFormatException,
        );
      }
      expect(
        () => queue.enqueue('metadata-vndb', ['a'], snapshot),
        throwsFormatException,
      );
      expect(
        () => queue.enqueue('store-test', ['a'], 'x'),
        throwsFormatException,
      );
      expect(queue.jobs, isEmpty);
      final batch = queue.enqueue(
        'store-test',
        List.generate(100, (i) => '$i'),
        snapshot,
      );
      expect(
        () => queue.enqueue('store-test', ['extra'], snapshot),
        throwsFormatException,
      );
      await batch.last.done;
      await queue.enqueue('store-test', ['extra'], snapshot).single.done;
      expect(queue.jobs, hasLength(100));
      expect(queue.jobs.first['state'], 'complete');
    });

    test(
      'records fixed DownloadFailureReason codes without leaking details',
      () async {
        final queue = DownloadQueue((_, _, _, {onProgress}) async {
          throw const DownloadFailureException(
            DownloadFailureReason.steamSessionRequired,
          );
        });
        final job = queue.enqueue('store-steam', ['220'], snapshot).single;
        expect(await job.done, isNull);
        expect(job.failureReason, DownloadFailureReason.steamSessionRequired);
        expect(queue.jobs.single['state'], 'failed');
        expect(queue.jobs.single['reason'], 'steam_session_required');
      },
    );

    test(
      'exposes sanitized live download progress while running or cancelling and clears on finish',
      () async {
        final hold = Completer<void>();
        DownloadProgressCallback? emit;
        final queue = DownloadQueue((_, _, _, {onProgress}) async {
          emit = onProgress;
          await hold.future;
          return receipt;
        });
        final job = queue.enqueue('store-dlsite', ['RJ123456'], snapshot).single;
        expect(emit, isNotNull);
        emit!(
          const DownloadProgress(
            phase: DownloadPhase.downloading,
            downloadedBytes: 512,
            totalBytes: 1024,
            fraction: 1.5,
            part: 2,
            parts: 3,
          ),
        );
        var row = queue.jobs.single;
        expect(row['phase'], 'downloading');
        expect(row['downloadedBytes'], 512);
        expect(row['totalBytes'], 1024);
        expect(row['progress'], 1.0);
        expect(row['part'], 2);
        expect(row['parts'], 3);

        // Negative bytes, invalid total, NaN fraction, and out-of-range parts are sanitized.
        emit!(
          const DownloadProgress(
            phase: DownloadPhase.packing,
            downloadedBytes: -10,
            totalBytes: 0,
            fraction: double.nan,
            part: 5,
            parts: 2,
          ),
        );
        queue.cancel(job.id);
        row = queue.jobs.single;
        expect(row['state'], 'cancelling');
        expect(row['phase'], 'packing');
        expect(row['downloadedBytes'], 0);
        expect(row.containsKey('totalBytes'), isFalse);
        expect(row.containsKey('progress'), isFalse);
        expect(row.containsKey('part'), isFalse);
        expect(row.containsKey('parts'), isFalse);

        hold.complete();
        expect(await job.done, receipt);
        row = queue.jobs.single;
        expect(row['state'], 'complete');
        expect(row.containsKey('phase'), isFalse);
        expect(row.containsKey('downloadedBytes'), isFalse);
        expect(row.containsKey('progress'), isFalse);
      },
    );

    test(
      'PatchWorkspace enforces custom maxBytes independently of maxPatchBytes',
      () {
        expect(PatchWorkspace().maxBytes, maxPatchBytes);
        expect(
          PatchWorkspace(maxBytes: maxGamePromotionBytes).maxBytes,
          maxGamePromotionBytes,
        );
        expect(maxGamePromotionBytes, 32 * 1024 * 1024 * 1024);
      },
    );
  });

  group('operator-owned inbox', () {
    late Directory root;
    late Directory library;
    late Directory destination;
    late StoreInbox inbox;

    Future<File> fake(Directory stage) async {
      final sub = await stage.createTemp('store-');
      return File('${sub.path}/$digest').writeAsString('verified');
    }

    setUp(() async {
      final temp = testFolder('vnvault-inbox-');
      root = Directory(await temp.resolveSymbolicLinks());
      library = await Directory('${root.path}/library').create();
      destination = await Directory('${root.path}/inbox').create();
      inbox = StoreInbox(destination, library);
    });

    Future<List<Map<String, Object>>> items() async =>
        (await inbox.list(1))['items']! as List<Map<String, Object>>;

    test(
      'publishes only finished files and reloads them independently of the job',
      () async {
        final other = await File('${destination.path}/notes')
            .writeAsString('keep');
        final result = await inbox.stage(id, () => false, (stage) async {
          final file = await fake(stage);
          expect(await items(), isEmpty);
          return file;
        });
        expect(result, receipt);
        inbox = StoreInbox(destination, library);
        final item = (await items()).single;
        expect(item['id'], id);
        expect(item['bytes'], 8);
        expect(item['sha256'], digest);
        final stamp = item['stamp']! as String;
        expect(await inbox.check(id, digest, stamp, remove: false), isTrue);
        expect(await inbox.check(id, digest, stamp, remove: true), isTrue);
        expect(await items(), isEmpty);
        expect(await other.readAsString(), 'keep');
        expect(await destination.list().length, 1);
      },
    );

    test(
      'a cancelled stage discards just its verified temporary file',
      () async {
        var cancelled = false;
        await expectLater(
          inbox.stage(id, () => cancelled, (stage) async {
            final file = await fake(stage);
            cancelled = true;
            return file;
          }),
          throwsStateError,
        );
        expect(await destination.list().isEmpty, isTrue);
      },
    );

    test('rejects stale deletion, traversal, target replacement and an unrelated file', () async {
      await inbox.stage(id, () => false, fake);
      final stamp = (await items()).single['stamp']! as String;
      final file = File('${destination.path}/vnv-$id-$digest');
      await file.writeAsString('tampered bytes');
      await expectLater(
        inbox.check(id, digest, stamp, remove: true),
        throwsStateError,
      );
      await expectLater(
        inbox.check('../library', digest, stamp, remove: true),
        throwsStateError,
      );
      await expectLater(
        inbox.check(id, '../outside', stamp, remove: true),
        throwsStateError,
      );
      await expectLater(inbox.stage(id, () => false, fake), throwsStateError);
      final current = (await items()).single['stamp']! as String;
      expect(await inbox.check(id, digest, current, remove: false), isFalse);
      expect(await file.readAsString(), 'tampered bytes');
      final outside = await File('${library.path}/$digest')
          .writeAsString('keep');
      await expectLater(
        inbox.stage(id, () => false, (_) async => outside),
        throwsA(isA<FileSystemException>()),
      );
      expect(await outside.readAsString(), 'keep');
    });

    test('rejects overlapping roots or a relative inbox', () async {
      for (final dir in [
        library,
        root,
        await Directory('${library.path}/sub').create(),
        Directory('.'),
      ]) {
        await expectLater(
          StoreInbox(dir, library).list(1),
          throwsA(isA<FileSystemException>()),
        );
      }
    });

    test('never follows links at the inbox or artifact boundary', () async {
      final redirect = await Link('${root.path}/redirect')
          .create(destination.path);
      await expectLater(
        StoreInbox(Directory(redirect.path), library).list(1),
        throwsA(isA<FileSystemException>()),
      );
      await inbox.stage(id, () => false, fake);
      final stamp = (await items()).single['stamp']! as String;
      final file = File('${destination.path}/vnv-$id-$digest');
      await file.delete();
      final outside = await File('${library.path}/data').writeAsString('keep');
      await Link(file.path).create(outside.path);
      expect(await items(), isEmpty);
      await expectLater(
        inbox.check(id, digest, stamp, remove: true),
        throwsA(isA<FileSystemException>()),
      );
      expect(await outside.readAsString(), 'keep');
    }, skip: Platform.isWindows ? 'Windows requires link privileges' : false);

    Future<({String sha, String stamp})> stageBytes(
      String jobId,
      List<int> bytes,
    ) async {
      final sha = sha256.convert(bytes).toString();
      await inbox.stage(jobId, () => false, (stage) async {
        final sub = await stage.createTemp('store-');
        return File('${sub.path}/$sha').writeAsBytes(bytes);
      });
      final rows = await items();
      final row = rows.singleWhere((r) => r['id'] == jobId);
      return (sha: sha, stamp: row['stamp']! as String);
    }

    List<int> makeZip(Map<String, String> entries) {
      final archive = Archive();
      for (final entry in entries.entries) {
        archive.addFile(ArchiveFile.string(entry.key, entry.value));
      }
      return ZipEncoder().encode(archive);
    }

    test('promotes a game archive to managed/<targetName> stripping a single wrapper', () async {
      final staged = await stageBytes(
        id,
        makeZip({
          'WrappedGame/game.exe': 'MZ-game',
          'WrappedGame/data/script.txt': 'line-1',
        }),
      );
      final promoted = await inbox.promote(
        id,
        staged.sha,
        staged.stamp,
        target: const GamePromotionTarget('MyGame'),
      );
      expect(promoted.destination, 'managed/MyGame');
      expect(promoted.files, 2);
      expect(
        await File('${library.path}/managed/MyGame/game.exe').readAsString(),
        'MZ-game',
      );
      expect(
        await File('${library.path}/managed/MyGame/data/script.txt')
            .readAsString(),
        'line-1',
      );
      // Staged archive remains in inbox and no temp dirs linger.
      expect(await items(), hasLength(1));
      final managedEntries = await Directory('${library.path}/managed')
          .list(followLinks: false)
          .toList();
      expect(managedEntries, hasLength(1));
    });

    test(
      'promotes a patch archive to Patches/<entry.folder>/<targetName>',
      () async {
        final staged = await stageBytes(
          id,
          makeZip({'game.exe': 'patched', 'sub/tl.bin': 'en'}),
        );
        final promoted = await inbox.promote(
          id,
          staged.sha,
          staged.stamp,
          target: const PatchPromotionTarget(
            targetName: 'English-v1',
            entryFolder: 'Series/One',
          ),
        );
        expect(promoted.destination, 'Patches/Series/One/English-v1');
        expect(promoted.files, 2);
        expect(
          await File('${library.path}/Patches/Series/One/English-v1/game.exe')
              .readAsString(),
          'patched',
        );
        expect(
          await File('${library.path}/Patches/Series/One/English-v1/sub/tl.bin')
              .readAsString(),
          'en',
        );
      },
    );

    test(
      'refuses stale stamp, existing destination, corrupt and unsafe archives',
      () async {
        final staged = await stageBytes(id, makeZip({'game.exe': 'ok'}));
        await expectLater(
          inbox.promote(
            id,
            staged.sha,
            '0' * 64,
            target: const GamePromotionTarget('Stale'),
          ),
          throwsStateError,
        );
        expect(await Directory('${library.path}/managed').exists(), isFalse);

        final existing = Directory('${library.path}/managed/Existing')
          ..createSync(recursive: true);
        final keep = await File('${existing.path}/keep.txt')
            .writeAsString('stay');
        await expectLater(
          inbox.promote(
            id,
            staged.sha,
            staged.stamp,
            target: const GamePromotionTarget('Existing'),
          ),
          throwsStateError,
        );
        expect(await keep.readAsString(), 'stay');

        final corruptId = 'e' * 32;
        final corrupt = await stageBytes(corruptId, utf8.encode('not-a-zip'));
        await expectLater(
          inbox.promote(
            corruptId,
            corrupt.sha,
            corrupt.stamp,
            target: const PatchPromotionTarget(
              targetName: 'Bad',
              entryFolder: 'Series/Two',
            ),
          ),
          throwsFormatException,
        );
        expect(await Directory('${library.path}/Patches').exists(), isFalse);

        final unsafeId = 'f' * 32;
        final unsafe = await stageBytes(
          unsafeId,
          makeZip({'../escape.exe': 'bad'}),
        );
        await expectLater(
          inbox.promote(
            unsafeId,
            unsafe.sha,
            unsafe.stamp,
            target: const GamePromotionTarget('Unsafe'),
          ),
          throwsFormatException,
        );
        expect(
          await Directory('${library.path}/managed/Unsafe').exists(),
          isFalse,
        );

        // Invalid target names and checksum mismatch fail closed.
        await expectLater(
          inbox.promote(
            id,
            staged.sha,
            staged.stamp,
            target: const GamePromotionTarget('../bad'),
          ),
          throwsFormatException,
        );
        await File('${destination.path}/vnv-$id-${staged.sha}')
            .writeAsString('tampered');
        final tamperedStamp =
            (await items()).singleWhere((r) => r['id'] == id)['stamp']!
                as String;
        await expectLater(
          inbox.promote(
            id,
            staged.sha,
            tamperedStamp,
            target: const GamePromotionTarget('Tampered'),
          ),
          throwsFormatException,
        );
      },
    );

    test(
      'rejects archive and recipe suffixes on patch directory promotion',
      () async {
        final staged = await stageBytes(id, makeZip({'game.exe': 'patched'}));
        for (final badName in [
          'patch.zip',
          'patch.7z',
          'patch.rar',
          'patch.exe',
          'patch.vvpatch',
          'PATCH.ZIP',
        ]) {
          await expectLater(
            inbox.promote(
              id,
              staged.sha,
              staged.stamp,
              target: PatchPromotionTarget(
                targetName: badName,
                entryFolder: 'Series/One',
              ),
            ),
            throwsFormatException,
            reason: badName,
          );
        }
      },
    );

    test(
      'checkedPath throws PathNotFoundException for missing entries',
      () async {
        await expectLater(
          checkedPath(root.path, 'does-not-exist', FileSystemEntityType.file),
          throwsA(isA<PathNotFoundException>()),
        );
      },
    );

    test('AdminService guards STORE_INBOX without LIBRARY_ROOT and coordinates scans', () async {
      expect(
        () => AdminService.fromEnvironment({'STORE_INBOX': destination.path}),
        throwsStateError,
      );

      final staged = await stageBytes(id, makeZip({'game.exe': 'MZ-game'}));
      final scanStarted = Completer<void>();
      final releaseScan = Completer<void>();
      var scanCalls = 0;
      var overlapping = 0;
      var running = 0;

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
        importLibraryFn: (_, _) async {
          scanCalls++;
          running++;
          if (running > 1) overlapping++;
          if (scanCalls == 1) {
            scanStarted.complete();
            await releaseScan.future;
          }
          running--;
          return scanCalls;
        },
      );

      final firstScan = service.execute(_FakeSession(), 'rescan', '{}');
      await scanStarted.future;
      await expectLater(
        service.execute(_FakeSession(), 'rescan', '{}'),
        throwsStateError,
      );
      final promoteFuture = service.execute(
        _FakeSession(),
        'promoteStaged',
        jsonEncode({
          'id': id,
          'sha256': staged.sha,
          'stamp': staged.stamp,
          'destinationKind': 'game',
          'targetName': 'PromotedGame',
        }),
      );
      // Wait until promotion finishes writing managed/PromotedGame and blocks
      // on the in-flight rescan before releasing the first scan.
      await until(
        () => Directory('${library.path}/managed/PromotedGame').existsSync(),
        reason: 'promoteStaged should wait on in-flight scan after promotion',
      );
      expect(scanCalls, 1);
      expect(overlapping, 0);
      releaseScan.complete();
      await firstScan;
      final promoted = jsonDecode(await promoteFuture) as Map<String, dynamic>;
      expect(promoted['ok'], isTrue);
      expect(promoted['destination'], 'managed/PromotedGame');
      expect(promoted['indexed'], 2);
      expect(scanCalls, 2);
      expect(overlapping, 0);

      final overview = jsonDecode(
        await service.execute(_FakeSession(), 'overview', '{}'),
      ) as Map<String, dynamic>;
      expect(overview['storage'], {'bytes': 100, 'freeBytes': 50});
    });

    test('installApproved does not require LIBRARY_ROOT', () async {
      final bundledDir = testFolder('bundled-no-root-');
      final sourcesDir = await Directory('${bundledDir.path}/sources').create();
      const script = '(api) => ({ok: true})';
      await File('${sourcesDir.path}/metadata-test.js').writeAsString(script);
      final extRoot = testFolder('ext-no-root-');
      final extensions = Extensions(
        root: extRoot,
        bundled: bundledDir,
        worker: ExtensionWorker(''),
      );
      final digestHex = sha256.convert(utf8.encode(script)).toString();
      await File('${bundledDir.path}/index.json').writeAsString(
        jsonEncode({
          'schema': 1,
          'extensions': [
            {
              'id': 'metadata-test',
              'name': 'Test',
              'kind': 'metadata',
              'version': '1.0.0',
              'sha256': digestHex,
              'isAdult': false,
              'hosts': <String>[],
              'authHost': null,
            },
          ],
        }),
      );
      final row =
          ((await extensions.repository('bundled'))['extensions'] as List)
              .single as Map<String, dynamic>;
      final service = AdminService(
        libraryRoot: null,
        inbox: null,
        extensions: extensions,
        broker: HostBroker('[]'),
      );
      final result = await service.execute(
        _FakeSession(),
        'installApproved',
        jsonEncode({
          'id': 'metadata-test',
          'url': 'bundled',
          'expectedDigest': row['sha256'],
          'expectedApproval': row['approval'],
          'expectedRevision': null,
        }),
      );
      expect(jsonDecode(result), isEmpty);
      expect((await extensions.catalog())['extensions'], hasLength(1));
    });

    test('multi-account DownloadQueue deduplicates per account and AdminCommand validates account and label', () async {
      final seen = <String>[];
      final queue = DownloadQueue((purchase, _, _, {onProgress}) async {
        seen.add('${purchase.store}:${purchase.account}:${purchase.product}');
        if (purchase.account == 'jp' && seen.length == 2) {
          throw StateError('transient');
        }
        return receipt;
      });
      final a = queue.enqueue('store-steam', ['220'], snapshot).single;
      final b = queue
          .enqueue('store-steam', ['220'], snapshot, account: 'jp')
          .single;
      expect(queue.jobs.first['label'], 'store-steam (jp) · 220');
      expect(queue.jobs.last['label'], 'store-steam · 220');
      expect(
        () => queue.enqueue('store-steam', ['220'], snapshot, account: 'jp'),
        throwsStateError,
      );
      expect(await a.done, receipt);
      expect(await b.done, isNull);
      final retried = queue.retry(b.id);
      expect(await retried.done, receipt);
      expect(seen, [
        'store-steam:default:220',
        'store-steam:jp:220',
        'store-steam:jp:220',
      ]);

      final cred = parseAdminCommand(
        'credentialApproved',
        jsonEncode({
          'id': 'store-steam',
          'credential': 'token',
          'expectedApproval': snapshot,
          'expectedRevision': snapshot,
          'account': 'jp',
          'label': '  JP Alt  ',
        }),
      ) as CredentialApprovedCommand;
      expect(cred.account, 'jp');
      expect(cred.label, 'JP Alt');

      final dl = parseAdminCommand(
        'download',
        jsonEncode({
          'id': 'store-steam',
          'productId': '220',
          'snapshot': snapshot,
          'account': 'jp',
        }),
      ) as DownloadCommand;
      expect(dl.account, 'jp');

      final q = parseAdminCommand(
        'queueDownloads',
        jsonEncode({
          'id': 'store-steam',
          'productIds': ['220'],
          'snapshot': snapshot,
          'account': 'jp',
        }),
      ) as QueueDownloadsCommand;
      expect(q.account, 'jp');

      for (final bad in ['Bad', '-jp', 'a' * 33, 123]) {
        expect(
          () => parseAdminCommand(
            'download',
            jsonEncode({
              'id': 'store-steam',
              'productId': '220',
              'snapshot': snapshot,
              'account': bad,
            }),
          ),
          throwsA(isA<Exception>()),
          reason: '$bad',
        );
      }
    });

    test(
      'promoteStaged pre-warms build digests after scan while session is open',
      () async {
        final staged = await stageBytes(id, makeZip({'game.exe': 'MZ-warm'}));
        final cacheFile = File('${root.path}/warm-digests.json');
        final catalog = BuildCatalog.forRoot(
          library,
          digestCacheFile: cacheFile,
        );
        addTearDown(catalog.dispose);

        final lookedUp = <String>[];
        final service = AdminService(
          libraryRoot: library,
          inbox: inbox,
          extensions: Extensions(
            root: await Directory('${root.path}/ext-warm').create(),
            bundled: await Directory('${root.path}/bundled-warm').create(),
            worker: ExtensionWorker(''),
          ),
          broker: HostBroker('[]'),
          buildCatalogForRoot: (_) => catalog,
          importLibraryFn: (_, _) async => 1,
          findEntryByFolder: (_, folder) async {
            lookedUp.add(folder);
            return LibraryEntry(
              id: 77,
              folder: folder,
              title: 'WarmGame',
              executable: 'game.exe',
            );
          },
        );
        await service.execute(
          _FakeSession(),
          'promoteStaged',
          jsonEncode({
            'id': id,
            'sha256': staged.sha,
            'stamp': staged.stamp,
            'destinationKind': 'game',
            'targetName': 'WarmGame',
          }),
        );
        expect(lookedUp, ['managed/WarmGame']);
        await until(() async {
          await catalog.flushDigestCache();
          return cacheFile.existsSync();
        }, reason: 'Digest cache should persist after promoteStaged');
        expect(
          await cacheFile.readAsString(),
          contains('"managed/WarmGame/game.exe"'),
        );
      },
    );
  });
}

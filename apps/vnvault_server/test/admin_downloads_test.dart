import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:vnvault_server/src/admin/downloads.dart';
import 'package:vnvault_server/src/admin/inbox.dart';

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
        final queue = DownloadQueue((purchase, _, _) async {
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
      final queue = DownloadQueue((purchase, _, cancelled) async {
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
        final queue = DownloadQueue((_, _, _) => publishing.future);
        final job = queue.enqueue('store-test', ['a'], snapshot).single;
        queue.cancel(job.id);
        publishing.complete(receipt);
        expect(await job.done, receipt);
        expect(queue.jobs.single['state'], 'complete');
        expect(queue.jobs.single['canRetry'], isFalse);
      },
    );

    test('bounds, validates and accepts a batch atomically', () async {
      final queue = DownloadQueue((_, _, _) async => receipt);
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
      final temp = await Directory.systemTemp.createTemp('vnvault-inbox-');
      root = Directory(await temp.resolveSymbolicLinks());
      library = await Directory('${root.path}/library').create();
      destination = await Directory('${root.path}/inbox').create();
      inbox = StoreInbox(destination, library);
    });

    tearDown(() async {
      await root.delete(recursive: true);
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
  });
}

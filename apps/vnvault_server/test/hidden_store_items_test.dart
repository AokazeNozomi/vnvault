import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:serverpod/serverpod.dart'
    show InvalidParametersException, Session;
import 'package:test/test.dart';
import 'package:vnvault_server/src/admin/commands.dart';
import 'package:vnvault_server/src/admin/downloads.dart';
import 'package:vnvault_server/src/admin/hidden_store_items.dart';
import 'package:vnvault_server/src/admin/inbox.dart';
import 'package:vnvault_server/src/admin/operations.dart';
import 'package:vnvault_server/src/admin/staged_item_store.dart';
import 'package:vnvault_server/src/extensions/extensions.dart';
import 'package:vnvault_server/src/extensions/runtime/quickjs_worker.dart';
import 'package:vnvault_server/src/play/broker.dart';

import 'support/test_folder.dart';

class _FakeSession implements Session {
  @override
  Never noSuchMethod(Invocation invocation) => throw UnsupportedError('unused');
}

class _InMemoryHiddenStore implements HiddenStoreItemsRepository {
  final _items = <(String, String, String), HiddenStoreItem>{};

  @override
  Future<void> initialize() async {}

  @override
  Future<List<HiddenStoreItem>> list({String? store, String? account}) async {
    final result = _items.values.where((item) {
      if (store != null && item.store != store) return false;
      if (account != null && item.account != account) return false;
      return true;
    }).toList();
    result.sort((a, b) {
      final s = a.store.compareTo(b.store);
      if (s != 0) return s;
      final acc = a.account.compareTo(b.account);
      if (acc != 0) return acc;
      return a.productId.compareTo(b.productId);
    });
    return result;
  }

  @override
  Future<void> hide(String store, String account, String productId) async {
    final key = (store, account, productId);
    _items.putIfAbsent(
      key,
      () => HiddenStoreItem(
        store: store,
        account: account,
        productId: productId,
        hiddenAt: DateTime.utc(2026, 1, 1),
      ),
    );
  }

  @override
  Future<void> unhide(String store, String account, String productId) async {
    _items.remove((store, account, productId));
  }
}

class _InMemoryStagedStore implements StagedItemRepository {
  final rows = <String, StagedItemRecord>{};

  @override
  Future<void> initialize() async {}

  @override
  Future<void> upsert(StagedItemRecord record) async {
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
    rows.remove(jobId);
  }

  @override
  Future<int> countAttention() async =>
      rows.values.where((row) => row.attentionReason != null).length;
}

void main() {
  final snapshot = 'a' * 64;

  group('command parsing', () {
    test('parses hidden store item commands and validates inputs', () {
      final listAll =
          parseAdminCommand('listHiddenStoreItems', '{}')
              as ListHiddenStoreItemsCommand;
      expect(listAll.store, isNull);
      expect(listAll.account, isNull);

      final listFiltered =
          parseAdminCommand(
                'listHiddenStoreItems',
                jsonEncode({'store': 'store-steam', 'account': 'jp'}),
              )
              as ListHiddenStoreItemsCommand;
      expect(listFiltered.store, 'store-steam');
      expect(listFiltered.account, 'jp');

      final hide =
          parseAdminCommand(
                'hideStoreItem',
                jsonEncode({'store': 'store-steam', 'productId': '220'}),
              )
              as HideStoreItemCommand;
      expect(hide.store, 'store-steam');
      expect(hide.account, 'default');
      expect(hide.productId, '220');

      final unhide =
          parseAdminCommand(
                'unhideStoreItem',
                jsonEncode({
                  'store': 'store-gog',
                  'account': 'alt',
                  'productId': '1234',
                }),
              )
              as UnhideStoreItemCommand;
      expect(unhide.store, 'store-gog');
      expect(unhide.account, 'alt');
      expect(unhide.productId, '1234');

      for (final bad in [
        ('listHiddenStoreItems', {'store': 'bad'}),
        ('listHiddenStoreItems', {'account': 'BAD'}),
        ('hideStoreItem', {'store': 'invalid', 'productId': '1'}),
        ('hideStoreItem', {'store': 'store-gog', 'productId': ''}),
        ('hideStoreItem', {'store': 'store-gog', 'productId': 'a\nb'}),
        ('unhideStoreItem', {'store': 'store-gog', 'account': '-bad', 'productId': '1'}),
      ]) {
        expect(
          () => parseAdminCommand(bad.$1, jsonEncode(bad.$2)),
          throwsA(isA<InvalidParametersException>()),
          reason: '${bad.$1} ${bad.$2}',
        );
      }
    });

    test('parses optional title on DownloadCommand and titles map on QueueDownloadsCommand', () {
      final dl =
          parseAdminCommand(
                'download',
                jsonEncode({
                  'id': 'store-gog',
                  'snapshot': snapshot,
                  'productId': '42',
                  'title': '  Clannad  ',
                }),
              )
              as DownloadCommand;
      expect(dl.title, 'Clannad');

      final q =
          parseAdminCommand(
                'queueDownloads',
                jsonEncode({
                  'id': 'store-gog',
                  'snapshot': snapshot,
                  'productIds': ['1', '2'],
                  'titles': {'1': ' One ', '2': '   '},
                }),
              )
              as QueueDownloadsCommand;
      expect(q.titles, {'1': 'One'});

      expect(
        () => parseAdminCommand(
          'download',
          jsonEncode({
            'id': 'store-gog',
            'snapshot': snapshot,
            'productId': '42',
            'title': 'bad\x00title',
          }),
        ),
        throwsA(isA<InvalidParametersException>()),
      );
      expect(
        () => parseAdminCommand(
          'queueDownloads',
          jsonEncode({
            'id': 'store-gog',
            'snapshot': snapshot,
            'productIds': ['1'],
            'titles': {'1': 'x' * 513},
          }),
        ),
        throwsA(isA<InvalidParametersException>()),
      );
    });
  });

  group('AdminService hidden store items, inbox enrichment, and overview counts', () {
    test('persists hide/list/unhide, enriches inbox rows, cleans metadata on remove, and reports counts', () async {
      final root = Directory(
        await testFolder('vnvault-hidden-').resolveSymbolicLinks(),
      );
      final library = await Directory('${root.path}/library').create();
      final inboxDir = await Directory('${root.path}/inbox').create();
      final inbox = StoreInbox(inboxDir, library);
      final hiddenStore = _InMemoryHiddenStore();
      final stagedStore = _InMemoryStagedStore();
      final releaseDownload = Completer<void>();

      final downloads = DownloadQueue((_, _, _, {onProgress}) async {
        await releaseDownload.future;
        return (digest: snapshot, bytes: 1);
      });

      final service = AdminService(
        libraryRoot: library,
        inbox: inbox,
        extensions: Extensions(
          root: await Directory('${root.path}/ext').create(),
          bundled: await Directory('${root.path}/bundled').create(),
          worker: ExtensionWorker(''),
        ),
        broker: HostBroker('[]'),
        downloads: downloads,
        hiddenStoreFor: (_) => hiddenStore,
        stagedStoreFor: (_) => stagedStore,
        storageFn: (_) async => {'bytes': 1000, 'freeBytes': 500},
      );

      final session = _FakeSession();
      await service.execute(
        session,
        'hideStoreItem',
        jsonEncode({
          'store': 'store-steam',
          'account': 'default',
          'productId': '220',
        }),
      );
      await service.execute(
        session,
        'hideStoreItem',
        jsonEncode({
          'store': 'store-steam',
          'account': 'jp',
          'productId': '320',
        }),
      );
      await service.execute(
        session,
        'hideStoreItem',
        jsonEncode({
          'store': 'store-gog',
          'account': 'default',
          'productId': '999',
        }),
      );

      final allHidden =
          jsonDecode(
                await service.execute(session, 'listHiddenStoreItems', '{}'),
              )
              as Map<String, dynamic>;
      expect((allHidden['items'] as List), hasLength(3));

      final steamJp =
          jsonDecode(
                await service.execute(
                  session,
                  'listHiddenStoreItems',
                  jsonEncode({'store': 'store-steam', 'account': 'jp'}),
                ),
              )
              as Map<String, dynamic>;
      expect(
        (steamJp['items'] as List).map((row) => (row as Map)['productId']),
        ['320'],
      );

      await service.execute(
        session,
        'unhideStoreItem',
        jsonEncode({
          'store': 'store-steam',
          'account': 'jp',
          'productId': '320',
        }),
      );
      final afterUnhide =
          jsonDecode(
                await service.execute(
                  session,
                  'listHiddenStoreItems',
                  jsonEncode({'store': 'store-steam'}),
                ),
              )
              as Map<String, dynamic>;
      expect(
        (afterUnhide['items'] as List).map((row) => (row as Map)['productId']),
        ['220'],
      );

      // Stage an item and attach metadata in stagedStore.
      final archive = Archive()..addFile(ArchiveFile.string('readme.txt', 'hi'));
      final zipBytes = ZipEncoder().encode(archive);
      final digest = sha256.convert(zipBytes).toString();
      final jobId = 'e' * 32;
      await inbox.stage(jobId, () => false, (stage) async {
        final sub = await stage.createTemp('store-');
        return File('${sub.path}/$digest').writeAsBytes(zipBytes);
      });
      await stagedStore.upsert(
        StagedItemRecord(
          jobId: jobId,
          sha256: digest,
          title: 'Bonus Soundtrack',
          store: 'store-gog',
          account: 'default',
          productId: '888',
          attentionReason: 'patchOrNonGame',
        ),
      );

      // Start one active download to verify downloadCount in overview.
      final activeJob = downloads
          .enqueue('store-steam', ['777'], snapshot)
          .single;

      final inboxResponse =
          jsonDecode(await service.execute(session, 'inbox', '{"page":1}'))
              as Map<String, dynamic>;
      final item = (inboxResponse['items'] as List).single as Map<String, dynamic>;
      expect(item['title'], 'Bonus Soundtrack');
      expect(item['store'], 'store-gog');
      expect(item['account'], 'default');
      expect(item['productId'], '888');
      expect(item['attentionReason'], 'patchOrNonGame');

      final overview =
          jsonDecode(await service.execute(session, 'overview', '{}'))
              as Map<String, dynamic>;
      expect(overview['attentionCount'], 1);
      expect(overview['downloadCount'], 1);

      // Removing the staged archive also deletes its staged metadata row.
      await service.execute(
        session,
        'removeStaged',
        jsonEncode({
          'id': jobId,
          'sha256': digest,
          'stamp': item['stamp'],
        }),
      );
      expect(stagedStore.rows, isEmpty);

      releaseDownload.complete();
      await activeJob.done;
    });
  });
}

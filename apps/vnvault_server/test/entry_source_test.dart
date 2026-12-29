import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;
import 'package:serverpod/serverpod.dart' show Session;
import 'package:test/test.dart';
import 'package:vnvault_server/src/extensions/extensions.dart';
import 'package:vnvault_server/src/extensions/runtime/quickjs_worker.dart';
import 'package:vnvault_server/src/extensions/storage/secret_store.dart';
import 'package:vnvault_server/src/extensions/storage/store_catalog_cache.dart';
import 'package:vnvault_server/src/generated/protocol.dart';
import 'package:vnvault_server/src/library/cover.dart';
import 'package:vnvault_server/src/library/entry_source_backfill.dart';
import 'package:vnvault_server/src/library/entry_source_store.dart';
import 'package:vnvault_server/src/library/metadata.dart';

import 'support/test_folder.dart';

class _FakeSession implements Session {
  @override
  Never noSuchMethod(Invocation invocation) => throw UnsupportedError('unused');
}

class _InMemoryEntrySourceStore implements EntrySourceRepository {
  final rows = <int, EntrySourceRecord>{};
  final failEntryIds = <int>{};
  var upsertCount = 0;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> upsert(EntrySourceRecord record) async {
    upsertCount++;
    if (failEntryIds.contains(record.entryId)) {
      throw StateError('Simulated FK violation for ${record.entryId}');
    }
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

void main() {
  final session = _FakeSession();

  group('EntrySourceRecord validation', () {
    test('accepts valid record and trims coverUrl', () {
      final record = EntrySourceRecord(
        entryId: 10,
        store: 'store-dlsite',
        account: 'default',
        productId: 'RJ01014447',
        coverUrl: '  https://img.dlsite.jp/cover.jpg  ',
        isAdult: false,
      );
      expect(record.coverUrl, 'https://img.dlsite.jp/cover.jpg');
      expect(record.createdAt.isUtc, isTrue);
    });

    test('rejects invalid fields', () {
      expect(
        () => EntrySourceRecord(
          entryId: 0,
          store: 'store-steam',
          account: 'default',
          productId: '400',
        ),
        throwsFormatException,
      );
      expect(
        () => EntrySourceRecord(
          entryId: 1,
          store: 'bad-id',
          account: 'default',
          productId: '400',
        ),
        throwsFormatException,
      );
      expect(
        () => EntrySourceRecord(
          entryId: 1,
          store: 'store-steam',
          account: '-bad',
          productId: '400',
        ),
        throwsFormatException,
      );
      for (final badProduct in [
        '',
        '   ',
        '.',
        '..',
        'a/b',
        r'a\b',
        'bad\x00id',
        'a' * 257,
      ]) {
        expect(
          () => EntrySourceRecord(
            entryId: 1,
            store: 'store-steam',
            account: 'default',
            productId: badProduct,
          ),
          throwsFormatException,
          reason: 'productId="$badProduct"',
        );
      }
      for (final badCover in [
        '',
        '   ',
        'https://img.dlsite.jp/\nfoo.jpg',
        'https://img.dlsite.jp/${'a' * 2048}',
      ]) {
        expect(
          () => EntrySourceRecord(
            entryId: 1,
            store: 'store-steam',
            account: 'default',
            productId: '400',
            coverUrl: badCover,
          ),
          throwsFormatException,
          reason: 'coverUrl="$badCover"',
        );
      }
    });
  });

  group('combineCover and resolveEntryStoreCover', () {
    test('combineCover strips untrusted storeCover and preserves reviewed slots', () {
      const storeCover = {
        'store': 'store-steam',
        'account': 'default',
        'productId': '400',
        'available': true,
      };
      const approved = {
        'version': 'v1',
        'bytes': 'BwgJ',
        'sexual': 0,
        'violence': 0,
      };
      final raw = jsonEncode({
        'title': 'Portal',
        'storeCover': {'coverUrl': 'https://evil.example/x.jpg'},
      });
      expect(jsonDecode(combineCover(raw, null)), {'title': 'Portal'});
      expect(
        jsonDecode(combineCover(raw, approved, storeCover: storeCover)),
        {
          'title': 'Portal',
          'reviewedCover': approved,
          'storeCover': storeCover,
        },
      );
      expect(jsonDecode(combineCover('{}', null, storeCover: storeCover)), {
        'storeCover': storeCover,
      });
    });

    test('resolveEntryStoreCover returns policy-gated metadata without raw coverUrl', () async {
      final steam = EntrySourceRecord(
        entryId: 1,
        store: 'store-steam',
        account: 'default',
        productId: '400',
        coverUrl: 'https://shared.steamstatic.com/custom.jpg',
      );
      final steamMeta = await resolveEntryStoreCover(
        entryId: 1,
        standardOnly: true,
        readSource: (_) async => steam,
        readExtraArtworkHosts: () async => const <String>{},
      );
      expect(steamMeta, {
        'store': 'store-steam',
        'account': 'default',
        'productId': '400',
        'available': true,
      });
      expect(steamMeta!.containsKey('coverUrl'), isFalse);
      expect(steamMeta.containsKey('isAdult'), isFalse);

      // DLsite unrated blocked under standardOnly, allowed unrestricted.
      final dlsiteUnrated = EntrySourceRecord(
        entryId: 2,
        store: 'store-dlsite',
        account: 'default',
        productId: 'RJ01014447',
      );
      expect(
        await resolveEntryStoreCover(
          entryId: 2,
          standardOnly: true,
          readSource: (_) async => dlsiteUnrated,
          readExtraArtworkHosts: () async => const <String>{},
        ),
        isNull,
      );
      expect(
        await resolveEntryStoreCover(
          entryId: 2,
          standardOnly: false,
          readSource: (_) async => dlsiteUnrated,
          readExtraArtworkHosts: () async => const <String>{},
        ),
        {
          'store': 'store-dlsite',
          'account': 'default',
          'productId': 'RJ01014447',
          'available': true,
        },
      );

      // Live cached product flipping isAdult to true fails closed.
      final dlsiteSafe = EntrySourceRecord(
        entryId: 3,
        store: 'store-dlsite',
        account: 'default',
        productId: 'RJ01014448',
        isAdult: false,
      );
      expect(
        await resolveEntryStoreCover(
          entryId: 3,
          standardOnly: true,
          readSource: (_) async => dlsiteSafe,
          readStoreProduct: (_, _, _) async => (
            product: {'id': 'RJ01014448', 'isAdult': true},
            extraArtworkHosts: const <String>{},
          ),
          readExtraArtworkHosts: () async => const <String>{},
        ),
        isNull,
      );
      expect(
        await resolveEntryStoreCover(
          entryId: 3,
          standardOnly: false,
          readSource: (_) async => dlsiteSafe,
          readStoreProduct: (_, _, _) async => (
            product: {'id': 'RJ01014448', 'isAdult': true},
            extraArtworkHosts: const <String>{},
          ),
          readExtraArtworkHosts: () async => const <String>{},
        ),
        {
          'store': 'store-dlsite',
          'account': 'default',
          'productId': 'RJ01014448',
          'available': true,
          'isAdult': true,
        },
      );

      // No valid candidate hosts -> returns null.
      final customNoHost = EntrySourceRecord(
        entryId: 4,
        store: 'store-custom',
        account: 'default',
        productId: '99',
        coverUrl: 'https://unapproved.example/cover.png',
        isAdult: false,
      );
      expect(
        await resolveEntryStoreCover(
          entryId: 4,
          standardOnly: true,
          readSource: (_) async => customNoHost,
          readExtraArtworkHosts: () async => const <String>{},
        ),
        isNull,
      );
      expect(
        await resolveEntryStoreCover(
          entryId: 4,
          standardOnly: true,
          readSource: (_) async => customNoHost,
          readExtraArtworkHosts: () async => const {'unapproved.example'},
        ),
        {
          'store': 'store-custom',
          'account': 'default',
          'productId': '99',
          'available': true,
          'isAdult': false,
        },
      );
    });
  });

  group('StoreCatalogCache.readCachedProducts & backfillEntrySources', () {
    test('readCachedProducts tolerates legacy v1 cache without clearing it', () async {
      final root = testFolder('cat-v1-');
      final secrets = ExtensionSecretStore(
        root: root,
        secretKey: SecretKey(List.filled(32, 9)),
      );
      final cache = StoreCatalogCache(secrets: secrets, standardOnly: true);
      final data = <String, dynamic>{
        'id': 'store-gog',
        'kind': 'store',
        'repository': 'bundled',
        'authHost': 'www.gog.com',
        'hosts': ['www.gog.com'],
        'enabled': true,
        'approval': 'a' * 64,
      };
      await secrets.writeCredential(data, 'tok');
      final context = utf8.encode(
        jsonEncode([
          'catalog',
          secrets.secretContext(data),
          data['approval'],
          true,
        ]),
      );
      // Legacy v1 cache omits schemaVersion.
      await secrets.writeSealed(
        secrets.purchasesFile('store-gog'),
        jsonEncode({
          'items': [
            {'id': '123', 'title': 'Legacy Title', 'isAdult': false},
          ],
          'syncedAt': '2025-01-01T00:00:00Z',
        }),
        aad: context,
      );
      final items = await cache.readCachedProducts(data);
      expect(items, hasLength(1));
      expect(items.single['title'], 'Legacy Title');
      expect(await cache.exists('store-gog'), isTrue);
    });

    test('backfills managed titles, nested entries, legacy v1 caches, multi-account dedup, skips collisions and existing rows, and handles steam_appid.txt safely', () async {
      final temp = testFolder('backfill-');
      final extRoot = Directory(p.join(temp.path, 'ext'));
      final libRoot = await Directory(p.join(temp.path, 'library')).create();
      final repoBundled = Directory(
        p.join(Directory.current.path, '..', '..', 'extensions'),
      );
      expect(
        repoBundled.existsSync(),
        isTrue,
        reason: 'Expected bundled extensions directory at ${repoBundled.path}',
      );
      final key = SecretKey(List.filled(32, 11));
      final ext = Extensions(
        root: extRoot,
        bundled: repoBundled,
        worker: ExtensionWorker(''),
        secretKey: key,
      );
      final secrets = ExtensionSecretStore(root: extRoot, secretKey: key);

      await ext.install('bundled', 'store-gog');
      await ext.install('bundled', 'store-dlsite');
      await ext.install('bundled', 'store-steam');
      for (final entry in {
        'store-gog': {
          'default': [
            {
              'id': '10',
              'title': 'My: Great/Game',
              'coverUrl': 'https://images.gog-statics.com/great.jpg',
              'isAdult': false,
            },
            {
              'id': '20',
              'title': 'Collision Game',
              'isAdult': false,
            },
          ],
          'alt': [
            {
              'id': '10',
              'title': 'My: Great/Game',
              'coverUrl': 'https://images.gog-statics.com/great-alt.jpg',
              'isAdult': false,
            },
          ],
        },
        'store-dlsite': {
          'default': [
            {
              'id': 'RJ01014447',
              'title': 'Nested Novel',
              'coverUrl': '  https://img.dlsite.jp/nested.jpg  ',
              'isAdult': false,
            },
            {
              'id': 'RJ01014448',
              'title': 'Collision: Game',
              'isAdult': false,
            },
          ],
        },
      }.entries) {
        final rawManifest =
            jsonDecode(
                  await File(
                    p.join(extRoot.path, '${entry.key}.json'),
                  ).readAsString(),
                )
                as Map<String, dynamic>;
        for (final acct in entry.value.entries) {
          await secrets.writeCredential(
            rawManifest,
            'tok-${acct.key}',
            accountId: acct.key,
          );
          final context = utf8.encode(
            jsonEncode([
              'catalog',
              secrets.secretContext(rawManifest, accountId: acct.key),
              rawManifest['approval'],
              ext.standardOnly,
            ]),
          );
          // Omit schemaVersion on GOG to confirm legacy v1 compatibility.
          await secrets.writeSealed(
            secrets.purchasesFile(entry.key, accountId: acct.key),
            jsonEncode({
              if (entry.key != 'store-gog') 'schemaVersion': 2,
              'items': acct.value,
              'syncedAt': '2026-01-01T00:00:00Z',
            }),
            aad: context,
          );
        }
      }
      // Corrupt steam cache must not break backfill.
      final steamManifest =
          jsonDecode(
                await File(p.join(extRoot.path, 'store-steam.json')).readAsString(),
              )
              as Map<String, dynamic>;
      await secrets.writeCredential(steamManifest, 'tok-steam');
      await secrets.purchasesFile('store-steam').writeAsString('{broken');

      // Create library folders for steam_appid.txt fallback tests.
      final steamDir = await Directory(
        p.join(libRoot.path, 'managed', 'Steam App'),
      ).create(recursive: true);
      await File(p.join(steamDir.path, 'steam_appid.txt')).writeAsString('400\n');

      final nestedSteamDir = await Directory(
        p.join(libRoot.path, 'managed', 'Nested Steam', 'bin'),
      ).create(recursive: true);
      await File(
        p.join(nestedSteamDir.path, 'steam_appid.txt'),
      ).writeAsString('70');

      final oversizedDir = await Directory(
        p.join(libRoot.path, 'managed', 'Oversized App'),
      ).create(recursive: true);
      await File(
        p.join(oversizedDir.path, 'steam_appid.txt'),
      ).writeAsString('400${' ' * 40}');

      final symlinkDir = await Directory(
        p.join(libRoot.path, 'managed', 'Symlink App'),
      ).create(recursive: true);
      final targetFile = await File(
        p.join(temp.path, 'outside_appid.txt'),
      ).writeAsString('220');
      try {
        await Link(
          p.join(symlinkDir.path, 'steam_appid.txt'),
        ).create(targetFile.path);
      } on FileSystemException {
        // Windows without symlink privilege; verify non-link fallback still covered.
      }

      final sourceStore = _InMemoryEntrySourceStore();
      await sourceStore.upsert(
        EntrySourceRecord(
          entryId: 99,
          store: 'store-itch',
          account: 'default',
          productId: 'existing',
        ),
      );
      sourceStore.upsertCount = 0;

      final entries = [
        LibraryEntry(
          id: 1,
          folder: 'managed/My Great Game',
          executable: 'game.exe',
          title: 'My Great Game',
        ),
        LibraryEntry(
          id: 2,
          folder: 'managed/nested novel/bin',
          executable: 'play.exe',
          title: 'bin',
        ),
        LibraryEntry(
          id: 3,
          folder: 'managed/Collision Game',
          executable: 'game.exe',
          title: 'Collision Game',
        ),
        LibraryEntry(
          id: 4,
          folder: 'managed/Steam App',
          executable: 'steam.exe',
          title: 'Steam App',
        ),
        LibraryEntry(
          id: 5,
          folder: 'managed/Nested Steam/bin',
          executable: 'steam.exe',
          title: 'bin',
        ),
        LibraryEntry(
          id: 6,
          folder: 'managed/Oversized App',
          executable: 'steam.exe',
          title: 'Oversized App',
        ),
        LibraryEntry(
          id: 7,
          folder: 'managed/Symlink App',
          executable: 'steam.exe',
          title: 'Symlink App',
        ),
        LibraryEntry(
          id: 99,
          folder: 'managed/My Great Game',
          executable: 'already.exe',
          title: 'Already Backfilled',
        ),
      ];

      final backfilled = await backfillEntrySources(
        session,
        libraryRoot: libRoot,
        extensions: ext,
        sourceStore: sourceStore,
        listManagedEntries: (_) async => entries,
      );

      expect(backfilled, 4);
      // Multi-account dedup prefers default account for store-gog:10.
      expect(sourceStore.rows[1]?.store, 'store-gog');
      expect(sourceStore.rows[1]?.account, 'default');
      expect(sourceStore.rows[1]?.productId, '10');
      expect(
        sourceStore.rows[1]?.coverUrl,
        'https://images.gog-statics.com/great.jpg',
      );
      // Nested + lowercase fallback match on DLsite.
      expect(sourceStore.rows[2]?.store, 'store-dlsite');
      expect(sourceStore.rows[2]?.productId, 'RJ01014447');
      expect(sourceStore.rows[2]?.coverUrl, 'https://img.dlsite.jp/nested.jpg');
      // Ambiguous collision skipped.
      expect(sourceStore.rows[3], isNull);
      // Valid steam_appid.txt matches.
      expect(sourceStore.rows[4]?.store, 'store-steam');
      expect(sourceStore.rows[4]?.productId, '400');
      expect(sourceStore.rows[5]?.store, 'store-steam');
      expect(sourceStore.rows[5]?.productId, '70');
      // Oversized & symlink ignored.
      expect(sourceStore.rows[6], isNull);
      expect(sourceStore.rows[7], isNull);
      // Existing row untouched.
      expect(sourceStore.rows[99]?.store, 'store-itch');

      // Re-running with all missing rows resolved returns 0 immediately without upserts.
      final upsertsBeforeSecondRun = sourceStore.upsertCount;
      final secondRun = await backfillEntrySources(
        session,
        libraryRoot: libRoot,
        extensions: ext,
        sourceStore: sourceStore,
        listManagedEntries: (_) async => [entries[0], entries[1], entries[7]],
      );
      expect(secondRun, 0);
      expect(sourceStore.upsertCount, upsertsBeforeSecondRun);

      // A single failing upsert (e.g. concurrent delete FK error) logs and
      // continues without aborting remaining entries.
      final isolatedStore = _InMemoryEntrySourceStore()..failEntryIds.add(1);
      final isolatedCount = await backfillEntrySources(
        session,
        libraryRoot: libRoot,
        extensions: ext,
        sourceStore: isolatedStore,
        listManagedEntries: (_) async => [entries[0], entries[1]],
      );
      expect(isolatedCount, 1);
      expect(isolatedStore.rows[1], isNull);
      expect(isolatedStore.rows[2]?.productId, 'RJ01014447');
    });
  });
}

import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:serverpod/serverpod.dart';
import 'package:vnvault_client/validation.dart';

import '../admin/auto_importer.dart';
import '../extensions/extensions.dart';
import '../generated/protocol.dart';
import 'entry_source_store.dart';

const _maxSteamAppIdFileBytes = 32;

typedef _CachedCandidate = ({
  String store,
  String account,
  String productId,
  String? coverUrl,
  bool? isAdult,
});

List<_CachedCandidate> _dedupByStoreAndProduct(
  List<_CachedCandidate> raw,
) {
  final byKey = <(String, String), _CachedCandidate>{};
  for (final candidate in raw) {
    final key = (candidate.store, candidate.productId);
    final existing = byKey[key];
    if (existing == null ||
        (existing.account != defaultStoreAccountId &&
            candidate.account == defaultStoreAccountId)) {
      byKey[key] = candidate;
    }
  }
  return byKey.values.toList();
}

Future<String?> _readSafeSteamAppId(
  String canonicalRoot,
  Directory folder,
) async {
  final FileSystemEntityType dirType;
  try {
    dirType = await FileSystemEntity.type(folder.path, followLinks: false);
  } on FileSystemException {
    return null;
  }
  if (dirType != FileSystemEntityType.directory) return null;
  final file = File(path.join(folder.path, 'steam_appid.txt'));
  final FileSystemEntityType type;
  try {
    type = await FileSystemEntity.type(file.path, followLinks: false);
  } on FileSystemException {
    return null;
  }
  if (type != FileSystemEntityType.file) return null;
  final String canonicalFile;
  try {
    canonicalFile = await file.resolveSymbolicLinks();
  } on FileSystemException {
    return null;
  }
  if (!path.isWithin(canonicalRoot, canonicalFile)) return null;
  final int length;
  try {
    length = await file.length();
  } on FileSystemException {
    return null;
  }
  if (length <= 0 || length > _maxSteamAppIdFileBytes) return null;
  final String trimmed;
  try {
    trimmed = (await file.readAsString()).trim();
  } on Object {
    return null;
  }
  return steamAppIdPattern.hasMatch(trimmed) ? trimmed : null;
}

Future<List<LibraryEntry>> _defaultListManagedEntries(Session session) async {
  final rows = await LibraryEntry.db.find(
    session,
    where: (row) => row.folder.like('managed/%'),
  );
  return rows.where((entry) => entry.folder.startsWith('managed/')).toList();
}

/// Best-effort backfill of `vv_entry_source` rows for existing `managed/`
/// library entries using cached store catalogs (including legacy v1 caches)
/// and safe `steam_appid.txt` fallback.
Future<int> backfillEntrySources(
  Session session, {
  required Directory libraryRoot,
  required Extensions extensions,
  required EntrySourceRepository sourceStore,
  Future<List<LibraryEntry>> Function(Session session)? listManagedEntries,
}) async {
  final managed = (await (listManagedEntries ?? _defaultListManagedEntries)(
    session,
  )).where((entry) => entry.id != null).toList();
  if (managed.isEmpty) return 0;

  final existingIds = await sourceStore.findExistingEntryIds(
    managed.map((entry) => entry.id!),
  );
  final missing = managed
      .where((entry) => !existingIds.contains(entry.id!))
      .toList();
  if (missing.isEmpty) return 0;

  final cachedProducts = await extensions.readAllCachedStoreProducts();
  final exactIndex = <String, List<_CachedCandidate>>{};
  final lowerIndex = <String, List<_CachedCandidate>>{};
  for (final item in cachedProducts) {
    final productId = item.product['id'];
    if (productId is! String || productId.trim().isEmpty) continue;
    final rawTitle = item.product['title'];
    final title = rawTitle is String ? rawTitle : productId;
    final key = sanitizePromotionFolderName(title, fallback: productId);
    final candidate = (
      store: item.store,
      account: item.account,
      productId: productId,
      coverUrl: normalizeCachedCoverUrl(item.product['coverUrl']),
      isAdult: item.product['isAdult'] is bool
          ? item.product['isAdult'] as bool
          : null,
    );
    (exactIndex[key] ??= []).add(candidate);
    (lowerIndex[key.toLowerCase()] ??= []).add(candidate);
  }

  String? canonicalRoot;
  try {
    canonicalRoot = await libraryRoot.resolveSymbolicLinks();
  } on FileSystemException catch (error) {
    stderr.writeln(
      'Entry source backfill could not resolve library root: ${error.runtimeType}',
    );
  }
  var backfilled = 0;

  for (final entry in missing) {
    final segments = entry.folder.split('/');
    if (segments.length < 2 || !segments.every(isPortableName)) continue;
    final rootFolderName = segments[1];

    final exactMatches = _dedupByStoreAndProduct(
      exactIndex[rootFolderName] ?? const [],
    );
    final candidates = exactMatches.isNotEmpty
        ? exactMatches
        : _dedupByStoreAndProduct(
            lowerIndex[rootFolderName.toLowerCase()] ?? const [],
          );

    if (candidates.length == 1) {
      final match = candidates.single;
      try {
        await sourceStore.upsert(
          EntrySourceRecord(
            entryId: entry.id!,
            store: match.store,
            account: match.account,
            productId: match.productId,
            coverUrl: match.coverUrl,
            isAdult: match.isAdult,
          ),
        );
        backfilled++;
      } on Object catch (error) {
        stderr.writeln(
          'Entry source backfill skipped for entry ${entry.id}: ${error.runtimeType}',
        );
        continue;
      }
      continue;
    }

    if (candidates.length > 1) {
      // Ambiguous folder collision across distinct products; skip.
      continue;
    }

    if (canonicalRoot == null) continue;
    final rootDir = Directory(
      path.join(canonicalRoot, segments[0], rootFolderName),
    );
    var appId = await _readSafeSteamAppId(canonicalRoot, rootDir);
    if (appId == null && segments.length > 2) {
      final entryDir = Directory(path.joinAll([canonicalRoot, ...segments]));
      appId = await _readSafeSteamAppId(canonicalRoot, entryDir);
    }
    if (appId != null) {
      try {
        await sourceStore.upsert(
          EntrySourceRecord(
            entryId: entry.id!,
            store: 'store-steam',
            account: defaultStoreAccountId,
            productId: appId,
          ),
        );
        backfilled++;
      } on Object catch (error) {
        stderr.writeln(
          'Entry source backfill skipped for entry ${entry.id}: ${error.runtimeType}',
        );
      }
    }
  }

  return backfilled;
}

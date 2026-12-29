import 'dart:async';
import 'dart:convert';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/platform.dart';
import '../connections/connection_controller.dart';
import 'library_model.dart';
import 'library_repository.dart';

part 'library_controller.g.dart';

typedef Catalog = ({List<Novel> novels, bool refreshing, bool stale});

enum _PendingRefresh { none, local, online, metadata }

bool _deepEquals(Object? a, Object? b) {
  if (identical(a, b) || a == b) return true;
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_deepEquals(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key) || !_deepEquals(a[key], b[key])) return false;
    }
    return true;
  }
  return false;
}

@Riverpod(keepAlive: true)
class Library extends _$Library {
  bool _running = false;
  _PendingRefresh _pendingRefresh = _PendingRefresh.none;
  int _revision = 0;

  void _recordPending(_PendingRefresh mode) {
    if (mode.index > _pendingRefresh.index) _pendingRefresh = mode;
  }

  @override
  Future<Catalog> build() async {
    _running = false;
    _pendingRefresh = _PendingRefresh.none;
    final server = ref.watch(connectionProvider);
    final database = ref.watch(libraryDatabaseProvider);
    final novels = await server.track(() => _read(server, database));
    if (server.online) _recordPending(_PendingRefresh.online);
    if (_pendingRefresh != _PendingRefresh.none) {
      Timer.run(() {
        if (!ref.mounted || _pendingRefresh == _PendingRefresh.none) return;
        final next = _pendingRefresh;
        _pendingRefresh = _PendingRefresh.none;
        unawaited(
          refresh(
            local: next == _PendingRefresh.local,
            metadataRefresh: next == _PendingRefresh.metadata,
          ),
        );
      });
    }
    return (novels: novels, refreshing: false, stale: !server.online);
  }

  Future<List<Novel>> _read(
    LibraryConnection server,
    LibraryDatabase database, {
    List<Novel> existing = const [],
  }) async {
    final byId = {for (final n in existing) n.id: n};
    final titles = await database.all();
    final result = <Novel>[];
    for (final t in titles) {
      if (server.closed) break;
      final installed =
          isDesktop && await server.installer.executable(t.entry) != null;
      final decoded = Novel.decode(t.metadata);
      final prior = byId[t.entry];
      if (prior != null &&
          prior.title == t.name &&
          prior.folder == t.folder &&
          prior.installed == installed &&
          _deepEquals(prior.metadata, decoded)) {
        result.add(prior);
        continue;
      }
      final sameCover =
          prior != null &&
          _deepEquals(
            prior.metadata['reviewedCover'],
            decoded['reviewedCover'],
          ) &&
          _deepEquals(prior.metadata['image'], decoded['image']) &&
          _deepEquals(prior.metadata['storeCover'], decoded['storeCover']);
      result.add(
        Novel(
          t.entry,
          t.name,
          t.folder,
          installed,
          decoded,
          cachedCover: sameCover ? prior.cachedCover : null,
        ),
      );
    }
    return result;
  }

  Future<void> refresh({
    bool local = false,
    bool metadataRefresh = false,
  }) async {
    final server = ref.read(connectionProvider);
    if (server.closed) return;
    final requested = metadataRefresh
        ? _PendingRefresh.metadata
        : local
        ? _PendingRefresh.local
        : _PendingRefresh.online;
    final previous = state.asData?.value;
    if (previous == null || _running) {
      _recordPending(requested);
      return;
    }
    final database = ref.read(libraryDatabaseProvider);
    _running = true;
    final missing = <int>{};
    state = AsyncData((
      novels: previous.novels,
      refreshing: true,
      stale: previous.stale,
    ));
    try {
      await server.track(() async {
        var stale = previous.stale;
        if (!local && server.online) {
          // Invalidate work started for the old match before taking a cache
          // snapshot. A late response must not overwrite a new catalog.
          _revision++;
          final cached = {for (final t in await database.all()) t.entry: t};
          final titles = <Title>[];
          while (!server.closed) {
            final page = await server.client.library.list(
              offset: titles.length,
            );
            for (final item in page) {
              final id = item.id!;
              final old = cached[id];
              final cachedDetails = Novel.decode(old?.metadata);
              final metadata =
                  old?.folder == item.folder &&
                      cachedDetails['id'] == item.vndbId
                  ? old?.metadata
                  : null;
              // A reviewed or store cover can exist without a VNDB match. It
              // also accompanies the ID-only fallback when the provider is busy.
              final partial =
                  item.vndbId != null &&
                  !cachedDetails.keys.any(
                    (k) =>
                        k != 'id' && k != 'reviewedCover' && k != 'storeCover',
                  );
              if (metadataRefresh ||
                  metadata == null ||
                  partial ||
                  cachedDetails.isEmpty) {
                missing.add(id);
              }
              titles.add(
                Title(
                  entry: id,
                  name: item.title,
                  folder: item.folder,
                  metadata:
                      metadata ??
                      (item.vndbId == null
                          ? null
                          : jsonEncode({'id': item.vndbId})),
                ),
              );
            }
            if (page.length < 100) break;
            if (titles.length > 1000000) throw StateError('Library page limit');
          }
          if (server.closed) return;
          _revision++;
          await database.replaceTitles(titles);
          stale = false;
        }
        final novels = await _read(server, database, existing: previous.novels);
        if (!local && ref.mounted && server.online) {
          unawaited(
            _hydrate(novels.where((n) => missing.contains(n.id)), _revision),
          );
        }
        if (ref.mounted) {
          state = AsyncData((novels: novels, refreshing: false, stale: stale));
        }
      });
    } on Object {
      if (ref.mounted) {
        state = AsyncData((
          novels: previous.novels,
          refreshing: false,
          stale: true,
        ));
      }
    } finally {
      _running = false;
      if (_pendingRefresh != _PendingRefresh.none &&
          ref.mounted &&
          !server.closed) {
        final next = _pendingRefresh;
        _pendingRefresh = _PendingRefresh.none;
        await refresh(
          local: next == _PendingRefresh.local,
          metadataRefresh: next == _PendingRefresh.metadata,
        );
      }
    }
  }

  Future<void> _hydrate(Iterable<Novel> missing, int revision) async {
    var failures = 0;
    for (final novel in missing) {
      if (!ref.mounted ||
          revision != _revision ||
          !ref.read(connectionProvider).online) {
        return;
      }
      try {
        await details(novel);
        failures = 0;
      } on Object {
        // Skip a single bad record, but stop sending requests during an
        // outage. Missing entries are retried by the next catalog refresh.
        if (++failures >= 3) return;
      }
    }
  }

  Future<Fields> details(Novel novel) async {
    final server = ref.read(connectionProvider);
    final database = ref.read(libraryDatabaseProvider);
    final revision = _revision;
    if (!server.online) return novel.metadata;
    return server.track(() async {
      final json = await server.client.library.details(novel.id);
      final details = Novel.decode(json);
      if (server.closed || !ref.mounted || revision != _revision) {
        return details;
      }
      final listed = state.asData?.value.novels
          .where((entry) => entry.id == novel.id)
          .firstOrNull;
      if (listed?.folder == novel.folder &&
          listed?.metadata['id'] == novel.metadata['id'] &&
          details['id'] == novel.metadata['id']) {
        if (_deepEquals(listed!.metadata, details)) {
          return listed.metadata;
        }
        await database.updateMetadata(novel.id, json);
        if (!ref.mounted || revision != _revision) return details;
        final catalog = state.asData?.value;
        if (catalog != null && ref.mounted) {
          final sameCover =
              _deepEquals(
                listed.metadata['reviewedCover'],
                details['reviewedCover'],
              ) &&
              _deepEquals(listed.metadata['image'], details['image']) &&
              _deepEquals(
                listed.metadata['storeCover'],
                details['storeCover'],
              );
          final titles = [
            for (final n in catalog.novels)
              if (n.id == novel.id)
                Novel(
                  n.id,
                  n.title,
                  n.folder,
                  n.installed,
                  details,
                  cachedCover: sameCover ? n.cachedCover : null,
                )
              else
                n,
          ];
          state = AsyncData((
            novels: titles,
            refreshing: catalog.refreshing,
            stale: catalog.stale,
          ));
        }
      }
      return details;
    });
  }
}

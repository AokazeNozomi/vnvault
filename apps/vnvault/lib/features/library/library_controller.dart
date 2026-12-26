import 'dart:async';
import 'dart:convert';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../connections/connection_controller.dart';
import '../launcher/runtime.dart';
import 'library_model.dart';
import 'library_repository.dart';

part 'library_controller.g.dart';

typedef Catalog = ({List<Novel> novels, bool refreshing, bool stale});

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
  bool _reloadLocal = false;
  int _revision = 0;
  @override
  Future<Catalog> build() async {
    final server = ref.watch(connectionProvider);
    final database = ref.watch(libraryDatabaseProvider);
    final novels = await server.track(() => _read(server, database));
    if (server.online) {
      Timer.run(() {
        if (ref.mounted) unawaited(refresh());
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
          GameRuntime.supported &&
          await server.installer.executable(t.entry) != null;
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
          );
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
    final database = ref.read(libraryDatabaseProvider);
    final previous = state.asData?.value;
    if (previous == null || server.closed) return;
    if (_running) {
      _reloadLocal |= local;
      return;
    }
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
              // A reviewed cover can exist without a VNDB match. It also
              // accompanies the ID-only fallback when the provider is busy.
              final partial =
                  item.vndbId != null &&
                  !cachedDetails.keys.any(
                    (k) => k != 'id' && k != 'reviewedCover',
                  );
              if (metadataRefresh || metadata == null || partial) {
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
      if (_reloadLocal && ref.mounted && !server.closed) {
        _reloadLocal = false;
        await refresh(local: true);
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
          final sameCover = _deepEquals(
            listed.metadata['reviewedCover'],
            details['reviewedCover'],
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

import 'dart:async';
import 'dart:convert';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../connections/connection_controller.dart';
import '../launcher/runtime.dart';
import 'library_model.dart';
import 'library_repository.dart';

part 'library_controller.g.dart';

typedef Catalog = ({List<Novel> novels, bool refreshing, bool stale});

@Riverpod(keepAlive: true)
class Library extends _$Library {
  bool _running = false;
  bool _reloadLocal = false;
  int _revision = 0;
  @override
  Future<Catalog> build() async {
    final server = ref.watch(connectionProvider);
    final novels = await server.track(() => _read(server));
    if (server.online) {
      Timer.run(() {
        if (ref.mounted) unawaited(refresh());
      });
    }
    return (novels: novels, refreshing: false, stale: !server.online);
  }

  Future<List<Novel>> _read(LibraryConnection server) async {
    final titles = await server.database.all();
    final result = <Novel>[];
    for (final t in titles) {
      if (server.closed) break;
      final installed =
          GameRuntime.supported &&
          await server.installer.executable(t.entry) != null;
      result.add(
        Novel(t.entry, t.name, t.folder, installed, Novel.decode(t.metadata)),
      );
    }
    return result;
  }

  Future<void> refresh({bool local = false}) async {
    final server = ref.read(connectionProvider);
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
          final cached = {
            for (final t in await server.database.all()) t.entry: t,
          };
          final titles = <Title>[];
          while (!server.closed) {
            final page = await server.client.library.list(
              offset: titles.length,
            );
            for (final item in page) {
              final id = item.id!;
              final old = cached[id];
              final metadata =
                  old?.folder == item.folder &&
                      Novel.decode(old?.metadata)['id'] == item.vndbId
                  ? old?.metadata
                  : null;
              if (item.vndbId != null &&
                  (metadata == null || Novel.decode(metadata).length < 2)) {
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
          await server.database.replaceTitles(titles);
          stale = false;
        }
        final novels = await _read(server);
        if (!local && ref.mounted && server.online) {
          unawaited(
            _hydrate(novels.where((n) => missing.contains(n.id)), ++_revision),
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
    // A persisted null record is retried after the next catalog refresh.
    for (final novel in missing) {
      if (!ref.mounted ||
          revision != _revision ||
          !ref.read(connectionProvider).online) {
        return;
      }
      try {
        await details(novel);
      } on Object {
        break;
      }
    }
  }

  Future<Fields> details(Novel novel) async {
    final server = ref.read(connectionProvider);
    if (!server.online) return novel.metadata;
    return server.track(() async {
      final json = await server.client.library.details(novel.id);
      final details = Novel.decode(json);
      if (!server.closed && ref.mounted) {
        await server.database.updateMetadata(novel.id, json);
        if (!ref.mounted) return details;
        final catalog = state.asData?.value;
        if (catalog != null && ref.mounted) {
          final titles = [
            for (final n in catalog.novels)
              if (n.id == novel.id)
                Novel(n.id, n.title, n.folder, n.installed, details)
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

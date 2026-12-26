import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:vnvault_client/installer.dart' show SaveRecoveryRequired;

import '../connections/connection_controller.dart';
import '../launcher/launcher_controller.dart';
import '../library/library_controller.dart';
import '../library/library_repository.dart';
import 'work_repository.dart';

part 'work_controller.g.dart';

typedef Transfers = ({
  List<Download> queue,
  int? active,
  double? progress,
  bool failed,
});

@Riverpod(keepAlive: true)
class TransfersController extends _$TransfersController {
  final _cancelled = <int>{};
  bool _running = false;
  bool _rescan = false;

  @override
  Transfers build() {
    ref.watch(connectionProvider);
    final jobs = ref.watch(workDatabaseProvider);
    final subscription = jobs.watchAll().listen(
      _onQueueChanged,
      onError: (Object _) {
        // Avoid leaking unhandled stream errors during database teardown.
      },
    );
    ref.onDispose(() => unawaited(subscription.cancel()));
    Timer.run(() {
      if (ref.mounted) unawaited(reconcile());
    });
    return (queue: const [], active: null, progress: null, failed: false);
  }

  void _onQueueChanged(List<Download> queue) {
    if (!ref.mounted) return;
    final active =
        state.active != null && queue.any((d) => d.entry == state.active)
        ? state.active
        : null;
    state = (
      queue: queue,
      active: active,
      progress: active == null ? null : state.progress,
      failed: queue.any((d) => d.paused),
    );
  }

  Future<void> enqueue({
    required int entry,
    required String title,
    String patch = '',
  }) async {
    final connection = ref.read(connectionProvider);
    final jobs = ref.read(workDatabaseProvider);
    if (connection.busy(entry)) throw StateError('Game is running');
    _cancelled.remove(entry);
    await connection.track(
      () => jobs.enqueue(
        Download(
          entry: entry,
          title: title,
          patch: patch,
          paused: false,
          saveRecovery: false,
        ),
      ),
    );
    if (ref.mounted) unawaited(reconcile());
  }

  Future<void> cancel(int id) async {
    final server = ref.read(connectionProvider);
    final jobs = ref.read(workDatabaseProvider);
    _cancelled.add(id);
    await server.track(() => jobs.remove(id));
    if (ref.mounted) {
      final remaining = state.queue.where((item) => item.entry != id).toList();
      final active = state.active == id ? null : state.active;
      state = (
        queue: remaining,
        active: active,
        progress: active == null ? null : state.progress,
        failed: remaining.any((item) => item.paused),
      );
      unawaited(reconcile());
    }
  }

  Future<void> reconcile() async {
    if (_running) {
      _rescan = true;
      return;
    }
    final server = ref.read(connectionProvider);
    final jobs = ref.read(workDatabaseProvider);
    final database = ref.read(libraryDatabaseProvider);
    if (server.closed) return;
    _running = true;
    try {
      await server.track(() async {
        while (!server.closed && ref.mounted) {
          _rescan = false;
          final queue = await jobs.all();
          if (server.closed || !ref.mounted) return;
          final task = server.online
              ? queue
                    .where((d) => !d.paused && !_cancelled.contains(d.entry))
                    .firstOrNull
              : null;
          state = (
            queue: queue,
            active: task?.entry,
            progress: null,
            failed: queue.any((d) => d.paused),
          );
          if (task == null) break;
          final id = task.entry;
          bool cancelled() =>
              server.closed || !ref.mounted || _cancelled.contains(id);
          try {
            await server.exclusive(id, () async {
              final manifest = await server.controlClient.build.manifest(
                id,
                task.patch,
              );
              if (cancelled()) return;
              await server.installer.install(
                manifest,
                expectedId: id,
                expectedPatch: task.patch,
                extraSaveFiles: (release, executable) =>
                    Launcher.extraSaveFiles(
                      server,
                      database,
                      id,
                      release,
                      executable,
                    ),
                cancelled: cancelled,
                onProgress: (done, total) {
                  if (!cancelled()) {
                    state = (
                      queue: state.queue,
                      active: id,
                      progress: total > 0 ? (done / total).clamp(0, 1) : null,
                      failed: state.failed,
                    );
                  }
                },
              );
            });
            if (!cancelled()) {
              await jobs.remove(id);
              await ref.read(libraryProvider.notifier).refresh(local: true);
            }
          } on Object catch (error) {
            if (!cancelled()) {
              await jobs.enqueue(
                task.copyWith(
                  paused: true,
                  saveRecovery: error is SaveRecoveryRequired,
                ),
              );
            }
          }
        }
      });
    } on Object {
      // Closing the connection or database while reconciling must not leak an
      // unhandled async error from unawaited(reconcile()).
    } finally {
      _running = false;
      if (_rescan && ref.mounted && !server.closed) unawaited(reconcile());
    }
  }
}

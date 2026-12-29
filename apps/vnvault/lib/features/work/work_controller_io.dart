import 'dart:async';
import 'dart:io';

import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:vnvault_client/installer.dart' show SaveRecoveryRequired;

import '../connections/connection_controller.dart';
import '../library/library_controller.dart';
import 'work_repository.dart';

part 'work_controller_io.g.dart';

typedef Transfers = ({
  List<Download> queue,
  int? active,
  double? progress,
  int? downloadedBytes,
  int? totalBytes,
});

typedef ExtraSaveFilesForEntry = Future<List<String>> Function(
  int id,
  Directory release,
  String executable,
);

@Riverpod(keepAlive: true)
ExtraSaveFilesForEntry extraSaveFiles(Ref ref) =>
    (id, release, executable) async => const [];

@Riverpod(keepAlive: true)
class TransfersController extends _$TransfersController {
  ({int id, Object token})? _activeRun;
  bool _running = false;
  bool _rescan = false;
  int _buildGeneration = 0;

  @override
  Transfers build() {
    _buildGeneration++;
    _activeRun = null;
    _running = false;
    _rescan = false;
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
    return (
      queue: const [],
      active: null,
      progress: null,
      downloadedBytes: null,
      totalBytes: null,
    );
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
      downloadedBytes: active == null ? null : state.downloadedBytes,
      totalBytes: active == null ? null : state.totalBytes,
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
    if (_activeRun?.id == id) _activeRun = null;
    await server.track(() => jobs.remove(id));
    if (ref.mounted) {
      final remaining = state.queue.where((item) => item.entry != id).toList();
      final active = state.active == id ? null : state.active;
      state = (
        queue: remaining,
        active: active,
        progress: active == null ? null : state.progress,
        downloadedBytes: active == null ? null : state.downloadedBytes,
        totalBytes: active == null ? null : state.totalBytes,
      );
      unawaited(reconcile());
    }
  }

  Future<void> reconcile() async {
    if (_running) {
      _rescan = true;
      return;
    }
    final generation = _buildGeneration;
    final server = ref.read(connectionProvider);
    final jobs = ref.read(workDatabaseProvider);
    final resolveExtraSaves = ref.read(extraSaveFilesProvider);
    if (server.closed) return;
    _running = true;
    try {
      await server.track(() async {
        while (!server.closed && ref.mounted && _buildGeneration == generation) {
          _rescan = false;
          final queue = await jobs.all();
          if (server.closed || !ref.mounted || _buildGeneration != generation) {
            return;
          }
          final task = server.online
              ? queue.where((d) => !d.paused).firstOrNull
              : null;
          if (task == null) {
            _activeRun = null;
            state = (
              queue: queue,
              active: null,
              progress: null,
              downloadedBytes: null,
              totalBytes: null,
            );
            break;
          }
          final id = task.entry;
          final token = Object();
          _activeRun = (id: id, token: token);
          state = (
            queue: queue,
            active: id,
            progress: null,
            downloadedBytes: null,
            totalBytes: null,
          );
          bool cancelled() =>
              server.closed ||
              !ref.mounted ||
              _buildGeneration != generation ||
              _activeRun?.token != token;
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
                    resolveExtraSaves(id, release, executable),
                cancelled: cancelled,
                onProgress: (done, total) {
                  if (!cancelled()) {
                    state = (
                      queue: state.queue,
                      active: id,
                      progress: total > 0 ? (done / total).clamp(0, 1) : null,
                      downloadedBytes: done >= 0 ? done : 0,
                      totalBytes: total > 0 ? total : null,
                    );
                  }
                },
              );
            });
            if (!cancelled()) {
              await jobs.remove(id);
              if (!cancelled()) {
                await ref.read(libraryProvider.notifier).refresh(local: true);
              }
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
          } finally {
            if (_buildGeneration == generation && _activeRun?.token == token) {
              _activeRun = null;
            }
          }
        }
      });
    } on Object {
      // Closing the connection or database while reconciling must not leak an
      // unhandled async error from unawaited(reconcile()).
    } finally {
      if (_buildGeneration == generation) {
        _activeRun = null;
        _running = false;
        if (ref.mounted &&
            (state.active != null ||
                state.progress != null ||
                state.downloadedBytes != null ||
                state.totalBytes != null)) {
          state = (
            queue: state.queue,
            active: null,
            progress: null,
            downloadedBytes: null,
            totalBytes: null,
          );
        }
        if (_rescan && ref.mounted && !server.closed) unawaited(reconcile());
      }
    }
  }
}

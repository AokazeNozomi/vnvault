import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart'
    show ProviderListenableSelect;
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/json.dart';
import '../../core/platform.dart';
import '../../core/session_providers.dart';
import '../connections/connection_controller.dart';
import '../library/library_controller.dart';
import '../work/work_controller.dart';
import 'downloads_model.dart';

part 'downloads_controller.g.dart';

final _prevActiveJobIds = Expando<Set<String>>('adminOverviewActiveJobs');

@riverpod
Future<AdminOverview> adminOverview(Ref ref) async {
  Timer? timer;
  ref.onDispose(() => timer?.cancel());
  final hasServer = ref.watch(hasServerConnectionProvider);
  final isAdmin = ref.watch(isAdminProvider);
  if (!hasServer || !isAdmin) return const AdminOverview();
  final connection = ref.watch(connectionProvider);
  if (!connection.online) return const AdminOverview();
  final raw = await connection.track(
    () => connection.client.admin.execute('overview', '{}'),
  );
  if (!ref.mounted) return const AdminOverview();
  final overview = AdminOverview.fromJson(decodeJsonObject(raw));
  final activeIds = {
    for (final job in overview.jobs)
      if (job.isActive) job.id,
  };
  final prevIds = _prevActiveJobIds[connection];
  _prevActiveJobIds[connection] = activeIds;
  if (prevIds != null && prevIds.isNotEmpty) {
    final completedOrGone = prevIds.any((id) {
      if (activeIds.contains(id)) return false;
      final job = overview.jobs.where((j) => j.id == id).firstOrNull;
      return job == null || job.state == 'complete';
    });
    if (completedOrGone && ref.mounted) {
      Timer.run(() {
        if (!ref.mounted) return;
        ref.invalidate(adminInboxProvider);
        if (ref.read(libraryProvider.exists)) {
          ref.invalidate(libraryProvider);
        }
      });
    }
  }
  if (ref.mounted) {
    timer = Timer(
      activeIds.isNotEmpty
          ? const Duration(seconds: 2)
          : const Duration(seconds: 15),
      () {
        if (ref.mounted) ref.invalidateSelf();
      },
    );
  }
  return overview;
}

@riverpod
Future<StoreInbox> adminInbox(Ref ref, int page) async {
  final hasServer = ref.watch(hasServerConnectionProvider);
  final isAdmin = ref.watch(isAdminProvider);
  if (!hasServer || !isAdmin) {
    return const StoreInbox(
      configured: false,
      items: [],
      count: '0',
      more: false,
    );
  }
  final connection = ref.watch(connectionProvider);
  if (!connection.online) {
    return const StoreInbox(
      configured: false,
      items: [],
      count: '0',
      more: false,
    );
  }
  final raw = await connection.track(
    () => connection.client.admin.execute(
      'inbox',
      jsonEncode({'page': page}),
    ),
  );
  return StoreInbox.fromJson(decodeJsonObject(raw));
}

@riverpod
DownloadCounts downloadCounts(Ref ref) {
  final hasServer = ref.watch(hasServerConnectionProvider);
  final isAdmin = ref.watch(isAdminProvider);
  final localCount = hasServer && isDesktop
      ? ref.watch(transfersControllerProvider.select((s) => s.queue.length))
      : 0;
  if (!hasServer || !isAdmin) {
    return DownloadCounts(localCount: localCount);
  }
  final connection = ref.watch(connectionProvider);
  if (!connection.online) {
    return DownloadCounts(localCount: localCount);
  }
  final overview = ref.watch(adminOverviewProvider).asData?.value;
  final inbox = ref.watch(adminInboxProvider(1)).asData?.value;
  final activeServerCount =
      overview?.jobs.where((job) => job.isActive).length ?? 0;
  final attentionCount = inbox != null && inbox.configured
      ? inbox.parsedCount
      : 0;
  return DownloadCounts(
    localCount: localCount,
    activeServerCount: activeServerCount,
    attentionCount: attentionCount,
  );
}

@Riverpod(keepAlive: true)
class DownloadsController extends _$DownloadsController {
  @override
  void build() {}

  void refreshAll() {
    if (!ref.mounted) return;
    ref.invalidate(adminOverviewProvider);
    ref.invalidate(adminInboxProvider);
  }

  Future<AdminActionResult> scanLibrary() async {
    final connection = ref.read(connectionProvider);
    final raw = await connection.track(
      () => connection.client.admin.execute('rescan', '{}'),
    );
    if (ref.mounted) {
      ref.invalidate(adminOverviewProvider);
      if (ref.read(libraryProvider.exists)) {
        ref.invalidate(libraryProvider);
      }
    }
    return AdminActionResult.fromJson(decodeJsonObject(raw));
  }

  Future<void> changeJob(String jobId, {required bool cancel}) async {
    final connection = ref.read(connectionProvider);
    try {
      await connection.track(
        () => connection.client.admin.execute(
          cancel ? 'cancelDownload' : 'retryDownload',
          jsonEncode({'id': jobId}),
        ),
      );
    } finally {
      if (ref.mounted) ref.invalidate(adminOverviewProvider);
    }
  }

  Future<bool> checkStaged(StagedFile file, {required bool remove}) async {
    final connection = ref.read(connectionProvider);
    final raw = await connection.track(
      () => connection.client.admin.execute(
        remove ? 'removeStaged' : 'verifyStaged',
        jsonEncode(file.identityPayload),
      ),
    );
    final ok = AdminActionResult.fromJson(decodeJsonObject(raw)).ok;
    if (remove && ok && ref.mounted) {
      ref.invalidate(adminInboxProvider);
      ref.invalidate(adminOverviewProvider);
    }
    return ok;
  }

  Future<void> promoteStaged(PromotionRequest request) async {
    final connection = ref.read(connectionProvider);
    try {
      await connection.track(
        () => connection.client.admin.execute(
          'promoteStaged',
          jsonEncode(request.toPayload()),
        ),
      );
    } finally {
      if (ref.mounted) {
        ref.invalidate(adminInboxProvider);
        ref.invalidate(adminOverviewProvider);
        if (!request.patch && ref.read(libraryProvider.exists)) {
          ref.invalidate(libraryProvider);
        }
      }
    }
  }

  Future<AdminActionResult> sessionAction(
    String operation,
    ActiveSession session,
  ) async {
    final connection = ref.read(connectionProvider);
    try {
      final raw = await connection.track(
        () => connection.client.admin.execute(
          operation,
          jsonEncode({'id': session.id, 'generation': session.generation}),
        ),
      );
      return AdminActionResult.fromJson(decodeJsonObject(raw));
    } finally {
      if (ref.mounted) ref.invalidate(adminOverviewProvider);
    }
  }

  Future<AdminActionResult> importPlayniteMatches(
    List<Map<String, String>> matches,
  ) async {
    final connection = ref.read(connectionProvider);
    final raw = await connection.track(
      () => connection.client.admin.execute(
        'import',
        jsonEncode({'matches': matches}),
      ),
    );
    if (ref.mounted && ref.read(libraryProvider.exists)) {
      ref.invalidate(libraryProvider);
    }
    return AdminActionResult.fromJson(decodeJsonObject(raw));
  }
}

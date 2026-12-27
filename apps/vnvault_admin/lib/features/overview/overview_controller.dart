import 'dart:async';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/operations.dart';
import '../auth/auth_controller.dart';
import 'overview_model.dart';

part 'overview_controller.g.dart';

@riverpod
Future<AdminOverview> overview(Ref ref) async {
  Timer? timer;
  ref.onDispose(() => timer?.cancel());
  final payload = await ref
      .watch(adminClientProvider)
      .execute(Operation.overview);
  if (ref.mounted) {
    timer = Timer(const Duration(seconds: 15), () {
      if (ref.mounted) ref.invalidateSelf();
    });
  }
  return AdminOverview.fromJson(payload);
}

@Riverpod(keepAlive: true)
class OverviewController extends _$OverviewController {
  @override
  void build() {}

  Future<ActionResult> sessionAction(
    Operation operation,
    ActiveSession session,
  ) async {
    try {
      final result = await ref.read(adminClientProvider).execute(operation, {
        'id': session.id,
        'generation': session.generation,
      });
      return ActionResult.fromJson(result);
    } finally {
      if (ref.mounted) ref.invalidate(overviewProvider);
    }
  }

  Future<void> changeJob(String jobId, {required bool cancel}) async {
    try {
      await ref.read(adminClientProvider).execute(
        cancel ? Operation.cancelDownload : Operation.retryDownload,
        {'id': jobId},
      );
    } finally {
      if (ref.mounted) ref.invalidate(overviewProvider);
    }
  }
}

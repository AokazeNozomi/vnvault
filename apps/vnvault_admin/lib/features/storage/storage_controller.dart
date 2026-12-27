import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/operations.dart';
import '../auth/auth_controller.dart';
import '../library/library_controller.dart';
import '../overview/overview_controller.dart';
import 'storage_model.dart';

part 'storage_controller.g.dart';

@riverpod
Future<StoreInbox> inbox(Ref ref, int page) async {
  final payload = await ref.watch(adminClientProvider).execute(
    Operation.inbox,
    {'page': page},
  );
  return StoreInbox.fromJson(payload);
}

@Riverpod(keepAlive: true)
class StorageController extends _$StorageController {
  @override
  void build() {}

  Future<bool> checkStaged(StagedFile file, {required bool remove}) async {
    final result = await ref
        .read(adminClientProvider)
        .execute(
          remove ? Operation.removeStaged : Operation.verifyStaged,
          file.identityPayload,
        );
    final ok = ActionResult.fromJson(result).ok;
    if (remove && ok && ref.mounted) {
      ref.invalidate(inboxProvider);
      ref.invalidate(overviewProvider);
    }
    return ok;
  }

  Future<void> promoteStaged(PromotionRequest request) async {
    try {
      await ref
          .read(adminClientProvider)
          .execute(Operation.promoteStaged, request.toPayload());
    } finally {
      if (ref.mounted) {
        ref.invalidate(inboxProvider);
        ref.invalidate(overviewProvider);
        if (!request.patch) ref.invalidate(gamesProvider);
      }
    }
  }
}

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/admin_models.dart';
import '../auth/auth_controller.dart';
import '../overview/overview_controller.dart';
import '../storage/storage_controller.dart';

part 'stores_controller.g.dart';

@riverpod
Future<StoreCatalog> store(Ref ref, String id, int page) =>
    ref.watch(adminClientProvider).catalog(id, page);

@Riverpod(keepAlive: true)
class StoresController extends _$StoresController {
  @override
  void build() {}

  Future<void> syncCatalog(String id) async {
    await ref.read(adminClientProvider).catalog(id, 1, sync: true);
    if (ref.mounted) ref.invalidate(storeProvider);
  }

  Future<StoreUploads> listUploads(String id, String productId) =>
      ref.read(adminClientProvider).uploads(id, productId);

  Future<ActionResult> download({
    required String storeId,
    required String productId,
    required String snapshot,
    bool invalidateCaches = true,
  }) async {
    final result = await ref.read(adminClientProvider).execute(
      Operation.download,
      {'id': storeId, 'productId': productId, 'snapshot': snapshot},
    );
    if (invalidateCaches && ref.mounted) {
      ref.invalidate(inboxProvider);
      ref.invalidate(overviewProvider);
    }
    return ActionResult.fromJson(result);
  }

  void finishMirrorBatch({required bool stagedAny}) {
    if (!ref.mounted) return;
    ref.invalidate(overviewProvider);
    if (stagedAny) ref.invalidate(inboxProvider);
  }

  Future<ActionResult> queueDownloads({
    required String storeId,
    required String snapshot,
    required List<String> productIds,
  }) async {
    try {
      final result = await ref.read(adminClientProvider).execute(
        Operation.queueDownloads,
        {'id': storeId, 'snapshot': snapshot, 'productIds': productIds},
      );
      return ActionResult.fromJson(result);
    } finally {
      if (ref.mounted) ref.invalidate(overviewProvider);
    }
  }
}

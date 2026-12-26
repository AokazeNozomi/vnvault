import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:vnvault_client/validation.dart';

import '../../core/admin_models.dart';
import '../auth/auth_controller.dart';
import '../overview/overview_controller.dart';
import '../storage/storage_controller.dart';

part 'stores_controller.g.dart';

@riverpod
Future<StoreCatalog> store(Ref ref, String id, String account, int page) =>
    ref.watch(adminClientProvider).catalog(id, page, account: account);

@Riverpod(keepAlive: true)
class StoresController extends _$StoresController {
  @override
  void build() {}

  Future<void> syncCatalog(
    String id, {
    String account = defaultStoreAccountId,
  }) async {
    await ref
        .read(adminClientProvider)
        .catalog(id, 1, sync: true, account: account);
    if (ref.mounted) ref.invalidate(storeProvider);
  }

  Future<StoreUploads> listUploads(
    String id,
    String productId, {
    String account = defaultStoreAccountId,
  }) => ref.read(adminClientProvider).uploads(id, productId, account: account);

  Future<ActionResult> download({
    required String storeId,
    required String productId,
    required String snapshot,
    String account = defaultStoreAccountId,
    bool invalidateCaches = true,
  }) async {
    final result = await ref.read(adminClientProvider).execute(
      Operation.download,
      {
        'id': storeId,
        'productId': productId,
        'snapshot': snapshot,
        if (account != defaultStoreAccountId) 'account': account,
      },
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
    String account = defaultStoreAccountId,
  }) async {
    try {
      final result = await ref.read(adminClientProvider).execute(
        Operation.queueDownloads,
        {
          'id': storeId,
          'snapshot': snapshot,
          'productIds': productIds,
          if (account != defaultStoreAccountId) 'account': account,
        },
      );
      return ActionResult.fromJson(result);
    } finally {
      if (ref.mounted) ref.invalidate(overviewProvider);
    }
  }
}

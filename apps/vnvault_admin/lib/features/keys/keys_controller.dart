import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/admin_models.dart';
import '../auth/auth_controller.dart';

part 'keys_controller.g.dart';

@riverpod
Future<ApiKeyList> keys(Ref ref) => ref.watch(adminClientProvider).keys();

@Riverpod(keepAlive: true)
class KeysController extends _$KeysController {
  @override
  void build() {}

  Future<CreatedApiKey> createKey(String name, Set<Permission> scopes) async {
    final created = await ref.read(adminClientProvider).createKey(name, scopes);
    if (ref.mounted) ref.invalidate(keysProvider);
    return created;
  }

  Future<void> revoke(String id) async {
    await ref.read(adminClientProvider).revoke(id);
    if (ref.mounted) ref.invalidate(keysProvider);
  }
}

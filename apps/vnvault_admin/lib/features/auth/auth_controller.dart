import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/admin_client.dart';
import '../../core/admin_models.dart';

part 'auth_controller.g.dart';

@Riverpod(keepAlive: true)
Admin adminClient(Ref ref) {
  final api = Admin(
    Uri.base,
    onExpired: () {
      if (ref.mounted) ref.invalidate(identityProvider);
    },
  );
  ref.onDispose(api.close);
  return api;
}

@riverpod
Future<AuthStatus> identity(Ref ref) => ref.watch(adminClientProvider).status();

@Riverpod(keepAlive: true)
class AuthController extends _$AuthController {
  @override
  void build() {}

  Uri get origin => ref.read(adminClientProvider).origin;

  Future<void> login({
    required bool setup,
    required String username,
    required String password,
  }) async {
    await ref.read(adminClientProvider).login(setup, username, password);
    if (ref.mounted) ref.invalidate(identityProvider);
  }

  Future<Uri?> logout() async {
    final result = await ref.read(adminClientProvider).logout();
    if (!ref.mounted) return null;
    ref.invalidate(adminClientProvider);
    final next = Uri.tryParse(result.redirect ?? '');
    if (next != null &&
        next.scheme == 'https' &&
        next.userInfo.isEmpty &&
        next.host.isNotEmpty) {
      return next;
    }
    return null;
  }
}

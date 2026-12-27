import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:vnvault_client/validation.dart';

import '../../core/admin_models.dart';
import '../auth/auth_controller.dart';
import '../stores/stores_controller.dart';

part 'extensions_controller.g.dart';

@riverpod
Future<ExtensionCatalog> extensions(Ref ref) =>
    ref.watch(adminClientProvider).extensions();

@riverpod
Future<RepositoryCatalog> repository(Ref ref, String url) =>
    ref.watch(adminClientProvider).repository(url);

@Riverpod(keepAlive: true)
class ExtensionsController extends _$ExtensionsController {
  @override
  void build() {}

  Future<void> configure(InstalledExtension item, String action) async {
    try {
      await ref.read(adminClientProvider).execute(Operation.configureApproved, {
        'id': item.id,
        'action': action,
        'expectedApproval': item.approval,
        'expectedRevision': item.revision,
      });
    } finally {
      if (ref.mounted) {
        ref.invalidate(extensionsProvider);
        ref.invalidate(storeProvider);
      }
    }
  }

  Future<void> install({
    required String url,
    required RepositoryExtension item,
    required InstalledExtension? existing,
  }) async {
    try {
      await ref.read(adminClientProvider).execute(Operation.installApproved, {
        'url': url,
        'id': item.id,
        'expectedDigest': item.sha256,
        'expectedApproval': item.approval,
        'expectedRevision': existing?.revision,
      });
    } finally {
      if (ref.mounted) {
        ref.invalidate(repositoryProvider(url));
        ref.invalidate(extensionsProvider);
      }
    }
  }

  Future<StoreOAuthStart> startStoreOAuth(String id) async {
    final result = await ref
        .read(adminClientProvider)
        .execute(Operation.startStoreOAuth, {'id': id});
    return StoreOAuthStart.fromJson(result);
  }

  Future<void> setCredential(
    InstalledExtension item,
    String credential, {
    String account = defaultStoreAccountId,
    String? label,
  }) async {
    try {
      await ref.read(adminClientProvider).execute(
        Operation.credentialApproved,
        {
          'id': item.id,
          'credential': credential,
          'expectedApproval': item.approval,
          'expectedRevision': item.revision,
          if (account != defaultStoreAccountId) 'account': account,
          if (label != null && label.isNotEmpty) 'label': label,
        },
      );
    } finally {
      if (ref.mounted) {
        ref.invalidate(extensionsProvider);
        ref.invalidate(storeProvider);
      }
    }
  }
}

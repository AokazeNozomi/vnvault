/// Unified declarative entry point for adding or updating store credentials.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';

import '../extensions/extensions_controller.dart';
import '../extensions/extensions_model.dart';
import 'steam_credential_dialog.dart';
import 'store_auth_dialog.dart';
import 'store_two_factor_dialog.dart';
import 'stores_model.dart';

typedef StoreCredentialResult = ({
  String credential,
  String accountId,
  String? label,
});

sealed class StoreCredentialTarget {
  const StoreCredentialTarget({
    required this.store,
    required this.title,
    required this.description,
    required this.existingAccountIds,
  });

  final InstalledExtension store;
  final String title;
  final String description;
  final Iterable<String> existingAccountIds;
}

final class AddStoreAccountTarget extends StoreCredentialTarget {
  const AddStoreAccountTarget({
    required super.store,
    required super.title,
    required super.description,
    required super.existingAccountIds,
  });
}

final class EditStoreAccountTarget extends StoreCredentialTarget {
  const EditStoreAccountTarget({
    required super.store,
    required super.title,
    required super.description,
    required this.accountId,
    this.existingAccount,
    super.existingAccountIds = const [],
  });

  final String accountId;
  final StoreAccountEntry? existingAccount;
}

enum StoreAuthTab { oauth, login, apiKey, export, rawToken }

class StoreAuthSpec {
  const StoreAuthSpec({required this.tabs});

  final List<StoreAuthTab> tabs;

  static StoreAuthSpec forExtension(InstalledExtension extension) {
    if (extension.isJsonPurchaseExport) {
      return const StoreAuthSpec(tabs: [StoreAuthTab.export]);
    }
    final declared = extension.authMode;
    final mode = (declared != null && declared.isNotEmpty)
        ? declared
        : (!extension.isBundled
              ? 'rawToken'
              : switch (extension.id) {
                  'store-gog' => 'oauthCode',
                  'store-jast' || 'store-dlsite' => 'emailPassword',
                  'store-itch' => 'apiKeyOrOAuth',
                  _ => 'rawToken',
                });
    return switch (mode) {
      'oauthCode' => const StoreAuthSpec(
        tabs: [StoreAuthTab.oauth, StoreAuthTab.export],
      ),
      'emailPassword' => const StoreAuthSpec(
        tabs: [StoreAuthTab.login, StoreAuthTab.export],
      ),
      'apiKeyOrOAuth' => StoreAuthSpec(
        tabs: [
          StoreAuthTab.apiKey,
          if (extension.oauthAvailable == true) StoreAuthTab.oauth,
        ],
      ),
      _ => const StoreAuthSpec(tabs: [StoreAuthTab.rawToken]),
    };
  }
}

/// Opens the appropriate credential dialog for [target], ensuring Add Account
/// and Replace/Import flows always share the same [StoreAuthSpec].
Future<StoreCredentialResult?> showStoreCredentialDialog(
  BuildContext context,
  StoreCredentialTarget target,
) {
  final store = target.store;
  final (existingAccount, accountId, showAccountFields) = switch (target) {
    AddStoreAccountTarget() => (null, defaultStoreAccountId, true),
    EditStoreAccountTarget(:final existingAccount, :final accountId) => (
      existingAccount,
      accountId,
      false,
    ),
  };
  if (store.isBundled && store.id == 'store-steam') {
    return showSteamCredentialDialog(
      context,
      title: target.title,
      description: target.description,
      existingAccount: existingAccount,
      accountId: accountId,
      showAccountFields: showAccountFields,
      existingAccountIds: target.existingAccountIds,
    );
  }
  return showStoreAuthDialog(
    context,
    extension: store,
    spec: StoreAuthSpec.forExtension(store),
    title: target.title,
    description: target.description,
    existingAccount: existingAccount,
    accountId: accountId,
    showAccountFields: showAccountFields,
    existingAccountIds: target.existingAccountIds,
  );
}

/// Shared credential dialog + optional two-factor challenge flow for both
/// Add Account and Connect/Replace Credential actions.
Future<Future<void> Function()?> prepareStoreCredentialAction(
  BuildContext context,
  WidgetRef ref,
  StoreCredentialTarget target, {
  ValueChanged<String>? onSaved,
}) async {
  final firstResult = await showStoreCredentialDialog(context, target);
  if (firstResult == null) return null;
  return () async {
    final extensions = ref.read(extensionsControllerProvider.notifier);
    final saved = await extensions.setCredential(
      target.store,
      firstResult.credential,
      account: firstResult.accountId,
      label: firstResult.label,
    );
    switch (saved) {
      case StoreCredentialSaved():
        if (context.mounted) onSaved?.call(firstResult.accountId);
      case StoreTwoFactorRequired():
        if (!context.mounted) return;
        // Let the triggering button clear its spinner while the modal 2FA
        // dialog manages its own submission state.
        unawaited(
          _verifyStoreTwoFactor(
            context,
            extensions: extensions,
            target: target,
            firstResult: firstResult,
            challenge: saved,
            onSaved: onSaved,
          ),
        );
    }
  };
}

Future<void> _verifyStoreTwoFactor(
  BuildContext context, {
  required ExtensionsController extensions,
  required StoreCredentialTarget target,
  required StoreCredentialResult firstResult,
  required StoreTwoFactorRequired challenge,
  ValueChanged<String>? onSaved,
}) async {
  final verified = await showStoreTwoFactorDialog(
    context,
    store: target.store,
    challenge: challenge,
    onVerify: (state, code) => extensions.setCredential(
      target.store,
      jsonEncode({
        'auth': 'jast_two_factor',
        'state': state,
        'code': code,
      }),
      account: firstResult.accountId,
      label: firstResult.label,
    ),
    onPoll: (state) => extensions.setCredential(
      target.store,
      jsonEncode({
        'auth': 'jast_magic_link_poll',
        'state': state,
      }),
      account: firstResult.accountId,
      label: firstResult.label,
    ),
  );
  if (verified && context.mounted) onSaved?.call(firstResult.accountId);
}

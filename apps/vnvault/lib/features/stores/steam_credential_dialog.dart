import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';

import '../../i18n/strings.g.dart';
import '../extensions/credential_guide.dart';
import '../extensions/credential_text.dart';
import '../extensions/extensions_model.dart';
import 'store_account_fields.dart';
import 'store_credential_dialog.dart';

/// Structured credential form for the bundled `store-steam` extension.
/// Emits `<SteamID64>:<WebApiKey>` when no username, non-default OS, or private
/// App IDs are entered, JSON `{steamId, apiKey, ...}` when extra fields are
/// set, or `{"keepCredentials": true, ...}` when editing an existing valid
/// account with both credential fields left blank.
Future<StoreCredentialResult?> showSteamCredentialDialog(
  BuildContext context, {
  required String title,
  required String description,
  StoreAccountEntry? existingAccount,
  String accountId = defaultStoreAccountId,
  bool showAccountFields = false,
  Iterable<String> existingAccountIds = const [],
}) => showDialog<StoreCredentialResult>(
  context: context,
  builder: (_) => _SteamCredentialDialog(
    title: title,
    description: description,
    existingAccount: existingAccount,
    accountId: accountId,
    showAccountFields: showAccountFields,
    existingAccountIds: existingAccountIds.toSet(),
  ),
);

List<String>? _parsePrivateAppIds(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return const [];
  final tokens = trimmed
      .split(RegExp(r'[\s,;]+'))
      .where((token) => token.isNotEmpty)
      .toList();
  if (tokens.length > maxSteamPrivateAppIds) return null;
  final seen = <String>{};
  for (final token in tokens) {
    if (!steamAppIdPattern.hasMatch(token) || !seen.add(token)) {
      return null;
    }
  }
  return tokens;
}

class _SteamCredentialDialog extends StatefulWidget {
  const _SteamCredentialDialog({
    required this.title,
    required this.description,
    required this.existingAccount,
    required this.accountId,
    required this.showAccountFields,
    required this.existingAccountIds,
  });

  final String title;
  final String description;
  final StoreAccountEntry? existingAccount;
  final String accountId;
  final bool showAccountFields;
  final Set<String> existingAccountIds;

  @override
  State<_SteamCredentialDialog> createState() => _SteamCredentialDialogState();
}

class _SteamCredentialDialogState extends State<_SteamCredentialDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _accountIdController;
  late final TextEditingController _steamIdController;
  late final TextEditingController _apiKeyController;
  late final TextEditingController _usernameController;
  late final TextEditingController _privateAppIdsController;
  String _accountLabel = '';
  late String _operatingSystem;

  bool get _canKeepCredentials =>
      !widget.showAccountFields &&
      widget.existingAccount != null &&
      widget.existingAccount!.configured &&
      !widget.existingAccount!.credentialInvalid;

  String get _effectiveAccountId {
    if (widget.showAccountFields) {
      final candidate = _accountIdController.text.trim();
      return candidate.isEmpty ? 'account' : candidate;
    }
    return widget.accountId;
  }

  String get _sessionDirectoryPath =>
      _effectiveAccountId == defaultStoreAccountId
      ? '/data/steam'
      : '/data/steam/accounts/$_effectiveAccountId';

  @override
  void initState() {
    super.initState();
    _accountIdController = TextEditingController(
      text: widget.showAccountFields ? '' : widget.accountId,
    );
    _steamIdController = TextEditingController();
    _apiKeyController = TextEditingController();
    _usernameController = TextEditingController(
      text: widget.existingAccount?.steamUsername ?? '',
    );
    _operatingSystem = widget.existingAccount?.steamOs ?? 'windows';
    _privateAppIdsController = TextEditingController(
      text: widget.existingAccount?.privateAppIds.join('\n') ?? '',
    );
  }

  @override
  void dispose() {
    _accountIdController.dispose();
    _steamIdController.dispose();
    _apiKeyController.dispose();
    _usernameController.dispose();
    _privateAppIdsController.dispose();
    super.dispose();
  }

  void _accept() {
    if (!_formKey.currentState!.validate()) return;
    final steamId = _steamIdController.text.trim();
    final apiKey = _apiKeyController.text.trim();
    final username = _usernameController.text.trim();
    final privateAppIds =
        _parsePrivateAppIds(_privateAppIdsController.text) ?? const [];
    final accountId = widget.showAccountFields
        ? _accountIdController.text.trim()
        : widget.accountId;
    final label = widget.showAccountFields ? _accountLabel.trim() : null;

    final String credential;
    if (_canKeepCredentials && steamId.isEmpty && apiKey.isEmpty) {
      credential = jsonEncode({
        'keepCredentials': true,
        'username': username,
        'os': _operatingSystem,
        'privateAppIds': privateAppIds,
      });
    } else if (username.isEmpty &&
        _operatingSystem == 'windows' &&
        privateAppIds.isEmpty) {
      credential = '$steamId:$apiKey';
    } else {
      credential = jsonEncode({
        'steamId': steamId,
        'apiKey': apiKey,
        if (username.isNotEmpty) 'username': username,
        'os': _operatingSystem,
        if (privateAppIds.isNotEmpty) 'privateAppIds': privateAppIds,
      });
    }
    Navigator.pop<StoreCredentialResult>(context, (
      credential: credential,
      accountId: accountId,
      label: label,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final s = context.t;
    return AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _SteamHeader(
                description: widget.description,
                sessionDirectoryPath: _sessionDirectoryPath,
                canKeepCredentials: _canKeepCredentials,
              ),
              const SizedBox(height: 16),
              if (widget.showAccountFields) ...[
                StoreAccountIdentityFields(
                  labelKey: const ValueKey('steam-account-label'),
                  idKey: const ValueKey('steam-account-id'),
                  accountIdController: _accountIdController,
                  existingAccountIds: widget.existingAccountIds,
                  onLabelChanged: (value) =>
                      setState(() => _accountLabel = value),
                  onAccountIdChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 12),
              ],
              _SteamSecretFields(
                steamIdController: _steamIdController,
                apiKeyController: _apiKeyController,
                autofocus: !widget.showAccountFields,
                canKeepCredentials: _canKeepCredentials,
              ),
              const SizedBox(height: 12),
              _SteamDepotFields(
                usernameController: _usernameController,
                privateAppIdsController: _privateAppIdsController,
                operatingSystem: _operatingSystem,
                onOperatingSystemChanged: (value) =>
                    setState(() => _operatingSystem = value),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        FilledButton(onPressed: _accept, child: Text(s.confirm)),
      ],
    );
  }
}

class _SteamHeader extends StatelessWidget {
  const _SteamHeader({
    required this.description,
    required this.sessionDirectoryPath,
    required this.canKeepCredentials,
  });

  final String description;
  final String sessionDirectoryPath;
  final bool canKeepCredentials;

  @override
  Widget build(BuildContext context) {
    final s = context.t;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(description),
        const SizedBox(height: 12),
        CredentialGuideCard(steamCredentialGuide(s)),
        const SizedBox(height: 12),
        Text(s.steamHelp),
        const SizedBox(height: 6),
        Text(s.steamSessionPath(path: sessionDirectoryPath)),
        if (canKeepCredentials) ...[
          const SizedBox(height: 6),
          Text(s.steamKeepCredentialsHelp),
        ],
      ],
    );
  }
}

class _SteamSecretFields extends StatelessWidget {
  const _SteamSecretFields({
    required this.steamIdController,
    required this.apiKeyController,
    required this.autofocus,
    required this.canKeepCredentials,
  });

  final TextEditingController steamIdController;
  final TextEditingController apiKeyController;
  final bool autofocus;
  final bool canKeepCredentials;

  String? _validateSteamId(BuildContext context, String? value) {
    final s = context.t;
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      if (canKeepCredentials && apiKeyController.text.trim().isEmpty) {
        return null;
      }
      return canKeepCredentials
          ? s.steamCredentialsPairRequired
          : s.valueRequired;
    }
    return steamIdPattern.hasMatch(trimmed) ? null : s.steamIdInvalid;
  }

  String? _validateApiKey(BuildContext context, String? value) {
    final s = context.t;
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) {
      if (canKeepCredentials && steamIdController.text.trim().isEmpty) {
        return null;
      }
      return canKeepCredentials
          ? s.steamCredentialsPairRequired
          : s.valueRequired;
    }
    return steamApiKeyPattern.hasMatch(trimmed) ? null : s.steamApiKeyInvalid;
  }

  @override
  Widget build(BuildContext context) {
    final s = context.t;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          key: const ValueKey('steam-id'),
          controller: steamIdController,
          autofocus: autofocus,
          decoration: InputDecoration(labelText: s.steamIdLabel),
          enableSuggestions: false,
          autocorrect: false,
          validator: (value) => _validateSteamId(context, value),
        ),
        const SizedBox(height: 12),
        TextFormField(
          key: const ValueKey('steam-api-key'),
          controller: apiKeyController,
          decoration: InputDecoration(labelText: s.steamApiKeyLabel),
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          validator: (value) => _validateApiKey(context, value),
        ),
      ],
    );
  }
}

class _SteamDepotFields extends StatelessWidget {
  const _SteamDepotFields({
    required this.usernameController,
    required this.privateAppIdsController,
    required this.operatingSystem,
    required this.onOperatingSystemChanged,
  });

  final TextEditingController usernameController;
  final TextEditingController privateAppIdsController;
  final String operatingSystem;
  final ValueChanged<String> onOperatingSystemChanged;

  @override
  Widget build(BuildContext context) {
    final s = context.t;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          key: const ValueKey('steam-username'),
          controller: usernameController,
          decoration: InputDecoration(labelText: s.steamUsernameLabel),
          enableSuggestions: false,
          autocorrect: false,
          validator: (value) {
            final trimmed = value?.trim() ?? '';
            if (trimmed.isEmpty) return null;
            return steamUsernamePattern.hasMatch(trimmed)
                ? null
                : s.steamUsernameInvalid;
          },
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          key: const ValueKey('steam-os'),
          initialValue: operatingSystem,
          decoration: InputDecoration(labelText: s.steamOsLabel),
          items: [
            DropdownMenuItem(value: 'windows', child: Text(s.steamOsWindows)),
            DropdownMenuItem(value: 'linux', child: Text(s.steamOsLinux)),
            DropdownMenuItem(value: 'macos', child: Text(s.steamOsMacos)),
          ],
          onChanged: (value) {
            if (value != null) onOperatingSystemChanged(value);
          },
        ),
        const SizedBox(height: 12),
        TextFormField(
          key: const ValueKey('steam-private-app-ids'),
          controller: privateAppIdsController,
          decoration: InputDecoration(labelText: s.steamPrivateAppIdsLabel),
          minLines: 1,
          maxLines: 3,
          enableSuggestions: false,
          autocorrect: false,
          validator: (value) => _parsePrivateAppIds(value ?? '') == null
              ? s.steamPrivateAppIdsInvalid
              : null,
        ),
      ],
    );
  }
}

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';

import '../../core/admin_models.dart';
import '../../core/translations.g.dart';
import 'account_credential_fields.dart';

typedef SteamCredentialResult = ({
  String credential,
  String accountId,
  String? label,
});

/// Structured credential form for the bundled `store-steam` extension.
/// Emits `<SteamID64>:<WebApiKey>` when no username, non-default OS, or private
/// App IDs are entered, JSON `{steamId, apiKey, ...}` when extra fields are
/// set, or `{"keepCredentials": true, ...}` when editing an existing valid
/// account with both credential fields left blank.
Future<SteamCredentialResult?> showSteamCredentialDialog(
  BuildContext context, {
  required String title,
  required String description,
  StoreAccountEntry? existingAccount,
  String accountId = defaultStoreAccountId,
  bool showAccountFields = false,
  Iterable<String> existingAccountIds = const [],
}) => showDialog<SteamCredentialResult>(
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
  String _accountLabel = '';
  String _steamId = '';
  String _apiKey = '';
  late String _username;
  late String _operatingSystem;
  late String _privateAppIdsRaw;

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
    _username = widget.existingAccount?.steamUsername ?? '';
    _operatingSystem = widget.existingAccount?.steamOs ?? 'windows';
    _privateAppIdsRaw = widget.existingAccount?.privateAppIds.join('\n') ?? '';
  }

  @override
  void dispose() {
    _accountIdController.dispose();
    super.dispose();
  }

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

  void _accept() {
    if (!_formKey.currentState!.validate()) return;
    final steamId = _steamId.trim();
    final apiKey = _apiKey.trim();
    final username = _username.trim();
    final privateAppIds = _parsePrivateAppIds(_privateAppIdsRaw) ?? const [];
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
    Navigator.pop<SteamCredentialResult>(context, (
      credential: credential,
      accountId: accountId,
      label: label,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final text = t.extensions;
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
              Text(widget.description),
              const SizedBox(height: 12),
              Text(text.steamHelp),
              const SizedBox(height: 6),
              Text(text.steamSessionPath(path: _sessionDirectoryPath)),
              if (_canKeepCredentials) ...[
                const SizedBox(height: 6),
                Text(text.steamKeepCredentialsHelp),
              ],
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
              TextFormField(
                key: const ValueKey('steam-id'),
                autofocus: !widget.showAccountFields,
                decoration: InputDecoration(labelText: text.steamIdLabel),
                enableSuggestions: false,
                autocorrect: false,
                onChanged: (value) => _steamId = value,
                validator: (value) {
                  final trimmed = value?.trim() ?? '';
                  if (trimmed.isEmpty) {
                    if (_canKeepCredentials && _apiKey.trim().isEmpty) {
                      return null;
                    }
                    return _canKeepCredentials
                        ? text.steamCredentialsPairRequired
                        : t.common.valueRequired;
                  }
                  if (!steamIdPattern.hasMatch(trimmed)) {
                    return text.steamIdInvalid;
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('steam-api-key'),
                decoration: InputDecoration(labelText: text.steamApiKeyLabel),
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                onChanged: (value) => _apiKey = value,
                validator: (value) {
                  final trimmed = value?.trim() ?? '';
                  if (trimmed.isEmpty) {
                    if (_canKeepCredentials && _steamId.trim().isEmpty) {
                      return null;
                    }
                    return _canKeepCredentials
                        ? text.steamCredentialsPairRequired
                        : t.common.valueRequired;
                  }
                  if (!steamApiKeyPattern.hasMatch(trimmed)) {
                    return text.steamApiKeyInvalid;
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('steam-username'),
                initialValue: _username,
                decoration: InputDecoration(labelText: text.steamUsernameLabel),
                enableSuggestions: false,
                autocorrect: false,
                onChanged: (value) => _username = value,
                validator: (value) {
                  final trimmed = value?.trim() ?? '';
                  if (trimmed.isEmpty) return null;
                  if (!steamUsernamePattern.hasMatch(trimmed)) {
                    return text.steamUsernameInvalid;
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: const ValueKey('steam-os'),
                initialValue: _operatingSystem,
                decoration: InputDecoration(labelText: text.steamOsLabel),
                items: [
                  DropdownMenuItem(
                    value: 'windows',
                    child: Text(text.steamOsWindows),
                  ),
                  DropdownMenuItem(
                    value: 'linux',
                    child: Text(text.steamOsLinux),
                  ),
                  DropdownMenuItem(
                    value: 'macos',
                    child: Text(text.steamOsMacos),
                  ),
                ],
                onChanged: (value) {
                  if (value != null) {
                    setState(() => _operatingSystem = value);
                  }
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('steam-private-app-ids'),
                initialValue: _privateAppIdsRaw,
                decoration: InputDecoration(
                  labelText: text.steamPrivateAppIdsLabel,
                ),
                minLines: 1,
                maxLines: 3,
                enableSuggestions: false,
                autocorrect: false,
                onChanged: (value) => _privateAppIdsRaw = value,
                validator: (value) => _parsePrivateAppIds(value ?? '') == null
                    ? text.steamPrivateAppIdsInvalid
                    : null,
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t.common.cancel),
        ),
        FilledButton(onPressed: _accept, child: Text(t.common.confirm)),
      ],
    );
  }
}

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';

import '../../core/admin_models.dart';
import '../../core/translations.g.dart';
import 'account_credential_fields.dart';
import 'extensions_controller.dart';

typedef StoreAuthDialogResult = ({
  String credential,
  String accountId,
  String? label,
});

enum _AuthTab { oauth, login, apiKey, export, rawToken }

/// Unified dialog for connecting or adding a non-Steam store account using
/// real store authentication (GOG OAuth2, JAST Store email/password, DLsite
/// login ID/password, itch.io API key or OAuth2 PKCE) or purchase export JSON.
Future<StoreAuthDialogResult?> showStoreAuthDialog(
  BuildContext context, {
  required InstalledExtension extension,
  required String title,
  required String description,
  StoreAccountEntry? existingAccount,
  String accountId = defaultStoreAccountId,
  bool showAccountFields = false,
  Iterable<String> existingAccountIds = const [],
}) => showDialog<StoreAuthDialogResult>(
  context: context,
  builder: (_) => _StoreAuthDialog(
    extension: extension,
    title: title,
    description: description,
    existingAccount: existingAccount,
    accountId: accountId,
    showAccountFields: showAccountFields,
    existingAccountIds: existingAccountIds.toSet(),
  ),
);

class _StoreAuthDialog extends ConsumerStatefulWidget {
  const _StoreAuthDialog({
    required this.extension,
    required this.title,
    required this.description,
    required this.existingAccount,
    required this.accountId,
    required this.showAccountFields,
    required this.existingAccountIds,
  });

  final InstalledExtension extension;
  final String title;
  final String description;
  final StoreAccountEntry? existingAccount;
  final String accountId;
  final bool showAccountFields;
  final Set<String> existingAccountIds;

  @override
  ConsumerState<_StoreAuthDialog> createState() => _StoreAuthDialogState();
}

class _StoreAuthDialogState extends ConsumerState<_StoreAuthDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _accountIdController;
  late final List<_AuthTab> _tabs;
  late _AuthTab _tab;

  String _accountLabel = '';
  late String _loginId;
  String _password = '';
  String _oauthCode = '';
  String _rawCredential = '';
  StoreOAuthStart? _oauthStart;
  bool _startingOAuth = false;
  String? _oauthError;
  bool _copied = false;

  String get _effectiveMode {
    final declared = widget.extension.authMode;
    if (declared != null && declared.isNotEmpty) return declared;
    if (!widget.extension.isBundled) return 'rawToken';
    return switch (widget.extension.id) {
      'store-gog' => 'oauthCode',
      'store-jast' || 'store-dlsite' => 'emailPassword',
      'store-itch' => 'apiKeyOrOAuth',
      _ => 'rawToken',
    };
  }

  List<_AuthTab> _resolveTabs() {
    if (widget.extension.isLocalPurchaseExport) {
      return const [_AuthTab.export];
    }
    return switch (_effectiveMode) {
      'oauthCode' => const [_AuthTab.oauth, _AuthTab.export],
      'emailPassword' => const [_AuthTab.login, _AuthTab.export],
      'apiKeyOrOAuth' => [
        _AuthTab.apiKey,
        if (widget.extension.oauthAvailable == true) _AuthTab.oauth,
      ],
      _ => const [_AuthTab.rawToken],
    };
  }

  @override
  void initState() {
    super.initState();
    _accountIdController = TextEditingController(
      text: widget.showAccountFields ? '' : widget.accountId,
    );
    _tabs = _resolveTabs();
    _tab = _tabs.first;
    _loginId = widget.showAccountFields
        ? ''
        : (widget.existingAccount?.accountHint ?? '');
  }

  @override
  void dispose() {
    _accountIdController.dispose();
    super.dispose();
  }

  Future<void> _startOAuth() async {
    setState(() {
      _startingOAuth = true;
      _oauthError = null;
      _copied = false;
    });
    try {
      final started = await ref
          .read(extensionsControllerProvider.notifier)
          .startStoreOAuth(widget.extension.id);
      if (!mounted) return;
      setState(() {
        _oauthStart = started;
        _startingOAuth = false;
      });
    } on Object {
      if (!mounted) return;
      setState(() {
        _oauthError = t.extensions.oauthStartFailed;
        _startingOAuth = false;
      });
    }
  }

  Future<void> _copyOAuthUrl(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    setState(() => _copied = true);
  }

  String _tabLabel(_AuthTab tab) {
    final text = t.extensions;
    return switch (tab) {
      _AuthTab.oauth => text.authMethodOAuth,
      _AuthTab.login => text.authMethodLogin,
      _AuthTab.apiKey => text.authMethodApiKey,
      _AuthTab.export => text.authMethodPurchaseExport,
      _AuthTab.rawToken => extensionCredentialLabel(widget.extension),
    };
  }

  void _accept() {
    if (!_formKey.currentState!.validate()) return;
    final accountId = widget.showAccountFields
        ? _accountIdController.text.trim()
        : widget.accountId;
    final label = widget.showAccountFields ? _accountLabel.trim() : null;
    final String credential;
    switch (_tab) {
      case _AuthTab.oauth:
        final started = _oauthStart;
        if (started == null) {
          setState(() => _oauthError = t.extensions.oauthStartFailed);
          return;
        }
        if (widget.extension.id == 'store-gog') {
          credential = jsonEncode({
            'auth': 'gog_oauth_code',
            'code': _oauthCode.trim(),
          });
        } else {
          credential = jsonEncode({
            'auth': 'itch_oauth_code',
            'code': _oauthCode.trim(),
            'state': started.state,
          });
        }
      case _AuthTab.login:
        if (widget.extension.id == 'store-jast') {
          credential = jsonEncode({
            'auth': 'jast_login',
            'email': _loginId.trim(),
            'password': _password,
          });
        } else {
          credential = jsonEncode({
            'auth': 'dlsite_login',
            'loginId': _loginId.trim(),
            'password': _password,
          });
        }
      case _AuthTab.apiKey:
      case _AuthTab.export:
      case _AuthTab.rawToken:
        credential = _rawCredential.trim();
    }
    Navigator.pop<StoreAuthDialogResult>(context, (
      credential: credential,
      accountId: accountId,
      label: label,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final text = t.extensions;
    final isJast = widget.extension.id == 'store-jast';
    final isGog = widget.extension.id == 'store-gog';
    final isItch = widget.extension.id == 'store-itch';
    final started = _oauthStart;

    return AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: SizedBox(
        width: 500,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(widget.description),
              const SizedBox(height: 12),
              if (_tabs.length > 1) ...[
                SegmentedButton<_AuthTab>(
                  key: const ValueKey('store-auth-mode-selector'),
                  segments: [
                    for (final tab in _tabs)
                      ButtonSegment(value: tab, label: Text(_tabLabel(tab))),
                  ],
                  selected: {_tab},
                  onSelectionChanged: (selection) => setState(() {
                    _tab = selection.first;
                    _oauthError = null;
                  }),
                ),
                const SizedBox(height: 16),
              ],
              if (widget.showAccountFields) ...[
                StoreAccountIdentityFields(
                  labelKey: const ValueKey('store-account-label'),
                  idKey: const ValueKey('store-account-id'),
                  accountIdController: _accountIdController,
                  existingAccountIds: widget.existingAccountIds,
                  onLabelChanged: (value) => _accountLabel = value,
                ),
                const SizedBox(height: 12),
              ],
              if (_tab == _AuthTab.oauth) ...[
                Text(isGog ? text.gogOAuthHelp : text.itchOAuthHelp),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton.icon(
                    key: const ValueKey('store-auth-oauth-start'),
                    onPressed: _startingOAuth ? null : _startOAuth,
                    icon: const Icon(Icons.login),
                    label: Text(
                      _startingOAuth
                          ? text.oauthStarting
                          : text.oauthStartButton,
                    ),
                  ),
                ),
                if (_oauthError != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    _oauthError!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                if (started != null) ...[
                  const SizedBox(height: 12),
                  Text(text.oauthInstructions),
                  const SizedBox(height: 8),
                  SelectableText(
                    started.authorizeUrl,
                    key: const ValueKey('store-auth-oauth-url'),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: const ValueKey('store-auth-oauth-copy'),
                      onPressed: () => _copyOAuthUrl(started.authorizeUrl),
                      icon: const Icon(Icons.copy),
                      label: Text(_copied ? text.oauthCopied : text.oauthCopyUrl),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextFormField(
                    key: const ValueKey('store-auth-oauth-code'),
                    decoration: InputDecoration(labelText: text.oauthCodeLabel),
                    enableSuggestions: false,
                    autocorrect: false,
                    onChanged: (value) => _oauthCode = value,
                    validator: (value) => (value?.trim().isEmpty ?? true)
                        ? t.common.valueRequired
                        : null,
                  ),
                ],
              ] else if (_tab == _AuthTab.login) ...[
                Text(text.storeLoginHelp),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('store-auth-login-id'),
                  initialValue: _loginId,
                  autofocus: !widget.showAccountFields,
                  decoration: InputDecoration(
                    labelText: isJast
                        ? text.jastEmailLabel
                        : text.dlsiteLoginIdLabel,
                  ),
                  keyboardType: isJast
                      ? TextInputType.emailAddress
                      : TextInputType.text,
                  enableSuggestions: false,
                  autocorrect: false,
                  onChanged: (value) => _loginId = value,
                  validator: (value) => (value?.trim().isEmpty ?? true)
                      ? t.common.valueRequired
                      : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('store-auth-password'),
                  decoration: InputDecoration(
                    labelText: text.storePasswordLabel,
                  ),
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  onChanged: (value) => _password = value,
                  validator: (value) =>
                      (value?.isEmpty ?? true) ? t.common.valueRequired : null,
                ),
              ] else if (_tab == _AuthTab.export) ...[
                TextFormField(
                  key: const ValueKey('store-auth-export'),
                  autofocus: !widget.showAccountFields,
                  decoration: InputDecoration(labelText: text.purchaseExport),
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  onChanged: (value) => _rawCredential = value,
                  validator: (value) => (value?.trim().isEmpty ?? true)
                      ? t.common.valueRequired
                      : null,
                ),
              ] else ...[
                if (isItch) ...[
                  Text(text.itchOAuthHelp),
                  const SizedBox(height: 12),
                ],
                TextFormField(
                  key: const ValueKey('store-auth-credential'),
                  autofocus: !widget.showAccountFields,
                  decoration: InputDecoration(
                    labelText: extensionCredentialLabel(widget.extension),
                  ),
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  onChanged: (value) => _rawCredential = value,
                  validator: (value) => (value?.trim().isEmpty ?? true)
                      ? t.common.valueRequired
                      : null,
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t.common.cancel),
        ),
        FilledButton(
          key: const ValueKey('store-auth-confirm'),
          onPressed: _accept,
          child: Text(t.common.confirm),
        ),
      ],
    );
  }
}

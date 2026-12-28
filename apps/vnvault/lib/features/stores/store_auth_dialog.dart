import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';

import '../../core/external_links.dart';
import '../../core/theme.dart';
import '../../i18n/strings.g.dart';
import '../../ui/admin_error.dart';
import '../extensions/credential_guide.dart';
import '../extensions/credential_text.dart';
import '../extensions/extensions_controller.dart';
import '../extensions/extensions_model.dart';
import 'store_account_fields.dart';
import 'store_credential_dialog.dart';
import 'stores_model.dart';

/// Unified dialog for connecting or adding a non-Steam store account using
/// store authentication (GOG OAuth2, JAST Store email/password or magic-link,
/// DLsite login ID/password, itch.io API key or OAuth2 PKCE) or purchase JSON.
Future<StoreCredentialResult?> showStoreAuthDialog(
  BuildContext context, {
  required InstalledExtension extension,
  required StoreAuthSpec spec,
  required String title,
  required String description,
  StoreAccountEntry? existingAccount,
  String accountId = defaultStoreAccountId,
  bool showAccountFields = false,
  Iterable<String> existingAccountIds = const [],
}) => showDialog<StoreCredentialResult>(
  context: context,
  builder: (_) => _StoreAuthDialog(
    extension: extension,
    spec: spec,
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
    required this.spec,
    required this.title,
    required this.description,
    required this.existingAccount,
    required this.accountId,
    required this.showAccountFields,
    required this.existingAccountIds,
  });

  final InstalledExtension extension;
  final StoreAuthSpec spec;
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
  late final TextEditingController _loginIdController;
  late final TextEditingController _passwordController;
  late final TextEditingController _oauthCodeController;
  late final TextEditingController _apiKeyController;
  late final TextEditingController _exportController;
  late final TextEditingController _rawTokenController;
  late StoreAuthTab _tab;

  String _accountLabel = '';
  StoreOAuthStart? _oauthStart;
  bool _startingOAuth = false;
  String? _oauthError;
  bool _copied = false;

  List<StoreAuthTab> get _tabs => widget.spec.tabs;

  @override
  void initState() {
    super.initState();
    _accountIdController = TextEditingController(
      text: widget.showAccountFields ? '' : widget.accountId,
    );
    _loginIdController = TextEditingController(
      text: widget.showAccountFields
          ? ''
          : (widget.existingAccount?.accountHint ?? ''),
    );
    _passwordController = TextEditingController();
    _oauthCodeController = TextEditingController();
    _apiKeyController = TextEditingController();
    _exportController = TextEditingController();
    _rawTokenController = TextEditingController();
    _tab = _tabs.first;
  }

  @override
  void dispose() {
    _accountIdController.dispose();
    _loginIdController.dispose();
    _passwordController.dispose();
    _oauthCodeController.dispose();
    _apiKeyController.dispose();
    _exportController.dispose();
    _rawTokenController.dispose();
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
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _oauthError = errorReason(error, context.t);
        _startingOAuth = false;
      });
    }
  }

  Future<void> _copyOAuthUrl(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    setState(() => _copied = true);
  }

  String _tabLabel(BuildContext context, StoreAuthTab tab) {
    final s = context.t;
    return switch (tab) {
      StoreAuthTab.oauth => s.authMethodOAuth,
      StoreAuthTab.login => s.authMethodLogin,
      StoreAuthTab.apiKey => s.authMethodApiKey,
      StoreAuthTab.export => s.authMethodPurchaseExport,
      StoreAuthTab.rawToken => extensionCredentialLabel(widget.extension, s),
    };
  }

  void _accept() {
    if (!_formKey.currentState!.validate()) return;
    final s = context.t;
    final accountId = widget.showAccountFields
        ? _accountIdController.text.trim()
        : widget.accountId;
    final label = widget.showAccountFields ? _accountLabel.trim() : null;
    final String credential;
    switch (_tab) {
      case StoreAuthTab.oauth:
        final started = _oauthStart;
        if (started == null) {
          setState(() => _oauthError = s.oauthStartFailed);
          return;
        }
        if (widget.extension.id == 'store-gog') {
          credential = jsonEncode({
            'auth': 'gog_oauth_code',
            'code': _oauthCodeController.text.trim(),
          });
        } else {
          final state = started.state;
          if (state == null || state.isEmpty) {
            setState(() => _oauthError = s.oauthStartFailed);
            return;
          }
          credential = jsonEncode({
            'auth': 'itch_oauth_code',
            'code': _oauthCodeController.text.trim(),
            'state': state,
          });
        }
      case StoreAuthTab.login:
        if (widget.extension.id == 'store-jast') {
          final email = _loginIdController.text.trim();
          final password = _passwordController.text;
          credential = password.isEmpty
              ? jsonEncode({'auth': 'jast_magic_link_start', 'email': email})
              : jsonEncode({
                  'auth': 'jast_login',
                  'email': email,
                  'password': password,
                });
        } else {
          credential = jsonEncode({
            'auth': 'dlsite_login',
            'loginId': _loginIdController.text.trim(),
            'password': _passwordController.text,
          });
        }
      case StoreAuthTab.apiKey:
        credential = _apiKeyController.text.trim();
      case StoreAuthTab.export:
        credential = _exportController.text.trim();
      case StoreAuthTab.rawToken:
        credential = _rawTokenController.text.trim();
    }
    Navigator.pop<StoreCredentialResult>(context, (
      credential: credential,
      accountId: accountId,
      label: label,
    ));
  }

  Widget _buildActiveSection(BuildContext context) {
    final s = context.t;
    final launchUrl = ref.read(externalUrlLauncherProvider);
    final isGog = widget.extension.id == 'store-gog';
    final isJast = widget.extension.id == 'store-jast';
    final isItch = widget.extension.id == 'store-itch';
    final itchHelp = widget.extension.oauthAvailable == true
        ? s.itchOAuthHelp
        : s.itchApiKeyHelp;
    final guide = extensionCredentialGuide(widget.extension, s);
    return switch (_tab) {
      StoreAuthTab.oauth => _OAuthSection(
        helpText: isGog ? s.gogOAuthHelp : itchHelp,
        starting: _startingOAuth,
        error: _oauthError,
        started: _oauthStart,
        copied: _copied,
        codeController: _oauthCodeController,
        onStart: _startOAuth,
        onCopyUrl: _copyOAuthUrl,
        onOpenUrl: (url) {
          if (validateExternalHttpsUrl(url) != null) {
            unawaited(launchUrl(url));
          }
        },
      ),
      StoreAuthTab.login => _LoginSection(
        isJast: isJast,
        autofocus: !widget.showAccountFields,
        loginIdController: _loginIdController,
        passwordController: _passwordController,
      ),
      StoreAuthTab.export => _SecretFieldSection(
        fieldKey: const ValueKey('store-auth-export'),
        label: s.purchaseExport,
        controller: _exportController,
        autofocus: !widget.showAccountFields,
      ),
      StoreAuthTab.apiKey => _SecretFieldSection(
        fieldKey: const ValueKey('store-auth-credential'),
        label: extensionCredentialLabel(widget.extension, s),
        guide: guide,
        helpText: isItch ? itchHelp : null,
        controller: _apiKeyController,
        autofocus: !widget.showAccountFields,
      ),
      StoreAuthTab.rawToken => _SecretFieldSection(
        fieldKey: const ValueKey('store-auth-credential'),
        label: extensionCredentialLabel(widget.extension, s),
        guide: guide,
        helpText: isItch ? itchHelp : null,
        controller: _rawTokenController,
        autofocus: !widget.showAccountFields,
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final s = context.t;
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
                SegmentedButton<StoreAuthTab>(
                  key: const ValueKey('store-auth-mode-selector'),
                  segments: [
                    for (final tab in _tabs)
                      ButtonSegment(
                        value: tab,
                        label: Text(_tabLabel(context, tab)),
                      ),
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
              _buildActiveSection(context),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        FilledButton(
          key: const ValueKey('store-auth-confirm'),
          onPressed: _accept,
          child: Text(s.confirm),
        ),
      ],
    );
  }
}

class _OAuthSection extends StatelessWidget {
  const _OAuthSection({
    required this.helpText,
    required this.starting,
    required this.error,
    required this.started,
    required this.copied,
    required this.codeController,
    required this.onStart,
    required this.onCopyUrl,
    required this.onOpenUrl,
  });

  final String helpText;
  final bool starting;
  final String? error;
  final StoreOAuthStart? started;
  final bool copied;
  final TextEditingController codeController;
  final VoidCallback onStart;
  final ValueChanged<String> onCopyUrl;
  final ValueChanged<String> onOpenUrl;

  @override
  Widget build(BuildContext context) {
    final s = context.t;
    final colors = AppColors.of(context);
    final current = started;
    final safeAuthorizeUrl = current != null &&
        validateExternalHttpsUrl(current.authorizeUrl) != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(helpText),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const ValueKey('store-auth-oauth-start'),
            onPressed: starting ? null : onStart,
            icon: const Icon(Icons.login),
            label: Text(starting ? s.oauthStarting : s.oauthStartButton),
          ),
        ),
        if (error != null) ...[
          const SizedBox(height: 8),
          Text(error!, style: TextStyle(color: colors.statusError)),
        ],
        if (current != null) ...[
          const SizedBox(height: 12),
          Text(s.oauthInstructions),
          const SizedBox(height: 8),
          SelectableText(
            current.authorizeUrl,
            key: const ValueKey('store-auth-oauth-url'),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (safeAuthorizeUrl)
                TextButton.icon(
                  key: const ValueKey('store-auth-oauth-open'),
                  onPressed: () => onOpenUrl(current.authorizeUrl),
                  icon: const Icon(Icons.open_in_new),
                  label: Text(s.oauthOpenUrl),
                ),
              TextButton.icon(
                key: const ValueKey('store-auth-oauth-copy'),
                onPressed: () => onCopyUrl(current.authorizeUrl),
                icon: const Icon(Icons.copy),
                label: Text(copied ? s.oauthCopied : s.oauthCopyUrl),
              ),
            ],
          ),
          const SizedBox(height: 8),
          TextFormField(
            key: const ValueKey('store-auth-oauth-code'),
            controller: codeController,
            decoration: InputDecoration(labelText: s.oauthCodeLabel),
            enableSuggestions: false,
            autocorrect: false,
            validator: (value) =>
                (value?.trim().isEmpty ?? true) ? s.valueRequired : null,
          ),
        ],
      ],
    );
  }
}

class _LoginSection extends StatelessWidget {
  const _LoginSection({
    required this.isJast,
    required this.autofocus,
    required this.loginIdController,
    required this.passwordController,
  });

  final bool isJast;
  final bool autofocus;
  final TextEditingController loginIdController;
  final TextEditingController passwordController;

  @override
  Widget build(BuildContext context) {
    final s = context.t;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(isJast ? s.jastLoginHelp : s.storeLoginHelp),
        const SizedBox(height: 12),
        TextFormField(
          key: const ValueKey('store-auth-login-id'),
          controller: loginIdController,
          autofocus: autofocus,
          decoration: InputDecoration(
            labelText: isJast ? s.jastEmailLabel : s.dlsiteLoginIdLabel,
          ),
          keyboardType: isJast
              ? TextInputType.emailAddress
              : TextInputType.text,
          enableSuggestions: false,
          autocorrect: false,
          validator: (value) =>
              (value?.trim().isEmpty ?? true) ? s.valueRequired : null,
        ),
        const SizedBox(height: 12),
        TextFormField(
          key: const ValueKey('store-auth-password'),
          controller: passwordController,
          decoration: InputDecoration(
            labelText: isJast
                ? s.jastPasswordOptionalLabel
                : s.storePasswordLabel,
          ),
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          validator: isJast
              ? null
              : (value) => (value?.isEmpty ?? true) ? s.valueRequired : null,
        ),
      ],
    );
  }
}

class _SecretFieldSection extends StatelessWidget {
  const _SecretFieldSection({
    required this.fieldKey,
    required this.label,
    required this.controller,
    required this.autofocus,
    this.guide,
    this.helpText,
  });

  final Key fieldKey;
  final String label;
  final TextEditingController controller;
  final bool autofocus;
  final CredentialGuide? guide;
  final String? helpText;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (guide != null) ...[
        CredentialGuideCard(guide!),
        const SizedBox(height: 12),
      ] else if (helpText != null) ...[
        Text(helpText!),
        const SizedBox(height: 12),
      ],
      TextFormField(
        key: fieldKey,
        controller: controller,
        autofocus: autofocus,
        decoration: InputDecoration(labelText: label),
        obscureText: true,
        enableSuggestions: false,
        autocorrect: false,
        validator: (value) =>
            (value?.trim().isEmpty ?? true) ? context.t.valueRequired : null,
      ),
    ],
  );
}

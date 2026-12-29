import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatting.dart';
import '../../core/session_providers.dart';
import '../../core/theme.dart';
import '../../i18n/strings.g.dart';
import '../../ui/admin_error.dart';
import '../../ui/console_chrome.dart';
import '../auth/auth_controller.dart';
import '../auth/auth_model.dart';

enum ApiKeyPermission {
  read('library.read'),
  download('library.download'),
  saves('saves.write'),
  sessions('sessions.control'),
  admin('admin'),
  host('host.agent');

  const ApiKeyPermission(this.scope);
  final String scope;
}

String _permissionLabel(BuildContext context, ApiKeyPermission permission) {
  final s = context.t;
  return switch (permission) {
    ApiKeyPermission.read => s.permRead,
    ApiKeyPermission.download => s.permDownload,
    ApiKeyPermission.saves => s.permSaves,
    ApiKeyPermission.sessions => s.permSessions,
    ApiKeyPermission.admin => s.permAdmin,
    ApiKeyPermission.host => s.permHost,
  };
}

/// Web-only admin section for managing paired devices & machine API keys.
/// `/auth/api-keys` accepts interactive browser sessions ONLY, so this widget
/// renders nothing unless `isWebPlatformProvider && isAdminProvider`.
class ApiKeysSection extends ConsumerStatefulWidget {
  const ApiKeysSection({super.key});

  @override
  ConsumerState<ApiKeysSection> createState() => _ApiKeysSectionState();
}

class _ApiKeysSectionState extends ConsumerState<ApiKeysSection> {
  Future<List<AuthApiKey>>? _keysFuture;
  AuthController? _boundAuth;

  void _reload(AuthController auth) {
    _boundAuth = auth;
    setState(() {
      _keysFuture = auth.listApiKeys();
    });
  }

  @override
  Widget build(BuildContext context) {
    final isWeb = ref.watch(isWebPlatformProvider);
    final isAdmin = ref.watch(isAdminProvider);
    final auth = ref.watch(optionalAuthControllerProvider);
    if (!isWeb || !isAdmin || auth == null) {
      return const SizedBox.shrink();
    }
    if (_boundAuth != auth || _keysFuture == null) {
      _boundAuth = auth;
      _keysFuture = auth.listApiKeys();
    }
    final s = context.t;
    final colors = AppColors.of(context);

    return ConsoleSectionCard(
      title: s.devicesAndApiKeys,
      subtitle: s.apiKeysSubtitle,
      actions: [
        FilledButton.icon(
          onPressed: () async {
            await showDialog<void>(
              context: context,
              barrierDismissible: false,
              builder: (_) => _CreateApiKeyDialog(auth: auth),
            );
            if (mounted) _reload(auth);
          },
          icon: const Icon(Icons.add, size: 16),
          label: Text(s.newKey),
        ),
      ],
      children: [
        FutureBuilder<List<AuthApiKey>>(
          future: _keysFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting &&
                !snapshot.hasData) {
              return const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: LinearProgressIndicator(),
              );
            }
            if (snapshot.hasError) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      errorReason(snapshot.error!, s),
                      style: TextStyle(color: colors.statusError, fontSize: 13),
                    ),
                    OutlinedButton(
                      onPressed: () => _reload(auth),
                      child: Text(s.retry),
                    ),
                  ],
                ),
              );
            }
            final keys = snapshot.data ?? const [];
            if (keys.isEmpty) {
              return Text(
                s.noApiKeys,
                style: TextStyle(color: colors.muted, fontSize: 13),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final key in keys)
                  ConsoleRow(
                    title: key.name,
                    icon: Icons.vpn_key_outlined,
                    badges: [
                      for (final scope in key.scopes) StatusBadge(scope),
                    ],
                    subtitle: [
                      if (key.ownerDisplayLabel != null &&
                          key.ownerDisplayLabel!.isNotEmpty)
                        key.ownerDisplayLabel!,
                      if (key.createdAt != null)
                        localTime(key.createdAt!.toIso8601String()),
                    ].where((part) => part.isNotEmpty).join(' · '),
                    actions: [
                      ConsoleActionButton.prepared(
                        s.revoke,
                        Icons.key_off_outlined,
                        () async {
                          final approved = await confirmAction(
                            context,
                            title: s.revokeTitle,
                            message: s.revokeWarning(name: key.name),
                            destructive: true,
                          );
                          if (!approved) return null;
                          return () async {
                            await auth.revokeApiKey(key.id);
                            if (mounted) _reload(auth);
                          };
                        },
                        destructive: true,
                      ),
                    ],
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _CreateApiKeyDialog extends StatefulWidget {
  const _CreateApiKeyDialog({required this.auth});
  final AuthController auth;

  @override
  State<_CreateApiKeyDialog> createState() => _CreateApiKeyDialogState();
}

class _CreateApiKeyDialogState extends State<_CreateApiKeyDialog> {
  final _scopes = <ApiKeyPermission>{ApiKeyPermission.read};
  String _name = '';
  String? _token;
  String? _warning;
  bool _copying = false;
  bool _pending = false;

  Future<void> _create() async {
    if (_pending || _scopes.isEmpty || _name.trim().isEmpty) return;
    setState(() {
      _pending = true;
      _warning = null;
    });
    try {
      final created = await widget.auth.createApiKey(
        name: _name.trim(),
        scopes: _scopes.map((p) => p.scope).toList(growable: false),
      );
      if (!mounted) return;
      setState(() => _token = created.token);
    } on Object catch (error) {
      if (mounted) setState(() => _warning = errorReason(error, context.t));
    } finally {
      if (mounted) setState(() => _pending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.t;
    final colors = AppColors.of(context);
    return PopScope(
      canPop: !_pending,
      child: AlertDialog(
        scrollable: true,
        title: Text(_token == null ? s.newKey : s.saveKey),
        content: SizedBox(
          width: 420,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_token == null) ...[
                TextField(
                  autofocus: true,
                  enabled: !_pending,
                  maxLength: 80,
                  decoration: InputDecoration(labelText: s.keyNameLabel),
                  onChanged: (value) => setState(() => _name = value),
                ),
                for (final scope in ApiKeyPermission.values)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(_permissionLabel(context, scope)),
                    subtitle: Text(
                      scope.scope,
                      style: TextStyle(color: colors.muted, fontSize: 12),
                    ),
                    value: _scopes.contains(scope),
                    onChanged: _pending
                        ? null
                        : (checked) => setState(() {
                            if (checked == true) {
                              if (scope == ApiKeyPermission.host ||
                                  scope == ApiKeyPermission.admin) {
                                _scopes.clear();
                              } else {
                                _scopes.removeAll({
                                  ApiKeyPermission.host,
                                  ApiKeyPermission.admin,
                                });
                              }
                              _scopes.add(scope);
                            } else {
                              _scopes.remove(scope);
                            }
                          }),
                  ),
              ] else ...[
                Text(s.keySecretHelp),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: colors.hairline),
                  ),
                  child: SelectableText(
                    _token!,
                    style: const TextStyle(fontFamily: 'monospace'),
                  ),
                ),
                const SizedBox(height: 12),
                ConsoleActionButton(
                  _copying ? s.copied : s.copyToClipboard,
                  Icons.content_copy,
                  () async {
                    await Clipboard.setData(ClipboardData(text: _token!));
                    if (mounted) {
                      setState(() {
                        _warning = null;
                        _copying = true;
                      });
                    }
                  },
                  onError: (msg) => setState(() => _warning = msg),
                ),
              ],
              if (_warning != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    _warning!,
                    style: TextStyle(color: colors.statusError),
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _pending ? null : () => Navigator.pop(context),
            child: Text(_token == null ? s.cancel : s.close),
          ),
          if (_token == null)
            FilledButton(
              onPressed: !_pending && _scopes.isNotEmpty && _name.trim().isNotEmpty
                  ? _create
                  : null,
              child: Text(s.newKey),
            ),
        ],
      ),
    );
  }
}

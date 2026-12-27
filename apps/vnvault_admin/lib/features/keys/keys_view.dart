import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatting.dart';
import '../../core/translations.g.dart';
import '../../ui/admin_chrome.dart';
import '../../ui/admin_dialogs.dart';
import '../../ui/error_reason.dart';
import 'keys_controller.dart';
import 'keys_model.dart';

String _permissionLabel(Permission permission) => switch (permission) {
  Permission.read => t.keys.permRead,
  Permission.download => t.keys.permDownload,
  Permission.saves => t.keys.permSaves,
  Permission.sessions => t.keys.permSessions,
  Permission.admin => t.keys.permAdmin,
  Permission.host => t.keys.permHost,
};

class KeyView extends ConsumerWidget {
  const KeyView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = t.keys;
    return Pane(
      t.common.keys,
      subtitle: text.subtitle,
      actions: [
        FilledButton.icon(
          onPressed: () => showDialog<void>(
            context: context,
            barrierDismissible: false,
            builder: (_) => const _CreateKeyDialog(),
          ),
          icon: const Icon(Icons.add),
          label: Text(text.newKey),
        ),
      ],
      children: [
        Fetch(ref.watch(keysProvider), () => ref.invalidate(keysProvider), (
          data,
        ) {
          final keys = data.keys;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (keys.isEmpty) Text(text.empty),
              for (final key in keys)
                Builder(
                  builder: (context) {
                    final created = localTime(key.createdAt);
                    return RecordRow(
                      key.name,
                      icon: Icons.vpn_key_outlined,
                      subtitle: [
                        key.scopes.join(', '),
                        if (created.isNotEmpty) created,
                      ].join(' · '),
                      actions: [
                        ActionButton.prepared(
                          text.revoke,
                          Icons.key_off_outlined,
                          () async {
                            final approved = await confirm(
                              context,
                              text.revokeTitle,
                              text.revokeWarning(name: key.name),
                            );
                            if (!approved) return null;
                            return () => ref
                                .read(keysControllerProvider.notifier)
                                .revoke(key.id);
                          },
                          destructive: true,
                        ),
                      ],
                    );
                  },
                ),
            ],
          );
        }),
      ],
    );
  }
}

class _CreateKeyDialog extends ConsumerStatefulWidget {
  const _CreateKeyDialog();
  @override
  ConsumerState<_CreateKeyDialog> createState() => _CreateKeyDialogState();
}

class _CreateKeyDialogState extends ConsumerState<_CreateKeyDialog> {
  final scopes = <Permission>{Permission.read};
  String name = '';
  String? token;
  String? warning;
  bool copying = false;
  bool pending = false;

  Future<void> _create() async {
    if (pending || scopes.isEmpty || name.trim().isEmpty) return;
    setState(() {
      pending = true;
      warning = null;
    });
    try {
      final created = await ref
          .read(keysControllerProvider.notifier)
          .createKey(name.trim(), scopes);
      if (!mounted) return;
      setState(() => token = created.token);
    } on Object catch (error) {
      if (mounted) setState(() => warning = errorReason(error));
    } finally {
      if (mounted) setState(() => pending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = t.keys;
    return PopScope(
      canPop: !pending,
      child: AlertDialog(
        scrollable: true,
        title: Text(token == null ? text.newKey : text.saveKey),
        content: SizedBox(
          width: 400,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (token == null) ...[
                TextField(
                  autofocus: true,
                  enabled: !pending,
                  maxLength: 80,
                  decoration: InputDecoration(labelText: text.nameLabel),
                  onChanged: (value) => setState(() => name = value),
                ),
                for (final scope in Permission.values)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(_permissionLabel(scope)),
                    subtitle: Text(scope.scope),
                    value: scopes.contains(scope),
                    onChanged: pending
                        ? null
                        : (checked) => setState(() {
                            if (checked == true) {
                              if (scope == Permission.host ||
                                  scope == Permission.admin) {
                                scopes.clear();
                              } else {
                                scopes.removeAll({
                                  Permission.host,
                                  Permission.admin,
                                });
                              }
                              scopes.add(scope);
                            } else {
                              scopes.remove(scope);
                            }
                          }),
                  ),
              ] else ...[
                Text(text.secretHelp),
                const SizedBox(height: 12),
                SelectableText(
                  token!,
                  style: const TextStyle(fontFamily: 'monospace'),
                ),
                const SizedBox(height: 12),
                ActionButton(
                  copying ? text.copied : text.copy,
                  Icons.content_copy,
                  () async {
                    await Clipboard.setData(ClipboardData(text: token!));
                    if (mounted) {
                      setState(() {
                        warning = null;
                        copying = true;
                      });
                    }
                  },
                  onError: (msg) => setState(() => warning = msg),
                ),
              ],
              if (warning != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(warning!, style: const TextStyle(color: fault)),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: pending ? null : () => Navigator.pop(context),
            child: Text(token == null ? t.common.cancel : t.common.close),
          ),
          if (token == null)
            FilledButton(
              onPressed: !pending && scopes.isNotEmpty && name.trim().isNotEmpty
                  ? _create
                  : null,
              child: Text(text.newKey),
            ),
        ],
      ),
    );
  }
}

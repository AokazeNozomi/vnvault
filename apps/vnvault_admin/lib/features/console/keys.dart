import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/admin.dart';
import '../../core/translations.g.dart';
import 'console_controller.dart';
import 'widgets.dart';

class KeyView extends ConsumerWidget {
  const KeyView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Pane(
    t.console.keys,
    subtitle: 'Only enable permissions this device needs. Revoking a key removes its access.',
    actions: [
      FilledButton.icon(
        onPressed: () => showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => const _CreateKey(),
        ),
        icon: const Icon(Icons.add),
        label: Text(t.console.newKey),
      ),
    ],
    children: [
      Fetch(ref.watch(keysProvider), () => ref.invalidate(keysProvider), (
        data,
      ) {
        final keys = data.rows('keys');
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (keys.isEmpty) const Text('No API keys issued.'),
            for (final key in keys)
              RecordRow(
                key.field('name'),
                icon: Icons.vpn_key_outlined,
                subtitle: [
                  (key['scopes'] as List<dynamic>).join(', '),
                  key.field('createdAt'),
                ].join(' · '),
                actions: [
                  ActionButton('Revoke', Icons.key_off_outlined, () async {
                    if (!await confirm(
                          context,
                          'Revoke key',
                          'Revoke access for ${key.field("name")}? This cannot be undone.',
                        ) ||
                        !context.mounted) {
                      return;
                    }
                    await ref.read(backendProvider).revoke(key.field('id'));
                    if (context.mounted) ref.invalidate(keysProvider);
                  }, destructive: true),
                ],
              ),
          ],
        );
      }),
    ],
  );
}

class _CreateKey extends ConsumerStatefulWidget {
  const _CreateKey();
  @override
  ConsumerState<_CreateKey> createState() => _CreateKeyState();
}

class _CreateKeyState extends ConsumerState<_CreateKey> {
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
      final data = await ref
          .read(backendProvider)
          .createKey(name.trim(), scopes);
      if (!mounted) return;
      ref.invalidate(keysProvider);
      setState(() => token = data['token'] as String);
    } on Object catch (error) {
      if (mounted) setState(() => warning = reason(error));
    } finally {
      if (mounted) setState(() => pending = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !pending,
    child: AlertDialog(
      scrollable: true,
      title: Text(token == null ? t.console.newKey : 'Save your key'),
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
                decoration: const InputDecoration(
                  labelText: 'Device or integration name',
                ),
                onChanged: (value) => setState(() => name = value),
              ),
              for (final scope in Permission.values)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(scope.label),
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
              if (warning != null)
                Text(warning!, style: const TextStyle(color: fault)),
            ] else ...[
              const Text(
                'Store this credential securely. It will disappear when you close this window.',
              ),
              const SizedBox(height: 12),
              SelectableText(
                token!,
                style: const TextStyle(fontFamily: 'monospace'),
              ),
              const SizedBox(height: 12),
              ActionButton(
                copying ? 'Copied' : 'Copy to clipboard',
                Icons.content_copy,
                () async {
                  await Clipboard.setData(ClipboardData(text: token!));
                  if (mounted) setState(() => copying = true);
                },
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: pending ? null : () => Navigator.pop(context),
          child: Text(token == null ? t.console.cancel : t.console.close),
        ),
        if (token == null)
          FilledButton(
            onPressed: !pending && scopes.isNotEmpty && name.trim().isNotEmpty
                ? _create
                : null,
            child: Text(t.console.newKey),
          ),
      ],
    ),
  );
}

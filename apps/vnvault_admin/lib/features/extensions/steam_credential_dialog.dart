import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../core/translations.g.dart';

final _steamIdPattern = RegExp(r'^\d{17}$');
final _apiKeyPattern = RegExp(r'^[a-zA-Z0-9]{1,128}$');
final _usernamePattern = RegExp(r'^[a-zA-Z0-9_][a-zA-Z0-9_.-]{0,63}$');

/// Structured credential form for the bundled `store-steam` extension.
/// Emits `<SteamID64>:<WebApiKey>` when no username is entered (catalog-only),
/// or JSON `{steamId, apiKey, username, os}` for DepotDownloader downloads.
Future<String?> showSteamCredentialDialog(
  BuildContext context, {
  required String title,
  required String description,
}) => showDialog<String>(
  context: context,
  builder: (_) =>
      _SteamCredentialDialog(title: title, description: description),
);

class _SteamCredentialDialog extends StatefulWidget {
  const _SteamCredentialDialog({
    required this.title,
    required this.description,
  });

  final String title;
  final String description;

  @override
  State<_SteamCredentialDialog> createState() => _SteamCredentialDialogState();
}

class _SteamCredentialDialogState extends State<_SteamCredentialDialog> {
  final _formKey = GlobalKey<FormState>();
  String _steamId = '';
  String _apiKey = '';
  String _username = '';
  String _operatingSystem = 'windows';

  void _accept() {
    if (!_formKey.currentState!.validate()) return;
    final steamId = _steamId.trim();
    final apiKey = _apiKey.trim();
    final username = _username.trim();
    if (username.isEmpty) {
      Navigator.pop(context, '$steamId:$apiKey');
    } else {
      Navigator.pop(
        context,
        jsonEncode({
          'steamId': steamId,
          'apiKey': apiKey,
          'username': username,
          'os': _operatingSystem,
        }),
      );
    }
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
              const SizedBox(height: 20),
              TextFormField(
                key: const ValueKey('steam-id'),
                autofocus: true,
                decoration: InputDecoration(labelText: text.steamIdLabel),
                enableSuggestions: false,
                autocorrect: false,
                onChanged: (value) => _steamId = value,
                validator: (value) {
                  final trimmed = value?.trim() ?? '';
                  if (trimmed.isEmpty) return t.common.valueRequired;
                  if (!_steamIdPattern.hasMatch(trimmed)) {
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
                  if (trimmed.isEmpty) return t.common.valueRequired;
                  if (!_apiKeyPattern.hasMatch(trimmed)) {
                    return text.steamApiKeyInvalid;
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('steam-username'),
                decoration: InputDecoration(labelText: text.steamUsernameLabel),
                enableSuggestions: false,
                autocorrect: false,
                onChanged: (value) => _username = value,
                validator: (value) {
                  final trimmed = value?.trim() ?? '';
                  if (trimmed.isEmpty) return null;
                  if (!_usernamePattern.hasMatch(trimmed)) {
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

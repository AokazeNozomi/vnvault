import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/origins.dart';
import '../../core/platform.dart';
import '../../i18n/strings.g.dart';

enum UnlockAction { initialize, connect, offline, changeServer }

class UnlockForm extends StatefulWidget {
  const UnlockForm({
    required this.configured,
    required this.onUnlock,
    required this.onCancel,
    super.key,
  });
  final Future<bool> Function() configured;
  final Future<void> Function(UnlockAction, Uri?, String, String) onUnlock;
  final VoidCallback onCancel;
  @override
  State<UnlockForm> createState() => _UnlockFormState();
}

class _UnlockFormState extends State<UnlockForm> {
  final _pass = TextEditingController(),
      _token = TextEditingController(),
      _server = TextEditingController();
  bool? _configured;
  bool _busy = false;
  bool _failed = false;
  bool _changeServer = false;
  bool get _existingDesktop => _configured == true && isDesktop;

  @override
  void initState() {
    super.initState();
    _loadConfigured();
  }

  void _loadConfigured() {
    widget.configured().then(
      (value) {
        if (mounted) setState(() => _configured = value);
      },
      onError: (Object _) {
        if (mounted) setState(() => _failed = true);
      },
    );
  }

  void _retryConfigured() {
    setState(() {
      _configured = null;
      _failed = false;
    });
    _loadConfigured();
  }

  @override
  void dispose() {
    _pass.dispose();
    _token.dispose();
    _server.dispose();
    super.dispose();
  }

  Future<void> _submit({bool offline = false}) async {
    if (_busy || _configured == null) return;
    if (offline && (!_existingDesktop || _changeServer)) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final action = !_configured!
          ? UnlockAction.initialize
          : _changeServer
          ? UnlockAction.changeServer
          : offline
          ? UnlockAction.offline
          : UnlockAction.connect;
      final address = _configured! && !_changeServer
          ? null
          : parseServerOrigin(_server.text);
      final pass = _pass.text, token = offline ? '' : _token.text.trim();
      _pass.clear();
      _token.clear();
      if ((!Platform.isIOS && pass.isEmpty) || (!offline && token.isEmpty)) {
        throw const FormatException();
      }
      await widget.onUnlock(action, address, token, pass);
    } on Object {
      _failed = true;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 390),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_existingDesktop)
                  CheckboxListTile(
                    title: Text(context.t.changeServer),
                    value: _changeServer,
                    onChanged: _busy
                        ? null
                        : (value) {
                            setState(() {
                              _changeServer = value ?? false;
                              _server.clear();
                              _token.clear();
                              _failed = false;
                            });
                          },
                    contentPadding: EdgeInsets.zero,
                  ),
                if (_configured == false || _changeServer) ...[
                  TextField(
                    controller: _server,
                    enabled: !_busy,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: InputDecoration(
                      labelText: context.t.serverAddress,
                      helperText: _changeServer
                          ? context.t.changeServerHelp
                          : null,
                    ),
                  ),
                  const SizedBox(height: 16),
                ],
                TextField(
                  controller: _token,
                  autofocus: true,
                  enabled: !_busy,
                  autocorrect: false,
                  obscureText: true,
                  enableSuggestions: false,
                  onSubmitted: Platform.isIOS ? (_) => _submit() : null,
                  decoration: InputDecoration(labelText: context.t.accessToken),
                ),
                if (!Platform.isIOS) ...[
                  const SizedBox(height: 16),
                  TextField(
                    controller: _pass,
                    enabled: !_busy,
                    autocorrect: false,
                    obscureText: true,
                    enableSuggestions: false,
                    onSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      labelText: context.t.passphrase,
                      helperText: _configured == false
                          ? (Platform.isWindows
                                ? context.t.asciiMinimum
                                : context.t.lengthMinimum)
                          : null,
                    ),
                  ),
                ],
                if (_failed) Text(context.t.openFailure),
                const SizedBox(height: 20),
                if (_configured == null && _failed)
                  OutlinedButton(
                    onPressed: _busy ? null : _retryConfigured,
                    child: Text(context.t.retry),
                  ),
                FilledButton(
                  onPressed: _busy || _configured == null ? null : _submit,
                  child: Text(context.t.connect),
                ),
                if (_existingDesktop && !_changeServer)
                  TextButton(
                    onPressed: _busy ? null : () => _submit(offline: true),
                    child: Text(context.t.openOffline),
                  ),
                TextButton(
                  onPressed: _busy ? null : widget.onCancel,
                  child: Text(context.t.cancel),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

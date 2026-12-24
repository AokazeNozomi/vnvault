import 'dart:io';

import 'package:adaptive_fold_kit/adaptive_fold_kit.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/art.dart';
import '../../i18n/strings.g.dart';
import 'connection_controller.dart';

class ConnectForm extends StatefulWidget {
  const ConnectForm({required this.last, required this.onConnect, super.key});
  final File last;
  final Future<void> Function(Uri, String, String) onConnect;
  @override
  State<ConnectForm> createState() => _ConnectFormState();
}

class _ConnectFormState extends State<ConnectForm> {
  final _server = TextEditingController(),
      _token = TextEditingController(),
      _profile = TextEditingController(text: 'Player');
  String? _error;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    try {
      final lines = await widget.last.readAsLines();
      if (mounted && _server.text.isEmpty && lines.isNotEmpty) {
        _server.text = lines.first;
        if (lines.length > 1) _profile.text = lines[1];
      }
    } on FileSystemException {
      // First use.
    }
  }

  @override
  void dispose() {
    _token.dispose();
    _server.dispose();
    _profile.dispose();
    super.dispose();
  }

  Future<void> _submit(bool offline) async {
    if (_busy) return;
    if (_profile.text.trim().isEmpty ||
        (_token.text.trim().isEmpty && !offline)) {
      setState(
        () => _error = 'Enter a profile and access token, or open offline.',
      );
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final uri = serverOrigin(_server.text);
      final token = offline ? '' : _token.text.trim();
      _token.clear();
      await widget.onConnect(uri, token, _profile.text.trim());
    } on FormatException {
      _error = 'Use an HTTPS server address without query parameters.';
    } on Object {
      if (mounted) _error = context.t.error;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final compact = AdaptiveLayoutSpec.of(context).usesBottomDock;
    final welcome = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Row(
          children: [
            Icon(Icons.auto_stories_rounded, color: accent, size: 34),
            SizedBox(width: 12),
            Text(
              'VNVault',
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w700,
                letterSpacing: -.8,
              ),
            ),
          ],
        ),
        SizedBox(height: compact ? 22 : 124),
        Text(
          'Your visual novel\nlibrary',
          style: TextStyle(
            fontSize: compact ? 35 : 52,
            height: 1.05,
            fontWeight: FontWeight.w700,
            letterSpacing: -1.6,
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'Install on this device or stream from your host.',
          style: TextStyle(fontSize: 16, height: 1.5),
        ),
      ],
    );
    final form = GlassContainer(
      padding: const EdgeInsets.all(28),
      tintColor: const Color(0xdd11172a),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Open a library',
            style: Theme.of(context).textTheme.headlineSmall
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 22),
          TextField(
            controller: _server,
            autofocus: true,
            enabled: !_busy,
            keyboardType: TextInputType.url,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Server address',
              hintText: 'https://library.example.org',
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _profile,
            enabled: !_busy,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Local profile',
              helperText: 'Use a separate profile for each account.',
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _token,
            enabled: !_busy,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            onSubmitted: (_) => _submit(false),
            decoration: const InputDecoration(
              labelText: 'Access token',
              helperText: 'Kept in memory for this session.',
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _error!,
                style: const TextStyle(color: Color(0xffffc0ba)),
              ),
            ),
          const SizedBox(height: 22),
          FilledButton.icon(
            onPressed: _busy ? null : () => _submit(false),
            icon: const Icon(Icons.arrow_forward_rounded),
            label: Text(context.t.connect),
          ),
          TextButton(
            onPressed: _busy ? null : () => _submit(true),
            child: const Text('Open offline'),
          ),
        ],
      ),
    );
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const CustomPaint(painter: Dusk()),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xdf070a17), Color(0x48070a17)],
              ),
            ),
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(compact ? 18 : 48),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1100),
                  child: compact
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [welcome, const SizedBox(height: 26), form],
                        )
                      : Row(
                          children: [
                            Expanded(child: welcome),
                            const SizedBox(width: 24),
                            Expanded(child: form),
                          ],
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class UnlockForm extends StatefulWidget {
  const UnlockForm({
    required this.configured,
    required this.onUnlock,
    required this.onCancel,
    super.key,
  });
  final Future<bool> Function() configured;
  final Future<void> Function(Uri?, String, String) onUnlock;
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
  @override
  void initState() {
    super.initState();
    widget.configured().then(
      (value) {
        if (mounted) setState(() => _configured = value);
      },
      onError: (Object _) {
        if (mounted) setState(() => _failed = true);
      },
    );
  }

  @override
  void dispose() {
    _pass.dispose();
    _token.dispose();
    _server.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || _configured == null) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final address = _configured! ? null : serverOrigin(_server.text);
      final pass = _pass.text, token = _token.text.trim();
      _pass.clear();
      _token.clear();
      if ((!Platform.isIOS && pass.isEmpty) || token.isEmpty) {
        throw const FormatException();
      }
      await widget.onUnlock(address, token, pass);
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
                if (_configured == false) ...[
                  TextField(
                    controller: _server,
                    enabled: !_busy,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      labelText: 'Server address',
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
                  decoration: const InputDecoration(labelText: 'Access token'),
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
                      labelText: 'Passphrase',
                      helperText: _configured == false
                          ? (Platform.isWindows
                                ? 'At least 12 printable ASCII characters'
                                : 'At least 12 characters')
                          : null,
                    ),
                  ),
                ],
                if (_failed) const Text('Unable to open library.'),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: _busy || _configured == null ? null : _submit,
                  child: Text(context.t.connect),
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

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/external_links.dart';
import '../../core/origins.dart';
import '../../core/theme.dart';
import '../../i18n/strings.g.dart';
import 'auth_controller.dart';
import 'auth_model.dart';

enum _ConnectMethod { sso, password }

/// Native server connection modal using PKCE SSO Device Pairing (with `302`
/// forward-auth handoff fallback) or Username & Password.
/// Never renders an access-token login field.
class ConnectServerDialog extends StatefulWidget {
  const ConnectServerDialog({
    required this.auth,
    this.initialServer,
    this.onConnected,
    this.openBrowser,
    super.key,
  });

  final AuthController auth;
  final String? initialServer;
  final VoidCallback? onConnected;
  final Future<bool> Function(String url)? openBrowser;

  static Future<bool?> show(
    BuildContext context, {
    required AuthController auth,
    String? initialServer,
    Future<bool> Function(String url)? openBrowser,
  }) => showDialog<bool>(
    context: context,
    builder: (context) => ConnectServerDialog(
      auth: auth,
      initialServer: initialServer,
      openBrowser: openBrowser,
      onConnected: () => Navigator.of(context).pop(true),
    ),
  );

  @override
  State<ConnectServerDialog> createState() => _ConnectServerDialogState();
}

class _ConnectServerDialogState extends State<ConnectServerDialog> {
  late final _server = TextEditingController(text: widget.initialServer ?? '');
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _handoffCode = TextEditingController();
  _ConnectMethod _method = _ConnectMethod.sso;
  Timer? _pollTimer;
  bool _polling = false;
  bool _didComplete = false;
  String? _localError;

  @override
  void initState() {
    super.initState();
    widget.auth.addListener(_onAuthChanged);
  }

  void _onAuthChanged() {
    if (!mounted) return;
    final state = widget.auth.state;
    if (state.isConnected && !_didComplete) {
      _didComplete = true;
      _stopPolling();
      widget.onConnected?.call();
      return;
    }
    if (state.pairing == null) _stopPolling();
    setState(() {});
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
    _polling = false;
  }

  void _startPolling(DevicePairingSession pairing) {
    _stopPolling();
    final interval = pairing.interval.inMilliseconds < 500
        ? const Duration(milliseconds: 500)
        : pairing.interval;
    _pollTimer = Timer.periodic(interval, (_) async {
      if (!mounted || _polling) return;
      final active = widget.auth.state.pairing;
      if (active == null || active.handoff) {
        _stopPolling();
        return;
      }
      if (active.isExpired(DateTime.now())) {
        _stopPolling();
        widget.auth.cancelPairing();
        if (mounted) setState(() => _localError = context.t.pairingExpired);
        return;
      }
      _polling = true;
      try {
        await widget.auth.pollDevicePairing();
      } finally {
        _polling = false;
      }
    });
  }

  Future<void> _openUrl(Uri uri) async {
    final opener = widget.openBrowser ?? openExternalUrl;
    await opener(uri.toString());
  }

  Uri? _parseOrigin() {
    try {
      return parseServerOrigin(_server.text);
    } on FormatException {
      setState(() => _localError = context.t.authServerRequired);
      return null;
    }
  }

  Future<void> _startSso() async {
    final origin = _parseOrigin();
    if (origin == null) return;
    setState(() => _localError = null);
    final pairing = await widget.auth.startDevicePairing(origin);
    if (!mounted || pairing == null) return;
    final launchUri = pairing.handoff
        ? pairing.handoffUri
        : pairing.verificationUri;
    if (launchUri != null) {
      unawaited(_openUrl(launchUri));
    }
    if (!pairing.handoff) {
      _startPolling(pairing);
    }
  }

  Future<void> _verifyHandoff() async {
    final code = _handoffCode.text.trim();
    if (code.isEmpty) {
      setState(() => _localError = context.t.pairingFailed);
      return;
    }
    setState(() => _localError = null);
    await widget.auth.completeHandoff(code);
  }

  Future<void> _signInPassword() async {
    final origin = _parseOrigin();
    if (origin == null) return;
    final user = _username.text.trim();
    final pass = _password.text;
    if (user.isEmpty || pass.isEmpty) {
      setState(() => _localError = context.t.authLoginFailed);
      return;
    }
    setState(() => _localError = null);
    final ok = await widget.auth.signInWithPassword(origin, user, pass);
    if (mounted && ok) {
      _password.clear();
    }
  }

  String? _errorMessage(BuildContext context, String? code) {
    if (_localError != null) return _localError;
    if (code == null || code.isEmpty) return null;
    final t = context.t;
    return switch (code) {
      'pairing_denied' => t.pairingDenied,
      'login_failed' => t.authLoginFailed,
      _ => t.pairingFailed,
    };
  }

  @override
  void dispose() {
    _stopPolling();
    widget.auth.removeListener(_onAuthChanged);
    _server.dispose();
    _username.dispose();
    _password.dispose();
    _handoffCode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final t = context.t;
    final state = widget.auth.state;
    final pairing = state.pairing;
    final error = _errorMessage(context, state.error);

    return AlertDialog(
      backgroundColor: colors.elevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.hairline),
      ),
      title: Text(
        t.connectServer,
        style: TextStyle(color: colors.ink, fontWeight: FontWeight.w700),
      ),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (pairing == null) ...[
                TextField(
                  controller: _server,
                  autofocus: true,
                  enabled: !state.busy,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: TextInputAction.next,
                  decoration: InputDecoration(
                    labelText: t.serverAddress,
                    hintText: 'https://library.example.org',
                  ),
                ),
                const SizedBox(height: 16),
                SegmentedButton<_ConnectMethod>(
                  segments: [
                    ButtonSegment(
                      value: _ConnectMethod.sso,
                      label: Text(t.signInWithBrowser, maxLines: 1),
                    ),
                    ButtonSegment(
                      value: _ConnectMethod.password,
                      label: Text(t.username, maxLines: 1),
                    ),
                  ],
                  selected: {_method},
                  showSelectedIcon: false,
                  onSelectionChanged: state.busy
                      ? null
                      : (next) => setState(() {
                          _method = next.first;
                          _localError = null;
                        }),
                ),
                const SizedBox(height: 16),
                if (_method == _ConnectMethod.password) ...[
                  TextField(
                    controller: _username,
                    enabled: !state.busy,
                    autocorrect: false,
                    enableSuggestions: false,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(labelText: t.username),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _password,
                    enabled: !state.busy,
                    obscureText: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    onSubmitted: (_) => _signInPassword(),
                    decoration: InputDecoration(labelText: t.password),
                  ),
                ],
              ] else if (pairing.handoff) ...[
                Text(
                  t.pairingCodePrompt,
                  style: TextStyle(color: colors.muted, fontSize: 13.5),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _handoffCode,
                  autofocus: true,
                  enabled: !state.busy,
                  autocorrect: false,
                  enableSuggestions: false,
                  textCapitalization: TextCapitalization.characters,
                  onSubmitted: (_) => _verifyHandoff(),
                  decoration: InputDecoration(
                    labelText: t.pairingUserCodeLabel,
                  ),
                ),
                if (pairing.handoffUri != null) ...[
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => _openUrl(pairing.handoffUri!),
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: Text(t.pairingOpenBrowser),
                    ),
                  ),
                ],
              ] else ...[
                Text(
                  t.pairingWaiting,
                  style: TextStyle(color: colors.muted, fontSize: 13.5),
                ),
                const SizedBox(height: 14),
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: colors.hairline),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    child: SelectableText(
                      pairing.userCode ?? '',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: colors.ink,
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 3,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
                if (pairing.verificationUri != null) ...[
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => _openUrl(pairing.verificationUri!),
                      icon: const Icon(Icons.open_in_new_rounded, size: 16),
                      label: Text(t.pairingOpenBrowser),
                    ),
                  ),
                ],
              ],
              if (error != null) ...[
                const SizedBox(height: 12),
                Text(
                  error,
                  style: TextStyle(color: colors.statusError, fontSize: 13),
                ),
              ],
              if (state.busy) ...[
                const SizedBox(height: 12),
                const LinearProgressIndicator(),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            if (pairing != null) {
              _stopPolling();
              widget.auth.cancelPairing();
            } else {
              Navigator.of(context).pop(false);
            }
          },
          child: Text(t.cancel),
        ),
        if (pairing == null)
          FilledButton(
            onPressed: state.busy
                ? null
                : _method == _ConnectMethod.sso
                ? _startSso
                : _signInPassword,
            child: Text(
              _method == _ConnectMethod.sso ? t.signInWithBrowser : t.signIn,
            ),
          )
        else if (pairing.handoff)
          FilledButton(
            onPressed: state.busy ? null : _verifyHandoff,
            child: Text(t.pairingVerifyCode),
          ),
      ],
    );
  }
}

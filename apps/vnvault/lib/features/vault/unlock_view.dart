import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/external_links.dart';
import '../../core/origins.dart';
import '../../core/platform.dart';
import '../../core/theme.dart';
import '../../i18n/strings.g.dart';
import '../auth/auth_controller.dart';
import '../auth/auth_model.dart';
import '../auth/session_token_store.dart';

enum UnlockAction { initialize, connect, offline, changeServer }

enum _VaultAuthMethod { sso, password }

/// Ephemeral in-memory store ensuring Private Vault authentication NEVER
/// touches `SessionTokenStore` on disk or keychain.
final class _NoopSessionTokenStore implements SessionTokenStore {
  const _NoopSessionTokenStore();

  @override
  Future<String?> read(Uri origin) async => null;

  @override
  Future<void> write(Uri origin, String token) async {}

  @override
  Future<void> delete(Uri origin) async {}

  @override
  Future<Uri?> readLastOrigin() async => null;

  @override
  Future<void> writeLastOrigin(Uri origin) async {}

  @override
  Future<void> clearLastOrigin() async {}
}

class UnlockForm extends StatefulWidget {
  const UnlockForm({
    required this.configured,
    required this.onUnlock,
    required this.onCancel,
    this.authFactory,
    this.openBrowser,
    super.key,
  });

  final Future<bool> Function() configured;
  final Future<void> Function(UnlockAction, Uri?, String, String) onUnlock;
  final VoidCallback onCancel;

  /// Optional test hook creating the ephemeral [AuthController]. Always
  /// receives a no-op [SessionTokenStore] so Private Vault auth never writes
  /// to persistent session storage.
  final AuthController Function(SessionTokenStore ephemeralStore)? authFactory;
  final Future<bool> Function(String url)? openBrowser;

  @override
  State<UnlockForm> createState() => _UnlockFormState();
}

class _UnlockFormState extends State<UnlockForm> {
  final _pass = TextEditingController();
  final _server = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _handoffCode = TextEditingController();

  late final AuthController _ephemeralAuth =
      widget.authFactory?.call(const _NoopSessionTokenStore()) ??
      AuthController(
        tokenStore: const _NoopSessionTokenStore(),
        webOverride: false,
      );

  _VaultAuthMethod _method = _VaultAuthMethod.password;
  Timer? _pollTimer;
  bool _polling = false;
  bool? _configured;
  bool _busy = false;
  bool _failed = false;
  bool _changeServer = false;
  bool _awaitingSsoUnlock = false;

  bool get _existingDesktop => _configured == true && isDesktop;
  bool get _needsExplicitServer => _configured == false || _changeServer;

  @override
  void initState() {
    super.initState();
    _ephemeralAuth.addListener(_onAuthChanged);
    _loadConfigured();
  }

  void _onAuthChanged() {
    if (!mounted) return;
    final state = _ephemeralAuth.state;
    if (_awaitingSsoUnlock &&
        state.isConnected &&
        state.token != null &&
        state.token!.isNotEmpty) {
      _awaitingSsoUnlock = false;
      _stopPolling();
      final token = state.token!;
      final origin = state.origin;
      unawaited(_finishUnlock(token, origin));
      return;
    }
    if (state.pairing == null) _stopPolling();
    setState(() {});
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
      final active = _ephemeralAuth.state.pairing;
      if (active == null || active.handoff) {
        _stopPolling();
        return;
      }
      if (active.isExpired(DateTime.now())) {
        _stopPolling();
        _ephemeralAuth.cancelPairing();
        if (mounted) setState(() => _failed = true);
        return;
      }
      _polling = true;
      try {
        await _ephemeralAuth.pollDevicePairing();
      } finally {
        _polling = false;
      }
    });
  }

  Future<void> _openUrl(Uri uri) async {
    final opener = widget.openBrowser ?? openExternalUrl;
    await opener(uri.toString());
  }

  @override
  void dispose() {
    _stopPolling();
    _ephemeralAuth.removeListener(_onAuthChanged);
    _ephemeralAuth.dispose();
    _pass.dispose();
    _server.dispose();
    _username.dispose();
    _password.dispose();
    _handoffCode.dispose();
    super.dispose();
  }

  Future<void> _finishUnlock(String token, Uri? authOrigin) async {
    if (_configured == null) return;
    final action = !_configured!
        ? UnlockAction.initialize
        : _changeServer
        ? UnlockAction.changeServer
        : UnlockAction.connect;
    final address = _needsExplicitServer ? authOrigin : null;
    final pass = _pass.text;
    _pass.clear();
    _password.clear();
    if (!isIOS && pass.isEmpty) {
      if (mounted) {
        setState(() {
          _busy = false;
          _failed = true;
        });
      }
      return;
    }
    try {
      await widget.onUnlock(action, address, token, pass);
    } on Object {
      if (mounted) _failed = true;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submit({bool offline = false}) async {
    if (_busy || _configured == null) return;
    if (offline && (!_existingDesktop || _changeServer)) return;
    if (!offline &&
        _ephemeralAuth.state.pairing != null &&
        !_ephemeralAuth.state.pairing!.handoff) {
      return;
    }
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      if (offline) {
        final pass = _pass.text;
        _pass.clear();
        _password.clear();
        if (!isIOS && pass.isEmpty) throw const FormatException();
        await widget.onUnlock(UnlockAction.offline, null, '', pass);
        return;
      }

      if (!isIOS && _pass.text.isEmpty) throw const FormatException();
      final origin = parseServerOrigin(_server.text);

      if (_method == _VaultAuthMethod.sso) {
        final pairing = _ephemeralAuth.state.pairing;
        if (pairing != null && pairing.handoff) {
          _awaitingSsoUnlock = true;
          final ok = await _ephemeralAuth.completeHandoff(
            _handoffCode.text.trim(),
          );
          if (!ok && mounted) {
            _awaitingSsoUnlock = false;
            setState(() {
              _busy = false;
              _failed = true;
            });
          }
          return;
        }
        _awaitingSsoUnlock = true;
        final started = await _ephemeralAuth.startDevicePairing(origin);
        if (!mounted) return;
        if (started == null) {
          _awaitingSsoUnlock = false;
          setState(() {
            _busy = false;
            _failed = true;
          });
          return;
        }
        final launchUri = started.handoff
            ? started.handoffUri
            : started.verificationUri;
        if (launchUri != null) unawaited(_openUrl(launchUri));
        if (!started.handoff) _startPolling(started);
        setState(() => _busy = false);
        return;
      }

      final user = _username.text.trim();
      final pass = _password.text;
      if (user.isEmpty || pass.isEmpty) throw const FormatException();
      final ok = await _ephemeralAuth.signInWithPassword(origin, user, pass);
      if (!ok) {
        if (mounted) {
          setState(() {
            _busy = false;
            _failed = true;
          });
        }
        return;
      }
      final token = _ephemeralAuth.state.token ?? '';
      if (token.isEmpty) throw const FormatException();
      await _finishUnlock(token, origin);
    } on Object {
      if (mounted) {
        setState(() {
          _busy = false;
          _failed = true;
        });
      }
    } finally {
      if (mounted && _method != _VaultAuthMethod.sso && _busy) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final t = context.t;
    final pairing = _ephemeralAuth.state.pairing;
    final pollingStandardSso = pairing != null && !pairing.handoff;
    final disabled = _busy || _ephemeralAuth.state.busy;

    return Scaffold(
      backgroundColor: colors.canvas,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Material(
                color: colors.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(color: colors.hairline),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_existingDesktop) ...[
                        CheckboxListTile(
                          title: Text(t.changeServer),
                          value: _changeServer,
                          onChanged: disabled
                              ? null
                              : (value) {
                                  _stopPolling();
                                  _ephemeralAuth.cancelPairing();
                                  setState(() {
                                    _changeServer = value ?? false;
                                    _server.clear();
                                    _failed = false;
                                  });
                                },
                          contentPadding: EdgeInsets.zero,
                        ),
                        const SizedBox(height: 8),
                      ],
                      TextField(
                        controller: _server,
                        autofocus: true,
                        enabled: !disabled && pairing == null,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        enableSuggestions: false,
                        textInputAction: TextInputAction.next,
                        decoration: InputDecoration(
                          labelText: t.serverAddress,
                          helperText: _changeServer
                              ? t.changeServerHelp
                              : _needsExplicitServer
                              ? null
                              : t.vaultServerHelp,
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (pairing == null) ...[
                        SegmentedButton<_VaultAuthMethod>(
                          segments: [
                            ButtonSegment(
                              value: _VaultAuthMethod.password,
                              label: Text(t.username, maxLines: 1),
                            ),
                            ButtonSegment(
                              value: _VaultAuthMethod.sso,
                              label: Text(t.signInWithBrowser, maxLines: 1),
                            ),
                          ],
                          selected: {_method},
                          showSelectedIcon: false,
                          onSelectionChanged: disabled
                              ? null
                              : (next) => setState(() {
                                  _method = next.first;
                                  _failed = false;
                                }),
                        ),
                        const SizedBox(height: 14),
                        if (_method == _VaultAuthMethod.password) ...[
                          TextField(
                            controller: _username,
                            enabled: !disabled,
                            autocorrect: false,
                            enableSuggestions: false,
                            textInputAction: TextInputAction.next,
                            decoration: InputDecoration(labelText: t.username),
                          ),
                          const SizedBox(height: 12),
                          TextField(
                            controller: _password,
                            enabled: !disabled,
                            autocorrect: false,
                            obscureText: true,
                            enableSuggestions: false,
                            onSubmitted: isIOS ? (_) => _submit() : null,
                            decoration: InputDecoration(labelText: t.password),
                          ),
                        ],
                      ] else if (pairing.handoff) ...[
                        Text(
                          t.pairingCodePrompt,
                          style: TextStyle(color: colors.muted, fontSize: 13),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _handoffCode,
                          autofocus: true,
                          enabled: !disabled,
                          autocorrect: false,
                          enableSuggestions: false,
                          textCapitalization: TextCapitalization.characters,
                          onSubmitted: (_) => _submit(),
                          decoration: InputDecoration(
                            labelText: t.pairingUserCodeLabel,
                          ),
                        ),
                      ] else ...[
                        Text(
                          t.pairingWaiting,
                          style: TextStyle(color: colors.muted, fontSize: 13),
                        ),
                        const SizedBox(height: 10),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: colors.elevated,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: colors.hairline),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            child: SelectableText(
                              pairing.userCode ?? '',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: colors.ink,
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 2.5,
                              ),
                            ),
                          ),
                        ),
                      ],
                      if (!isIOS) ...[
                        const SizedBox(height: 14),
                        TextField(
                          controller: _pass,
                          enabled: !disabled,
                          autocorrect: false,
                          obscureText: true,
                          enableSuggestions: false,
                          onSubmitted: (_) => _submit(),
                          decoration: InputDecoration(
                            labelText: t.passphrase,
                            helperText: _configured == false
                                ? (isWindows
                                      ? t.asciiMinimum
                                      : t.lengthMinimum)
                                : null,
                          ),
                        ),
                      ],
                      if (_failed) ...[
                        const SizedBox(height: 12),
                        Text(
                          t.openFailure,
                          style: TextStyle(
                            color: colors.statusError,
                            fontSize: 13,
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      if (_configured == null && _failed) ...[
                        OutlinedButton(
                          onPressed: disabled ? null : _retryConfigured,
                          child: Text(t.retry),
                        ),
                        const SizedBox(height: 8),
                      ],
                      FilledButton(
                        onPressed:
                            disabled || _configured == null || pollingStandardSso
                            ? null
                            : _submit,
                        child: Text(
                          pairing?.handoff == true
                              ? t.pairingVerifyCode
                              : _method == _VaultAuthMethod.sso &&
                                    pairing == null
                              ? t.signInWithBrowser
                              : t.connect,
                        ),
                      ),
                      if (_existingDesktop && !_changeServer) ...[
                        const SizedBox(height: 4),
                        TextButton(
                          onPressed: disabled
                              ? null
                              : () => _submit(offline: true),
                          child: Text(t.openOffline),
                        ),
                      ],
                      TextButton(
                        onPressed: disabled
                            ? null
                            : () {
                                _stopPolling();
                                _ephemeralAuth.cancelPairing();
                                widget.onCancel();
                              },
                        child: Text(t.cancel),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

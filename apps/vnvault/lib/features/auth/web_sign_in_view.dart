import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../core/web_navigation.dart';
import '../../i18n/strings.g.dart';
import 'auth_controller.dart';
import 'auth_model.dart';

String? friendlyAuthError(BuildContext context, String? code) {
  if (code == null || code.isEmpty) return null;
  final t = context.t;
  return switch (code) {
    'oidc_denied' => t.authOidcDenied,
    'oidc_forbidden' => t.authOidcForbidden,
    'oidc_failed' => t.authOidcFailed,
    'login_failed' => t.authLoginFailed,
    'setup_failed' => t.authSetupFailed,
    'status_failed' => t.authStatusFailed,
    _ => t.error,
  };
}

/// Centered neutral sign-in / first-run setup screen for Web clients.
/// Uses same-origin HttpOnly cookies and never renders an access-token field.
class WebSignInView extends StatefulWidget {
  const WebSignInView({
    required this.auth,
    this.pairingParams = const {},
    this.onNavigate,
    super.key,
  });

  final AuthController auth;
  final Map<String, String> pairingParams;
  final void Function(Uri uri)? onNavigate;

  @override
  State<WebSignInView> createState() => _WebSignInViewState();
}

class _WebSignInViewState extends State<WebSignInView> {
  final _username = TextEditingController();
  final _password = TextEditingController();
  bool _showLocalForm = false;
  bool _didAutoRedirect = false;
  String? _localError;

  @override
  void initState() {
    super.initState();
    widget.auth.addListener(_handleAuthChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeAutoRedirect());
  }

  @override
  void didUpdateWidget(WebSignInView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.auth != widget.auth) {
      oldWidget.auth.removeListener(_handleAuthChanged);
      widget.auth.addListener(_handleAuthChanged);
    }
  }

  void _handleAuthChanged() {
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeAutoRedirect());
  }

  void _maybeAutoRedirect() {
    if (!mounted || _didAutoRedirect) return;
    final state = widget.auth.state;
    final status = state.capabilities;
    if (status == null ||
        state.isConnected ||
        state.autoLoginSuppressed ||
        status.setupRequired ||
        status.mode != 'oidc' ||
        !status.autoLogin) {
      return;
    }
    _didAutoRedirect = true;
    _navigate(widget.auth.oidcLoginUri(pairingParams: widget.pairingParams));
  }

  void _navigate(Uri uri) {
    final handler = widget.onNavigate;
    if (handler != null) {
      handler(uri);
    } else {
      navigateSameOrigin(uri);
    }
  }

  @override
  void dispose() {
    widget.auth.removeListener(_handleAuthChanged);
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submitLocal(AuthStatus status) async {
    final user = _username.text.trim();
    final pass = _password.text;
    if (user.isEmpty || pass.isEmpty) {
      setState(() => _localError = context.t.authLoginFailed);
      return;
    }
    if (status.setupRequired && pass.length < 12) {
      setState(() => _localError = context.t.passwordMinimum);
      return;
    }
    setState(() => _localError = null);
    final ok = status.setupRequired
        ? await widget.auth.setupLocal(user, pass)
        : await widget.auth.loginLocal(user, pass);
    if (mounted && ok) {
      _password.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final t = context.t;
    final state = widget.auth.state;
    final status = state.capabilities;
    final error = _localError ?? friendlyAuthError(context, state.error);

    Widget body;
    if (status == null) {
      body = state.busy
          ? const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: CircularProgressIndicator(),
              ),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (error != null) ...[
                  Text(
                    error,
                    style: TextStyle(color: colors.statusError, fontSize: 13.5),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),
                ],
                FilledButton(
                  autofocus: true,
                  onPressed: widget.auth.refreshStatus,
                  child: Text(t.retry),
                ),
              ],
            );
    } else if (status.setupRequired) {
      body = _buildCredentialsForm(
        context,
        status: status,
        submitLabel: t.createAdminAccount,
        passwordHelper: t.passwordMinimum,
        error: error,
        busy: state.busy,
      );
    } else if (status.mode == 'oidc') {
      final provider = status.providerName?.trim();
      final ssoLabel = provider != null && provider.isNotEmpty
          ? t.signInWith(provider: provider)
          : t.signInWithBrowser;
      body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (error != null) ...[
            _ErrorBanner(message: error),
            const SizedBox(height: 16),
          ],
          FilledButton.icon(
            autofocus: !_showLocalForm,
            onPressed: state.busy
                ? null
                : () => _navigate(
                    widget.auth.oidcLoginUri(
                      pairingParams: widget.pairingParams,
                    ),
                  ),
            icon: const Icon(Icons.login_rounded, size: 18),
            label: Text(ssoLabel),
          ),
          if (status.allowLocalFallback) ...[
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(child: Divider(color: colors.hairline)),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: TextButton(
                    onPressed: state.busy
                        ? null
                        : () => setState(() {
                            _showLocalForm = !_showLocalForm;
                            _localError = null;
                          }),
                    child: Text(
                      t.useUsernamePassword,
                      style: TextStyle(color: colors.muted, fontSize: 12.5),
                    ),
                  ),
                ),
                Expanded(child: Divider(color: colors.hairline)),
              ],
            ),
            if (_showLocalForm) ...[
              const SizedBox(height: 12),
              _buildCredentialsForm(
                context,
                status: status,
                submitLabel: t.signIn,
                error: null,
                busy: state.busy,
              ),
            ],
          ],
        ],
      );
    } else if (status.mode == 'external') {
      body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (error != null) ...[
            _ErrorBanner(message: error),
            const SizedBox(height: 16),
          ],
          Text(
            t.externalProxyNotice,
            style: TextStyle(color: colors.muted, fontSize: 14, height: 1.45),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 20),
          FilledButton(
            autofocus: true,
            onPressed: state.busy ? null : widget.auth.refreshStatus,
            child: Text(t.retry),
          ),
        ],
      );
    } else {
      body = _buildCredentialsForm(
        context,
        status: status,
        submitLabel: t.signIn,
        error: error,
        busy: state.busy,
      );
    }

    return _CenteredAuthCard(
      title: status?.setupRequired == true ? t.createAdminAccount : 'VNVault',
      child: body,
    );
  }

  Widget _buildCredentialsForm(
    BuildContext context, {
    required AuthStatus status,
    required String submitLabel,
    String? passwordHelper,
    required String? error,
    required bool busy,
  }) {
    final t = context.t;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (error != null) ...[
          _ErrorBanner(message: error),
          const SizedBox(height: 16),
        ],
        TextField(
          controller: _username,
          autofocus: true,
          enabled: !busy,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(labelText: t.username),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _password,
          enabled: !busy,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          onSubmitted: (_) => _submitLocal(status),
          decoration: InputDecoration(
            labelText: t.password,
            helperText: passwordHelper,
          ),
        ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: busy ? null : () => _submitLocal(status),
          child: Text(submitLabel),
        ),
      ],
    );
  }
}

/// Web device-pairing approval view for `?pair=1` and `?pair=1&handoff=1`.
class DeviceApproveView extends StatefulWidget {
  const DeviceApproveView({
    required this.auth,
    this.queryParams = const {},
    super.key,
  });

  final AuthController auth;
  final Map<String, String> queryParams;

  @override
  State<DeviceApproveView> createState() => _DeviceApproveViewState();
}

class _DeviceApproveViewState extends State<DeviceApproveView> {
  final _userCode = TextEditingController();
  bool _busy = false;
  String? _error;
  String? _result;
  String? _handoffCode;
  int? _handoffExpiresIn;

  bool get _isHandoff {
    final qp = widget.queryParams;
    return qp['handoff'] == '1' &&
        (qp['deviceName']?.trim().isNotEmpty ?? false) &&
        (qp['codeChallenge']?.trim().isNotEmpty ?? false);
  }

  @override
  void initState() {
    super.initState();
    final prefilled = widget.queryParams['userCode'];
    if (prefilled != null && prefilled.isNotEmpty) {
      _userCode.text = prefilled;
    }
  }

  @override
  void dispose() {
    _userCode.dispose();
    super.dispose();
  }

  Future<void> _generateHandoff() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await widget.auth.createHandoffPairing(
        deviceName: widget.queryParams['deviceName']!.trim(),
        codeChallenge: widget.queryParams['codeChallenge']!.trim(),
      );
      if (!mounted) return;
      setState(() {
        _handoffCode = result.pairingCode;
        _handoffExpiresIn = result.expiresIn;
      });
    } on Object {
      if (mounted) setState(() => _error = context.t.pairingFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _decide(bool approve) async {
    final code = _userCode.text.trim();
    if (_busy || code.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
      _result = null;
    });
    try {
      await widget.auth.authorizeDevice(userCode: code, approve: approve);
      if (!mounted) return;
      setState(
        () => _result = approve
            ? context.t.pairingApproved
            : context.t.pairingDenied,
      );
    } on Object {
      if (mounted) setState(() => _error = context.t.pairingFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final t = context.t;

    if (_isHandoff) {
      final device = widget.queryParams['deviceName']!.trim();
      final issued = _handoffCode;
      return _CenteredAuthCard(
        title: t.pairingHandoffHeading,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error != null) ...[
              _ErrorBanner(message: _error!),
              const SizedBox(height: 16),
            ],
            if (issued != null) ...[
              Text(
                t.pairingCodePrompt,
                style: TextStyle(color: colors.muted, fontSize: 13.5),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.elevated,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colors.hairline),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 14,
                  ),
                  child: SelectableText(
                    issued,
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
              const SizedBox(height: 12),
              Text(
                t.pairingApproved,
                style: TextStyle(color: colors.muted, fontSize: 13),
                textAlign: TextAlign.center,
              ),
              if (_handoffExpiresIn != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    'Expires in ${_handoffExpiresIn}s',
                    style: TextStyle(color: colors.muted, fontSize: 12),
                    textAlign: TextAlign.center,
                  ),
                ),
            ] else ...[
              Text(
                t.pairingHandoffBody(device: device, seconds: 60),
                style: TextStyle(
                  color: colors.muted,
                  fontSize: 14,
                  height: 1.45,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 20),
              FilledButton(
                autofocus: true,
                onPressed: _busy ? null : _generateHandoff,
                child: Text(t.pairingGenerateCode),
              ),
            ],
          ],
        ),
      );
    }

    return _CenteredAuthCard(
      title: t.pairingDeviceHeading,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_error != null) ...[
            _ErrorBanner(message: _error!),
            const SizedBox(height: 16),
          ],
          if (_result != null) ...[
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.elevated,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: colors.hairline),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  _result!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.ink, fontSize: 14),
                ),
              ),
            ),
          ] else ...[
            TextField(
              controller: _userCode,
              autofocus: true,
              enabled: !_busy,
              autocorrect: false,
              enableSuggestions: false,
              textCapitalization: TextCapitalization.characters,
              onSubmitted: (_) => _decide(true),
              decoration: InputDecoration(
                labelText: t.pairingUserCodeLabel,
                hintText: 'ABCD-2345',
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _busy ? null : () => _decide(true),
              child: Text(t.pairingApprove),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: _busy ? null : () => _decide(false),
              child: Text(t.pairingDeny),
            ),
          ],
        ],
      ),
    );
  }
}

class _CenteredAuthCard extends StatelessWidget {
  const _CenteredAuthCard({required this.title, required this.child});

  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Scaffold(
      backgroundColor: colors.canvas,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: colors.hairline),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.auto_stories_rounded,
                            color: colors.ink,
                            size: 24,
                          ),
                          const SizedBox(width: 10),
                          Flexible(
                            child: Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.ink,
                                fontSize: 20,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                      child,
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

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.statusError.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.statusError.withValues(alpha: 0.35)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Text(
          message,
          style: TextStyle(color: colors.statusError, fontSize: 13),
        ),
      ),
    );
  }
}

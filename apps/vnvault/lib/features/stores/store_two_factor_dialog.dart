import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';

import '../../core/theme.dart';
import '../../i18n/strings.g.dart';
import '../../ui/admin_error.dart';
import '../extensions/extensions_model.dart';
import 'stores_model.dart';

/// Prompts for a store two-factor verification code or email magic-link
/// pairing confirmation, keeping the dialog open until verified or expired.
Future<bool> showStoreTwoFactorDialog(
  BuildContext context, {
  required InstalledExtension store,
  required StoreTwoFactorRequired challenge,
  required Future<StoreCredentialSaveResult> Function(String state, String code)
  onVerify,
  required Future<StoreCredentialSaveResult> Function(String state) onPoll,
}) async {
  final verified = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _StoreTwoFactorDialog(
      store: store,
      challenge: challenge,
      onVerify: onVerify,
      onPoll: onPoll,
    ),
  );
  return verified ?? false;
}

class _StoreTwoFactorDialog extends StatefulWidget {
  const _StoreTwoFactorDialog({
    required this.store,
    required this.challenge,
    required this.onVerify,
    required this.onPoll,
  });

  final InstalledExtension store;
  final StoreTwoFactorRequired challenge;
  final Future<StoreCredentialSaveResult> Function(String state, String code)
  onVerify;
  final Future<StoreCredentialSaveResult> Function(String state) onPoll;

  @override
  State<_StoreTwoFactorDialog> createState() => _StoreTwoFactorDialogState();
}

class _StoreTwoFactorDialogState extends State<_StoreTwoFactorDialog> {
  final _formKey = GlobalKey<FormState>();
  final _codeController = TextEditingController();
  late String _mode;
  late String _state;
  late List<String> _methods;
  late int? _pairingNumber;
  late bool _pending;
  bool _busy = false;
  bool _expired = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _mode = widget.challenge.mode;
    _state = widget.challenge.state;
    _methods = widget.challenge.methods;
    _pairingNumber = widget.challenge.pairingNumber;
    _pending = widget.challenge.mode == 'magic_link' && widget.challenge.pending;
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _runStep(
    Future<StoreCredentialSaveResult> Function() action,
  ) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await action();
      if (!mounted) return;
      switch (result) {
        case StoreCredentialSaved():
          Navigator.pop(context, true);
        case StoreTwoFactorRequired():
          setState(() {
            _busy = false;
            _mode = result.mode;
            _state = result.state;
            _methods = result.methods;
            _pairingNumber = result.pairingNumber;
            _pending = result.mode == 'magic_link' && result.pending;
            _error = null;
          });
      }
    } on Object catch (error) {
      if (!mounted) return;
      final failureCode = badRequestFailureCode(error);
      setState(() {
        _busy = false;
        _pending = false;
        _error = errorReason(error, context.t);
        if (failureCode == DownloadFailureReason.twoFactorExpired.code) {
          _expired = true;
        }
      });
    }
  }

  Future<void> _submitCode() async {
    if (_busy || _expired) return;
    if (!_formKey.currentState!.validate()) return;
    final code = _codeController.text.trim();
    await _runStep(() => widget.onVerify(_state, code));
  }

  Future<void> _pollMagicLink() async {
    if (_busy || _expired) return;
    await _runStep(() => widget.onPoll(_state));
  }

  Widget _buildSpinner() => const SizedBox.square(
    dimension: 16,
    child: CircularProgressIndicator(strokeWidth: 2),
  );

  @override
  Widget build(BuildContext context) {
    final s = context.t;
    final colors = AppColors.of(context);
    final isMagicLink = _mode == 'magic_link';
    final theme = Theme.of(context);
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(
          isMagicLink
              ? s.magicLinkTitle(store: widget.store.name)
              : s.twoFactorTitle(store: widget.store.name),
        ),
        scrollable: true,
        content: SizedBox(
          width: 440,
          child: isMagicLink
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(s.magicLinkHelp),
                    const SizedBox(height: 16),
                    Text(
                      '${_pairingNumber ?? ''}',
                      key: const ValueKey('store-two-factor-pairing-number'),
                      textAlign: TextAlign.center,
                      style: theme.textTheme.displayMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: colors.ink,
                      ),
                    ),
                    if (_pending) ...[
                      const SizedBox(height: 12),
                      Text(
                        s.magicLinkPending,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.muted,
                        ),
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        style: TextStyle(color: colors.statusError),
                      ),
                    ],
                  ],
                )
              : Form(
                  key: _formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        (_methods.contains('app') ||
                                _methods.contains('recovery'))
                            ? s.twoFactorAppHelp
                            : s.twoFactorEmailHelp,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        key: const ValueKey('store-two-factor-code'),
                        controller: _codeController,
                        autofocus: true,
                        enabled: !_busy && !_expired,
                        decoration: InputDecoration(
                          labelText: s.twoFactorCodeLabel,
                        ),
                        enableSuggestions: false,
                        autocorrect: false,
                        validator: (value) => (value?.trim().isEmpty ?? true)
                            ? s.valueRequired
                            : null,
                        onFieldSubmitted: (_) {
                          if (!_busy && !_expired) _submitCode();
                        },
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          _error!,
                          style: TextStyle(color: colors.statusError),
                        ),
                      ],
                    ],
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context, false),
            child: Text(s.cancel),
          ),
          if (isMagicLink)
            FilledButton(
              key: const ValueKey('store-two-factor-poll'),
              onPressed: (_busy || _expired) ? null : _pollMagicLink,
              child: _busy ? _buildSpinner() : Text(s.magicLinkConfirm),
            )
          else
            FilledButton(
              key: const ValueKey('store-two-factor-verify'),
              onPressed: (_busy || _expired) ? null : _submitCode,
              child: _busy ? _buildSpinner() : Text(s.twoFactorVerify),
            ),
        ],
      ),
    );
  }
}

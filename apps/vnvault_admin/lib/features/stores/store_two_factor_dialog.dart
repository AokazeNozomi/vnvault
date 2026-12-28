import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';

import '../../core/extension_models.dart';
import '../../core/translations.g.dart';
import '../../ui/error_reason.dart';
import 'stores_model.dart';

/// Prompts for a store two-factor verification code and keeps the dialog open
/// on invalid codes or locks submission once the challenge expires.
Future<bool> showStoreTwoFactorDialog(
  BuildContext context, {
  required InstalledExtension store,
  required List<String> methods,
  required Future<StoreCredentialSaveResult> Function(String code) onVerify,
}) async {
  final verified = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _StoreTwoFactorDialog(
      store: store,
      methods: methods,
      onVerify: onVerify,
    ),
  );
  return verified ?? false;
}

class _StoreTwoFactorDialog extends StatefulWidget {
  const _StoreTwoFactorDialog({
    required this.store,
    required this.methods,
    required this.onVerify,
  });

  final InstalledExtension store;
  final List<String> methods;
  final Future<StoreCredentialSaveResult> Function(String code) onVerify;

  @override
  State<_StoreTwoFactorDialog> createState() => _StoreTwoFactorDialogState();
}

class _StoreTwoFactorDialogState extends State<_StoreTwoFactorDialog> {
  final _formKey = GlobalKey<FormState>();
  final _codeController = TextEditingController();
  bool _verifying = false;
  bool _expired = false;
  String? _error;

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_verifying || _expired) return;
    if (!_formKey.currentState!.validate()) return;
    final code = _codeController.text.trim();
    setState(() {
      _verifying = true;
      _error = null;
    });
    try {
      final result = await widget.onVerify(code);
      if (!mounted) return;
      switch (result) {
        case StoreCredentialSaved():
          Navigator.pop(context, true);
        case StoreTwoFactorRequired():
          setState(() {
            _verifying = false;
            _error = null;
          });
      }
    } on Object catch (error) {
      if (!mounted) return;
      final failureCode = badRequestFailureCode(error);
      setState(() {
        _verifying = false;
        _error = errorReason(error);
        if (failureCode == DownloadFailureReason.twoFactorExpired.code) {
          _expired = true;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = t.extensions;
    return PopScope(
      canPop: !_verifying,
      child: AlertDialog(
        title: Text(text.twoFactorTitle(store: widget.store.name)),
        scrollable: true,
        content: SizedBox(
          width: 440,
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(text.twoFactorEmailHelp),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('store-two-factor-code'),
                  controller: _codeController,
                  autofocus: true,
                  enabled: !_verifying && !_expired,
                  decoration: InputDecoration(labelText: text.twoFactorCodeLabel),
                  enableSuggestions: false,
                  autocorrect: false,
                  validator: (value) => (value?.trim().isEmpty ?? true)
                      ? t.common.valueRequired
                      : null,
                  onFieldSubmitted: (_) {
                    if (!_verifying && !_expired) _submit();
                  },
                ),
                if (_error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    _error!,
                    style: TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _verifying ? null : () => Navigator.pop(context, false),
            child: Text(t.common.cancel),
          ),
          FilledButton(
            key: const ValueKey('store-two-factor-verify'),
            onPressed: (_verifying || _expired) ? null : _submit,
            child: _verifying
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(text.twoFactorVerify),
          ),
        ],
      ),
    );
  }
}

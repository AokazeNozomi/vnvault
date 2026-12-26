import 'package:material_ui/material_ui.dart';

import '../../core/translations.g.dart';
import '../extensions/account_credential_fields.dart';

typedef StoreAccountDialogResult = ({
  String credential,
  String accountId,
  String label,
});

/// Dialog for adding an additional labeled account to a non-Steam store.
Future<StoreAccountDialogResult?> showStoreAccountDialog(
  BuildContext context, {
  required String title,
  required String description,
  required String credentialLabel,
  required Iterable<String> existingAccountIds,
}) => showDialog<StoreAccountDialogResult>(
  context: context,
  builder: (_) => _StoreAccountDialog(
    title: title,
    description: description,
    credentialLabel: credentialLabel,
    existingAccountIds: existingAccountIds.toSet(),
  ),
);

class _StoreAccountDialog extends StatefulWidget {
  const _StoreAccountDialog({
    required this.title,
    required this.description,
    required this.credentialLabel,
    required this.existingAccountIds,
  });

  final String title;
  final String description;
  final String credentialLabel;
  final Set<String> existingAccountIds;

  @override
  State<_StoreAccountDialog> createState() => _StoreAccountDialogState();
}

class _StoreAccountDialogState extends State<_StoreAccountDialog> {
  final _formKey = GlobalKey<FormState>();
  final _accountIdController = TextEditingController();
  String _label = '';
  String _credential = '';

  @override
  void dispose() {
    _accountIdController.dispose();
    super.dispose();
  }

  void _accept() {
    if (!_formKey.currentState!.validate()) return;
    Navigator.pop<StoreAccountDialogResult>(context, (
      credential: _credential.trim(),
      accountId: _accountIdController.text.trim(),
      label: _label.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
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
              const SizedBox(height: 16),
              StoreAccountIdentityFields(
                labelKey: const ValueKey('store-account-label'),
                idKey: const ValueKey('store-account-id'),
                accountIdController: _accountIdController,
                existingAccountIds: widget.existingAccountIds,
                onLabelChanged: (value) => _label = value,
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('store-account-credential'),
                decoration: InputDecoration(labelText: widget.credentialLabel),
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                onChanged: (value) => _credential = value,
                validator: (value) => (value?.trim().isEmpty ?? true)
                    ? t.common.valueRequired
                    : null,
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

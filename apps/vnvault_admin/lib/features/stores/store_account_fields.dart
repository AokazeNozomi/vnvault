import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';

import '../../core/translations.g.dart';

/// Shared Account Label and auto-slugifying Account ID fields for adding a
/// store account. Allows manually choosing `'default'` whenever it is absent
/// from [existingAccountIds].
class StoreAccountIdentityFields extends StatefulWidget {
  const StoreAccountIdentityFields({
    required this.labelKey,
    required this.idKey,
    required this.accountIdController,
    required this.existingAccountIds,
    required this.onLabelChanged,
    this.onAccountIdChanged,
    super.key,
  });

  final Key labelKey;
  final Key idKey;
  final TextEditingController accountIdController;
  final Set<String> existingAccountIds;
  final ValueChanged<String> onLabelChanged;
  final ValueChanged<String>? onAccountIdChanged;

  @override
  State<StoreAccountIdentityFields> createState() =>
      _StoreAccountIdentityFieldsState();
}

class _StoreAccountIdentityFieldsState
    extends State<StoreAccountIdentityFields> {
  bool _manualAccountId = false;

  @override
  Widget build(BuildContext context) {
    final text = t.extensions;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          key: widget.labelKey,
          autofocus: true,
          decoration: InputDecoration(labelText: text.accountLabelField),
          onChanged: (value) {
            if (!_manualAccountId) {
              widget.accountIdController.text = value.trim().isEmpty
                  ? ''
                  : slugifyStoreAccountLabel(
                      value,
                      existing: widget.existingAccountIds,
                    );
            }
            widget.onLabelChanged(value);
          },
          validator: (value) {
            final trimmed = value?.trim() ?? '';
            if (trimmed.isEmpty) return t.common.valueRequired;
            if (!isValidStoreAccountLabel(trimmed)) {
              return text.accountLabelInvalid;
            }
            return null;
          },
        ),
        const SizedBox(height: 12),
        TextFormField(
          key: widget.idKey,
          controller: widget.accountIdController,
          decoration: InputDecoration(labelText: text.accountIdField),
          enableSuggestions: false,
          autocorrect: false,
          onChanged: (value) {
            _manualAccountId = true;
            widget.onAccountIdChanged?.call(value);
          },
          validator: (value) {
            final trimmed = value?.trim() ?? '';
            if (!isValidStoreAccountId(trimmed)) {
              return text.accountIdInvalid;
            }
            if (widget.existingAccountIds.contains(trimmed)) {
              return text.accountIdTaken;
            }
            return null;
          },
        ),
      ],
    );
  }
}

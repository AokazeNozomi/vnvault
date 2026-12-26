import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';

import '../../core/admin_models.dart';
import '../../core/translations.g.dart';

Future<PromotionRequest?> showPromoteDialog(
  BuildContext context,
  StagedFile file, {
  required bool patch,
}) async {
  final text = t.storage;
  var targetName = '';
  var entryIdText = '';
  final key = GlobalKey<FormState>();
  return showDialog<PromotionRequest>(
    context: context,
    builder: (context) {
      void accept() {
        if (!key.currentState!.validate()) return;
        Navigator.pop(
          context,
          PromotionRequest(
            file: file,
            patch: patch,
            targetName: targetName.trim(),
            entryId: patch ? int.parse(entryIdText.trim()) : null,
          ),
        );
      }

      return AlertDialog(
        title: Text(patch ? text.promotePatch : text.promoteGame),
        scrollable: true,
        content: SizedBox(
          width: 480,
          child: Form(
            key: key,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  patch
                      ? text.promotePatchHelp
                      : text.promoteGameHelp(target: '<folder>'),
                ),
                const SizedBox(height: 16),
                if (patch) ...[
                  TextFormField(
                    autofocus: true,
                    decoration: InputDecoration(labelText: text.entryId),
                    keyboardType: TextInputType.number,
                    onChanged: (value) => entryIdText = value,
                    validator: (value) {
                      final parsed = int.tryParse((value ?? '').trim());
                      return parsed != null && parsed > 0
                          ? null
                          : text.invalidEntryId;
                    },
                  ),
                  const SizedBox(height: 12),
                ],
                TextFormField(
                  autofocus: !patch,
                  decoration: InputDecoration(labelText: text.targetFolder),
                  enableSuggestions: false,
                  autocorrect: false,
                  onChanged: (value) => targetName = value,
                  onFieldSubmitted: (_) => accept(),
                  validator: (value) => isPortableName((value ?? '').trim())
                      ? null
                      : text.invalidTargetName,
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
          FilledButton(
            onPressed: accept,
            child: Text(patch ? text.promotePatch : text.promoteGame),
          ),
        ],
      );
    },
  );
}

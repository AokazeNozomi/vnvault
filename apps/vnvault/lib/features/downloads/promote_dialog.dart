import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/validation.dart';

import '../../i18n/strings.g.dart';
import 'downloads_model.dart';

Future<PromotionRequest?> showPromoteDialog(
  BuildContext context,
  StagedFile file, {
  required bool patch,
}) async {
  final s = context.t;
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

      final actionLabel = patch ? s.applyPatch : s.installAsGame;
      return AlertDialog(
        title: Text(actionLabel),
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
                      ? s.promotePatchHelp
                      : s.promoteGameHelp(target: '<folder>'),
                ),
                const SizedBox(height: 16),
                if (patch) ...[
                  TextFormField(
                    autofocus: true,
                    decoration: InputDecoration(labelText: s.entryId),
                    keyboardType: TextInputType.number,
                    onChanged: (value) => entryIdText = value,
                    validator: (value) {
                      final parsed = int.tryParse((value ?? '').trim());
                      return parsed != null && parsed > 0
                          ? null
                          : s.invalidEntryId;
                    },
                  ),
                  const SizedBox(height: 12),
                ],
                TextFormField(
                  autofocus: !patch,
                  decoration: InputDecoration(labelText: s.targetFolder),
                  enableSuggestions: false,
                  autocorrect: false,
                  onChanged: (value) => targetName = value,
                  onFieldSubmitted: (_) => accept(),
                  validator: (value) => isPortableName((value ?? '').trim())
                      ? null
                      : s.invalidTargetName,
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(s.cancel),
          ),
          FilledButton(onPressed: accept, child: Text(actionLabel)),
        ],
      );
    },
  );
}

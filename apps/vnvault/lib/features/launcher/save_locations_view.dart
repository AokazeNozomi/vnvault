import 'package:material_ui/material_ui.dart';
import 'package:vnvault_client/saves.dart'
    show SaveConflict, SaveRecoveryRequired;

import '../../i18n/strings.g.dart';
import 'save_locations.dart';

extension SaveLocationMessage on SaveLocationError {
  String message(Translations t) => switch (this) {
    SaveLocationError.folder => t.invalidSaveFolder,
    SaveLocationError.manifest => t.invalidManifest,
    SaveLocationError.registry => t.invalidRegistry,
    SaveLocationError.changed => t.reviewManifestAgain,
  };
}

String describeLauncherError(Object error, Translations t) => switch (error) {
  SaveConflict() => t.conflict,
  SaveRecoveryRequired() => t.saveRecoveryRequired,
  SaveLocationError() => error.message(t),
  _ => t.error,
};

class SaveLocationsDialog extends StatefulWidget {
  const SaveLocationsDialog({
    required this.supportsRegistry,
    required this.onReview,
    required this.current,
    super.key,
  });

  final bool supportsRegistry;
  final Future<SaveReview> Function(SaveLocations input) onReview;
  final SaveLocations current;

  @override
  State<SaveLocationsDialog> createState() => _SaveLocationsDialogState();
}

class _SaveLocationsDialogState extends State<SaveLocationsDialog> {
  late String _path = widget.current.path;
  late String _title = widget.current.title;
  late String _folders = widget.current.folders;
  late String _registry = widget.current.registry;
  late bool _includeRegistry = widget.supportsRegistry && _registry.isNotEmpty;
  bool _busy = false;
  String? _error;
  SaveReview? _review;

  Future<void> _check() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (_includeRegistry && _registry.trim().isEmpty) {
        throw SaveLocationError.registry;
      }
      _review = await widget.onReview(
        SaveLocations(
          path: _path.trim(),
          title: _title.trim(),
          folders: _folders.trim(),
          registry: _includeRegistry ? _registry.trim() : '',
        ),
      );
    } on Object catch (error) {
      if (mounted) _error = describeLauncherError(error, context.t);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(
    String label,
    String value,
    ValueChanged<String> update, {
    bool multiline = false,
  }) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: TextFormField(
      initialValue: value,
      onChanged: update,
      enabled: !_busy,
      enableSuggestions: false,
      autocorrect: false,
      minLines: multiline ? 2 : 1,
      maxLines: multiline ? 4 : 1,
      decoration: InputDecoration(labelText: label),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final t = context.t;
    final review = _review;
    return AlertDialog(
      title: Text(review == null ? t.saveLocations : t.reviewSaves),
      scrollable: true,
      content: SizedBox(
        width: 490,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: review == null
              ? [
                  Text(t.manifestHelp),
                  _field(t.manifestPath, _path, (text) => _path = text),
                  _field(t.manifestTitle, _title, (text) => _title = text),
                  const SizedBox(height: 18),
                  Text(t.extraSaveHelp),
                  _field(
                    t.extraSaveFolders,
                    _folders,
                    (text) => _folders = text,
                    multiline: true,
                  ),
                  if (widget.supportsRegistry) ...[
                    CheckboxListTile(
                      value: _includeRegistry,
                      contentPadding: EdgeInsets.zero,
                      title: Text(t.syncRegistry),
                      onChanged: _busy
                          ? null
                          : (value) => setState(() {
                              _includeRegistry = value ?? false;
                            }),
                    ),
                    if (_includeRegistry) ...[
                      Text(t.registryHelp),
                      _field(
                        t.registryValues,
                        _registry,
                        (text) => _registry = text,
                        multiline: true,
                      ),
                    ],
                  ],
                  if (_busy) const LinearProgressIndicator(),
                  if (_error != null)
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                ]
              : [
                  Text(t.reviewSaveHelp),
                  const SizedBox(height: 12),
                  if (review.locations.path.isEmpty)
                    Text(t.automaticSaves)
                  else ...[
                    Text(review.locations.title),
                    for (final pattern in review.patterns) Text(pattern),
                  ],
                  if (review.locations.folders.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(t.extraSaveFolders),
                    for (final folder in review.locations.extraDirectories)
                      Text(folder),
                  ],
                  if (review.locations.registry.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Text(t.registryValues),
                    Text(review.locations.registry),
                  ],
                ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(t.cancel),
        ),
        if (review == null) ...[
          if (!widget.current.automatic)
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      _review = const SaveReview.automatic();
                    }),
              child: Text(t.discoverSaves),
            ),
          FilledButton(
            onPressed: _busy ? null : _check,
            child: Text(t.reviewSaves),
          ),
        ] else ...[
          TextButton(
            onPressed: () => setState(() => _review = null),
            child: Text(t.back),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, review),
            child: Text(t.confirmSaves),
          ),
        ],
      ],
    );
  }
}

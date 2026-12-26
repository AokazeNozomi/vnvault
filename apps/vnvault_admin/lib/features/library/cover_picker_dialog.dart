import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/ui/admin_chrome.dart';
import '../../app/ui/admin_dialogs.dart';
import '../../core/translations.g.dart';
import 'library_controller.dart';

/// Keep each rating attached to exactly the rendition the operator inspected.
class CoverPickerDialog extends ConsumerStatefulWidget {
  const CoverPickerDialog({
    required this.entry,
    required this.game,
    required this.index,
    required this.version,
    super.key,
  });

  final int entry;
  final int index;
  final String game;
  final String? version;

  @override
  ConsumerState<CoverPickerDialog> createState() => _CoverPickerDialogState();
}

class _CoverPickerDialogState extends ConsumerState<CoverPickerDialog> {
  late int _index = widget.index;
  late int _count = _index + 1;
  late String? _version = widget.version;
  bool _busy = false;
  bool _standardOnly = true;
  String? _error;
  Uint8List? _bytes;
  String? _digest;
  int? _sexual;
  int? _violence;

  @override
  void initState() {
    super.initState();
    _load(_index);
  }

  Future<void> _load(int position) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _index = position;
      _digest = null;
      _bytes = null;
      _sexual = _violence = null;
    });
    try {
      final preview = await ref
          .read(libraryControllerProvider.notifier)
          .previewCover(
            entryId: widget.entry,
            game: widget.game,
            index: _index,
          );
      if (!mounted) return;
      if (preview.game != widget.game || preview.index != _index) {
        throw const FormatException();
      }
      _count = preview.count;
      if (preview.hasVersion) _version = preview.version;
      if (!preview.available || preview.digest.isEmpty) {
        throw const FormatException();
      }
      final data = base64Decode(preview.bytesBase64);
      final codec = await ui.instantiateImageCodec(data);
      try {
        final frame = await codec.getNextFrame();
        frame.image.dispose();
      } finally {
        codec.dispose();
      }
      if (!mounted) return;
      _bytes = data;
      _digest = preview.digest;
      _standardOnly = preview.standardOnly;
    } on FormatException {
      _error = t.library.coverUnavailable;
    } on Object catch (error) {
      _error = errorReason(error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_digest == null || _busy || _sexual == null || _violence == null) {
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final saved = await ref
          .read(libraryControllerProvider.notifier)
          .saveCover(
            entryId: widget.entry,
            game: widget.game,
            index: _index,
            version: _version,
            digest: _digest!,
            sexual: _sexual!,
            violence: _violence!,
          );
      if (!saved) throw const FormatException();
      if (mounted) Navigator.pop(context, true);
    } on FormatException {
      if (mounted) {
        setState(() {
          _error = t.library.coverUnavailable;
          _digest = null;
          _busy = false;
        });
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _error = '${errorReason(error)}\n${t.library.coverConflictHint}';
          _digest = null;
          _busy = false;
        });
      }
    }
  }

  Widget _rating(
    String label,
    int? value,
    ValueChanged<int?> changed, {
    bool restricted = false,
  }) => Row(
    children: [
      Expanded(child: Text(label)),
      for (final rating in restricted ? const [0] : const [0, 1, 2])
        Padding(
          padding: const EdgeInsets.only(left: 4),
          child: ChoiceChip(
            label: Text('$rating'),
            selected: rating == value,
            onSelected: _busy
                ? null
                : (selected) => changed(selected ? rating : null),
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final labels = t.library;
    return AlertDialog(
      title: Text(labels.reviewCover),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_busy) const LinearProgressIndicator(),
            if (_bytes != null)
              Image.memory(_bytes!, height: 210, fit: BoxFit.contain),
            if (_error != null)
              Text(_error!, style: const TextStyle(color: fault)),
            Row(
              children: [
                IconButton(
                  tooltip: t.common.previousPage,
                  onPressed: _busy || _index == 0
                      ? null
                      : () => _load(_index - 1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: Text(
                    labels.coverPosition(current: _index + 1, total: _count),
                    textAlign: TextAlign.center,
                  ),
                ),
                IconButton(
                  tooltip: labels.refreshCover,
                  onPressed: _busy ? null : () => _load(_index),
                  icon: const Icon(Icons.refresh),
                ),
                IconButton(
                  tooltip: t.common.nextPage,
                  onPressed: _busy || _index + 1 >= _count
                      ? null
                      : () => _load(_index + 1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            if (_digest != null) ...[
              Text(labels.reviewRatings),
              _rating(
                labels.sexualRating,
                _sexual,
                (v) => setState(() => _sexual = v),
                restricted: _standardOnly,
              ),
              _rating(
                labels.violenceRating,
                _violence,
                (v) => setState(() => _violence = v),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(t.common.close),
        ),
        FilledButton(
          onPressed:
              _busy || _digest == null || _sexual == null || _violence == null
              ? null
              : _save,
          child: Text(labels.saveCover),
        ),
      ],
    );
  }
}

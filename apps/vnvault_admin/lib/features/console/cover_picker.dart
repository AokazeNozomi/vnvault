import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/admin.dart';
import '../../core/translations.g.dart';
import 'console_controller.dart';

/// Keep each rating attached to exactly the rendition the operator inspected.
class CoverPicker extends ConsumerStatefulWidget {
  const CoverPicker({
    required this.entry,
    required this.game,
    required this.index,
    required this.version,
    super.key,
  });
  final int entry, index;
  final String game;
  final String? version;

  @override
  ConsumerState<CoverPicker> createState() => _CoverPickerState();
}

class _CoverPickerState extends ConsumerState<CoverPicker> {
  late int index = widget.index;
  late int count = index + 1;
  bool busy = false, standardOnly = true, failed = false;
  Uint8List? bytes;
  String? digest;
  int? sexual, violence;

  @override
  void initState() {
    super.initState();
    _load(index);
  }

  Json get _selection => {
    'id': widget.entry,
    'game': widget.game,
    'index': index,
  };

  Future<void> _load(int position) async {
    if (busy) return;
    setState(() {
      busy = true;
      failed = false;
      index = position;
      digest = null;
      bytes = null;
      sexual = violence = null;
    });
    try {
      final result = await ref
          .read(backendProvider)
          .execute(Operation.previewCover, _selection);
      if (!mounted) return;
      if (result['game'] != widget.game || result['index'] != index) {
        throw const FormatException();
      }
      count = result['count'] as int;
      if (result['available'] == false || result.field('digest').isEmpty) {
        throw const FormatException();
      }
      final data = base64Decode(result['bytes'] as String);
      final codec = await ui.instantiateImageCodec(data);
      try {
        final frame = await codec.getNextFrame();
        frame.image.dispose();
      } finally {
        codec.dispose();
      }
      if (!mounted) return;
      bytes = data;
      digest = result['digest'] as String;
      standardOnly = result['standardOnly'] != false;
    } on Object {
      failed = true;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _save() async {
    if (digest == null || busy || sexual == null || violence == null) return;
    setState(() => busy = true);
    try {
      final result = await ref.read(backendProvider).execute(
        Operation.saveCover,
        {
          ..._selection,
          'version': widget.version,
          'digest': digest,
          'sexual': sexual,
          'violence': violence,
        },
      );
      if (result['saved'] != true) throw const FormatException();
      if (mounted) Navigator.pop(context, true);
    } on Object {
      if (mounted) {
        setState(() {
          failed = true;
          digest = null;
          busy = false;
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
            onSelected: busy
                ? null
                : (selected) => changed(selected ? rating : null),
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final labels = t.console;
    return AlertDialog(
      title: Text(labels.reviewCover),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy) const LinearProgressIndicator(),
            if (bytes != null)
              Image.memory(bytes!, height: 210, fit: BoxFit.contain),
            if (failed) Text(labels.coverUnavailable),
            Row(
              children: [
                IconButton(
                  tooltip: labels.previousPage,
                  onPressed: busy || index == 0 ? null : () => _load(index - 1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: Text(
                    labels.coverPosition(current: index + 1, total: count),
                    textAlign: TextAlign.center,
                  ),
                ),
                IconButton(
                  tooltip: labels.refreshCover,
                  onPressed: busy ? null : () => _load(index),
                  icon: const Icon(Icons.refresh),
                ),
                IconButton(
                  tooltip: labels.nextPage,
                  onPressed: busy || index + 1 >= count
                      ? null
                      : () => _load(index + 1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            if (digest != null) ...[
              Text(labels.reviewRatings),
              _rating(
                labels.sexualRating,
                sexual,
                (v) => setState(() => sexual = v),
                restricted: standardOnly,
              ),
              _rating(
                labels.violenceRating,
                violence,
                (v) => setState(() => violence = v),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(labels.close),
        ),
        FilledButton(
          onPressed:
              busy || digest == null || sexual == null || violence == null
              ? null
              : _save,
          child: Text(labels.saveCover),
        ),
      ],
    );
  }
}

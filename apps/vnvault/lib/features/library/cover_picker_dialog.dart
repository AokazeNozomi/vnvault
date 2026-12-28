import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../i18n/strings.g.dart';
import '../../ui/admin_error.dart';
import '../connections/connection_controller.dart';

enum ArtworkSlot {
  cover,
  hero;

  String get apiName => name;
}

/// Neutral artwork review modal for both [ArtworkSlot.cover] (`600×900` grid)
/// and [ArtworkSlot.hero] (wide hero backdrop).
class CoverPickerDialog extends ConsumerStatefulWidget {
  const CoverPickerDialog({
    required this.entryId,
    required this.game,
    this.initialSlot = ArtworkSlot.cover,
    this.initialIndex = 0,
    this.coverVersion,
    this.heroVersion,
    super.key,
  });

  final int entryId;
  final String game;
  final ArtworkSlot initialSlot;
  final int initialIndex;
  final String? coverVersion;
  final String? heroVersion;

  static Future<bool?> show(
    BuildContext context, {
    required int entryId,
    required String game,
    ArtworkSlot initialSlot = ArtworkSlot.cover,
    int initialIndex = 0,
    String? coverVersion,
    String? heroVersion,
  }) => showDialog<bool>(
    context: context,
    builder: (_) => CoverPickerDialog(
      entryId: entryId,
      game: game,
      initialSlot: initialSlot,
      initialIndex: initialIndex,
      coverVersion: coverVersion,
      heroVersion: heroVersion,
    ),
  );

  @override
  ConsumerState<CoverPickerDialog> createState() => _CoverPickerDialogState();
}

class _CoverPickerDialogState extends ConsumerState<CoverPickerDialog> {
  late ArtworkSlot _slot = widget.initialSlot;
  late int _index = widget.initialIndex;
  late int _count = _index + 1;
  late final Map<ArtworkSlot, String?> _versions = {
    ArtworkSlot.cover: widget.coverVersion,
    ArtworkSlot.hero: widget.heroVersion,
  };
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

  void _switchSlot(ArtworkSlot next) {
    if (_busy || next == _slot) return;
    setState(() {
      _slot = next;
      _index = 0;
      _count = 1;
    });
    _load(0);
  }

  Future<void> _load(int position) async {
    if (_busy) return;
    final slot = _slot;
    setState(() {
      _busy = true;
      _error = null;
      _index = position;
      _digest = null;
      _bytes = null;
      _sexual = _violence = null;
    });
    try {
      final connection = ref.read(connectionProvider);
      final raw = await connection.track(
        () => connection.client.admin.execute(
          'previewCover',
          jsonEncode({
            'id': widget.entryId,
            'game': widget.game,
            'index': position,
            'slot': slot.apiName,
          }),
        ),
      );
      final json = jsonDecode(raw) as Map<String, dynamic>;
      if (!mounted || slot != _slot) return;
      if (json['game'] != widget.game || json['index'] != position) {
        throw const FormatException();
      }
      _count = json['count'] is int ? json['count'] as int : position + 1;
      if (json.containsKey('version')) {
        _versions[slot] = json['version'] is String
            ? json['version'] as String
            : null;
      }
      final digest = json['digest'] is String ? json['digest'] as String : '';
      final available = json['available'] != false;
      final encoded = json['bytes'] is String ? json['bytes'] as String : '';
      if (!available || digest.isEmpty || encoded.isEmpty) {
        throw const FormatException();
      }
      final data = base64Decode(encoded);
      final codec = await ui.instantiateImageCodec(data);
      try {
        final frame = await codec.getNextFrame();
        frame.image.dispose();
      } finally {
        codec.dispose();
      }
      if (!mounted || slot != _slot) return;
      _bytes = data;
      _digest = digest;
      _standardOnly = json['standardOnly'] != false;
    } on FormatException {
      if (mounted) _error = context.t.coverUnavailable;
    } on Object catch (error) {
      if (mounted) _error = errorReason(error, context.t);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_digest == null || _busy || _sexual == null || _violence == null) {
      return;
    }
    final slot = _slot;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final connection = ref.read(connectionProvider);
      final raw = await connection.track(
        () => connection.client.admin.execute(
          'saveCover',
          jsonEncode({
            'id': widget.entryId,
            'game': widget.game,
            'index': _index,
            'version': _versions[slot],
            'digest': _digest,
            'sexual': _sexual,
            'violence': _violence,
            'slot': slot.apiName,
          }),
        ),
      );
      final json = jsonDecode(raw) as Map<String, dynamic>;
      if (json['saved'] != true) throw const FormatException();
      if (mounted) Navigator.of(context).pop(true);
    } on FormatException {
      if (mounted) {
        setState(() {
          _error = context.t.coverUnavailable;
          _digest = null;
          _busy = false;
        });
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _error =
              '${errorReason(error, context.t)}\n${context.t.coverConflictHint}';
          _digest = null;
          _busy = false;
        });
      }
    }
  }

  Future<void> _remove() async {
    final slot = _slot;
    final currentVersion = _versions[slot];
    if (_busy || currentVersion == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.t.removeCover),
        content: Text(context.t.removeCoverPrompt),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.t.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.t.remove),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final connection = ref.read(connectionProvider);
      await connection.track(
        () => connection.client.admin.execute(
          'removeCover',
          jsonEncode({
            'id': widget.entryId,
            'version': currentVersion,
            'slot': slot.apiName,
          }),
        ),
      );
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error =
              '${errorReason(error, context.t)}\n${context.t.coverConflictHint}';
        });
      }
    }
  }

  Widget _ratingRow(
    String label,
    int? value,
    ValueChanged<int?> changed, {
    bool restricted = false,
  }) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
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
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final t = context.t;
    final hasVersion = _versions[_slot] != null;

    return AlertDialog(
      backgroundColor: colors.elevated,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: colors.hairline),
      ),
      title: Text(
        t.reviewCover,
        style: TextStyle(color: colors.ink, fontWeight: FontWeight.w700),
      ),
      scrollable: true,
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SegmentedButton<ArtworkSlot>(
              segments: [
                ButtonSegment(
                  value: ArtworkSlot.cover,
                  label: Text(t.artworkCoverSlot),
                ),
                ButtonSegment(
                  value: ArtworkSlot.hero,
                  label: Text(t.artworkHeroSlot),
                ),
              ],
              selected: {_slot},
              showSelectedIcon: false,
              onSelectionChanged: _busy
                  ? null
                  : (next) => _switchSlot(next.first),
            ),
            const SizedBox(height: 14),
            if (_busy) const LinearProgressIndicator(),
            const SizedBox(height: 8),
            DecoratedBox(
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: colors.hairline),
              ),
              child: SizedBox(
                height: _slot == ArtworkSlot.cover ? 250 : 160,
                child: _bytes != null
                    ? ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.memory(_bytes!, fit: BoxFit.contain),
                      )
                    : Center(
                        child: Text(
                          _error ?? (_busy ? '' : t.coverUnavailable),
                          style: TextStyle(
                            color: _error != null
                                ? colors.statusError
                                : colors.muted,
                            fontSize: 13,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
              ),
            ),
            if (_bytes != null && _error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: TextStyle(color: colors.statusError, fontSize: 13),
                ),
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                IconButton(
                  tooltip: t.previousPage,
                  onPressed: _busy || _index <= 0
                      ? null
                      : () => _load(_index - 1),
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Expanded(
                  child: Text(
                    t.coverPosition(current: _index + 1, total: _count),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: colors.muted, fontSize: 13),
                  ),
                ),
                IconButton(
                  tooltip: t.refresh,
                  onPressed: _busy ? null : () => _load(_index),
                  icon: const Icon(Icons.refresh_rounded),
                ),
                IconButton(
                  tooltip: t.nextPage,
                  onPressed: _busy || _index + 1 >= _count
                      ? null
                      : () => _load(_index + 1),
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
            if (_digest != null) ...[
              const SizedBox(height: 8),
              Text(
                t.reviewRatings,
                style: TextStyle(
                  color: colors.ink,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              _ratingRow(
                t.sexualRating,
                _sexual,
                (v) => setState(() => _sexual = v),
                restricted: _standardOnly,
              ),
              _ratingRow(
                t.violenceRating,
                _violence,
                (v) => setState(() => _violence = v),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (hasVersion)
          TextButton(
            onPressed: _busy ? null : _remove,
            child: Text(
              t.removeCover,
              style: TextStyle(color: colors.statusError),
            ),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(t.close),
        ),
        FilledButton(
          onPressed:
              _busy || _digest == null || _sexual == null || _violence == null
              ? null
              : _save,
          child: Text(t.saveCover),
        ),
      ],
    );
  }
}

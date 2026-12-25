import 'dart:convert';

import 'package:test/test.dart';

/// In-memory, parent-checked ledger. SaveSync still packs, downloads, verifies
/// and replaces real files on two independent installations.
final class SaveLedger {
  final records = <Map<String, dynamic>>[];
  final blocks = <String, Map<int, String>>{};
  Future<void> Function()? onRead;

  Future<String> send(int entry, String request) async {
    expect(entry, 1);
    final args = jsonDecode(request) as Map<String, dynamic>;
    final id = args['id'] as String?;
    switch (args['op']) {
      case 'history':
        return jsonEncode({
          'history': records.where((r) => r.containsKey('current')).toList(),
        });
      case 'begin':
        final revision = (records.length + 1).toString().padLeft(64, '0');
        records.add({
          ...args,
          'id': revision,
          'createdAt': DateTime.utc(2026).toIso8601String(),
        });
        blocks[revision] = {};
        return jsonEncode({'id': revision});
      case 'write':
        blocks[id]![args['part'] as int] = args['payload'] as String;
        return '{}';
      case 'read':
        final update = onRead;
        onRead = null;
        await update?.call();
        return jsonEncode({'payload': blocks[id]![args['part']]});
      case 'commit':
        final item = records.singleWhere((r) => r['id'] == id);
        final current = records.where((r) => r['current'] == true).firstOrNull;
        final promote = current?['id'] == item['parent'];
        if (promote && current != null) current['current'] = false;
        item['current'] = promote;
        item['conflict'] = !promote;
        return jsonEncode(item);
      default:
        throw StateError('Unexpected save operation');
    }
  }
}

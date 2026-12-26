import 'dart:async';
import 'dart:io';

import 'runner.dart';

/// Periodic opt-in catalog sync runner for enabled, configured store providers.
final class StoreSyncRunner {
  StoreSyncRunner({
    required this.hasSecretKey,
    required this.catalog,
    required this.refresh,
  });

  final bool Function() hasSecretKey;
  final Future<Json> Function() catalog;
  final Future<Json> Function(String id) refresh;

  bool _syncing = false;

  /// Sync only after the operator enables polling. A failure in one store
  /// must not prevent another provider from updating its catalog.
  Timer? start({Map<String, String>? env}) {
    final source = env ?? Platform.environment;
    final minutes = int.tryParse(source['STORE_SYNC_MINUTES'] ?? '');
    if (minutes == null || minutes < 15 || minutes > 10080 || !hasSecretKey()) {
      return null;
    }
    unawaited(syncConfigured());
    return Timer.periodic(
      Duration(minutes: minutes),
      (_) => unawaited(syncConfigured()),
    );
  }

  Future<void> syncConfigured() async {
    if (_syncing) return;
    _syncing = true;
    try {
      final rows = (await catalog())['extensions'] as List<Json>;
      for (final row in rows) {
        if (row['kind'] != 'store' ||
            row['enabled'] != true ||
            row['configured'] != true ||
            row['credentialInvalid'] == true) {
          continue;
        }
        try {
          await refresh(row['id'] as String);
        } on Object {
          stderr.writeln(
            'Catalog update failed for ${row["id"]}. Retaining the last successful snapshot.',
          );
        }
      }
    } on Object {
      stderr.writeln('Extension catalog is unavailable.');
    } finally {
      _syncing = false;
    }
  }
}

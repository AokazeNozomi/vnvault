import 'package:flutter/foundation.dart';

import '../launcher/runtime_stub.dart';
import 'vault_storage_stub.dart';

export 'vault_storage_stub.dart' show VaultStorage;

class VaultSession {
  const VaultSession._();
}

class VaultController extends ChangeNotifier {
  VaultController({
    required this.runtime,
    this.onBeforeUnmount,
    this.onClearImages,
    VaultStorage? storage,
  });

  final GameRuntime runtime;
  final Future<void> Function()? onBeforeUnmount;
  final VoidCallback? onClearImages;

  static Future<bool> isSupported() async => false;

  VaultSession? get session => null;
  bool get opening => false;
  bool get closing => false;
  bool get cleanupRequired => false;

  Future<bool> configured() async => false;
  Future<void> checkStorage() async {}
  Future<void> lock() async {}
}

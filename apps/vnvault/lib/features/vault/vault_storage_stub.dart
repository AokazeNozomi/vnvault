abstract interface class VaultStorage {
  Future<bool> configured();
  Future<Object> mount(String passphrase, {required bool initialize});
  Future<void> unmount();
}

abstract interface class VaultStorageMonitor implements VaultStorage {
  Future<bool> attached();
}

final class DesktopVaultStorage implements VaultStorageMonitor {
  static Future<bool> get available async => false;
  static Future<bool> startupReady({Object? runtime}) async => true;

  @override
  Future<bool> configured() async => false;

  @override
  Future<bool> attached() async => false;

  @override
  Future<Object> mount(String passphrase, {required bool initialize}) async {
    throw UnsupportedError('Vault storage requires desktop');
  }

  @override
  Future<void> unmount() async {}
}

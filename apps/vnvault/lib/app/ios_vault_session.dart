import 'package:flutter/services.dart';

import '../core/origins.dart';

/// Manages the iOS Keychain-backed private server pointer and generation
/// token used to discard stale reads and conceal in-memory sessions.
final class IosVaultSession {
  static const _profileChannel = MethodChannel('dev.vnvault/profile');

  int _epoch = 0;
  Uri? _origin;

  int get epoch => _epoch;
  Uri? get origin => _origin;

  int advanceEpoch() {
    _origin = null;
    return ++_epoch;
  }

  Future<bool> configured({required bool Function() isActive}) async {
    final epoch = _epoch;
    final address = await _profileChannel.invokeMethod<String>('read');
    if (epoch != _epoch || !isActive()) {
      throw StateError('Cancelled');
    }
    _origin = address == null ? null : parseServerOrigin(address);
    return _origin != null;
  }

  Uri resolveOrigin(Uri? supplied) {
    final address = _origin ?? supplied;
    if (address == null || address.scheme != 'https') {
      throw const FormatException();
    }
    return address;
  }

  Future<void> saveOriginIfNew(Uri address) async {
    if (_origin == null) {
      await _profileChannel.invokeMethod<void>('create', address.toString());
    }
  }
}

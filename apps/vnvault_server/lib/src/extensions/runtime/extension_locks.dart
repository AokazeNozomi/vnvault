/// Two-mode lock manager for extensions.
///
/// Lifecycle mutations (`install`, `configure`, `setCredential`) hold an
/// exclusive lock on the extension ID, blocking all concurrent operations.
/// Runtime operations (`invoke`, `download`) lock only `(id, accountId)` so
/// distinct accounts on the same store can sync or transfer concurrently.
final class ExtensionLocks {
  final _exclusive = <String>{};
  final _accounts = <String, Set<String>>{};

  Future<T> exclusive<T>(String id, Future<T> Function() action) async {
    if (_exclusive.contains(id) || (_accounts[id]?.isNotEmpty ?? false)) {
      throw StateError('Extension is busy');
    }
    _exclusive.add(id);
    try {
      return await action();
    } finally {
      _exclusive.remove(id);
    }
  }

  Future<T> account<T>(
    String id,
    String accountId,
    Future<T> Function() action,
  ) async {
    if (_exclusive.contains(id) ||
        (_accounts[id]?.contains(accountId) ?? false)) {
      throw StateError('Extension is busy');
    }
    final active = _accounts.putIfAbsent(id, () => <String>{});
    active.add(accountId);
    try {
      return await action();
    } finally {
      active.remove(accountId);
      if (active.isEmpty) {
        _accounts.remove(id);
      }
    }
  }
}

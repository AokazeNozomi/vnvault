import 'session_token_store.dart';

SessionTokenStore createPlatformSessionTokenStore(String? supportPath) =>
    const _WebSessionTokenStore();

/// Web relies strictly on HttpOnly server cookies; never persist bearer tokens.
final class _WebSessionTokenStore implements SessionTokenStore {
  const _WebSessionTokenStore();

  @override
  Future<String?> read(Uri origin) async => null;

  @override
  Future<void> write(Uri origin, String token) async {}

  @override
  Future<void> delete(Uri origin) async {}

  @override
  Future<Uri?> readLastOrigin() async => null;

  @override
  Future<void> writeLastOrigin(Uri origin) async {}

  @override
  Future<void> clearLastOrigin() async {}
}

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:serverpod/serverpod.dart';

import '../auth/access.dart';
import '../auth/store.dart';
import '../extensions/extensions.dart';
import '../generated/protocol.dart';
import 'metadata.dart';

/// Lists installed library candidates from the last completed import.
class LibraryEndpoint extends Endpoint {
  @override
  bool get requireLogin => true;

  @override
  Set<Scope> get requiredScopes => {const Scope('library.read')};

  /// Reports active authentication mode, policy, and caller permissions.
  Future<String> capabilities(Session session) async {
    final access = LibraryAccess.current;
    final auth = session.authenticated!;
    final scopes = auth.scopes.map((s) => s.name).toList()..sort();
    final admin = auth.scopes.contains(const Scope('admin'));
    final hasLocalAccount =
        access != null && access.browserEnabled && access.allowLocalFallback
        ? await AuthStore(session, access.policyId).admin() != null
        : false;
    final displayName = access != null && access.browserEnabled
        ? await AuthStore(session, access.policyId).displayNameFor(auth)
        : null;
    return jsonEncode({
      'mode': access?.mode ?? 'local',
      'providerName': access?.providerName,
      'allowLocalFallback': access?.allowLocalFallback ?? false,
      'hasLocalAccount': hasLocalAccount,
      'admin': admin,
      'user': auth.userIdentifier,
      'displayName': displayName,
      'scopes': scopes,
      'standardOnly': Extensions.instance.standardOnly,
    });
  }

  /// An opaque local cache key for the same owner used by save sync.
  /// Credentials can rotate without changing a player's local installation.
  Future<String> profile(Session session) async {
    final owner = session.authenticated!.userIdentifier;
    return sha256.convert(utf8.encode('vnvault-profile-v1\n$owner')).toString();
  }

  Future<String> details(Session session, int id) =>
      libraryDetails(session, id);

  Future<List<LibraryEntry>> list(Session session, {int offset = 0}) {
    return LibraryEntry.db.find(
      session,
      orderBy: (entry) => entry.folder,
      offset: offset.clamp(0, 1000000),
      limit: 100,
    );
  }
}

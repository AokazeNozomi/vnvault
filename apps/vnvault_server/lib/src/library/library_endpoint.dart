import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:serverpod/serverpod.dart';

import '../generated/protocol.dart';
import 'metadata.dart';

/// Lists installed library candidates from the last completed import.
class LibraryEndpoint extends Endpoint {
  @override
  bool get requireLogin => true;

  @override
  Set<Scope> get requiredScopes => {const Scope('library.read')};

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

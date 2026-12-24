import 'package:serverpod/serverpod.dart';

import '../generated/protocol.dart';

/// Lists installed library candidates from the last completed import.
class LibraryEndpoint extends Endpoint {
  @override
  bool get requireLogin => true;

  @override
  Set<Scope> get requiredScopes => {const Scope('library.read')};

  Future<List<LibraryEntry>> list(Session session, {int offset = 0}) {
    return LibraryEntry.db.find(
      session,
      orderBy: (entry) => entry.folder,
      offset: offset.clamp(0, 1000000),
      limit: 100,
    );
  }
}

import 'package:serverpod/serverpod.dart';

import 'store.dart';

/// The caller's authenticated identity owns every operation and revision.
class SaveEndpoint extends Endpoint {
  @override
  bool get requireLogin => true;

  @override
  Set<Scope> get requiredScopes => {const Scope('saves.write')};

  Future<String> sync(Session session, int id, String request) =>
      saveForOwner(session, session.authenticated?.userIdentifier, id, request);
}

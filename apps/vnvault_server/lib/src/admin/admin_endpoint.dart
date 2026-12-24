import 'package:serverpod/serverpod.dart';

import 'operations.dart';

class AdminEndpoint extends Endpoint {
  @override
  bool get requireLogin => true;

  @override
  Set<Scope> get requiredScopes => {const Scope('admin')};

  Future<String> execute(Session session, String action, String payload) =>
      executeAdmin(session, action, payload);
}

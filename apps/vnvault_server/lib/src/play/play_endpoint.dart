import 'package:serverpod/serverpod.dart';

import 'broker.dart';
import '../saves/save_endpoint.dart';

class PlayEndpoint extends Endpoint {
  @override
  bool get requireLogin => true;

  @override
  Set<Scope> get requiredScopes => {const Scope('sessions.control')};

  Future<String> hosts(Session session) async =>
      HostBroker.instance.list(session.authenticated!.userIdentifier);

  Future<String> control(Session session, String host, int id, String action) =>
      HostBroker.instance.control(
        session.authenticated!.userIdentifier,
        host,
        id,
        action,
      );
}

class HostAgentEndpoint extends Endpoint {
  @override
  bool get requireLogin => true;

  @override
  Set<Scope> get requiredScopes => {const Scope('host.agent')};

  Future<String> poll(Session session, String host, String report) async =>
      HostBroker.instance.poll(host, report);

  Future<String> sync(
    Session session,
    String host,
    String secret,
    int id,
    String request,
  ) => saveForOwner(
    session,
    HostBroker.instance.saveOwner(host, secret, id),
    id,
    request,
  );
}

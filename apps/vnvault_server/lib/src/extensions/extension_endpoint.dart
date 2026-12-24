import 'dart:convert';

import 'package:serverpod/serverpod.dart';

import 'extensions.dart';

/// Administrator-only extension setup and provider invocation.
class ExtensionEndpoint extends Endpoint {
  @override
  bool get requireLogin => true;
  @override
  Set<Scope> get requiredScopes => {const Scope('admin')};

  Future<String> catalog(Session session) async =>
      jsonEncode(await Extensions.instance.catalog());

  Future<String> repository(Session session, String url) async =>
      jsonEncode(await Extensions.instance.repository(url));

  Future<String> install(Session session, String url, String id) async {
    await Extensions.instance.install(url, id);
    return catalog(session);
  }

  Future<String> configure(Session session, String id, String action) async {
    await Extensions.instance.configure(id, action);
    return catalog(session);
  }

  Future<String> credential(
    Session session,
    String id,
    String credential,
  ) async {
    await Extensions.instance.setCredential(id, credential);
    return catalog(session);
  }

  Future<String> invoke(
    Session session,
    String id,
    String operation,
    String input,
  ) async => jsonEncode(
    await Extensions.instance.invoke(
      id,
      operation,
      jsonDecode(input) as Map<String, dynamic>,
    ),
  );
}

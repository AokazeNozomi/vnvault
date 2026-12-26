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

  /// This older contract cannot carry the reviewed manifest and source hashes.
  /// Keep the route for older clients, but never act on an unpinned request.
  Future<String> install(Session session, String url, String id) async =>
      throw InvalidParametersException(
        'Use admin.execute with installApproved',
      );

  Future<String> configure(Session session, String id, String action) async =>
      throw InvalidParametersException(
        'Use admin.execute with configureApproved',
      );

  Future<String> credential(
    Session session,
    String id,
    String credential,
  ) async => throw InvalidParametersException(
    'Use admin.execute with credentialApproved',
  );

  Future<String> invoke(
    Session session,
    String id,
    String operation,
    String input,
  ) async {
    final Object? decoded;
    try {
      decoded = jsonDecode(input);
    } on FormatException {
      throw InvalidParametersException('Invalid extension input');
    }
    if (decoded is! Map<String, dynamic>) {
      throw InvalidParametersException('Invalid extension input');
    }
    return jsonEncode(await Extensions.instance.invoke(id, operation, decoded));
  }
}

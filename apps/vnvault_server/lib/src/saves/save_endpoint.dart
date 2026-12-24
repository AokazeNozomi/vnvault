import 'dart:convert';

import 'package:serverpod/serverpod.dart';

import '../generated/protocol.dart';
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

Future<String> saveForOwner(
  Session session,
  String? owner,
  int id,
  String request,
) async {
  if (owner == null ||
      id < 1 ||
      request.length > 14000 ||
      await LibraryEntry.db.findById(session, id) == null) {
    return '{"error":"denied"}';
  }
  try {
    final payload = jsonDecode(request);
    if (payload is! Map<String, dynamic>) throw const FormatException();
    return jsonEncode(await SaveStore(session, owner, id).handle(payload));
  } on FormatException {
    return '{"error":"invalid"}';
  }
}

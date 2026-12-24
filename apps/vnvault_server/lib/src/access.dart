import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:serverpod/serverpod.dart';

/// Headless development access. Never fall back to a different auth mode.
class LibraryAccess {
  LibraryAccess._(this._digest);
  final Digest _digest;

  factory LibraryAccess.fromEnvironment(Map<String, String> environment) {
    if ((environment['AUTH_MODE'] ?? 'local') != 'local') {
      throw StateError('Only local machine access is implemented');
    }
    final key = environment['API_KEY'] ?? '';
    if (!RegExp(r'^[A-Za-z0-9_-]{32,128}$').hasMatch(key)) {
      throw StateError('Configure a random 32–128 character base64url API_KEY');
    }
    return LibraryAccess._(sha256.convert(utf8.encode(key)));
  }

  AuthenticationInfo? check(String token) {
    if (token.length > 128 || sha256.convert(utf8.encode(token)) != _digest) {
      return null;
    }
    return AuthenticationInfo('local-reader', {
      const Scope('library.read'),
    }, authId: 'environment');
  }
}

/// This prototype only serves headless JSON reads. Keep browsers, alternate
/// RPC transports and implicit cookies out of the machine-only interface.
Handler libraryOnly(Handler next) => (request) {
  if (request.method != Method.post || request.url.path != '/library/list') {
    return Response(404);
  }
  final headers = request.headers;
  if (headers['origin'] != null || headers['cookie'] != null) {
    return Response(403);
  }
  final types = headers['content-type']?.toList() ?? [];
  if (types.length != 1 ||
      types.single.split(';').first.trim().toLowerCase() !=
          'application/json') {
    return Response(415);
  }
  final credentials = headers['authorization']?.toList() ?? [];
  if (credentials.length != 1 || !credentials.single.startsWith('Bearer ')) {
    return Response(401);
  }
  return next(request);
};

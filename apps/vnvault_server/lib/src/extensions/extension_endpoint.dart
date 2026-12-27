import 'dart:convert';

import 'package:serverpod/serverpod.dart';
import 'package:vnvault_client/validation.dart';

import 'domain/manifest.dart';
import 'domain/types.dart';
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

  Future<String> invoke(
    Session session,
    String id,
    String operation,
    String input,
  ) async {
    if (!extensionIdPattern.hasMatch(id)) {
      throw InvalidParametersException('Invalid extension input');
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(input);
    } on FormatException {
      throw InvalidParametersException('Invalid extension input');
    }
    if (decoded is! Map<String, dynamic>) {
      throw InvalidParametersException('Invalid extension input');
    }
    var accountId = defaultStoreAccountId;
    if (decoded.containsKey('account')) {
      final rawAccount = decoded['account'];
      if (rawAccount is! String || !isValidStoreAccountId(rawAccount)) {
        throw InvalidParametersException('Invalid extension input');
      }
      accountId = rawAccount;
    }
    final cleanInput = Map<String, dynamic>.of(decoded)..remove('account');
    try {
      return jsonEncode(
        await Extensions.instance.invoke(
          id,
          operation,
          cleanInput,
          accountId: accountId,
        ),
      );
    } on DownloadFailureException catch (error) {
      throw InvalidParametersException(error.reason.code);
    } on FormatException {
      throw InvalidParametersException('Invalid extension input');
    }
  }
}

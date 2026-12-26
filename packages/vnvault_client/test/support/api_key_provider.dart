import 'dart:io';

import 'package:vnvault_client/vnvault_client.dart';

/// Reads a Bearer token from an environment variable for live RPC checks.
final class EnvApiKeyProvider implements ClientAuthKeyProvider {
  const EnvApiKeyProvider([this.variable = 'API_KEY']);

  final String variable;

  @override
  Future<String?> get authHeaderValue async =>
      'Bearer ${Platform.environment[variable]!}';
}

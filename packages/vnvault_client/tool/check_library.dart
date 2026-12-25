import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:vnvault_client/vnvault_client.dart';

class _Reader implements ClientAuthKeyProvider {
  @override
  Future<String?> get authHeaderValue async =>
      'Bearer ${Platform.environment['API_KEY']!}';
}

/// Run inside an isolated server container with at least one test game.
Future<void> main(List<String> args) async {
  const base = 'http://127.0.0.1:8080/';
  final url = Uri.parse('${base}library/list');
  final reader = _Reader();
  final bearer = (await reader.authHeaderValue)!;
  final json = {'content-type': 'application/json'};
  final requests = [
    (json, 401),
    ({...json, 'authorization': 'Bearer invalid'}, 401),
    ({'authorization': bearer}, 415),
    ({...json, 'authorization': bearer, 'origin': 'https://example.org'}, 403),
    ({...json, 'authorization': bearer, 'cookie': 'session=test'}, 403),
  ];
  for (final (headers, status) in requests) {
    final response = await http.post(
      url,
      headers: headers,
      body: '{"offset":0}',
    );
    if (response.statusCode != status) {
      throw StateError('Expected $status, received ${response.statusCode}');
    }
  }
  final health = await http.get(Uri.parse('http://127.0.0.1:8082/healthz'));
  if (health.statusCode != 200 || health.body != 'ok') {
    throw StateError('Health probe failed');
  }
  final client = Client(base)..authKeyProvider = reader;
  try {
    final owner = await client.library.profile();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(owner)) {
      throw StateError('Expected a stable library profile');
    }
    final entries = await client.library.list(offset: 0);
    if (entries.isEmpty || entries.length > 100) {
      throw StateError('Expected a populated page');
    }
    if (args.isNotEmpty) {
      final expected = args.single == '1' ? 'start.exe' : 'Example.exe';
      final row = entries.single;
      if (row.id != 1 ||
          row.folder != 'JP/Example' ||
          row.executable != expected) {
        throw StateError('Rescan changed the ID or failed to update the match');
      }
    }
    stdout.writeln(
      'Health, access checks and RPC passed (${entries.length} entries).',
    );
  } finally {
    client.close();
  }
}

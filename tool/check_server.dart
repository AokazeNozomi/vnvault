// Run from the repository root with 'dart tool/check_server.dart'.
// Uses disposable Docker containers, a synthetic library and no host ports.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

String _random(int length) {
  final random = Random.secure();
  return base64Url
      .encode(List.generate(length, (_) => random.nextInt(256)))
      .replaceAll('=', '');
}

Future<void> _docker(List<String> arguments, {Map<String, String>? env}) async {
  final process = await Process.start(
    'docker',
    arguments,
    environment: env,
    mode: ProcessStartMode.inheritStdio,
  );
  if (await process.exitCode != 0) {
    throw StateError('Docker ${arguments.first} failed');
  }
}

Future<void> main() async {
  final root = Directory.current.absolute.path;
  for (final path in ['apps/vnvault_server', 'packages/vnvault_client']) {
    if (!File('$path/pubspec.yaml').existsSync()) {
      throw StateError('Run from the workspace root');
    }
  }
  final id = 'vnvault-${_random(9).toLowerCase()}';
  final db = '$id-db';
  final env = {'POSTGRES_PASSWORD': _random(32), 'API_KEY': _random(32)};
  await _docker(['network', 'create', id]);
  try {
    await _docker([
      'run',
      '--detach',
      '--rm',
      '--name',
      db,
      '--network',
      id,
      '--tmpfs',
      '/var/lib/postgresql/data',
      '-e',
      'POSTGRES_USER=vnvault',
      '-e',
      'POSTGRES_DB=vnvault',
      '-e',
      'POSTGRES_PASSWORD',
      'postgres:17.6-bookworm',
    ], env: env);
    try {
      await _docker([
        'run',
        '--rm',
        '--network',
        id,
        '--user',
        '1000:10000',
        '-e',
        'HOME=/tmp',
        '-e',
        'API_KEY',
        '-e',
        'POSTGRES_PASSWORD',
        '-e',
        'DB_HOST=$db',
        '-e',
        'LIBRARY_ROOT=/tmp/library',
        '-v',
        '$root/apps/vnvault_server:/server:ro',
        '-v',
        '$root/packages/vnvault_client:/client:ro',
        '-v',
        '$root/tool/check_server.sh:/check_server.sh:ro',
        'dart:3.14.0-sdk',
        'bash',
        '/check_server.sh',
      ], env: env);
    } finally {
      await _docker(['stop', db]);
    }
  } finally {
    await _docker(['network', 'rm', id]);
  }
}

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

Future<void> _docker(
  List<String> arguments, {
  Map<String, String>? env,
  bool sources = false,
}) async {
  final process = await Process.start(
    'docker',
    arguments,
    environment: env,
    mode: sources ? ProcessStartMode.normal : ProcessStartMode.inheritStdio,
  );
  if (sources) {
    // Send an immutable source snapshot. Bind mounts can lose a script or
    // mix revisions while files are regenerated on the development machine.
    final output = stdout.addStream(process.stdout);
    final errors = stderr.addStream(process.stderr);
    final tar = await Process.start('tar', [
      '-cf',
      '-',
      'pubspec.lock',
      'tool/check_server.sh',
      'apps/vnvault_host/bin/agent.dart',
      'apps/vnvault_host/lib',
      'apps/vnvault_host/pubspec.yaml',
      for (final part in [
        'pubspec.yaml',
        'lib',
        'bin',
        'config',
        'migrations',
        'test',
      ])
        'apps/vnvault_server/$part',
      for (final part in ['pubspec.yaml', 'lib', 'tool', 'test'])
        'packages/vnvault_client/$part',
    ]);
    final diagnostics = tar.stderr.transform(utf8.decoder).join();
    await tar.stdout.pipe(process.stdin);
    await Future.wait([output, errors]);
    if (await tar.exitCode != 0) throw StateError(await diagnostics);
  }
  if (await process.exitCode != 0) {
    throw StateError('Docker ${arguments.first} failed');
  }
}

Future<void> main() async {
  for (final path in ['apps/vnvault_server', 'packages/vnvault_client']) {
    if (!File('$path/pubspec.yaml').existsSync()) {
      throw StateError('Run from the workspace root');
    }
  }
  final id = 'vnvault-${_random(9).toLowerCase()}';
  final db = '$id-db';
  final env = {
    'POSTGRES_PASSWORD': _random(32),
    'API_KEY': _random(32),
    'HOST_AGENT_KEY': _random(32),
    'HOST_SECRET': _random(32),
  };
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
      await _docker(
        [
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
          'HOST_AGENT_KEY',
          '-e',
          'HOST_SECRET',
          '-e',
          'POSTGRES_PASSWORD',
          '-e',
          'DB_HOST=$db',
          '-e',
          'LIBRARY_ROOT=/tmp/library',
          '-i',
          '-w',
          '/tmp',
          'dart:3.14.4-sdk',
          'bash',
          '-ec',
          'tar xf - && bash tool/check_server.sh',
        ],
        env: env,
        sources: true,
      );
    } finally {
      await _docker(['stop', db]);
    }
  } finally {
    await _docker(['network', 'rm', id]);
  }
}

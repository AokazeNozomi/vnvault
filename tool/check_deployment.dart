// Exercise the release image and Compose files with disposable volumes only.
// dart tool/check_deployment.dart vnvault:check [previous-image] [--matches=export.json]
import 'dart:convert';
import 'dart:io';
import 'dart:math';

String _secret() =>
    base64Encode(List.generate(32, (_) => Random.secure().nextInt(256)));

Future<String> docker(List<String> args, {Map<String, String>? env}) async {
  final result = await Process.run('docker', args, environment: env);
  if (result.exitCode != 0) {
    // Never echo an environment or inspect output on failure.
    throw StateError('Docker ${args.first} failed: ${result.stderr}');
  }
  return (result.stdout as String).trim();
}

const _override = r'''
services:
  server:
    environment:
      EXTENSION_HOSTS: downloads.example.org
    healthcheck:
      interval: 4s
      timeout: 10s
      retries: 30
      start_period: 40s
    volumes: !override
      - library:/library:ro
      - ${TEST_DATA}:/data
      - scratch:/scratch
    networks:
      proxy:
        aliases: [api]
  postgres:
    healthcheck:
      start_period: 90s
      retries: 30
      timeout: 10s
    volumes: !override
      - database:/var/lib/postgresql/data
      - ./init.sql:/docker-entrypoint-initdb.d/10-vnvault.sql:ro
  gateway:
    image: caddy:2.10.2-alpine
    environment:
      VNV_SITE: ${TEST_SITE}
      VNV_BACKEND: api
      VNV_SETUP_FROM: private_ranges
    volumes:
      - ./Caddyfile:/etc/caddy/Caddyfile:ro
    networks:
      proxy:
        aliases: ["${TEST_SITE}"]
  probe:
    image: dart:3.14.0-sdk
    user: "1000:10000"
    command: ["sleep", "infinity"]
    networks: [proxy]
    environment:
      HOME: /tmp
      TEST_SITE: ${TEST_SITE}
    volumes:
      - ./probe.dart:/probe.dart:ro
  snapshot:
    image: postgres:17.6-bookworm
    command: ["sleep", "infinity"]
    network_mode: none
    volumes:
      - data:/source:ro
      - recovered:/copy
volumes:
  database:
  library:
  recovered:
''';

class _Site {
  _Site(this.directory, this.project, this.name, String image)
    : env = {
        'VNV_IMAGE': image,
        'TEST_DATA': 'data',
        'DB_PASSWORD': _secret(),
        'POSTGRES_PASSWORD': _secret(),
        'EXTENSION_SECRET_KEY': _secret(),
        'COMPOSE_PROJECT_NAME': project,
        'TEST_SITE': '$name.test',
        'PUBLIC_BASE_URL': 'https://$name.test',
        'PROXY_NETWORK': '$project-proxy',
        'CONTENT_POLICY': name == 'standard' ? 'standard_only' : 'unrestricted',
        'AUTH_MODE': 'local',
        'LIBRARY_PATH': '/unused',
        'POSTGRES_PATH': '/unused',
      };

  final String directory, project, name;
  final Map<String, String> env;
  bool networkCreated = false;
  String get network => env['PROXY_NETWORK']!;
  String get database => '${project}_database';
  String get library => '${project}_library';

  Future<String> compose(List<String> args) => docker([
    'compose',
    '-p',
    project,
    '--project-directory',
    directory,
    '-f',
    '$directory/compose.yaml',
    '-f',
    '$directory/probe.yaml',
    ...args,
  ], env: env);

  Future<String> execute(String service, List<String> args) =>
      compose(['exec', '-T', service, ...args]);

  Future<String> container(String service) => compose(['ps', '-q', service]);

  // Write as the unprivileged probe user. docker cp can turn a mode-0600
  // source into a root-owned file that the probe cannot read on Linux.
  // Neither arguments nor files on the workstation carry the session keys.
  Future<void> _writeProbe(String filename, String value) async {
    if (!const {'foreign', 'root.crt', 'matches.json'}.contains(filename)) {
      throw ArgumentError('Unexpected probe input');
    }
    final process = await Process.start('docker', [
      'exec',
      '-i',
      await container('probe'),
      'sh',
      '-ec',
      'umask 077; cat > "/tmp/$filename"',
    ]);
    final drained = Future.wait([
      process.stdout.drain<void>(),
      process.stderr.drain<void>(),
    ]);
    process.stdin.add(utf8.encode(value));
    await process.stdin.close();
    await drained;
    if (await process.exitCode != 0) {
      throw StateError('Failed to transfer a probe input');
    }
  }

  Future<void> prepare({required bool seedStore}) async {
    await docker(['network', 'create', '--internal', network]);
    networkCreated = true;
    // Start just Caddy to learn its address. The test driver shares the
    // bridge but must not have trusted proxy privileges.
    env['TRUSTED_PROXIES'] = '127.0.0.1/32';
    await compose(['create', '--no-build']);
    await compose(['start', 'gateway']);
    final gateway = await container('gateway');
    final ip = InternetAddress(
      await docker([
        'inspect',
        '--format',
        '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}',
        gateway,
      ]),
    );
    if (ip.type != InternetAddressType.IPv4) {
      throw StateError('Missing Caddy IPv4 address');
    }
    env['TRUSTED_PROXIES'] = '${ip.address}/32';
    await docker([
      'run',
      '--rm',
      '--network',
      'none',
      '-v',
      '$database:/db',
      '-v',
      '$library:/library',
      'postgres:17.6-bookworm',
      'sh',
      '-ec',
      'chown 1000:10000 /db && chmod 700 /db && '
          'mkdir -p /library/$name /library/Patches/skip && '
          'printf "game payload" > /library/$name/launch.exe && '
          'touch /library/Patches/skip/ignored.exe',
    ]);
    stdout.writeln('Starting isolated $name services');
    await compose([
      'up',
      '-d',
      '--no-build',
      '--wait',
      '--wait-timeout',
      '360',
    ]);
    await checkImage();
    final ca = await docker([
      'exec',
      gateway,
      'cat',
      '/data/caddy/pki/authorities/local/root.crt',
    ]);
    await _writeProbe('root.crt', '$ca\n');
    await execute('server', [
      'sh',
      '-ec',
      'printf "$name" > /data/check-marker',
    ]);
    await verify('setup');
    if (seedStore) await verify('install');
  }

  Future<void> checkImage() async {
    final api = await container('server');
    final info = await docker([
      'inspect',
      '--format',
      '{{.Config.User}} {{.HostConfig.ReadonlyRootfs}} {{len .HostConfig.PortBindings}} {{.Image}}',
      api,
    ]);
    if (info != '1000:10000 true 0 ${env['VNV_IMAGE']}') {
      throw StateError(
        'Unexpected image, UID, writable root or published port',
      );
    }
    final db = await docker([
      'inspect',
      '--format',
      '{{.Config.User}} {{len .HostConfig.PortBindings}}',
      await container('postgres'),
    ]);
    if (db != '1000:10000 0') {
      throw StateError('Unexpected database identity or ports');
    }
  }

  Future<void> verify(String phase) async {
    final output = await execute('probe', ['dart', '/probe.dart', phase]);
    if (!output.endsWith('PASS')) throw StateError('Probe did not complete');
    stdout.writeln('$name $phase PASS');
  }

  Future<void> swapCredentials(_Site other) async {
    final credentials = await other.execute('probe', [
      'cat',
      '/tmp/credentials',
    ]);
    await _writeProbe('foreign', credentials);
    await verify('isolation');
  }

  Future<void> recreate(String image) async {
    env['VNV_IMAGE'] = image;
    await compose([
      'up',
      '-d',
      '--no-build',
      '--no-deps',
      '--force-recreate',
      '--wait',
      '--wait-timeout',
      '360',
      'server',
    ]);
    await checkImage();
    if (await execute('server', ['cat', '/data/check-marker']) != name) {
      throw StateError('Restored data volume belongs to another site');
    }
  }

  Future<void> stageMatches(List<String> ids) async {
    // Project IDs onto synthetic folders. No original paths leave the host.
    final records = [
      for (var i = 0; i < ids.length; i++)
        {'folder': 'Imports/entry-$i', 'vndbId': ids[i]},
    ];
    await _writeProbe('matches.json', jsonEncode(records));
    await docker([
      'run',
      '--rm',
      '--network',
      'none',
      '-v',
      '$library:/library',
      'postgres:17.6-bookworm',
      'sh',
      '-ec',
      'i=0; while [ "\$i" -lt "${ids.length}" ]; do '
          'mkdir -p "/library/Imports/entry-\$i"; '
          'touch "/library/Imports/entry-\$i/start.exe"; i=\$((i+1)); done',
    ]);
  }

  Future<void> restore(String candidate, List<String> ids) async {
    final previous = env['VNV_IMAGE']!;
    await compose(['stop', 'server']);
    // Snapshot while quiescent, keeping the original volume and database.
    await execute('snapshot', [
      'sh',
      '-ec',
      'cp -a /source/. /copy/ && test -f /copy/check-marker',
    ]);
    await execute('postgres', [
      'pg_dump',
      '-U',
      'postgres',
      '-Fc',
      '-f',
      '/tmp/library.dump',
      'vnvault',
    ]);
    if (candidate != previous) {
      await recreate(candidate);
      await verify('upgrade');
      await compose(['stop', 'server']);
    }
    await execute('postgres', [
      'sh',
      '-ec',
      'createdb -U postgres -O vnvault restored && '
          'pg_restore -U postgres -d restored --exit-on-error /tmp/library.dump && '
          'psql -U postgres -v ON_ERROR_STOP=1 -c "ALTER DATABASE vnvault RENAME TO original" '
          '-c "ALTER DATABASE restored RENAME TO vnvault"',
    ]);
    env['TEST_DATA'] = 'recovered';
    if (candidate != previous) {
      await recreate(previous);
      await verify('rollback');
    }
    await recreate(candidate);
    await stageMatches(ids);
    await verify('restored');
    if (candidate != previous) {
      // Old images predate the review tokens. Configure the store only after
      // returning to the candidate, then verify the state across a restart.
      await verify('install');
      await recreate(candidate);
    }
    await verify('catalog');
  }

  Future<void> close() async {
    if (!networkCreated) return;
    try {
      if (env.containsKey('TRUSTED_PROXIES')) {
        await compose(['down', '--volumes', '--timeout', '5']);
      }
    } finally {
      await docker(['network', 'rm', network]);
    }
  }
}

Future<String> _resolve(String image) async {
  if (!RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9./:_-]*$').hasMatch(image)) {
    throw ArgumentError('Invalid local image reference');
  }
  return docker(['image', 'inspect', '--format', '{{.Id}}', image]);
}

Future<void> main(List<String> args) async {
  final flag = args.where((s) => s.startsWith('--matches=')).toList();
  final refs = args.where((s) => !s.startsWith('--matches=')).toList();
  if (refs.isEmpty || refs.length > 2 || flag.length > 1) {
    throw ArgumentError(
      'Provide candidate, optional previous image and optional --matches=path',
    );
  }
  final image = await _resolve(refs.first);
  final previous = refs.length == 2 ? await _resolve(refs.last) : image;
  final ids = <String>[];
  if (flag.isNotEmpty) {
    final file = File(flag.single.substring('--matches='.length));
    if (await file.length() > 450000) {
      throw ArgumentError('Export is too large');
    }
    try {
      final rows = jsonDecode(await file.readAsString()) as List<dynamic>;
      for (final row in rows.cast<Map<String, dynamic>>()) {
        final id = row['vndbId'] as String;
        if (!RegExp(r'^v[1-9][0-9]{0,9}$').hasMatch(id)) {
          throw const FormatException();
        }
        ids.add(id);
      }
      if (ids.isEmpty || ids.length > 2000) throw const FormatException();
    } on Object {
      throw const FormatException('Use a valid Playnite export');
    }
  }
  final sample = List.generate(102, (i) => 'v${i + 1}');
  final temp = await Directory.systemTemp.createTemp('vnvault-sites-');
  final prefix = 'vn${Random.secure().nextInt(1 << 32).toRadixString(16)}';
  final sites = [
    for (final name in ['standard', 'private'])
      _Site(temp.path, '$prefix$name', name, previous),
  ];
  try {
    for (final file in ['compose.yaml', 'init.sql']) {
      await File('deploy/$file').copy('${temp.path}/$file');
    }
    await File('tool/deployment_probe.dart').copy('${temp.path}/probe.dart');
    await File('${temp.path}/probe.yaml').writeAsString(_override);
    final site = await File('deploy/Caddyfile').readAsString();
    await File('${temp.path}/Caddyfile')
        .writeAsString('{\n local_certs\n skip_install_trust\n}\n$site');
    stdout.writeln('Verifying $image');
    for (final site in sites) {
      await site.prepare(seedStore: image == previous);
    }
    await sites.first.swapCredentials(sites.last);
    await sites.last.swapCredentials(sites.first);
    await sites.first.restore(image, sample);
    await sites.last.restore(image, ids.isEmpty ? sample : ids);
    // Keep both browser sessions and API keys valid until the restored pair
    // have rejected one another's credentials on the actual candidate.
    await sites.first.swapCredentials(sites.last);
    await sites.last.swapCredentials(sites.first);
    for (final site in sites) {
      await site.verify('revoke');
    }
  } finally {
    try {
      await Future.wait(sites.map((s) => s.close()));
    } finally {
      await temp.delete(recursive: true);
    }
  }
}

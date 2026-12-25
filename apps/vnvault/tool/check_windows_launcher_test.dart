// Run via tool/check-windows-launch.ps1 with a locally built VNVault image.
// The test creates its own database, library, game and loopback gateway.
// There is deliberately no API key, game path or endpoint input.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/launcher_controller.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/library/library_controller.dart';
import 'package:vnvault/features/work/work_controller.dart';
import 'package:vnvault/features/work/work_repository.dart';
import 'package:vnvault_client/installer.dart';

const _source = r'''
#include <direct.h>
#include <stdio.h>
int main(void) {
  FILE *edition = fopen("edition.dat", "rb");
  if (!edition) return 1;
  int c = fgetc(edition);
  fclose(edition);
  if (c != 'A' && c != 'B') return 2;
  _mkdir("Saves");
  FILE *slot = fopen("Saves/slot01.dat", "ab");
  if (!slot || fputc(c, slot) != c) return 3;
  return fclose(slot) == 0 ? 0 : 4;
}
''';

String _secret() {
  final random = Random.secure();
  return base64Url.encode(List.generate(36, (_) => random.nextInt(256)));
}

Future<String> _digest(File file) async =>
    (await file.openRead().transform(sha256).first).toString();

Future<String> _fixture(Directory library) async {
  final compiler = Platform.environment['VNV_TEST_GCC']!;
  expect(p.basename(compiler).toLowerCase(), 'gcc.exe');
  final game = await Directory(p.join(library.path, 'Synthetic'))
      .create(recursive: true);
  final patch = await Directory(
    p.join(library.path, 'Patches', 'Synthetic', 'second'),
  ).create(recursive: true);
  await File(p.join(game.path, 'edition.dat')).writeAsString('A');
  await File(p.join(patch.path, 'edition.dat')).writeAsString('B');
  final source = await File(p.join(library.parent.path, 'probe.c'))
      .writeAsString(_source);
  final exe = File(p.join(game.path, 'game.exe'));
  final build = await Process.run(compiler, [
    '-Os',
    '-s',
    '-static',
    source.path,
    '-o',
    exe.path,
  ]);
  expect(build.exitCode, 0, reason: build.stderr.toString());
  return _digest(exe);
}

// Only the newly compiled fixture is eligible for CreateProcess. Enforce this
// at the last possible point, after save synchronization and before launch.
class _FixtureRuntime extends GameRuntime {
  _FixtureRuntime(this.profile, this.hash) : super(private: true) {
    enablePrivate(profile);
  }
  final Directory profile;
  final String hash;

  @override
  Future<GameProcess> launch({
    required Directory directory,
    required String executable,
    required Directory prefix,
    LaunchProfile profile = const LaunchProfile(),
  }) async {
    expect(executable, 'game.exe');
    expect(profile.arguments, isEmpty);
    final path = await directory.resolveSymbolicLinks();
    expect(p.isWithin(await this.profile.resolveSymbolicLinks(), path), isTrue);
    await for (final entry in directory.list(followLinks: false)) {
      expect(entry, isNot(isA<Link>()));
      expect(
        p.basename(entry.path),
        isIn(['game.exe', 'edition.dat', '.vnvault-manifest.json', 'Saves']),
      );
    }
    expect(await _digest(File(p.join(path, executable))), hash);
    final game = await super.launch(
      directory: directory,
      executable: executable,
      prefix: prefix,
      profile: profile,
    );
    expect(await game.exitCode, 0);
    return game;
  }
}

Future<String> _docker(List<String> args, {Map<String, String>? env}) async {
  final command = await Process.run('docker.exe', [
    '--host=npipe:////./pipe/docker_engine',
    ...args,
  ], environment: env);
  if (command.exitCode != 0) {
    throw StateError('Docker ${args.first} failed: ${command.stderr}');
  }
  return (command.stdout as String).trim();
}

Future<void> _ready(Future<bool> Function() check, String reason) async {
  final limit = DateTime.now().add(const Duration(seconds: 45));
  while (!await check()) {
    if (DateTime.now().isAfter(limit)) fail(reason);
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

Future<Uri> _start(Directory library, String key) async {
  final image = Platform.environment['VNV_TEST_IMAGE']!;
  expect(image, matches(RegExp(r'^vnvault:[a-zA-Z0-9][a-zA-Z0-9_.-]*$')));
  final name =
      'vnv-launch-${sha256.convert(utf8.encode(_secret())).toString().substring(0, 12)}';
  final db = '$name-db';
  final server = '$name-app';
  final password = _secret();
  await _docker(['network', 'create', '--internal', name]);
  addTearDown(() => _docker(['network', 'rm', name]));
  Future<void> run(
    String target,
    List<String> args,
    Map<String, String> env,
  ) async {
    final id = await _docker([
      'create',
      '--pull=never',
      '--name',
      target,
      '--network',
      name,
      for (final variable in env.keys) ...['-e', variable],
      ...args,
    ], env: env);
    addTearDown(() => _docker(['rm', '--force', '--volumes', id]));
    await _docker(['start', id]);
  }

  await run(
    db,
    ['--tmpfs', '/var/lib/postgresql/data', 'postgres:17.6-bookworm'],
    {
      'POSTGRES_DB': 'vnvault',
      'POSTGRES_USER': 'vnvault',
      'POSTGRES_PASSWORD': password,
    },
  );
  await _ready(
    () async =>
        await _docker([
          'exec',
          db,
          'sh',
          '-c',
          'pg_isready -q -h 127.0.0.1 -U vnvault && echo ready || echo waiting',
        ]) ==
        'ready',
    'Postgres did not start',
  );
  await run(
    server,
    [
      '--mount',
      'type=bind,source=${library.path},target=/library,readonly',
      image,
    ],
    {
      'API_KEY': key,
      'API_KEY_SCOPES': 'library.read,library.download,saves.write',
      'EXTENSION_SECRET_KEY': base64.encode(
        base64Url.decode(_secret()).sublist(0, 32),
      ),
      'PUBLIC_BASE_URL': 'http://localhost:8082',
      'DB_HOST': db,
      'DB_PASSWORD': password,
    },
  );
  await _ready(() async {
    if ((await _docker(['logs', server]))
        .contains('Library scan complete (1 candidates)')) {
      return true;
    }
    if (await _docker(['inspect', '--format', '{{.State.Running}}', server]) !=
        'true') {
      fail('The disposable server exited before indexing');
    }
    return false;
  }, 'Server did not index the fixture');
  // The app and database remain on an internal network with no egress.
  // Only Caddy has a second network and a random host loopback port.
  final config = await File(p.join(library.parent.path, 'Caddyfile'))
      .writeAsString('''
{
  admin off
  auto_https off
}
:8090 {
  handle_path /api/rpc/* {
    reverse_proxy $server:8080
  }
  handle {
    reverse_proxy $server:8082
  }
}
''');
  final edge = '$name-edge';
  final gateway = '$name-gateway';
  await _docker(['network', 'create', edge]);
  addTearDown(() => _docker(['network', 'rm', edge]));
  await run(gateway, [
    '--network',
    edge,
    '--mount',
    'type=bind,source=${config.path},target=/etc/caddy/Caddyfile,readonly',
    '-p',
    '127.0.0.1::8090',
    'caddy:2.10.2-alpine',
  ], {});
  final address = await _docker(['port', gateway, '8090/tcp']);
  expect(address, matches(RegExp(r'^127\.0\.0\.1:\d+$')));
  final origin = Uri.parse('http://$address/');
  expect(origin.port, isNot(8080));
  final client = HttpClient()..findProxy = (_) => 'DIRECT';
  try {
    await _ready(() async {
      try {
        final request = await client.getUrl(origin.resolve('healthz'));
        request.followRedirects = false;
        final response = await request.close();
        await response.drain<void>();
        return response.statusCode == 200;
      } on IOException {
        return false;
      }
    }, 'Loopback gateway did not start');
  } finally {
    client.close(force: true);
  }
  return origin;
}

class _Loopback extends HttpOverrides {
  _Loopback(this.origin);
  final Uri origin;
  final paths = <String>[];

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = (uri) {
          if (uri.origin != origin.origin) {
            throw StateError('Unexpected request outside the test gateway');
          }
          paths.add(uri.path);
          return 'DIRECT';
        };
}

void main() {
  test(
    'verified install, native play, patch, offline rollback and save recovery',
    () async {
      final root = await Directory.systemTemp.createTemp('fixture-');
      addTearDown(() => root.delete(recursive: true));
      final library = Directory(p.join(root.path, 'source'));
      final hash = await _fixture(library);
      final key = _secret();
      final origin = await _start(library, key);
      final guard = _Loopback(origin);
      final paths = guard.paths;
      final previous = HttpOverrides.current;
      HttpOverrides.global = guard;
      addTearDown(() => HttpOverrides.global = previous);
      const id = 1;

      Future<void> session(
        String profile,
        bool online,
        Future<void> Function(Launcher, ProviderContainer) run,
      ) async {
        final volume = await Directory(p.join(root.path, profile)).create();
        final connection = await LibraryConnection.open(
          origin: origin,
          root: volume,
          key: online ? key : '',
          runtime: _FixtureRuntime(volume, hash),
          private: true,
        );
        final scope = ProviderContainer(
          overrides: [connectionProvider.overrideWithValue(connection)],
        );
        try {
          await scope.read(libraryProvider.future);
          await _ready(() async {
            final result = scope.read(libraryProvider).requireValue;
            return !result.refreshing &&
                result.stale != online &&
                result.novels.isNotEmpty;
          }, 'Missing catalog');
          final novel = scope.read(libraryProvider).requireValue.novels.single;
          expect(novel.id, id);
          expect(novel.folder, 'Synthetic');
          await run(Launcher(connection, novel, connection.preferences), scope);
        } finally {
          scope.dispose();
          await connection.close();
        }
      }

      Future<void> install(
        Launcher game,
        ProviderContainer scope,
        String patch,
      ) async {
        final version = GameInstaller.buildId(
          await game.server.client.build.manifest(id, patch),
        );
        final queue = scope.read(transfersControllerProvider.notifier);
        await queue.enqueue(
          Download(
            entry: id,
            title: game.novel.title,
            patch: patch,
            paused: false,
          ),
        );
        await _ready(() async {
          final jobs = await game.server.jobs.all();
          if (jobs.any((job) => job.paused)) fail('Install paused for $patch');
          final state = scope.read(transfersControllerProvider);
          return jobs.isEmpty && state.active == null && state.queue.isEmpty;
        }, 'Install did not finish');
        expect(await game.server.installer.currentBuild(id), version);
        expect(await _digest(await game.executable()), hash);
      }

      Future<void> verify(Launcher game, String state) async {
        final exe = await game.executable();
        expect(await _digest(exe), hash);
        expect(
          await File(p.join(exe.parent.path, 'Saves', 'slot01.dat'))
              .readAsString(),
          state,
        );
      }

      late String base;
      await session('one', true, (game, scope) async {
        expect(await game.server.client.build.patches(id), ['second']);
        await install(game, scope, '');
        base = (await game.server.installer.currentBuild(id))!;
        await game.play();
        await verify(game, 'A');
        await install(game, scope, 'second');
        expect(await game.server.installer.currentBuild(id), isNot(base));
        await verify(game, 'A');
        await game.play();
        await verify(game, 'AB');
        expect(await (await game.saves()).history(), hasLength(2));
      });
      expect(
        paths.where((path) => path.startsWith('/api/v1/files/')).length,
        greaterThanOrEqualTo(3),
      );
      final before = paths.length;
      await session('one', false, (game, scope) async {
        expect(game.novel.installed, isTrue);
        await verify(game, 'AB');
        await game.server.exclusive(
          id,
          () => game.server.installer.rollback(
            id,
            extraSaveFiles: (directory, exe) =>
                Launcher.extraSaveFiles(game.server, id, directory, exe),
          ),
        );
        expect(await game.server.installer.currentBuild(id), base);
        await verify(game, 'AB');
        await game.play();
        await verify(game, 'ABA');
      });
      expect(
        paths,
        hasLength(before),
        reason: 'Offline restart contacted the gateway',
      );
      await session('one', true, (game, scope) async {
        await game.play();
        await verify(game, 'ABAA');
        final history = await (await game.saves()).history();
        expect(history, hasLength(4));
        expect(history.any((snapshot) => snapshot.conflict), isFalse);
        expect(history.map((s) => s.digest).toSet(), hasLength(4));
        var head = history.singleWhere((s) => s.current);
        for (var i = 0; i < 3; i++) {
          head = history.singleWhere((s) => s.id == head.parent);
        }
        expect(head.parent, isNull);
      });
      // A clean profile must be able to retrieve the actual saved bytes.
      await session('two', true, (game, scope) async {
        await install(game, scope, '');
        final sync = await game.saves();
        expect((await sync.beforeLaunch())?.current, isTrue);
        await verify(game, 'ABAA');
        expect(await sync.afterExit(), isNull);
      });
    },
    timeout: const Timeout(Duration(minutes: 4)),
    skip: !Platform.isWindows,
  );
}

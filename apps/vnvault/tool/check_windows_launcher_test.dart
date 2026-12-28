// Run via tool/check-windows-launch.ps1 with a locally built VNVault image.
// The test creates its own database, library, game and loopback gateway.
// There is deliberately no API key, game path or endpoint input.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:vnvault/app/app_shell.dart';
import 'package:vnvault/app/session_coordinator.dart';
import 'package:vnvault/features/auth/auth_controller.dart';
import 'package:vnvault/features/auth/session_token_store.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/launcher_controller.dart';
import 'package:vnvault/features/launcher/launcher_view.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/library/details_view.dart';
import 'package:vnvault/features/library/library_controller.dart';
import 'package:vnvault/features/library/library_repository.dart';
import 'package:vnvault/features/settings/settings_controller.dart';
import 'package:vnvault/features/work/work_controller.dart';
import 'package:vnvault/features/work/work_repository.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault/main.dart' show VNVault;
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

// Verify against the compiler output, independently of any server receipt.
// Do not allow a downloaded DLL beside the approved executable.
void _verifyProgram(Directory root, File file, String hash) {
  expect(p.basename(file.path), 'game.exe');
  expect(
    p.isWithin(
      root.resolveSymbolicLinksSync(),
      file.resolveSymbolicLinksSync(),
    ),
    isTrue,
  );
  for (final entry in file.parent.listSync(followLinks: false)) {
    expect(entry, isNot(isA<Link>()));
    expect(
      p.basename(entry.path),
      isIn(['game.exe', 'edition.dat', '.vnvault-manifest.json', 'Saves']),
    );
  }
  expect(sha256.convert(file.readAsBytesSync()).toString(), hash);
}

// Simulate a crash after a restore saved the old copy. The returned action
// checks both slots and the active release before removing only our marker.
void Function() _interruptRestore(File executable) {
  final release = executable.parent;
  final pointer = File(p.join(release.parent.path, 'state.json'));
  final selected = pointer.readAsStringSync();
  final slot = File(p.join(release.path, 'Saves', 'slot01.dat'));
  expect(slot.readAsStringSync(), 'A');
  final previous =
      File(
          p.join(
            slot.parent.path,
            '.vnvault-restore-0123456789abcdef.slot01.dat.previous',
          ),
        )
        ..createSync(exclusive: true)
        ..writeAsStringSync('original save', flush: true);
  return () {
    expect(pointer.readAsStringSync(), selected);
    expect(slot.readAsStringSync(), 'A');
    expect(previous.readAsStringSync(), 'original save');
    previous.deleteSync();
  };
}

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
    expect(profile.arguments, isEmpty);
    _verifyProgram(
      this.profile,
      File(p.join(directory.path, executable)),
      hash,
    );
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
  final client = _Loopback(origin).createHttpClient(null);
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
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late String hash, key;
  late Uri origin;
  late List<String> paths;
  setUp(() async {
    // The wrapper points Windows profile paths into this temporary project.
    // Never use a real desktop profile when exercising the production UI.
    final profile = Platform.environment['USERPROFILE'];
    if (profile == null ||
        !p.equals(profile, p.join(Directory.current.path, 'profile')) ||
        !p.basename(Directory.current.path).startsWith('vnv-launch-')) {
      fail('Run through tool/check-windows-launch.ps1');
    }
    root = await Directory.systemTemp.createTemp('fixture-');
    addTearDown(() => root.delete(recursive: true));
    final library = Directory(p.join(root.path, 'source'));
    hash = await _fixture(library);
    key = _secret();
    origin = await _start(library, key);
    final guard = _Loopback(origin);
    paths = guard.paths;
    final previous = HttpOverrides.current;
    HttpOverrides.global = guard;
    addTearDown(() => HttpOverrides.global = previous);
  });

  test(
    'verified install, native play, patch, offline rollback and save recovery',
    () async {
      const id = 1;

      Future<void> session(
        String profile,
        bool online,
        Future<void> Function(Launcher, ProviderContainer, WorkDatabase) run,
      ) async {
        final volume = await Directory(p.join(root.path, profile)).create();
        final opened = await openLibrarySession(
          origin: origin,
          root: volume,
          key: online ? key : '',
          runtime: _FixtureRuntime(volume, hash),
          private: true,
        );
        final scope = ProviderContainer(
          overrides: [
            connectionProvider.overrideWithValue(opened.connection),
            gameRuntimeProvider.overrideWithValue(opened.runtime),
            libraryDatabaseProvider.overrideWithValue(opened.database),
            preferencesStoreProvider.overrideWithValue(opened.database),
            saveMappingStoreProvider.overrideWithValue(opened.database),
            workDatabaseProvider.overrideWithValue(opened.jobs),
            extraSaveFilesProvider.overrideWithValue(opened.extraSaveFiles),
          ],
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
          await run(
            Launcher(
              opened.connection,
              opened.runtime,
              opened.database,
              novel,
              opened.connection.preferences,
            ),
            scope,
            opened.jobs,
          );
        } finally {
          scope.dispose();
          await opened.connection.close();
        }
      }

      Future<void> install(
        Launcher game,
        ProviderContainer scope,
        WorkDatabase jobs,
        String patch, {
        Download? retry,
      }) async {
        final version = GameInstaller.buildId(
          await game.server.controlClient.build.manifest(id, patch),
        );
        final queue = scope.read(transfersControllerProvider.notifier);
        await queue.enqueue(
          entry: retry?.entry ?? id,
          title: retry?.title ?? game.novel.title,
          patch: retry?.patch ?? patch,
        );
        await _ready(() async {
          final allJobs = await jobs.all();
          if (allJobs.any((job) => job.paused)) {
            fail('Install paused for $patch');
          }
          final state = scope.read(transfersControllerProvider);
          return allJobs.isEmpty && state.active == null && state.queue.isEmpty;
        }, 'Install did not finish');
        expect(
          scope.read(transfersControllerProvider).queue.any((j) => j.paused),
          isFalse,
        );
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
      late void Function() recover;
      await session('one', true, (game, scope, jobs) async {
        expect(await game.server.client.build.patches(id), ['second']);
        await install(game, scope, jobs, '');
        base = (await game.server.installer.currentBuild(id))!;
        await game.play();
        await verify(game, 'A');
        final exe = await game.executable();
        recover = _interruptRestore(exe);
        // Force a real repair without touching the verified executable.
        await File(p.join(exe.parent.path, 'edition.dat'))
            .writeAsString('damaged');
        final transfers = scope.read(transfersControllerProvider.notifier);
        await transfers.enqueue(entry: id, title: game.novel.title);
        await _ready(() async {
          final state = scope.read(transfersControllerProvider);
          return state.active == null &&
              state.queue.length == 1 &&
              state.queue.single.paused;
        }, 'Repair must pause for unresolved saves');
        expect(
          scope.read(transfersControllerProvider).queue.single.saveRecovery,
          isTrue,
        );
      });
      // The reason must survive closing and reopening the profile.
      await session('one', true, (game, scope, jobs) async {
        final paused = (await jobs.all()).single;
        expect(paused.paused && paused.saveRecovery, isTrue);
        expect(paused.patch, isEmpty);
        expect(await game.server.installer.currentBuild(id), base);
        await verify(game, 'A');
        recover();
        await install(game, scope, jobs, '', retry: paused);
        final repaired = await game.executable();
        expect(
          await File(p.join(repaired.parent.path, 'edition.dat'))
              .readAsString(),
          'A',
        );
        await verify(game, 'A');
        await install(game, scope, jobs, 'second');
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
      await session('one', false, (game, scope, jobs) async {
        expect(game.novel.installed, isTrue);
        await verify(game, 'AB');
        await game.server.exclusive(
          id,
          () => game.server.installer.rollback(
            id,
            extraSaveFiles: (directory, exe) => Launcher.extraSaveFiles(
              game.server,
              game.runtime,
              game.store,
              id,
              directory,
              exe,
            ),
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
      await session('one', true, (game, scope, jobs) async {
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
      await session('two', true, (game, scope, jobs) async {
        await install(game, scope, jobs, '');
        final sync = await game.saves();
        expect((await sync.beforeLaunch())?.current, isTrue);
        await verify(game, 'ABAA');
        expect(await sync.afterExit(), isNull);
      });
    },
    timeout: const Timeout(Duration(minutes: 4)),
    skip: !Platform.isWindows,
  );

  testWidgets(
    'connect, install, play, patch, restore and roll back through launcher controls',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final support = Directory(p.join(root.path, 'screen'))..createSync();

      // The test binding advances animation time. Real sockets, SQLite and
      // Windows process handles also need turns of the actual event loop.
      Future<void> pump([int frames = 1]) async {
        for (var i = 0; i < frames; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 45));
          final Object? error = tester.takeException();
          if (error != null) throw error;
        }
      }

      Future<void> wait(String what, bool Function() ready) async {
        final elapsed = Stopwatch()..start();
        while (!ready()) {
          if (elapsed.elapsed > const Duration(seconds: 45)) {
            fail('Timed out waiting for $what');
          }
          await pump();
        }
      }

      Future<void> see(String label) =>
          wait(label, () => find.text(label).evaluate().isNotEmpty);
      Future<void> tap(Finder control) async {
        await tester.ensureVisible(control);
        await tester.pump(const Duration(milliseconds: 90));
        await tester.tap(control);
        await pump(2);
      }

      Future<void> press(String label) async {
        await see(label);
        // Confirmation dialogs can repeat their title on the action.
        await tap(find.text(label).last);
      }

      Future<void> idle() => wait(
        'launcher action',
        () => find.byType(LinearProgressIndicator).evaluate().isEmpty,
      );
      Future<void> openTile() async {
        await see('Synthetic');
        await tap(
          find
              .descendant(
                of: find.byType(GridView),
                matching: find.byType(InkWell),
              )
              .first,
        );
        await pump(10);
        expect(find.byType(DetailsView), findsOneWidget);
      }

      String? slot(File file) {
        final save = File(p.join(file.parent.path, 'Saves', 'slot01.dat'));
        return save.existsSync() ? save.readAsStringSync() : null;
      }

      // Read the selected release, never drive an action through a controller.
      Future<File> verify(String edition, String? expected) async {
        final context = tester.element(find.byType(LauncherView));
        final connection = ProviderScope.containerOf(
          context,
          listen: false,
        ).read(connectionProvider);
        final file = await tester.runAsync(
          () => connection.installer.executable(1),
        );
        if (file == null) fail('No verified fixture release');
        _verifyProgram(support, file, hash);
        expect(
          File(p.join(file.parent.path, 'edition.dat')).readAsStringSync(),
          edition,
        );
        expect(slot(file), expected);
        return file;
      }

      Future<void> play(String edition, String? before, String after) async {
        await idle();
        await see('Play');
        final control = find.text('Play');
        await tester.ensureVisible(control);
        await tester.pump(const Duration(milliseconds: 60));
        final file = await verify(edition, before);
        await tester.tap(control);
        await pump(3);
        await wait('native save $after', () => slot(file) == after);
        await idle();
        await verify(edition, after);
        expect(find.textContaining('Operation failed.'), findsNothing);
      }

      try {
        final tokenStore = createSessionTokenStore(support.path);
        await tokenStore.write(origin, key);
        await tokenStore.writeLastOrigin(origin);
        final auth = AuthController(tokenStore: tokenStore, webOverride: false);
        addTearDown(auth.dispose);
        await tester.pumpWidget(
          TranslationProvider(child: VNVault(support: support, auth: auth)),
        );
        await see('All Games');
        expect(find.byType(AppShell), findsOneWidget);
        await see('Synthetic');
        await tester.enterText(find.byType(TextField).first, 'absent-title');
        await see('No matches');
        await tester.enterText(find.byType(TextField).first, 'Synth');
        await openTile();
        await press('Install');
        await see('Play');
        await play('A', null, 'A');

        final recover = _interruptRestore(await verify('A', 'A'));
        await press('Patches');
        await see('second');
        await pump(7);
        await press('second');
        await pump(8);
        await see('Added to downloads.');
        await press('Back');
        await pump(11);
        await tap(find.byTooltip('Downloads'));
        final warning = AppLocale.en.translations.saveRecoveryRequired;
        await see(warning);
        expect(find.text(warning).hitTestable(), findsOneWidget);
        expect(
          find.text(AppLocale.en.translations.pausedAfterError),
          findsNothing,
        );
        addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.en));
        await tester.runAsync(() => LocaleSettings.setLocale(AppLocale.ja));
        await pump(4);
        final japanese = AppLocale.ja.translations.saveRecoveryRequired;
        expect(japanese, isNot(warning));
        expect(find.text(japanese).hitTestable(), findsOneWidget);
        await tester.runAsync(() => LocaleSettings.setLocale(AppLocale.en));
        await pump(4);
        recover();
        await tap(find.byTooltip('Retry'));
        await see('No pending downloads');
        expect(find.text(warning), findsNothing);
        expect(find.byTooltip('Retry'), findsNothing);
        await tap(find.byTooltip('Installed'));
        await openTile();
        await play('B', 'A', 'AB');

        await press('Saves');
        await see('Keep local version and upload');
        await pump(8);
        // The snapshot byte count includes archive framing.
        final summary = RegExp(r'\b1 files? · \d+ bytes?$');
        expect(find.textContaining(summary), findsNWidgets(2));
        expect(find.textContaining('Current · '), findsOneWidget);
        final old = find.byWidgetPredicate(
          (widget) =>
              widget is Text &&
              (widget.data ?? '').contains(summary) &&
              !(widget.data ?? '').contains('Current · '),
        );
        await tap(old);
        await see('Restore saves');
        await pump(8);
        await press('Restore saves');
        await pump(12);
        await idle();
        expect(find.text('Saves synchronized.'), findsOneWidget);
        await verify('B', 'A');

        await press('Roll back');
        await see('Return to the previous installation?');
        await pump(8);
        await press('Roll back');
        await pump(9);
        await idle();
        await verify('A', 'A');
        await press('Back');
        await pump(11);
        await tap(find.byTooltip('Installed'));
        await see('Synthetic');
        await tap(find.byTooltip('Settings'));
        await press('Disconnect');
        await see('Open a library');
        await pump(8);
        final count = paths.length;
        await press('Open offline');
        await openTile();
        await verify('A', 'A');
        expect(find.text('Saves'), findsNothing);
        expect(paths, hasLength(count));
      } finally {
        await tester.pumpWidget(const SizedBox());
        await pump(16);
      }
    },
    timeout: const Timeout(Duration(minutes: 6)),
    skip: !Platform.isWindows,
  );
}

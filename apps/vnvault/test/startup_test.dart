import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/vault/storage.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault/main.dart';
import 'package:win32/win32.dart' as win;

Directory _shortDirectory(Directory original) => using((arena) {
  final input = win.PCWSTR(original.path.toNativeUtf16(allocator: arena));
  final size = win.GetShortPathName(input, null, 0).value;
  expect(size, greaterThan(0));
  final output = win.wsalloc(size, arena);
  final length = win.GetShortPathName(input, output, size).value;
  expect(length, inInclusiveRange(1, size - 1));
  final alias = Directory(output.toDartString(length: length));
  expect(
    p.equals(alias.path, original.path),
    isFalse,
    reason: 'The Windows verification volume must provide real short names.',
  );
  return alias;
});

// Dart's Link.create may produce a symbolic link on Windows. Exercise a
// real NTFS mount-point reparse tag, with both paths in our temporary tree.
Future<void> _junction(Directory point, Directory target) async {
  final result = await Process.run(
    p.join(
      Platform.environment['SystemRoot']!,
      'System32',
      'WindowsPowerShell',
      'v1.0',
      'powershell.exe',
    ),
    [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      r'New-Item -ItemType Junction -Path $env:VNV_TEST_POINT '
          r'-Target $env:VNV_TEST_TARGET -ErrorAction Stop | Out-Null',
    ],
    environment: {'VNV_TEST_POINT': point.path, 'VNV_TEST_TARGET': target.path},
  );
  expect(
    result.exitCode,
    0,
    reason: 'Could not create the scratch NTFS junction',
  );
}

class _UnusedStorage extends Fake implements VaultStorage {
  int calls = 0;

  @override
  Future<bool> configured() async {
    calls++;
    return false;
  }

  @override
  Future<Directory> mount(String passphrase, {required bool initialize}) async {
    calls++;
    throw StateError('Unexpected mount');
  }

  @override
  Future<void> unmount() async => calls++;
}

Future<void> _attemptUnlock(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.f9);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await tester.pump();
}

void main() {
  test('Linux mount sources never turn a random nonce into an option', () {
    final nonce = List<int>.filled(18, 0xfb);
    expect(base64Url.encode(nonce), startsWith('-'));
    final source = DesktopVaultStorage.linuxMountSource(nonce);
    expect(source, matches(RegExp(r'^[a-zA-Z][a-zA-Z0-9_-]{24}$')));
    expect(base64Url.decode(source.substring(1)), nonce);
  });

  group('desktop startup probe', () {
    late Directory runtime;
    late Directory folder;

    Future<bool> clear() => DesktopVaultStorage.startupReady(runtime: runtime);

    setUp(() async {
      runtime = await Directory.systemTemp.createTemp('vnvault-startup-');
      folder = Directory(p.join(runtime.path, 'vnvault'));
    });
    tearDown(() => runtime.delete(recursive: true));

    test('a fresh start leaves no files or directories', () async {
      expect(await clear(), isTrue);
      expect(await runtime.list().isEmpty, isTrue);
      await folder.create();
      expect(await clear(), isTrue);
      expect(await folder.list().isEmpty, isTrue);
      await Directory(p.join(folder.path, 'run')).create();
      expect(await clear(), isTrue);
      expect(await File(p.join(folder.path, '.session')).exists(), isFalse);
    });

    test(
      'short names accept direct paths but never disguise overlapping storage',
      () async {
        final real = Directory(await runtime.resolveSymbolicLinks());
        final short = _shortDirectory(real);
        final data = Directory(p.join(short.path, 'Cipher data'));
        final point = Directory(p.join(real.path, 'vnvault', 'run'));
        await DesktopVaultStorage.prepareDirectories(data, point);
        expect(await DesktopVaultStorage.startupReady(runtime: short), isTrue);
        expect(await DesktopVaultStorage.startupReady(runtime: real), isTrue);
        expect(await point.list().isEmpty, isTrue);
        final realData = Directory(await data.resolveSymbolicLinks());
        final shortData = _shortDirectory(realData);
        final child = await Directory(p.join(realData.path, 'child')).create();
        for (final (cipher, mount) in [
          (realData, shortData),
          (child, shortData),
          (shortData, child),
        ]) {
          await expectLater(
            DesktopVaultStorage.prepareDirectories(cipher, mount),
            throwsStateError,
          );
        }
      },
      skip: !Platform.isWindows,
    );

    test('Windows mount identity is alias-stable and changes when a junction is retargeted', () async {
      final real = Directory(await runtime.resolveSymbolicLinks());
      final alias = _shortDirectory(real);
      await folder.create();
      final point = Directory(p.join(real.path, 'vnvault', 'run'));
      final short = Directory(p.join(alias.path, 'vnvault', 'run'));
      final first = await Directory(p.join(real.path, 'First target')).create();
      final next = await Directory(p.join(real.path, 'Second target')).create();
      final check = DesktopVaultStorage.windowsPointIdentity;
      await point.create();
      final bare = check(point);
      expect(bare.redirect, isNull);
      expect(check(short), bare);
      await point.delete();
      expect(() => check(point), throwsStateError);
      final link = Link(point.path);
      await _junction(point, first);
      try {
        final initial = check(point);
        expect(initial.redirect, isNotNull);
        expect(initial.deviceRoot, isFalse);
        expect(check(short), initial);
        expect(await clear(), isFalse);
        await link.delete();
        await _junction(point, next);
        final changed = check(short);
        expect(changed.redirect, isNot(initial.redirect));
        expect(changed.deviceRoot, isFalse);
        expect(check(point), changed);
        expect(await clear(), isFalse);
        expect(await first.list().isEmpty, isTrue);
        expect(await next.list().isEmpty, isTrue);
      } finally {
        if (await link.exists()) await link.delete();
      }
      expect(await clear(), isTrue);
    }, skip: !Platform.isWindows);

    test(
      'a redirected ancestor cannot hide behind a short name or missing child',
      () async {
        final real = Directory(await runtime.resolveSymbolicLinks());
        final short = _shortDirectory(real);
        final target = await Directory(p.join(real.path, 'actual')).create();
        final link = await Link(p.join(real.path, 'redirect'))
            .create(target.path);
        try {
          final throughLink = Directory(
            p.join(short.path, 'redirect', 'child'),
          );
          expect(
            await DesktopVaultStorage.startupReady(runtime: throughLink),
            isFalse,
          );
          await expectLater(
            DesktopVaultStorage.prepareDirectories(throughLink, folder),
            throwsStateError,
          );
          expect(await target.list().isEmpty, isTrue);
          await Directory(p.join(target.path, 'child', 'vnvault'))
              .create(recursive: true);
          expect(
            await DesktopVaultStorage.startupReady(runtime: throughLink),
            isFalse,
          );
          expect(await link.exists(), isTrue);
        } finally {
          await link.delete();
        }
      },
      skip: !Platform.isWindows,
    );

    test('a second process owns a real lease until it exits', () async {
      await folder.create();
      final file = await File(p.join(folder.path, '.session')).create();
      final alternate = Platform.isWindows
          ? _shortDirectory(Directory(await runtime.resolveSymbolicLinks()))
          : runtime;
      final flutter = Platform.environment['FLUTTER_ROOT'];
      final dart = flutter == null
          ? 'dart'
          : p.join(
              flutter,
              'bin',
              'cache',
              'dart-sdk',
              'bin',
              Platform.isWindows ? 'dart.exe' : 'dart',
            );
      final owner = await Process.start(dart, [
        p.absolute('test', 'support', 'session_owner.dart'),
      ], workingDirectory: folder.path);
      unawaited(owner.stderr.drain<void>());
      try {
        final ready = owner.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .first;
        expect(await ready.timeout(const Duration(seconds: 45)), 'ready');
        expect(await clear(), isFalse);
        expect(
          await DesktopVaultStorage.startupReady(runtime: alternate),
          isFalse,
        );
      } finally {
        await owner.stdin.close();
        expect(await owner.exitCode.timeout(const Duration(seconds: 10)), 0);
      }
      expect(await clear(), isTrue);
      expect(
        await DesktopVaultStorage.startupReady(runtime: alternate),
        isTrue,
      );
      expect(await file.length(), 0);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test(
      'a suspicious point is left alone, then a clean retry succeeds',
      () async {
        await folder.create();
        final other = await Directory(p.join(runtime.path, 'other')).create();
        final marker = await File(p.join(other.path, 'sample'))
            .writeAsString('kept');
        final point = Link(p.join(folder.path, 'run'));
        await point.create(other.path);
        expect(await clear(), isFalse);
        expect(await point.exists(), isTrue);
        expect(await marker.readAsString(), 'kept');
        await point.delete();
        expect(await clear(), isTrue);
        expect(await marker.readAsString(), 'kept');
      },
    );

    test('an invalid lease path cannot look like a clean session', () async {
      await folder.create();
      final invalid = await Directory(p.join(folder.path, '.session')).create();
      expect(await clear(), isFalse);
      expect(await invalid.exists(), isTrue);
      await invalid.delete();
      expect(await clear(), isTrue);
    });

    test(
      'the session lease rejects a redirected child and leaves it intact',
      () async {
        await folder.create();
        final other = await Directory(p.join(runtime.path, 'other')).create();
        final alternate = Platform.isWindows
            ? _shortDirectory(Directory(await runtime.resolveSymbolicLinks()))
            : null;
        final link = await Link(p.join(folder.path, '.session'))
            .create(other.path);
        try {
          expect(await clear(), isFalse);
          if (alternate != null) {
            expect(
              await DesktopVaultStorage.startupReady(runtime: alternate),
              isFalse,
            );
          }
          expect(await link.exists(), isTrue);
          expect(await other.list().isEmpty, isTrue);
        } finally {
          await link.delete();
        }
        expect(
          await FileSystemEntity.type(link.path, followLinks: false),
          FileSystemEntityType.notFound,
        );
        expect(await clear(), isTrue);
        if (alternate != null) {
          // A new regular lease must be possible at exactly the same name.
          // Exclusive creation fails if the old redirect is still present.
          final lease = await File(link.path).create(exclusive: true);
          expect(
            await DesktopVaultStorage.startupReady(runtime: alternate),
            isTrue,
          );
          expect(await lease.length(), 0);
          expect(await other.list().isEmpty, isTrue);
        }
      },
    );
  }, skip: !GameRuntime.supported);

  testWidgets('startup hides both libraries until the current probe succeeds', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 800);
    addTearDown(tester.view.reset);
    final standard = Directory.systemTemp.createTempSync('vnvault-startup-');
    addTearDown(() => standard.deleteSync(recursive: true));
    final storage = _UnusedStorage();
    final slow = Completer<bool>();
    final retry = Completer<bool>();
    var checks = 0;
    await tester.pumpWidget(
      TranslationProvider(
        child: VNVault(
          support: standard,
          storage: storage,
          startupCheck: () async => switch (++checks) {
            1 => slow.future,
            2 => throw const FileSystemException('private-marker'),
            3 => false,
            _ => retry.future,
          },
        ),
      ),
    );
    expect(find.text('Connect'), findsNothing);
    await _attemptUnlock(tester);
    expect(find.text('Passphrase'), findsNothing);
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    slow.complete(true);
    await tester.pump();
    for (var attempt = 1; attempt <= 3; attempt++) {
      expect(find.textContaining('Another session'), findsOneWidget);
      expect(find.text('Connect'), findsNothing);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.textContaining('private-marker'), findsNothing);
      await _attemptUnlock(tester);
      expect(find.text('Passphrase'), findsNothing);
      await tester.tap(find.text('Retry'));
      await tester.pump();
      if (attempt != 3) await tester.pumpAndSettle();
    }
    expect(checks, 4);
    expect(find.text('Retry'), findsNothing);
    expect(storage.calls, 0);
    retry.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('Open a library'), findsOneWidget);
    expect(find.text('Retry'), findsNothing);
    expect(find.text('Passphrase'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    expect(storage.calls, 0);
  }, skip: !GameRuntime.supported);
}

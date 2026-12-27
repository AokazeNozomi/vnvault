import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide Title;
import 'package:path/path.dart' as p;
import 'package:vnvault/app/session_coordinator.dart';
import 'package:vnvault/core/preferences.dart';
import 'package:vnvault/features/launcher/launcher_controller.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/launcher/save_locations_view.dart';
import 'package:vnvault/features/library/library_model.dart';
import 'package:vnvault/features/library/library_repository.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault_client/saves.dart' show SaveRecoveryRequired;

import '../../support/test_folder.dart';

const _key = 'HKEY_CURRENT_USER/Software/Studio/Example';
const _manifest =
    '''
Example:
  files:
    <base>/slots/*.sav: {tags: [save]}
    <base>/settings.ini: {tags: [config]}
  registry:
    $_key: {tags: [save]}
''';

Future<Launcher> _open(Directory root, {bool private = false}) async {
  final runtime = GameRuntime(private: private);
  if (private) runtime.enablePrivate(root);
  final opened = await openLibrarySession(
    origin: Uri.parse('https://example.invalid'),
    root: root,
    key: '',
    private: private,
    runtime: runtime,
  );
  final server = opened.connection;
  final game = Directory(p.join(server.installer.root.path, '1'));
  await File(p.join(game.path, 'release-test', 'game.exe'))
      .create(recursive: true);
  final receipt = <String, Object>{
    'version': 1,
    'id': 1,
    'patch': '',
    'executable': 'game.exe',
    'files': [
      {'path': 'game.exe', 'size': 0, 'sha256': sha256.convert([]).toString()},
      {
        'path': 'data/script',
        'size': 0,
        'sha256': sha256.convert([]).toString(),
      },
    ],
  };
  final build = sha256.convert(utf8.encode(jsonEncode(receipt))).toString();
  receipt['build'] = build;
  await File(p.join(game.path, 'release-test', '.vnvault-manifest.json'))
      .writeAsString(jsonEncode(receipt));
  await File(p.join(game.path, 'state.json')).writeAsString(
    jsonEncode({
      'current': {
        'folder': 'release-test',
        'build': build,
        'executable': 'game.exe',
      },
    }),
  );
  return Launcher(
    server,
    opened.runtime,
    opened.database,
    Novel(1, 'Example', 'One', true, const {}),
    const Preferences(),
  );
}

void main() {
  late Directory root;
  setUp(() {
    root = testFolder('vnvault-save-locations-');
    // macOS exposes its temporary folder through the /var symlink. Use
    // the physical fixture path for manifests that reject linked ancestors.
    if (Platform.isMacOS) root = Directory(root.resolveSymbolicLinksSync());
  });

  for (final version in [1, 2]) {
    test(
      'library v$version migrates without enabling new save locations',
      () async {
        final file = File(p.join(root.path, 'library.sqlite'));
        final old = LibraryDatabase(file);
        await old.customStatement('DROP TABLE save_mappings');
        if (version == 2) {
          await old.customStatement('''
          CREATE TABLE save_mappings (
            entry INTEGER PRIMARY KEY, folder TEXT NOT NULL,
            manifest_path TEXT NOT NULL, manifest_title TEXT NOT NULL
          )
        ''');
          await old.customStatement(
            "INSERT INTO save_mappings VALUES (1,'One','rules.yaml','Example')",
          );
        }
        await old.customStatement('PRAGMA user_version=$version');
        await old.close();
        final db = LibraryDatabase(file);
        addTearDown(db.close);
        final migrated = await db.mapping(1, 'One');
        if (version == 1) {
          expect(migrated, isNull);
        } else {
          expect(migrated!.manifestTitle, 'Example');
          expect(migrated.manifestPath, 'rules.yaml');
          expect(migrated.manifestDigest, isEmpty);
          expect(migrated.registryValues, isEmpty);
          expect(migrated.extraDirectories, isEmpty);
        }
        await db.setMapping(1, 'One', '', '', extraDirectories: 'Slots');
        expect((await db.mapping(1, 'One'))?.extraDirectories, 'Slots');
      },
    );
  }

  test(
    'a restore journal blocks offline play and automatic migration',
    () async {
      final launcher = await _open(root, private: true);
      final server = launcher.server;
      addTearDown(server.close);
      expect(server.online, isFalse);
      final database = launcher.store as LibraryDatabase;
      await database.replaceTitles([
        Title(entry: 1, name: 'Example', folder: 'One'),
      ]);
      final game = (await launcher.executable()).parent;
      final profile = '${server.client.host}|default';
      final key = sha256.convert(utf8.encode(jsonEncode([profile, 1])));
      final journal = File(
        p.join(server.home.path, 'sync', '1', '$key.json.restore'),
      );
      await journal.create(recursive: true);
      Future<List<String>> migrate() => Launcher.extraSaveFiles(
        server,
        launcher.runtime,
        database,
        1,
        game,
        'game.exe',
      );
      await expectLater(launcher.play(), throwsA(isA<SaveRecoveryRequired>()));
      await expectLater(migrate(), throwsA(isA<SaveRecoveryRequired>()));
      expect(launcher.runtime.running, isFalse);
      expect(await journal.exists(), isTrue);
      await journal.delete();
      expect(await migrate(), isEmpty);
    },
  );

  test('approved folders survive reopen and reset only this game', () async {
    final launcher = await _open(root);
    addTearDown(launcher.server.close);
    const input = SaveLocations(folders: 'UserData\\Slots\nData/Progress');
    final review = await launcher.reviewLocations(input);
    expect(review.locations.extraDirectories, [
      'UserData/Slots',
      'Data/Progress',
    ]);
    expect((await launcher.savedLocations()).locations.automatic, isTrue);
    await launcher.saveLocations(review);
    await launcher.server.close();
    final reopened = await _open(root);
    addTearDown(reopened.server.close);
    expect((await reopened.savedLocations()).locations.folders, input.folders);
    expect(
      await (reopened.store as LibraryDatabase).mapping(1, 'Other'),
      isNull,
    );
    await (await reopened.saves()).validateLocations();
    await reopened.saveLocations(const SaveReview.automatic());
    expect((await reopened.savedLocations()).locations.automatic, isTrue);
  });

  test(
    'build changes preserve reviewed embedded files from nested games',
    () async {
      final launcher = await _open(root);
      addTearDown(launcher.server.close);
      await (launcher.store as LibraryDatabase).replaceTitles([
        Title(entry: 1, name: 'Example', folder: 'One'),
      ]);
      final file = File(p.join(root.path, 'manifest.yaml'));
      await file.writeAsString(_manifest.replaceFirst('*.sav', '*.dat'));
      final review = await launcher.reviewLocations(
        SaveLocations(
          path: file.path,
          title: 'Example',
          folders: 'UserData/Slots',
        ),
      );
      await launcher.saveLocations(review);
      final release = await Directory(p.join(root.path, 'release')).create();
      for (final name in [
        'Episode/slots/main.dat',
        'Episode/slots/unrelated.ini',
        'Episode/UserData/Slots/progress',
        'UserData/Slots/other',
      ]) {
        await File(p.join(release.path, name)).create(recursive: true);
      }
      Future<List<String>> selected() => Launcher.extraSaveFiles(
        launcher.server,
        launcher.runtime,
        launcher.store,
        1,
        release,
        'Episode/game.exe',
      );
      expect(
        await selected(),
        unorderedEquals([
          'Episode/slots/main.dat',
          'Episode/UserData/Slots/progress',
        ]),
      );
      await file.writeAsString(_manifest);
      await expectLater(selected(), throwsA(SaveLocationError.changed));
      await (launcher.store as LibraryDatabase).replaceTitles([
        Title(entry: 1, name: 'Other', folder: 'Two'),
      ]);
      expect(await selected(), isEmpty);
    },
  );

  test(
    'the active receipt protects packaged files and is required for sync',
    () async {
      final launcher = await _open(root);
      addTearDown(launcher.server.close);
      final release = (await launcher.executable()).parent;
      await File(p.join(release.path, 'data', 'script'))
          .create(recursive: true);
      await File(p.join(release.path, 'data', 'slot.bin')).create();
      await launcher.saveLocations(
        await launcher.reviewLocations(const SaveLocations(folders: 'data')),
      );
      expect(await (await launcher.saves()).additionalGameFiles(), [
        'data/slot.bin',
      ]);
      final receipt = File(p.join(release.path, '.vnvault-manifest.json'));
      await receipt.writeAsString('{}');
      await expectLater(launcher.saves(), throwsFormatException);
      await receipt.delete();
      await expectLater(launcher.saves(), throwsA(isA<FileSystemException>()));
    },
  );

  test('unsafe and overlapping folders cannot be saved', () async {
    final launcher = await _open(root);
    addTearDown(launcher.server.close);
    for (final entry in [
      'Data/../Other',
      '../other',
      '/Absolute',
      r'C:\Windows',
      'Folder\\\\Name',
      'dir\ndir',
      'Folder/*',
      'Saves/Child',
      'Data\nData/Slots',
      'Data\ndata',
    ]) {
      await expectLater(
        launcher.reviewLocations(SaveLocations(folders: entry)),
        throwsA(SaveLocationError.folder),
        reason: entry,
      );
    }
    expect((await launcher.savedLocations()).locations.automatic, isTrue);
  });

  test(
    'legacy or changed manifest needs explicit review before any sync',
    () async {
      final launcher = await _open(root);
      addTearDown(launcher.server.close);
      final file = File(p.join(root.path, 'manifest.yaml'));
      await file.writeAsString(_manifest);
      final input = SaveLocations(path: file.path, title: 'Example');
      await launcher.store.setMapping(1, 'One', input.path, input.title);
      await expectLater(launcher.saves(), throwsA(SaveLocationError.changed));
      final first = await launcher.reviewLocations(input);
      expect(first.patterns, ['<base>/slots/*.sav']);
      await file.writeAsString(_manifest.replaceFirst('slots', 'newslots'));
      await expectLater(
        launcher.saveLocations(first),
        throwsA(SaveLocationError.changed),
      );
      final second = await launcher.reviewLocations(input);
      expect(second.patterns, ['<base>/newslots/*.sav']);
      await launcher.saveLocations(second);
      expect((await launcher.savedLocations()).digest, second.digest);
      await (await launcher.saves()).validateLocations();
      await file.writeAsString(_manifest);
      await expectLater(launcher.saves(), throwsA(SaveLocationError.changed));
    },
  );

  test(
    'approval requires an exact local registry key and value names',
    () async {
      final launcher = await _open(root);
      addTearDown(launcher.server.close);
      final file = File(p.join(root.path, 'manifest.yaml'));
      await file.writeAsString(_manifest);
      SaveLocations input(String registry) =>
          SaveLocations(path: file.path, title: 'Example', registry: registry);
      for (final value in [
        'score',
        '$_key/',
        '$_key/*',
        '$_key/Slot\n$_key/slot',
        'HKEY_CURRENT_USER/Software/Other/Example/Slot',
      ]) {
        await expectLater(
          launcher.reviewLocations(input(value)),
          throwsA(SaveLocationError.registry),
          reason: value,
        );
      }
      final selected = input('$_key/Progress\n$_key/Score');
      if (Platform.isWindows) {
        final review = await launcher.reviewLocations(selected);
        expect(review.locations.approvedValues, {
          _key: ['Progress', 'Score'],
        });
        await launcher.saveLocations(review);
        expect(
          (await launcher.savedLocations()).locations.registry,
          selected.registry,
        );
      } else {
        await expectLater(
          launcher.reviewLocations(selected),
          throwsA(SaveLocationError.registry),
        );
      }
    },
  );

  test(
    'private sessions refuse registry access and redirect profile rules',
    () async {
      final launcher = await _open(root, private: true);
      addTearDown(launcher.server.close);
      expect(launcher.supportsRegistry, isFalse);
      final file = File(p.join(root.path, 'manifest.yaml'));
      await file.writeAsString(_manifest);
      final selected = SaveLocations(
        path: file.path,
        title: 'Example',
        registry: '$_key/Score',
      );
      await expectLater(
        launcher.reviewLocations(selected),
        throwsA(SaveLocationError.registry),
      );
      await launcher.store.setMapping(
        1,
        'One',
        file.path,
        selected.title,
        registryValues: selected.registry,
      );
      await expectLater(launcher.saves(), throwsA(SaveLocationError.registry));
      if (Platform.isWindows) {
        await file.writeAsString(
          _manifest.replaceFirst('<base>', '<winDocuments>'),
        );
        final review = await launcher.reviewLocations(
          SaveLocations(path: file.path, title: 'Example'),
        );
        expect(review.patterns, contains('<winDocuments>/slots/*.sav'));
        await launcher.saveLocations(review);
        await (await launcher.saves()).validateLocations();
        expect(launcher.server.trustedMount?.path, root.path);
        expect(p.isWithin(launcher.server.home.path, launcher.prefix), isTrue);
      }
    },
  );

  for (final locale in [AppLocale.en, AppLocale.ja]) {
    testWidgets('review and edit save folders in ${locale.name}', (
      tester,
    ) async {
      await tester.runAsync(() => LocaleSettings.setLocale(locale));
      addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.en));
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.reset);
      final launcher = (await tester.runAsync(() => _open(root)))!;
      addTearDown(launcher.server.close);
      await tester.pumpWidget(
        TranslationProvider(
          child: MaterialApp(
            home: Scaffold(
              body: SaveLocationsDialog(
                supportsRegistry: launcher.supportsRegistry,
                onReview: launcher.reviewLocations,
                current: const SaveLocations(),
              ),
            ),
          ),
        ),
      );
      final t = locale.buildSync();
      expect(find.text(t.saveLocations), findsOneWidget);
      expect(
        find.text(t.syncRegistry),
        Platform.isWindows ? findsOneWidget : findsNothing,
      );
      expect(find.text(t.registryValues), findsNothing);
      await tester.enterText(find.byType(TextFormField).at(2), 'Data/Slots');
      final review = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, t.reviewSaves),
      );
      await tester.runAsync(review.onPressed! as Future<void> Function());
      await tester.pumpAndSettle();
      expect(find.text(t.reviewSaveHelp), findsOneWidget);
      expect(find.text('Data/Slots'), findsOneWidget);
      await tester.tap(find.text(t.back));
      await tester.pumpAndSettle();
      expect(find.text('Data/Slots'), findsOneWidget);
      if (Platform.isWindows) {
        await tester.tap(find.byType(CheckboxListTile));
        await tester.pumpAndSettle();
        expect(find.text(t.registryValues), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}

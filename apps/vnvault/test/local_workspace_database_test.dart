import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:vnvault/core/local_workspace_database.dart';
import 'package:vnvault/core/preferences.dart';
import 'package:vnvault/features/library/library_repository.dart';

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;

  group('LocalWorkspaceDatabase', () {
    late LocalWorkspaceDatabase db;

    setUp(() {
      db = LocalWorkspaceDatabase.memory();
    });

    tearDown(() async {
      await db.close();
    });

    test('supports add, watch, update, markPlayed, and remove', () async {
      final emissions = <List<LocalGame>>[];
      final sub = db.watchGames().listen(emissions.add);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(emissions.last, isEmpty);

      final addedAt = DateTime.utc(2026, 1, 10, 12);
      final idB = await db.addGame(
        title: 'Beta Novel',
        folderPath: 'C:/Games/Beta',
        executablePath: 'beta.exe',
        steamAppId: 12345,
        addedAt: addedAt,
      );
      final idA = await db.addGame(
        title: 'Alpha Novel',
        folderPath: 'C:/Games/Alpha',
        executablePath: 'alpha.exe',
        coverPath: 'C:/Games/Alpha/cover.png',
        addedAt: addedAt,
      );

      await Future<void>.delayed(const Duration(milliseconds: 30));
      final listed = await db.allGames();
      expect(listed.map((g) => g.title), ['Alpha Novel', 'Beta Novel']);
      expect(emissions.last.map((g) => g.id), [idA, idB]);
      expect(listed.first.coverPath, 'C:/Games/Alpha/cover.png');
      expect(listed.last.steamAppId, 12345);

      await db.updateGame(
        idA,
        title: 'Alpha Novel Remastered',
        clearCover: true,
        steamAppId: 999,
      );
      final playedAt = DateTime.utc(2026, 2, 1, 18, 30);
      await db.markPlayed(idA, playedAt);

      final updated = (await db.allGames()).firstWhere((g) => g.id == idA);
      expect(updated.title, 'Alpha Novel Remastered');
      expect(updated.coverPath, isNull);
      expect(updated.steamAppId, 999);
      expect(updated.lastPlayedAt?.toUtc(), playedAt);

      await db.removeGame(idB);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect((await db.allGames()).map((g) => g.id), [idA]);
      expect(emissions.last.map((g) => g.id), [idA]);

      await sub.cancel();
    });

    test('round-trips preferences including ThemePreference values', () async {
      expect(await db.preferences(), const Preferences());
      for (final theme in ThemePreference.values) {
        final prefs = Preferences(theme: theme, solid: theme == ThemePreference.light);
        await db.savePreferences(prefs);
        final loaded = await db.preferences();
        expect(loaded.theme, theme);
        expect(loaded.solid, theme == ThemePreference.light);
      }

      // Backward-compatible deserialization when legacy JSON omits `theme`.
      final legacy = PreferencesMapper.fromJson('{"grid":false,"solid":true}');
      expect(legacy.grid, isFalse);
      expect(legacy.solid, isTrue);
      expect(legacy.theme, ThemePreference.dark);
    });

    test('stays completely isolated from LibraryDatabase.titles', () async {
      final libraryDb = LibraryDatabase.memory();
      addTearDown(libraryDb.close);

      await db.addGame(
        title: 'Local Only Game',
        folderPath: 'C:/Local/Game',
        executablePath: 'game.exe',
      );
      await libraryDb.replaceTitles([
        const Title(entry: 1, name: 'Server Title', folder: 'server-title'),
      ]);

      expect((await db.allGames()).map((g) => g.title), ['Local Only Game']);
      expect((await libraryDb.all()).map((t) => t.name), ['Server Title']);
    });
  });
}

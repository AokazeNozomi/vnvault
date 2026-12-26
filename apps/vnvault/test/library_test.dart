import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:vnvault/app/session_coordinator.dart';
import 'package:vnvault/core/origins.dart';
import 'package:vnvault/core/preferences.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/library/library_model.dart';
import 'package:vnvault/features/library/library_repository.dart';
import 'package:vnvault/features/work/work_repository.dart';

void main() {
  test('alternate titles retain only distinct nonempty provider names', () {
    final novel = Novel(2, 'Tide', 'tide', false, {
      'title': ' Tide ',
      'romaji': 'Shio',
      'original': '潮',
      'aliases': [' Tide', 'Shio ', '潮', ' ', null, 1],
    });
    expect(novel.alternateTitles, isEmpty);
    novel.metadata['title'] = 'Wave';
    novel.metadata.remove('aliases');
    expect(novel.alternateTitles, 'Wave');
  });

  test('spoiler-like headings stay visible at every level', () {
    const heading = '[Spoiler-free review] Intro [spoilers] [Spoiler policy]';
    for (final level in [0, 1, 2]) {
      expect(
        visibleDescription(
          '$heading [SPOILER = route]secret[/spoiler ] End',
          Preferences(spoiler: level),
          '…',
        ),
        level == 2 ? '$heading secret End' : '$heading … End',
      );
    }
  });

  test('nested spoilers preserve public text and hide the whole block', () {
    const text =
        '港 [Spoiler=ending]A[spoiler]B[/spoiler]C[/SPOILER] '
        '橋 [spoiler]D[/spoiler] 灯台';
    for (final level in [0, 1]) {
      expect(
        visibleDescription(text, Preferences(spoiler: level), '…'),
        '港 … 橋 … 灯台',
      );
    }
    expect(
      visibleDescription(text, const Preferences(spoiler: 2), '…'),
      '港 ABC 橋 D 灯台',
    );
  });

  test('a truncated spoiler cannot reveal the remaining description', () {
    for (final text in [
      'Intro [spoiler]secret',
      'Intro [spoiler=secret',
      'Intro [spoiler',
      'Intro [spoiler = secret',
      'Intro [spoiler]a [spoiler]b[/spoiler] secret',
      'Intro [spoiler]a[/spoiler?] secret',
    ]) {
      expect(visibleDescription(text, const Preferences(), '…'), 'Intro …');
    }
  });

  test(
    'reviewed covers respect both ratings on each read, including offline',
    () {
      final novel = Novel(7, 'Example', 'example', true, {
        'reviewedCover': {'bytes': 'AQID', 'sexual': 1, 'violence': 2},
      });
      const accepted = Preferences(sexual: 1, violence: 2);
      expect(novel.reviewedCover(accepted), [1, 2, 3]);
      expect(novel.reviewedCover(accepted.copyWith(sexual: 0)), isNull);
      expect(novel.reviewedCover(accepted.copyWith(violence: 1)), isNull);
      expect(
        novel.reviewedCover(accepted),
        same(novel.reviewedCover(accepted)),
      );
      final invalid = Novel(1, 'B', 'b', false, {
        'reviewedCover': {'bytes': '!', 'sexual': 0, 'violence': 0},
      });
      expect(invalid.reviewedCover(accepted), isNull);
    },
  );
  test('Only send a token to secure servers or loopback', () {
    expect(
      parseServerOrigin('https://books.example/catalog').toString(),
      'https://books.example/catalog/',
    );
    expect(parseServerOrigin('http://127.0.0.1:8080').port, 8080);
    for (final invalid in [
      'http://books.example',
      'https://token@books.example',
      'https://books.example?secret',
      'https://books.example#fragment',
      'file:///tmp',
    ]) {
      expect(() => parseServerOrigin(invalid), throwsFormatException);
    }
  });
  test('Search respects metadata filters, spoiler limits and exclusions', () {
    final novel = Novel(7, 'Juniper', 'en/Juniper', true, {
      'original': '森',
      'aliases': ['Forest'],
      'tags': [
        {'name': 'River', 'category': 'cont', 'spoiler': 0},
        {'name': 'Science', 'category': 'tech', 'spoiler': 0},
        {'name': 'Blush', 'category': 'ero', 'spoiler': 0},
        {'name': 'Twist', 'category': 'cont', 'spoiler': 2},
      ],
      'characters': [
        {'name': 'June', 'spoiler': 1},
        {'name': 'Dawn'},
      ],
    });
    const prefs = Preferences();
    expect(novel.matches('forest river -Steam 森', prefs), isTrue);
    for (final term in ['Blush', 'Twist', 'June', 'Dawn', '-forest']) {
      expect(novel.matches(term, prefs), isFalse);
    }
    expect(
      novel.matches(
        'June Blush Twist',
        prefs.copyWith(sensitive: true, spoiler: 2),
      ),
      isTrue,
    );
    expect(novel.matches('Science', prefs.copyWith(technical: false)), isFalse);
    expect(novel.matches('River', prefs.copyWith(content: false)), isFalse);
    expect(novel.matches('Science', prefs.copyWith(content: false)), isTrue);
    expect(PreferencesMapper.fromJson('{"technical":false}').content, isTrue);
  });
  test(
    'group matched editions only after filtering and keep episodes separate',
    () {
      final novels = [
        Novel(1, 'Juniper', 'English/Juniper', false, {'id': 'v17'}),
        Novel(2, 'Juniper', 'JP/Juniper', true, {'id': 'v17'}),
        Novel(3, 'Episode 1', 'English/Juniper/Episode 1', true, {'id': 'v17'}),
        Novel(4, '第二話', 'JP/Juniper/第二話', true, {'id': 'v17'}),
        Novel(5, 'Mystery', 'Edition A', false, {}),
        Novel(6, 'Mystery', 'Edition B', false, {}),
      ];
      expect(Novel.forShelf(novels).map((n) => n.id), [2, 3, 4, 5, 6]);
      final english = novels.where(
        (n) => n.matches('english', const Preferences()),
      );
      expect(Novel.forShelf(english).map((n) => n.id), [1, 3]);
    },
  );
  test('search includes localizations, store names and visible publishers', () {
    final novel = Novel(1, 'Juniper', 'Games/Juniper', false, {
      'romaji': 'Asa',
      'links': [
        {'name': 'itch.io'},
      ],
      'titles': [
        {'title': '朝', 'lang': 'ja'},
      ],
      'releases': [
        {
          'languages': [
            {'lang': 'fr'},
          ],
          'producers': [
            {'name': 'Imprint', 'publisher': true},
            {'name': 'Developer', 'publisher': false},
          ],
        },
      ],
      'publishers': [
        {'name': 'Imprint'},
      ],
    });
    expect(
      novel.matches('asa 朝 itch.io fr imprint', const Preferences()),
      isTrue,
    );
    expect(novel.publishers, 'Imprint');
  });
  test('Unrated, unsupported and above-threshold artwork stays hidden', () {
    const prefs = Preferences();
    const image = {
      'url': 'https://images.example/1',
      'sexual': 0,
      'violence': 0,
    };
    expect(artwork(image, prefs)?.path, '/1');
    expect(artwork({...image, 'sexual': null}, prefs), isNull);
    expect(artwork({...image, 'votecount': 0}, prefs), isNull);
    expect(artwork({...image, 'sexual': double.nan}, prefs), isNull);
    expect(artwork({...image, 'violence': .01}, prefs), isNull);
    expect(artwork({...image, 'url': 'file:///secret'}, prefs), isNull);
    expect(
      artwork({...image, 'url': 'https://user:pass@host/'}, prefs),
      isNull,
    );
  });
  test(
    'migrating the work queue preserves the old pause reason and patch',
    () async {
      final root = await Directory.systemTemp.createTemp('vnvault-upgrade-');
      addTearDown(() => root.delete(recursive: true));
      final file = File(p.join(root.path, 'work.sqlite'));
      final previous = WorkDatabase(file);
      await previous.customStatement('DROP TABLE downloads');
      await previous.customStatement('''
      CREATE TABLE downloads (
        entry INTEGER PRIMARY KEY, title TEXT NOT NULL, patch TEXT NOT NULL,
        paused INTEGER NOT NULL DEFAULT 0 CHECK (paused IN (0, 1))
      )
    ''');
      await previous.customStatement(
        "INSERT INTO downloads VALUES (5, 'Juniper', 'EN', 1), (6, 'Birch', '', 0)",
      );
      await previous.customStatement('PRAGMA user_version = 1');
      await previous.close();
      final current = WorkDatabase(file);
      addTearDown(current.close);
      final entries = {
        for (final task in await current.all()) task.entry: task,
      };
      expect(entries, hasLength(2));
      expect(entries[5]!.paused, isTrue);
      expect(entries[5]!.patch, 'EN');
      expect(entries[6]!.paused, isFalse);
      expect(entries.values.any((task) => task.saveRecovery), isFalse);
    },
  );
  test('Preferences, metadata and paused work survive offline restarts and stay isolated by account', () async {
    final root = await Directory.systemTemp.createTemp('vnvault-catalog');
    addTearDown(() => root.delete(recursive: true));
    Future<LibrarySession> open(String account) => openLibrarySession(
      origin: Uri.parse('https://library.example'),
      root: root,
      key: '',
      runtime: GameRuntime(),
      account: account,
    );
    final first = await open('Player');
    await first.database.replaceTitles([
      Title(entry: 5, name: 'Juniper', folder: 'juniper'),
    ]);
    await first.database.updateMetadata(5, '{"rating":90}');
    await first.database.setMapping(5, 'juniper', 'manifest.yaml', 'Juniper');
    await first.database.save(const Preferences(solid: true, grid: false));
    await first.jobs.enqueue(
      Download(
        entry: 5,
        title: 'Juniper',
        patch: 'EN',
        paused: true,
        saveRecovery: true,
      ),
    );
    await first.connection.close();
    final other = await open('Guest');
    expect(await other.database.all(), isEmpty);
    expect(await other.database.mapping(5, 'juniper'), isNull);
    expect(await other.jobs.all(), isEmpty);
    await other.connection.close();
    final second = await open('Player');
    expect(second.connection.preferences.grid, isFalse);
    expect(
      (await second.database.mapping(5, 'juniper'))?.manifestTitle,
      'Juniper',
    );
    expect(await second.database.mapping(5, 'another-game'), isNull);
    expect((await second.database.all()).single.metadata, '{"rating":90}');
    expect((await second.jobs.all()).single.paused, isTrue);
    expect((await second.jobs.all()).single.saveRecovery, isTrue);
    expect(second.connection.online, isFalse);
    final release = Completer<void>();
    final task = second.connection.exclusive(5, () => release.future);
    await expectLater(
      second.connection.exclusive(5, () async {}),
      throwsStateError,
    );
    final closing = second.connection.close();
    expect(second.connection.closed, isTrue);
    await expectLater(second.connection.track(() async {}), throwsStateError);
    release.complete();
    await task;
    await closing;
  });
}

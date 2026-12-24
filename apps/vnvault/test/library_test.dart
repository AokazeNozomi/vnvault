import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vnvault/core/profile.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/library/library_model.dart';
import 'package:vnvault/features/library/library_repository.dart';
import 'package:vnvault/features/work/work_repository.dart';

void main() {
  test('Only send a token to secure servers or loopback', () {
    expect(
      serverOrigin('https://books.example/catalog').toString(),
      'https://books.example/catalog/',
    );
    expect(serverOrigin('http://127.0.0.1:8080').port, 8080);
    for (final invalid in [
      'http://books.example',
      'https://token@books.example',
      'https://books.example?secret',
      'https://books.example#fragment',
      'file:///tmp',
    ]) {
      expect(() => serverOrigin(invalid), throwsFormatException);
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
    expect(artwork({...image, 'violence': .01}, prefs), isNull);
    expect(artwork({...image, 'url': 'file:///secret'}, prefs), isNull);
    expect(
      artwork({...image, 'url': 'https://user:pass@host/'}, prefs),
      isNull,
    );
  });
  test('Preferences, metadata and paused work survive offline restarts and stay isolated by account', () async {
    final root = await Directory.systemTemp.createTemp('vnvault-catalog');
    addTearDown(() => root.delete(recursive: true));
    Future<LibraryConnection> open(String account) => LibraryConnection.open(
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
      Download(entry: 5, title: 'Juniper', patch: 'EN', paused: true),
    );
    await first.close();
    final other = await open('Guest');
    expect(await other.database.all(), isEmpty);
    expect(await other.database.mapping(5, 'juniper'), isNull);
    expect(await other.jobs.all(), isEmpty);
    await other.close();
    final second = await open('Player');
    expect(second.preferences.grid, isFalse);
    expect(
      (await second.database.mapping(5, 'juniper'))?.manifestTitle,
      'Juniper',
    );
    expect(await second.database.mapping(5, 'another-game'), isNull);
    expect((await second.database.all()).single.metadata, '{"rating":90}');
    expect((await second.jobs.all()).single.paused, isTrue);
    expect(second.online, isFalse);
    final release = Completer<void>();
    final task = second.exclusive(5, () => release.future);
    await expectLater(second.exclusive(5, () async {}), throwsStateError);
    final closing = second.close();
    expect(second.closed, isTrue);
    await expectLater(second.track(() async {}), throwsStateError);
    release.complete();
    await task;
    await closing;
  });
}

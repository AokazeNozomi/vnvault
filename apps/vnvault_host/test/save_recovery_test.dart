import 'dart:io';

import 'package:test/test.dart';
import 'package:vnvault_client/saves.dart';
import 'package:vnvault_host/src/save_recovery.dart';

import 'support/save_ledger.dart';
import 'support/test_folder.dart';

void main() {
  late Directory root, hosted, inbox;
  late SaveSync host, desktop;
  late SaveRecovery recovery;
  late File local, remote, review, approved;
  late SaveLedger ledger;
  final conflict = throwsA(isA<SaveConflict>());

  setUp(() async {
    root = testFolder('hosted-conflict-');
    hosted = await root.createTemp('host-');
    inbox = await root.createTemp('inbox-');
    final other = await root.createTemp('desktop-');
    ledger = SaveLedger();
    host = SaveSync.withRequest(ledger.send, 1, hosted.path);
    desktop = SaveSync.withRequest(ledger.send, 1, other.path);
    recovery = await SaveRecovery.open(inbox.path, 'player', [hosted.path]);
    review = File('${inbox.path}/1.review.json');
    approved = File('${inbox.path}/1.approved.json');
    local = await File('${hosted.path}/Saves/slot').create(recursive: true);
    remote = await File('${other.path}/Saves/slot').create(recursive: true);
    await local.writeAsString('base');
    await remote.writeAsString('base');
    await recovery.beforeLaunch(host);
    await desktop.beforeLaunch();
    await remote.writeAsString('desktop');
    await desktop.afterExit();
    await local.writeAsString('host');
    await expectLater(host.afterExit(), conflict);
    await expectLater(recovery.beforeLaunch(host), conflict);
    expect(review.existsSync(), isTrue);
    expect(local.readAsStringSync(), 'host');
    await review.rename(approved.path);
  });

  Future<void> advance() async {
    await desktop.beforeLaunch();
    await remote.writeAsString('new progress');
    await desktop.afterExit();
  }

  test(
    'reviewed non-host save relaunches while preserving host branch',
    () async {
      final history = await desktop.history();
      final branch = history.singleWhere((s) => s.conflict);
      final selected = await recovery.beforeLaunch(host);
      expect(selected?.id, history.singleWhere((s) => s.current).id);
      expect(local.readAsStringSync(), 'desktop');
      expect(approved.existsSync(), isFalse);
      expect(await host.afterExit(), isNull);
      expect(await desktop.history(), hasLength(history.length));
      await desktop.restore(branch.id, reviewedHistory: history);
      expect(remote.readAsStringSync(), 'host');
    },
  );

  test(
    'changed head consumes stale consent and requires another review',
    () async {
      await advance();
      await expectLater(recovery.beforeLaunch(host), conflict);
      expect(local.readAsStringSync(), 'host');
      expect(approved.existsSync(), isFalse);
      await review.rename(approved.path);
      await recovery.beforeLaunch(host);
      expect(local.readAsStringSync(), 'new progress');
    },
  );

  test(
    'head changed during transfer leaves local progress untouched',
    () async {
      ledger.onRead = advance;
      await expectLater(recovery.beforeLaunch(host), conflict);
      expect(local.readAsStringSync(), 'host');
      expect(approved.existsSync(), isFalse);
    },
  );

  test('approval cannot cross hosts', () async {
    final other = await SaveRecovery.open(inbox.path, 'different', [
      hosted.path,
    ]);
    await expectLater(other.beforeLaunch(host), conflict);
    expect(local.readAsStringSync(), 'host');
  });

  test('approval directory must stay outside the game', () async {
    final unsafe = await hosted.createTemp('inbox-');
    await expectLater(
      SaveRecovery.open(unsafe.path, 'player', [hosted.path]),
      throwsStateError,
    );
  });

  test('accepts trailing separator on recovery directory path', () async {
    final withSlash = await SaveRecovery.open(
      '${inbox.path}${Platform.pathSeparator}',
      'player',
      ['${hosted.path}${Platform.pathSeparator}'],
    );
    final history = await desktop.history();
    final selected = await withSlash.beforeLaunch(host);
    expect(selected?.id, history.singleWhere((s) => s.current).id);
    await expectLater(
      SaveRecovery.open(
        '${hosted.path}${Platform.pathSeparator}',
        'player',
        [hosted.path],
      ),
      throwsStateError,
    );
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:vnvault_host/src/agent_watchdog.dart';
import 'package:vnvault_host/src/linux_process.dart';

import 'support/test_folder.dart';

final class _FakeProcess implements Process {
  _FakeProcess() {
    unawaited(_stdinController.stream.drain<void>());
    _stdin = IOSink(_stdinController.sink);
  }

  final _stdinController = StreamController<List<int>>();
  late final IOSink _stdin;
  final _exitCompleter = Completer<int>();
  final List<ProcessSignal> signals = [];

  @override
  int get pid => 12345;

  @override
  Future<int> get exitCode => _exitCompleter.future;

  @override
  IOSink get stdin => _stdin;

  @override
  Stream<List<int>> get stdout => const Stream.empty();

  @override
  Stream<List<int>> get stderr => const Stream.empty();

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    signals.add(signal);
    if (!_exitCompleter.isCompleted) _exitCompleter.complete(-9);
    return true;
  }

  Future<void> dispose() async {
    await _stdinController.close();
  }
}

void main() {
  group('PinnedAgent', () {
    test(
      'closes descriptor when resolveExecutable throws and is idempotent',
      () {
        final closedFds = <int>[];
        PinnedAgent? pinned;
        expect(
          () => pinned = PinnedAgent(
            100,
            openPid: (_) => 7,
            sendSignal: (_, _) => 0,
            closeFd: (descriptor) {
              closedFds.add(descriptor);
              return 0;
            },
            readStat: (_) => (state: 'S', parent: 100, started: '1'),
            resolveExecutable: (_) => throw const FileSystemException('gone'),
          ),
          throwsA(isA<FileSystemException>()),
        );
        pinned?.close();
        expect(closedFds, [7]);
      },
    );

    test('closes descriptor on failed parentage check', () {
      final closedFds = <int>[];
      expect(
        () => PinnedAgent(
          100,
          openPid: (_) => 9,
          sendSignal: (_, _) => 0,
          closeFd: (descriptor) {
            closedFds.add(descriptor);
            return 0;
          },
          readStat: (_) => (state: 'S', parent: 200, started: '1'),
          resolveExecutable: (_) => '/usr/bin/vnvault-agent',
        ),
        throwsStateError,
      );
      expect(closedFds, [9]);
    });

    test('does not call closeFd when openPid fails', () {
      final closedFds = <int>[];
      expect(
        () => PinnedAgent(
          100,
          openPid: (_) => -1,
          sendSignal: (_, _) => 0,
          closeFd: (descriptor) {
            closedFds.add(descriptor);
            return 0;
          },
          readStat: (_) => (state: 'S', parent: 100, started: '1'),
          resolveExecutable: (_) => '/usr/bin/vnvault-agent',
        ),
        throwsStateError,
      );
      expect(closedFds, isEmpty);
    });

    test('double close on valid PinnedAgent closes descriptor once', () {
      final closedFds = <int>[];
      final pinned = PinnedAgent(
        100,
        openPid: (_) => 11,
        sendSignal: (_, _) => 0,
        closeFd: (descriptor) {
          closedFds.add(descriptor);
          return 0;
        },
        readStat: (_) => (state: 'S', parent: 100, started: '1'),
        resolveExecutable: (_) => '/usr/bin/vnvault-agent',
      );
      pinned.close();
      pinned.close();
      expect(closedFds, [11]);
    });

    test(
      'observeWorker validates parent and terminate waits for exit',
      () async {
        final signals = <(int, int)>[];
        var workerReads = 0;
        final pinned = PinnedAgent(
          100,
          openPid: (_) => 12,
          sendSignal: (descriptor, signal) {
            signals.add((descriptor, signal));
            return 0;
          },
          closeFd: (_) => 0,
          readStat: (path) => switch (path) {
            '/proc/self' => (state: 'S', parent: 100, started: '1'),
            '/proc/300' => (state: 'S', parent: 999, started: '2'),
            '/proc/200' =>
              ++workerReads == 1
                  ? (state: 'S', parent: 100, started: '55')
                  : null,
            _ => null,
          },
          resolveExecutable: (_) => '/usr/bin/vnvault-agent',
        );
        expect(() => pinned.observeWorker(300), throwsStateError);
        pinned.observeWorker(200);
        await pinned.terminate();
        pinned.close();
        expect(signals, [(12, 0), (12, ProcessSignal.sigkill.signalNumber)]);
      },
    );
  });

  group('AgentWatchdog', () {
    test(
      'close kills child without LateInitializationError after partial start failure',
      () async {
        final reservation = await ServerSocket.bind(
          InternetAddress.loopbackIPv4,
          0,
        );
        final process = _FakeProcess();
        addTearDown(process.dispose);
        final watchdog = AgentWatchdog(
          reservation.port,
          'master-token',
          reserve: (_, _) async => reservation,
          spawnProcess: () async => process,
          createSignal: (_, _) => throw StateError('pidfd unavailable'),
        );
        await expectLater(watchdog.start(), throwsStateError);
        await expectLater(
          watchdog.close(),
          throwsA(
            isA<StateError>().having(
              (error) => error.message,
              'message',
              'Display watchdog did not exit',
            ),
          ),
        );
        expect(process.signals, [ProcessSignal.sigkill]);
        expect(await process.exitCode, -9);
      },
    );
  });

  test(
    'readProcessStat decodes non-UTF8 Shift-JIS names with parentheses',
    () async {
      final directory = testFolder('vnvault-stat-');
      // Shift-JIS bytes for a process name containing spaces and parentheses.
      final bytes = <int>[
        ...ascii.encode('12345 ('),
        0x83,
        0x51,
        0x81,
        0x5b,
        0x83,
        0x80,
        ...ascii.encode(' (v2)) T 99 '),
        for (var i = 0; i < 17; i++) ...ascii.encode('0 '),
        ...ascii.encode('777777 0\n'),
      ];
      await File('${directory.path}/stat').writeAsBytes(bytes);

      final stat = readProcessStat(directory.path);
      expect(stat, (state: 'T', parent: 99, started: '777777'));
    },
  );
}

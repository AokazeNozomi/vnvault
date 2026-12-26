import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:vnvault_client/linux_profile.dart';
import 'package:vnvault_client/vnvault_client.dart' show Client;
import 'package:vnvault_host/linux_game.dart';
import 'package:vnvault_host/selkies_display.dart';
import 'package:vnvault_host/src/agent.dart';
import 'package:vnvault_host/src/agent_watchdog.dart';

import 'support/save_ledger.dart';

final class _FakeDisplay implements ManagedDisplay {
  final List<String?> tokens = [];
  final List<bool> validatedTransports = [];
  final List<bool> selectedTransports = [];
  List<String> activeControllers = [];
  Object? validateError;
  Object? selectError;
  Object? grantError;
  bool closed = false;

  @override
  Future<void> validateTransport({required bool webRtc}) async {
    validatedTransports.add(webRtc);
    if (validateError case final Object error) throw error;
  }

  @override
  Future<void> selectTransport({required bool webRtc}) async {
    selectedTransports.add(webRtc);
    if (selectError case final Object error) throw error;
  }

  @override
  Future<void> replaceToken(String? token) async {
    tokens.add(token);
    if (token != null && grantError != null) throw grantError!;
  }

  @override
  Future<List<String>> controllers() async => activeControllers;

  @override
  void close() {
    closed = true;
  }
}

final class _FakeWatchdog implements HostWatchdog {
  @override
  bool armed = false;
  bool armThrowsAfterMarking = false;
  int starts = 0;
  int arms = 0;
  int releases = 0;
  bool closed = false;
  final List<int> acknowledgedTimestamps = [];
  final List<int> supervisedPids = [];

  @override
  Future<void> start() async {
    starts++;
  }

  @override
  Future<void> acknowledged(int started) async {
    acknowledgedTimestamps.add(started);
  }

  @override
  Future<void> arm() async {
    arms++;
    armed = true;
    if (armThrowsAfterMarking) {
      throw TimeoutException('Timed out waiting for watchdog arm');
    }
  }

  @override
  Future<void> supervise(int worker) async {
    supervisedPids.add(worker);
  }

  @override
  Future<void> release() async {
    releases++;
    armed = false;
  }

  @override
  Future<void> close() async {
    closed = true;
  }
}

final class _FakeGame implements ManagedGame {
  @override
  final int supervisorPid = 4242;
  final exitCompleter = Completer<int>();
  Completer<void>? stopGate;
  int stops = 0;
  int suspends = 0;
  int resumes = 0;

  @override
  Future<int> get exitCode => exitCompleter.future;

  @override
  Future<void> suspend() async {
    suspends++;
  }

  @override
  Future<void> resume() async {
    resumes++;
  }

  @override
  Future<void> stop() async {
    stops++;
    await stopGate?.future;
    if (!exitCompleter.isCompleted) exitCompleter.complete(0);
  }
}

final class _Harness {
  _Harness._(this.root, this.server, this.saveFile);

  final Directory root;
  final HttpServer server;
  final File saveFile;
  final ledger = SaveLedger();
  final display = _FakeDisplay();
  final watchdog = _FakeWatchdog();
  final List<Map<String, dynamic>> pollReports = [];
  int syncCalls = 0;
  int startGameCalls = 0;
  int clock = 1000;
  late Map<String, dynamic> Function(int index, Map<String, dynamic> report)
  onPoll = (_, _) => {};
  late Future<ManagedGame> Function(
    List<String> command, {
    Map<String, String> environment,
    String? workingDirectory,
    Future<void> Function(SpawnedGame game)? onSpawned,
  })
  onStartGame;

  static Future<_Harness> create() async {
    final root = await Directory.systemTemp.createTemp('vnvault-agent-test-');
    final saveFile = await File('${root.path}/Saves/slot')
        .create(recursive: true);
    await saveFile.writeAsString('base');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final harness = _Harness._(root, server, saveFile);
    server.listen(harness._handleRequest);
    return harness;
  }

  Future<void> _handleRequest(HttpRequest request) async {
    final body = await utf8.decoder.bind(request).join();
    final args = jsonDecode(body) as Map<String, dynamic>;
    final response = request.response;
    response.headers.contentType = ContentType.json;
    switch (request.uri.path) {
      case '/hostAgent/poll':
        final report =
            jsonDecode(args['report'] as String) as Map<String, dynamic>;
        pollReports.add(report);
        final reply = onPoll(pollReports.length - 1, report);
        response.write(jsonEncode(jsonEncode(reply)));
      case '/hostAgent/sync':
        syncCalls++;
        final result = await ledger.send(
          args['id'] as int,
          args['request'] as String,
        );
        response.write(jsonEncode(result));
      default:
        response.statusCode = 404;
    }
    await response.close();
  }

  Agent buildAgent({
    Future<ManagedGame> Function(
      List<String> command, {
      Map<String, String> environment,
      String? workingDirectory,
      Future<void> Function(SpawnedGame game)? onSpawned,
    })?
    startGame,
  }) {
    final client = Client('http://127.0.0.1:${server.port}/');
    return Agent(
      client: client,
      config: AgentConfig(
        id: 'desk',
        secret: 's' * 32,
        savePaths: {1: root.path},
        titles: {
          1: HostedTitle.parse(['/opt/game/start']),
        },
      ),
      display: display,
      watchdog: watchdog,
      recovery: null,
      startGame: startGame ?? onStartGame,
      requestStartMs: () => clock += 100,
      executableExists: (_) async => true,
      idlePollDelay: Duration.zero,
      heartbeatInterval: const Duration(milliseconds: 10),
    );
  }

  Future<void> dispose() async {
    await server.close(force: true);
    await root.delete(recursive: true);
  }
}

void main() {
  test(
    'HostCommand.parse handles all commands and rejects unknown actions',
    () {
      expect(HostCommand.parse({}), isNull);
      expect(
        HostCommand.parse({
          'command': 'orphan',
          'action': 'stop',
          'entryId': 0,
        }),
        isA<OrphanStopCommand>(),
      );
      expect(
        HostCommand.parse({
          'command': 'stop-1',
          'action': 'stop',
          'entryId': 1,
        }),
        isA<StopCommand>(),
      );
      expect(
        HostCommand.parse({
          'command': 'detach-1',
          'action': 'detach',
          'entryId': 1,
        }),
        isA<DetachCommand>(),
      );
      final start = HostCommand.parse({
        'command': 'start-1',
        'action': 'start',
        'entryId': 1,
        'webRtc': true,
      });
      expect(start, isA<StartCommand>());
      expect((start! as StartCommand).webRtc, isTrue);
      final resume = HostCommand.parse({
        'command': 'resume-1',
        'action': 'resume',
        'entryId': 1,
        'webRtc': false,
      });
      expect(resume, isA<ResumeCommand>());
      expect((resume! as ResumeCommand).webRtc, isFalse);
      expect(
        () => HostCommand.parse({
          'command': 'bad-1',
          'action': 'teleport',
          'entryId': 1,
        }),
        throwsFormatException,
      );
    },
  );

  group('Agent B1 startup and attachment handling', () {
    late _Harness harness;

    setUp(() async {
      harness = await _Harness.create();
    });

    tearDown(() => harness.dispose());

    test('rejects unsupported transport before save sync or spawn', () async {
      harness.display.validateError = StateError('WebRTC unavailable');
      final agent = harness.buildAgent(
        startGame:
            (_, {environment = const {}, workingDirectory, onSpawned}) async {
              harness.startGameCalls++;
              return _FakeGame();
            },
      );
      harness.onPoll = (index, report) {
        if (index == 0) {
          return {
            'command': 'start-1',
            'action': 'start',
            'entryId': 1,
            'webRtc': true,
          };
        }
        agent.exiting = true;
        return {};
      };

      await agent.run();
      await agent.close();

      expect(harness.display.validatedTransports, [true]);
      expect(harness.syncCalls, 0);
      expect(harness.watchdog.arms, 0);
      expect(harness.startGameCalls, 0);
      expect(harness.pollReports[1]['ack'], 'start-1');
      expect(harness.pollReports[1]['failed'], isTrue);
      expect(harness.pollReports[1]['state'], 'idle');
      expect(harness.pollReports[1]['entryId'], isNull);
    });

    test(
      'failed initial attach tears down without ghost game or exit save',
      () async {
        final fakeGame = _FakeGame();
        harness.display.selectError = StateError('Switch failed');
        final agent = harness.buildAgent(
          startGame:
              (_, {environment = const {}, workingDirectory, onSpawned}) async {
                harness.startGameCalls++;
                await onSpawned?.call(fakeGame);
                await harness.saveFile.writeAsString('never-played');
                return fakeGame;
              },
        );
        Map<String, dynamic>? startAckReport;
        harness.onPoll = (_, report) {
          if (report['ack'] == 'start-1') {
            startAckReport = report;
            agent.exiting = true;
            return {};
          }
          return {
            'command': 'start-1',
            'action': 'start',
            'entryId': 1,
            'webRtc': false,
          };
        };

        await agent.run();
        await agent.close();

        expect(harness.startGameCalls, 1);
        expect(fakeGame.stops, 1);
        expect(harness.watchdog.releases, 1);
        expect(harness.display.tokens.last, isNull);
        expect(harness.ledger.records, hasLength(1));
        expect(startAckReport, isNotNull);
        expect(startAckReport!['ack'], 'start-1');
        expect(startAckReport!['failed'], isTrue);
        expect(startAckReport!['state'], 'idle');
        expect(startAckReport!['entryId'], isNull);
      },
    );

    test('aborted start after onSpawned skips afterExit on close', () async {
      final fakeGame = _FakeGame();
      final agent = harness.buildAgent(
        startGame:
            (_, {environment = const {}, workingDirectory, onSpawned}) async {
              await onSpawned?.call(fakeGame);
              await harness.saveFile.writeAsString('unstarted');
              throw StateError('Supervisor exited before ready');
            },
      );
      harness.onPoll = (_, _) => {
        'command': 'start-1',
        'action': 'start',
        'entryId': 1,
        'webRtc': false,
      };

      await expectLater(agent.run(), throwsStateError);
      await agent.close();

      expect(fakeGame.stops, 1);
      expect(harness.watchdog.releases, 1);
      expect(harness.display.tokens.last, isNull);
      expect(harness.ledger.records, hasLength(1));
    });

    test(
      'arm timeout with conservative armed state still clears token',
      () async {
        harness.watchdog.armThrowsAfterMarking = true;
        final agent = harness.buildAgent(
          startGame:
              (_, {environment = const {}, workingDirectory, onSpawned}) async {
                harness.startGameCalls++;
                return _FakeGame();
              },
        );
        harness.onPoll = (_, _) => {
          'command': 'start-1',
          'action': 'start',
          'entryId': 1,
          'webRtc': false,
        };

        await expectLater(agent.run(), throwsA(isA<TimeoutException>()));
        await agent.close();

        expect(harness.startGameCalls, 0);
        expect(harness.display.tokens, [null]);
        expect(harness.watchdog.releases, 1);
        expect(harness.ledger.records, hasLength(1));
      },
    );
  });

  group('Agent B2 watchdog renewal during drain', () {
    late _Harness harness;

    setUp(() async {
      harness = await _Harness.create();
    });

    tearDown(() => harness.dispose());

    test(
      'renews watchdog on consistent non-orphan command during drain',
      () async {
        final stopGate = Completer<void>();
        addTearDown(() {
          if (!stopGate.isCompleted) stopGate.complete();
        });
        final fakeGame = _FakeGame()..stopGate = stopGate;
        final agent = harness.buildAgent(
          startGame:
              (_, {environment = const {}, workingDirectory, onSpawned}) async {
                await onSpawned?.call(fakeGame);
                return fakeGame;
              },
        );
        var started = false;
        var drainPolls = 0;
        var renewalsBeforeDrain = 0;
        int? renewalsDuringDrain;
        Map<String, dynamic>? drainAckReport;
        harness.onPoll = (_, report) {
          if (!started) {
            if (report['ack'] == 'start-1') {
              started = true;
              harness.saveFile.writeAsStringSync('updated', flush: true);
              fakeGame.exitCompleter.complete(0);
              return {};
            }
            return {
              'command': 'start-1',
              'action': 'start',
              'entryId': 1,
              'webRtc': false,
            };
          }
          if (report['ack'] == 'detach-1') {
            drainAckReport = report;
            renewalsDuringDrain =
                harness.watchdog.acknowledgedTimestamps.length -
                renewalsBeforeDrain;
            agent.exiting = true;
            return {};
          }
          if (drainPolls == 0) {
            renewalsBeforeDrain =
                harness.watchdog.acknowledgedTimestamps.length;
          }
          drainPolls++;
          if (drainPolls == 1) return {};
          if (drainPolls == 3) stopGate.complete();
          return {
            'command': 'detach-1',
            'action': 'detach',
            'entryId': 1,
            'webRtc': false,
          };
        };

        await agent.run();
        await agent.close();

        expect(drainPolls, greaterThanOrEqualTo(3));
        // Every drain poll (empty + repeated consistent detach-1) renews the watchdog.
        expect(renewalsDuringDrain, drainPolls);
        expect(drainAckReport, isNotNull);
        expect(drainAckReport!['ack'], 'detach-1');
        expect(drainAckReport!['failed'], isNot(true));
        expect(harness.ledger.records, hasLength(2));
      },
    );

    test('does not renew watchdog on orphan command during drain', () async {
      final stopGate = Completer<void>();
      addTearDown(() {
        if (!stopGate.isCompleted) stopGate.complete();
      });
      final fakeGame = _FakeGame()..stopGate = stopGate;
      final agent = harness.buildAgent(
        startGame:
            (_, {environment = const {}, workingDirectory, onSpawned}) async {
              await onSpawned?.call(fakeGame);
              return fakeGame;
            },
      );
      var started = false;
      var drainPolls = 0;
      var renewalsBeforeDrain = 0;
      int? renewalsDuringDrain;
      Map<String, dynamic>? drainAckReport;
      harness.onPoll = (_, report) {
        if (!started) {
          if (report['ack'] == 'start-1') {
            started = true;
            fakeGame.exitCompleter.complete(0);
            return {};
          }
          return {
            'command': 'start-1',
            'action': 'start',
            'entryId': 1,
            'webRtc': false,
          };
        }
        if (report['ack'] == 'orphan') {
          drainAckReport = report;
          renewalsDuringDrain =
              harness.watchdog.acknowledgedTimestamps.length -
              renewalsBeforeDrain;
          agent.exiting = true;
          return {};
        }
        if (drainPolls == 0) {
          renewalsBeforeDrain = harness.watchdog.acknowledgedTimestamps.length;
        }
        drainPolls++;
        if (drainPolls == 2) stopGate.complete();
        return {'command': 'orphan', 'action': 'stop', 'entryId': 0};
      };

      await agent.run();
      await agent.close();

      expect(drainPolls, greaterThanOrEqualTo(2));
      // Neither orphan drain poll may renew the watchdog.
      expect(renewalsDuringDrain, 0);
      expect(drainAckReport, isNotNull);
      expect(drainAckReport!['ack'], 'orphan');
    });

    test(
      'does not renew watchdog when broker changes command mid-drain',
      () async {
        final stopGate = Completer<void>();
        addTearDown(() {
          if (!stopGate.isCompleted) stopGate.complete();
        });
        final fakeGame = _FakeGame()..stopGate = stopGate;
        final agent = harness.buildAgent(
          startGame:
              (_, {environment = const {}, workingDirectory, onSpawned}) async {
                await onSpawned?.call(fakeGame);
                return fakeGame;
              },
        );
        var started = false;
        var drainPolls = 0;
        var renewalsBeforeDrain = 0;
        harness.onPoll = (_, report) {
          if (!started) {
            if (report['ack'] == 'start-1') {
              started = true;
              fakeGame.exitCompleter.complete(0);
              return {};
            }
            return {
              'command': 'start-1',
              'action': 'start',
              'entryId': 1,
              'webRtc': false,
            };
          }
          if (drainPolls == 0) {
            renewalsBeforeDrain =
                harness.watchdog.acknowledgedTimestamps.length;
          }
          drainPolls++;
          if (drainPolls == 1) {
            return {
              'command': 'detach-1',
              'action': 'detach',
              'entryId': 1,
              'webRtc': false,
            };
          }
          stopGate.complete();
          return {
            'command': 'stop-2',
            'action': 'stop',
            'entryId': 1,
            'webRtc': false,
          };
        };

        await expectLater(agent.run(), throwsStateError);
        await agent.close();

        expect(drainPolls, 2);
        // Only drain poll 1 (detach-1) may renew; stop-2 must not renew.
        expect(
          harness.watchdog.acknowledgedTimestamps.length - renewalsBeforeDrain,
          1,
        );
      },
    );
  });
}

import 'package:test/test.dart';
import 'package:vnvault_host/src/session.dart';

class _Display implements Display {
  String? active;
  List<String> clients = [];
  bool offline = false;
  bool failGrant = false;
  bool failRevoke = false;
  @override
  Future<void> replaceToken(String? token) async {
    if (token == null && failRevoke) throw StateError('Cannot revoke');
    active = token;
    if (token != null && failGrant) throw StateError('Lost grant response');
  }

  @override
  Future<List<String>> controllers() async {
    if (offline) throw StateError('Offline');
    return clients;
  }
}

class _Game implements Game {
  bool stopped = false;
  bool cannotPause = false;
  bool cannotResume = false;
  @override
  Future<void> resume() async {
    stopped = false;
    if (cannotResume) throw StateError('Failed resume');
  }

  @override
  Future<void> suspend() async {
    if (cannotPause) throw StateError('Failed stop');
    stopped = true;
  }
}

void main() {
  late _Game game;
  late _Display display;
  late Session session;
  setUp(() {
    game = _Game();
    display = _Display();
    session = Session(display, game);
  });

  test(
    'no controller means no gameplay until a single client connects',
    () async {
      final first = await session.attach();
      await session.poll();
      expect(session.state, SessionState.waiting);
      expect(game.stopped, isTrue);
      display.clients = ['A'];
      await session.poll();
      expect(session.state, SessionState.running);
      expect(game.stopped, isFalse);
      display.clients = [];
      await session.poll();
      expect(session.state, SessionState.suspended);
      expect(display.active, isNull);
      expect(await session.attach() != first, isTrue);
    },
  );
  test('expiry removes an unused token without resuming', () async {
    session = Session(display, game, attachTimeout: Duration.zero);
    await session.attach();
    display.clients = ['late'];
    await session.poll();
    expect(game.stopped, isTrue);
    expect(display.active, isNull);
  });
  for (final clients in [
    ['B'],
    ['A', 'B'],
  ]) {
    test('unexpected controller set $clients revokes the session', () async {
      await session.attach();
      display.clients = ['A'];
      await session.poll();
      display.clients = clients;
      await session.poll();
      expect(display.active, isNull);
      expect(game.stopped, isTrue);
    });
  }
  test('a failed pause is never reported as confirmed', () async {
    await session.attach();
    game.cannotPause = true;
    await expectLater(session.detach(), throwsStateError);
    expect(session.state, SessionState.detached);
    expect(display.active, isNull);
  });
  test('resume failure returns to a verified pause', () async {
    await session.attach();
    game.cannotResume = true;
    display.clients = ['A'];
    await expectLater(session.poll(), throwsStateError);
    expect(game.stopped, isTrue);
    expect(display.active, isNull);
  });
  test('losing the control API stops gameplay', () async {
    await session.attach();
    display.clients = ['A'];
    await session.poll();
    display.offline = true;
    await expectLater(session.poll(), throwsStateError);
    expect(game.stopped, isTrue);
    expect(display.active, isNull);
  });

  test('an unconfirmed grant is revoked even before the next poll', () async {
    display.failGrant = true;
    await expectLater(session.attach(), throwsStateError);
    expect(session.state, SessionState.suspended);
    expect(display.active, isNull);
    expect(game.stopped, isTrue);
  });

  test('a failed display revocation cannot confirm a safe handoff', () async {
    await session.attach();
    display.failRevoke = true;
    await expectLater(session.detach(), throwsStateError);
    expect(session.state, SessionState.detached);
    expect(game.stopped, isTrue);
  });

  test(
    'a transport change runs only after the previous player is paused',
    () async {
      await session.attach();
      display.clients = ['previous'];
      await session.poll();
      await expectLater(
        session.attach(
          prepareDisplay: () async {
            expect(display.active, isNull);
            expect(game.stopped, isTrue);
            throw StateError('Transport unavailable');
          },
        ),
        throwsStateError,
      );
      expect(session.state, SessionState.suspended);
      expect(display.active, isNull);
    },
  );

  test('unclaimed grants do not extend idle lifetime', () async {
    await session.attach();
    display.clients = ['A'];
    await session.poll();
    expect(session.idleExpired(Duration.zero), isFalse);
    display.clients.clear();
    await session.poll();
    const limit = Duration(milliseconds: 10);
    await Future<void>.delayed(limit * 2);
    expect(session.idleExpired(limit), isTrue);
    await session.attach();
    expect(session.idleExpired(limit), isTrue);
  });
}

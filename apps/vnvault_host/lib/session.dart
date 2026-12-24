import 'dart:convert';
import 'dart:math';

/// One dedicated Selkies instance. Replacing the table affects every viewer.
abstract interface class Display {
  Future<void> replaceToken(String? token);
  Future<List<String>> controllers();
}

abstract interface class Game {
  Future<void> suspend();
  Future<void> resume();
}

enum SessionState { suspended, waiting, running, detached }

/// All actions and polling run serially in the host command loop.
final class Session {
  Session(
    this._display,
    this._game, {
    this.attachTimeout = const Duration(seconds: 30),
  });
  final Duration attachTimeout;
  final Display _display;
  final Game _game;
  final _deadline = Stopwatch();
  final _idle = Stopwatch()..start();
  String? _controller;
  SessionState _state = SessionState.detached;
  SessionState get state => _state;
  // An unused token or a failed transport change must not reset idle expiry.
  bool idleExpired(Duration limit) => _idle.isRunning && _idle.elapsed >= limit;

  Future<void> detach() async {
    _state = SessionState.detached;
    _controller = null;
    _deadline.stop();
    _idle.start();
    try {
      await _game.suspend();
    } finally {
      await _display.replaceToken(null);
    }
    _state = SessionState.suspended;
  }

  /// Rotate the only controller credential. The game stays paused until a
  /// fresh connection is visible and the previous controller has left.
  Future<String> attach({Future<void> Function()? prepareDisplay}) async {
    await detach();
    await prepareDisplay?.call();
    if ((await _display.controllers()).isNotEmpty) {
      throw StateError('Previous controller is still connected');
    }
    final random = Random.secure();
    final token = base64Url
        .encode(List.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
    try {
      await _display.replaceToken(token);
    } catch (_) {
      // A response can fail after the display has applied the new token.
      _state = SessionState.detached;
      await _display.replaceToken(null);
      _state = SessionState.suspended;
      rethrow;
    }
    _deadline
      ..reset()
      ..start();
    _state = SessionState.waiting;
    return token;
  }

  Future<void> poll() async {
    if (_state != SessionState.waiting && _state != SessionState.running) {
      return;
    }
    final List<String> clients;
    try {
      clients = await _display.controllers();
    } catch (_) {
      await detach();
      rethrow;
    }
    if (_state == SessionState.waiting) {
      if (_deadline.elapsed >= attachTimeout || clients.length > 1) {
        await detach();
      } else if (clients.isNotEmpty) {
        _controller = clients.single;
        try {
          await _game.resume();
        } catch (_) {
          await detach();
          rethrow;
        }
        _idle
          ..stop()
          ..reset();
        _state = SessionState.running;
      }
    } else if (clients.length != 1 || clients.single != _controller) {
      await detach();
    }
  }
}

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
  String? _controller;
  SessionState _state = SessionState.detached;
  SessionState get state => _state;

  Future<void> detach() async {
    _state = SessionState.detached;
    _controller = null;
    _deadline.stop();
    try {
      await _game.suspend();
      _state = SessionState.suspended;
    } finally {
      await _display.replaceToken(null);
    }
  }

  /// Rotate the only controller credential. The game stays paused until a
  /// fresh connection is visible and the previous controller has left.
  Future<String> attach() async {
    await detach();
    if ((await _display.controllers()).isNotEmpty) {
      throw StateError('Previous controller is still connected');
    }
    final random = Random.secure();
    final token = base64Url
        .encode(List.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
    await _display.replaceToken(token);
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
        _state = SessionState.running;
      }
    } else if (clients.length != 1 || clients.single != _controller) {
      await detach();
    }
  }
}

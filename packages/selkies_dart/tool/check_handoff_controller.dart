import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:selkies_dart/selkies_dart.dart';

/// Drive an isolated handoff fixture. Credentials arrive only on a pipe.
/// Never print a transport exception, endpoint, received command or token.
Future<void> main(List<String> args) async {
  if (stdin.hasTerminal || args.length != 1) {
    stdout.writeln('failed');
    exitCode = 64;
    return;
  }
  final endpoint = Uri.tryParse(args.single);
  if (endpoint == null ||
      endpoint.path != '/api/websockets' ||
      endpoint.hasQuery ||
      endpoint.hasFragment ||
      endpoint.userInfo.isNotEmpty ||
      endpoint.host.isEmpty ||
      !(endpoint.scheme == 'wss' ||
          endpoint.scheme == 'ws' &&
              const {'127.0.0.1', '::1'}.contains(endpoint.host))) {
    stdout.writeln('failed');
    exitCode = 64;
    return;
  }
  final controller = HandoffController(endpoint, stdout.writeln);
  exitCode = await controller.run(
    stdin.transform(utf8.decoder).transform(const LineSplitter()),
  );
}

/// A single process can release a grant, wait for another device and then
/// reconnect. Only the first attachment changes the remote fixture.
final class HandoffController {
  HandoffController(this._endpoint, this._write);
  final Uri _endpoint;
  final void Function(String) _write;
  final _result = Completer<int>();
  SelkiesConnectionAttempt? _attempt;
  SelkiesSession? _session;
  Timer? _pending;
  bool _clicked = false;
  bool _attached = false;

  Future<int> run(Stream<String> commands) async {
    final input = commands.listen(
      _command,
      onDone: _stop,
      onError: (Object _) => _fail(),
    );
    _write('ready');
    try {
      return await _result.future;
    } finally {
      await input.cancel();
    }
  }

  void _command(String line) {
    if (_result.isCompleted) return;
    if (line == 'stop') return _stop();
    if (line == 'detach') return _detach();
    if (_attempt != null ||
        line.isEmpty ||
        line.length > 2048 ||
        line.contains(RegExp(r'\s'))) {
      return _fail();
    }
    final attempt = _attempt = SelkiesConnectionAttempt();
    unawaited(_connect(attempt, line));
  }

  Future<void> _connect(SelkiesConnectionAttempt attempt, String token) async {
    try {
      final session = await SelkiesSession.connect(
        _endpoint,
        token: token,
        attempt: attempt,
        audio: false,
        accept: (packet) => packet is H264Frame,
      );
      if (attempt != _attempt) {
        session.close();
        return;
      }
      _session = session;
      final elapsed = Stopwatch()..start();
      _pending = Timer.periodic(const Duration(milliseconds: 50), (timer) {
        if (elapsed.elapsed >
            SelkiesSession.defaultStartupTimeout + const Duration(seconds: 5)) {
          return _fail();
        }
        if (session.acceptedFrames < 3) {
          if (elapsed.elapsed.inSeconds >= 1) session.requestKeyframe();
          return;
        }
        if (!session.hasInput) return;
        timer.cancel();
        if (_clicked) return _ready();
        final x = session.width ~/ 2;
        final y = session.height ~/ 2;
        final generation = session.controls.inputGeneration;
        session.pointer(x, y, 1);
        _pending = Timer(const Duration(milliseconds: 100), () {
          if (!session.hasInput ||
              session.controls.inputGeneration != generation) {
            return _fail();
          }
          session.pointer(x, y, 0);
          _clicked = true;
          _ready();
        });
      });
      await session.done;
      if (attempt == _attempt) {
        if (!_attached) return _fail();
        _detach();
      }
    } on Object {
      if (attempt == _attempt) _fail();
    }
  }

  void _ready() {
    _attached = true;
    _write('attached');
  }

  void _detach({bool report = true}) {
    if (_attempt == null) return;
    _pending?.cancel();
    _attempt?.cancel();
    _attempt = null;
    _session?.close();
    _session = null;
    _attached = false;
    if (report) _write('closed');
  }

  void _stop() {
    if (_result.isCompleted) return;
    _detach();
    _result.complete(0);
  }

  void _fail() {
    if (_result.isCompleted) return;
    _detach(report: false);
    _write('failed');
    _result.complete(1);
  }
}

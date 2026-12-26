import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'handoff_common.dart';

// Optional real display. Only the disposable Linux controller credentials
// travel on private pipes. They are never shell arguments or recorded data.
class SecureDisplay {
  SecureDisplay(
    this.stage,
    this.selkies,
    this.observer,
    this.host,
    this.address,
    this.port,
  );
  final String stage, selkies, observer, host;
  final String? address;
  final int port;
  String get endpoint => 'ws://127.0.0.1:$port/api/websockets';
  HandoffPeer? _windows;
  HandoffPeer? _deck;

  static Future<SecureDisplay> prepare(
    Directory root,
    String selkies,
    String observer,
    String host,
    String? address,
  ) async {
    for (final path in [selkies, observer]) {
      check(
        RegExp(r'^/[a-zA-Z0-9._/-]+$').hasMatch(path) &&
            p.posix.normalize(path) == path,
        'Expected an absolute Linux path',
      );
    }
    const fixtures = 'tool/save_handoff/fixtures';
    for (final name in ['secure_host.py', 'x11_marker.c']) {
      await File(p.join(fixtures, name)).copy(p.join(root.path, name));
    }
    final result = await Process.run(Platform.resolvedExecutable, [
      'compile',
      'exe',
      p.join(fixtures, 'rpc_relay.dart'),
      '-o',
      p.join(root.path, 'rpc.exe'),
    ]);
    check(result.exitCode == 0, 'Failed to prepare WSL loopback relay');
    final local = root.absolute.path.replaceAll(r'\', '/');
    check(
      RegExp(r'^[a-zA-Z]:/').hasMatch(local),
      'Expected a local temporary drive',
    );
    final stage = '/mnt/${local[0].toLowerCase()}${local.substring(2)}';
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    return SecureDisplay(stage, selkies, observer, host, address, port);
  }

  Future<HandoffPeer> launch(int rpcPort) async => HandoffPeer(
    await Process.start('wsl.exe', [
      '-d',
      'Ubuntu',
      '--exec',
      'python3',
      '$stage/secure_host.py',
      '--launch',
      stage,
      selkies,
      '$rpcPort',
      '$port',
    ]),
  );

  Future<void> prewarm() async {
    _windows = HandoffPeer(
      await Process.start(Platform.resolvedExecutable, [
        '--packages=.dart_tool/package_config.json',
        'packages/selkies_dart/tool/check_handoff_controller.dart',
        endpoint,
      ]),
    );
    _deck = HandoffPeer(
      await Process.start('ssh', [
        '-T',
        '-o',
        'BatchMode=yes',
        '-o',
        'StrictHostKeyChecking=yes',
        '-o',
        'ConnectTimeout=20',
        '-o',
        'ExitOnForwardFailure=yes',
        if (address != null) ...[
          '-o',
          'HostKeyAlias=$host',
          '-o',
          'HostName=$address',
        ],
        '-R',
        '127.0.0.1:$port:127.0.0.1:$port',
        host,
        'bash $observer $port',
      ]),
    );
    await _windows!.expect('ready');
    await _deck!.expect('ready');
    stdout.writeln(
      'Windows and Deck controllers ready for the private display.',
    );
  }

  Future<void> attachWindows(Map<String, dynamic> grant) async {
    check(grant['endpoint'] == endpoint, 'Wrong display endpoint');
    _windows!.process.stdin.writeln(grant['token'] as String);
    await _windows!.expect('attached');
  }

  Future<void> confirmWindowsClosed() async {
    await _windows!.expect('closed');
  }

  Future<void> attachDeck(String token) async {
    _deck!.process.stdin.writeln(token);
    await _deck!.expect('observed');
    stdout.writeln(
      'PASS Deck rendered the Windows marker, then visibly changed the second marker.',
    );
  }

  Future<void> close({required bool completed}) async {
    Future<void> stop(HandoffPeer peer) async {
      try {
        if (completed) {
          peer.process.stdin.writeln('stop');
          await peer.finish();
        }
      } finally {
        await peer.close();
      }
    }

    await Future.wait([
      for (final peer in [_windows, _deck].nonNulls) stop(peer),
    ]);
  }
}

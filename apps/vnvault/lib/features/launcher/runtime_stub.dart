import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:vnvault_client/linux_profile.dart';

import 'steam_stub.dart';

export 'steam_stub.dart' show SteamGame;

final gameRuntimeProvider = Provider<GameRuntime>(
  (ref) => throw StateError('No server selected'),
);

typedef LaunchProfile = LinuxProfile;

class GameProcess {
  GameProcess._(this.exitCode, this._stop);
  final Future<int> exitCode;
  final Future<void> Function() _stop;
  Future<void> stop() => _stop();
}

class GameRuntime {
  GameRuntime({this.private = false});

  static bool get supported => false;
  final bool private;

  bool get running => false;
  bool get locked => false;

  Future<List<SteamGame>> discoverSteam({Iterable<Object>? roots}) async =>
      const [];

  Future<void> launchSteam(SteamGame game) async {
    throw UnsupportedError('Steam launching requires desktop');
  }

  void enablePrivate(Object mount) {
    throw UnsupportedError('Private runtime requires desktop');
  }

  Future<void> usePrivateProfile(Object profile) async {
    throw UnsupportedError('Private runtime requires desktop');
  }

  Future<GameProcess> launch({
    required Object directory,
    required String executable,
    required Object prefix,
    LaunchProfile profile = const LaunchProfile(),
  }) async {
    throw UnsupportedError('Local play requires Windows or Linux');
  }

  Future<void> stopAll() async {}
}

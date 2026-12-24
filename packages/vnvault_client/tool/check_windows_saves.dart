// Run from the client package. The synthetic profile uses redirected AppData.
// The opt-in native registry check still uses a disposable HKCU key.
import 'dart:io';

import 'package:path/path.dart' as p;

Future<void> main() async {
  if (!Platform.isWindows || !await File('test/saves_test.dart').exists()) {
    throw StateError('Run from packages/vnvault_client on Windows');
  }
  final temp = await Directory.systemTemp.createTemp('vnvault-test-profile-');
  try {
    final process = await Process.start(
      Platform.resolvedExecutable,
      ['test', '-r', 'expanded', 'test/saves_test.dart'],
      environment: {
        'VNVAULT_TEST_WINDOWS_SAVES': '1',
        'VNVAULT_TEST_WINDOWS_PROFILE': temp.path,
        'USERPROFILE': temp.path,
        'APPDATA': p.join(temp.path, 'Roaming'),
        'LOCALAPPDATA': p.join(temp.path, 'Local'),
        'PUB_CACHE':
            Platform.environment['PUB_CACHE'] ??
            p.join(Platform.environment['LOCALAPPDATA']!, 'Pub', 'Cache'),
      },
      mode: ProcessStartMode.inheritStdio,
    );
    exitCode = await process.exitCode;
  } finally {
    await temp.delete(recursive: true);
  }
}

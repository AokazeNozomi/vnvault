import 'dart:io';

import 'package:vnvault_server/src/builds/reviewed_patch.dart';

/// Operator-only Linux utility. Never call this from the server or an extension.
Future<void> main(List<String> args) async {
  if (!Platform.isLinux || args.length != 5 || args.first != '--reviewed') {
    stderr.writeln(
      'Linux usage: prepare_patch --reviewed /base/game.exe '
      '/patch/setup.exe SHA256 /review/patch-name',
    );
    exitCode = 64;
    return;
  }
  stdout.writeln(
    r'Select C:\VNVault in the installer. Close all installer windows to finish.',
  );
  await prepareReviewedPatch(
    gameExecutable: File(args[1]),
    installer: File(args[2]),
    installerSha256: args[3].toLowerCase(),
    output: Directory(args[4]),
    run: (setup, prefix, game) async {
      final env = <String, String>{
        'HOME': prefix.parent.path,
        'PATH': '/usr/bin:/bin',
        'WINEPREFIX': prefix.path,
        for (final key in [
          'DISPLAY',
          'XAUTHORITY',
          'WAYLAND_DISPLAY',
          'XDG_RUNTIME_DIR',
          'LANG',
          'LC_ALL',
        ])
          if (Platform.environment[key] case final String value) key: value,
      };
      final installer = await Process.start(
        '/usr/bin/wine',
        [setup.path],
        workingDirectory: game.path,
        environment: env,
        includeParentEnvironment: false,
        mode: ProcessStartMode.inheritStdio,
      );
      final status = await installer.exitCode;
      // Some setup programs delegate the final copy to a child process.
      final wait = await Process.run(
        '/usr/bin/wineserver',
        ['-w'],
        environment: env,
        includeParentEnvironment: false,
      );
      return status == 0 ? wait.exitCode : status;
    },
  );
  stdout.writeln('Review the exported overlay and recipe before publishing.');
}

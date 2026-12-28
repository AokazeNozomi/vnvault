import 'dart:io';

import 'package:flutter/services.dart';

const _linksChannel = MethodChannel('dev.vnvault/links');

Future<bool> launchExternalHttpsUrl(Uri uri) async {
  final url = uri.toString();
  try {
    if (Platform.isWindows) {
      final result = await Process.run(
        'rundll32.exe',
        ['url.dll,FileProtocolHandler', url],
        runInShell: false,
      );
      return result.exitCode == 0;
    }
    if (Platform.isLinux) {
      final result = await Process.run('xdg-open', [url], runInShell: false);
      return result.exitCode == 0;
    }
    if (Platform.isIOS) {
      return await _linksChannel.invokeMethod<bool>('open', url) ?? false;
    }
    return false;
  } on Object {
    return false;
  }
}

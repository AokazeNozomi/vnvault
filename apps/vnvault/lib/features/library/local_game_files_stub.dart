import 'package:flutter/painting.dart';

ImageProvider? localFileImage(String? path) => null;

Future<List<String>> findExecutablesInFolder(String folderPath) async =>
    const [];

Future<void> launchLocalGame({
  required String folderPath,
  required String executablePath,
}) async {
  throw UnsupportedError('Local play requires desktop');
}

Future<bool> openLocalFolder(String folderPath) async => false;

bool localFolderExists(String folderPath) => false;

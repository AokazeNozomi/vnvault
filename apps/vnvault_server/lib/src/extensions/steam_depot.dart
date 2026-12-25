import 'dart:async';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

typedef DepotProcessStarter = Future<Process> Function(
  String executable,
  List<String> arguments, {
  required Map<String, String> environment,
  required bool includeParentEnvironment,
});

/// Optional Steam depot helper backed by an operator-supplied
/// `DEPOT_DOWNLOADER_BIN` executable. Credentials are written only to a
/// private temp file / stdin and never placed on process argv.
final class SteamDepotDownloader {
  SteamDepotDownloader({
    required this.executable,
    this.environment,
    DepotProcessStarter? startProcess,
  }) : _startProcess = startProcess ?? _defaultStartProcess;

  final String executable;
  final Map<String, String>? environment;
  final DepotProcessStarter _startProcess;

  static final appIdPattern = RegExp(r'^[1-9]\d{0,9}$');
  static final _safeCred = RegExp(r'^[\x21-\x7e]{1,4096}$');
  static const _allowedEnv = ['PATH', 'LANG', 'HOME', 'TMPDIR'];

  static Future<Process> _defaultStartProcess(
    String executable,
    List<String> arguments, {
    required Map<String, String> environment,
    required bool includeParentEnvironment,
  }) => Process.start(
    executable,
    arguments,
    environment: environment,
    includeParentEnvironment: includeParentEnvironment,
  );

  static SteamDepotDownloader? fromEnvironment([Map<String, String>? env]) {
    final source = env ?? Platform.environment;
    final bin = source['DEPOT_DOWNLOADER_BIN']?.trim() ?? '';
    if (bin.isEmpty) return null;
    return SteamDepotDownloader(executable: bin, environment: source);
  }

  static Map<String, String> scrubbedEnvironment([
    Map<String, String>? source,
  ]) {
    final env = source ?? Platform.environment;
    return {
      for (final key in _allowedEnv)
        if (env[key] case final String value when value.isNotEmpty) key: value,
    };
  }

  static List<String> buildArguments({
    required String appId,
    required String outputDirectory,
  }) {
    if (!appIdPattern.hasMatch(appId)) {
      throw const FormatException('Invalid Steam app ID');
    }
    return ['-app', appId, '-dir', outputDirectory];
  }

  static void validateExecutable(String executable) {
    if (executable.isEmpty || !p.isAbsolute(executable)) {
      throw StateError('DEPOT_DOWNLOADER_BIN must be an absolute path');
    }
    if (FileSystemEntity.typeSync(executable, followLinks: false) !=
        FileSystemEntityType.file) {
      throw StateError('DepotDownloader executable is unavailable');
    }
  }

  Future<File> download({
    required String appId,
    required String username,
    required String token,
    required Directory stage,
    bool Function()? cancelled,
    Duration timeout = const Duration(hours: 4),
  }) async {
    if (!appIdPattern.hasMatch(appId)) {
      throw const FormatException('Invalid Steam app ID');
    }
    if (!_safeCred.hasMatch(username) || !_safeCred.hasMatch(token)) {
      throw const FormatException('Invalid Steam credential');
    }
    validateExecutable(executable);

    void checkCancelled() {
      if (cancelled?.call() == true) throw StateError('Download cancelled');
    }

    checkCancelled();
    final folder = await stage.createTemp('steam-');
    final outDir = await Directory(p.join(folder.path, 'depot')).create();
    final credDir = await Directory.systemTemp.createTemp('vnv-steam-cred-');
    final credFile = File(p.join(credDir.path, 'credentials'));
    final pending = File(p.join(folder.path, 'pending.part'));
    File? finalFile;
    Process? process;

    try {
      await credFile.writeAsString('$username\n$token\n', flush: true);
      if (!Platform.isWindows) {
        final dirMode = await Process.run('chmod', ['700', credDir.path]);
        final fileMode = await Process.run('chmod', ['600', credFile.path]);
        if (dirMode.exitCode != 0 || fileMode.exitCode != 0) {
          throw StateError('Failed to restrict credential file permissions');
        }
      }

      checkCancelled();
      final args = buildArguments(appId: appId, outputDirectory: outDir.path);
      final env = scrubbedEnvironment(environment);
      process = await _startProcess(
        executable,
        args,
        environment: env,
        includeParentEnvironment: false,
      );

      final child = process;
      final outDrain = child.stdout.drain<void>();
      final errDrain = child.stderr.drain<void>();
      unawaited(child.stdin.done.then<void>((_) {}, onError: (Object _) {}));

      try {
        final credStream = credFile.openRead();
        await child.stdin.addStream(credStream);
        await child.stdin.close();
      } on IOException {
        // The helper may exit early before consuming stdin.
      }

      final exitCode = await child.exitCode.timeout(timeout);
      await Future.wait([outDrain, errDrain]);
      checkCancelled();
      if (exitCode != 0) {
        throw StateError('Steam depot download failed');
      }

      final files = await _collectFiles(outDir);
      if (files.isEmpty) {
        throw StateError('Steam depot produced no files');
      }
      if (files.length == 1) {
        await files.single.rename(pending.path);
      } else {
        final encoder = ZipFileEncoder();
        encoder.create(pending.path);
        try {
          for (final file in files) {
            final relative = p
                .relative(file.path, from: outDir.path)
                .split(p.separator)
                .join('/');
            await encoder.addFile(file, relative);
          }
        } finally {
          await encoder.close();
        }
      }

      if (await outDir.exists()) {
        await outDir.delete(recursive: true);
      }

      checkCancelled();
      final digest = await sha256
          .bind(
            pending.openRead().map((chunk) {
              checkCancelled();
              return chunk;
            }),
          )
          .single;
      final computed = digest.toString();
      checkCancelled();
      final target = File(p.join(folder.path, computed));
      finalFile = await pending.rename(target.path);
      return finalFile;
    } catch (_) {
      process?.kill(ProcessSignal.sigkill);
      if (finalFile != null && await finalFile.exists()) {
        await finalFile.delete();
      }
      if (await pending.exists()) await pending.delete();
      if (await outDir.exists()) await outDir.delete(recursive: true);
      if (await folder.exists()) await folder.delete();
      rethrow;
    } finally {
      try {
        if (await credFile.exists()) await credFile.delete();
      } on FileSystemException {
        // Best-effort credential cleanup.
      }
      try {
        if (await credDir.exists()) await credDir.delete();
      } on FileSystemException {
        // Best-effort credential cleanup.
      }
    }
  }

  static Future<List<File>> _collectFiles(Directory root) async {
    final files = <File>[];
    await for (final entity in root.list(recursive: true, followLinks: false)) {
      final type = await FileSystemEntity.type(entity.path, followLinks: false);
      if (type == FileSystemEntityType.link) {
        throw StateError('Unexpected symlink in Steam depot output');
      }
      if (type == FileSystemEntityType.file && entity is File) {
        files.add(entity);
      }
    }
    files.sort(
      (a, b) => p
          .relative(a.path, from: root.path)
          .compareTo(p.relative(b.path, from: root.path)),
    );
    return files;
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

typedef DownloadProgress = void Function(int received, int total);

final _hash = RegExp(r'^[0-9a-f]{64}$');
final _reserved = RegExp(
  r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
  caseSensitive: false,
);
const _saves = {'save', 'saves', 'savedata'};

bool _validName(String name) =>
    name.isNotEmpty &&
    name.length <= 255 &&
    !name.startsWith('.') &&
    !name.endsWith('.') &&
    !name.endsWith(' ') &&
    !RegExp(r'[\x00-\x1f\\/:*?"<>|]').hasMatch(name) &&
    !_reserved.hasMatch(name);

class _Part {
  _Part(this.name, this.size, this.hash);
  final String name, hash;
  final int size;
}

class _Manifest {
  _Manifest(this.id, this.version, this.executable, this.files, this.total);
  final int id, total;
  final String version, executable;
  final List<_Part> files;

  factory _Manifest.parse(String raw) {
    if (raw.length > 32 * 1024 * 1024) {
      throw const FormatException('Manifest too large');
    }
    final data = jsonDecode(raw);
    if (data is! Map<String, dynamic> || data['version'] != 1) {
      throw const FormatException('Invalid manifest');
    }
    final version = data.remove('build'),
        id = data['id'],
        executable = data['executable'],
        rows = data['files'];
    if (version is! String ||
        !_hash.hasMatch(version) ||
        version != sha256.convert(utf8.encode(jsonEncode(data))).toString() ||
        id is! int ||
        id <= 0 ||
        executable is! String ||
        !_validName(executable) ||
        !executable.toLowerCase().endsWith('.exe') ||
        rows is! List<dynamic> ||
        rows.length > 100000) {
      throw const FormatException('Invalid build');
    }
    final files = <_Part>[];
    final paths = <String>{};
    final parents = <String>{};
    var total = 0;
    for (final row in rows) {
      if (row is! Map<String, dynamic>) {
        throw const FormatException('Invalid entry');
      }
      final name = row['path'], size = row['size'], hash = row['sha256'];
      if (name is! String ||
          name.length > 2048 ||
          !name.split('/').every(_validName) ||
          _saves.contains(name.split('/').first.toLowerCase()) ||
          size is! int ||
          size < 0 ||
          size > 1024 * 1024 * 1024 * 1024 - total ||
          hash is! String ||
          !_hash.hasMatch(hash)) {
        throw const FormatException('Unsafe file or invalid size');
      }
      final key = name.toLowerCase();
      if (!paths.add(key) || parents.contains(key)) {
        throw const FormatException('Duplicate path');
      }
      for (var i = key.indexOf('/'); i >= 0; i = key.indexOf('/', i + 1)) {
        final prefix = key.substring(0, i);
        if (paths.contains(prefix)) {
          throw const FormatException('Ambiguous directory');
        }
        parents.add(prefix);
      }
      files.add(_Part(name, size, hash));
      total += size;
    }
    if (!files.any((file) => file.name == executable)) {
      throw const FormatException('Missing executable');
    }
    return _Manifest(id, version, executable, files, total);
  }
}

class _Revision {
  _Revision(this.folder, this.version, this.executable);
  final String folder, version, executable;
  factory _Revision.parse(Object? json) {
    if (json is! Map<String, dynamic>) {
      throw const FormatException('Invalid install record');
    }
    final folder = json['folder'],
        version = json['build'],
        exe = json['executable'];
    if (folder is! String ||
        !RegExp(r'^release-[a-zA-Z0-9_-]+$').hasMatch(folder) ||
        version is! String ||
        !_hash.hasMatch(version) ||
        exe is! String ||
        !_validName(exe) ||
        !exe.toLowerCase().endsWith('.exe')) {
      throw const FormatException('Unsafe install record');
    }
    return _Revision(folder, version, exe);
  }
  Map<String, String> toJson() => {
    'folder': folder,
    'build': version,
    'executable': executable,
  };
}

class InstallCancelled implements Exception {
  const InstallCancelled();
}

/// Use a separate [root] per library server. No network access is required to
/// resolve installed releases or roll back. Do not update a running game.
class GameInstaller {
  GameInstaller({
    required this.root,
    required this.webBase,
    required this.authorization,
  });

  final Directory root;
  final Uri webBase;
  final Future<String?> Function() authorization;
  static final _busy = <String>{};

  static String buildId(String raw) => _Manifest.parse(raw).version;

  Directory _game(int id) {
    if (id <= 0) throw ArgumentError.value(id);
    return Directory(path.join(root.absolute.path, '$id'));
  }

  Future<_Revision?> _read(Directory game, {bool previous = false}) async {
    final file = File(path.join(game.path, 'state.json'));
    if (!await file.exists()) return null;
    await _guard(root, game.path);
    await _guard(game, file.path);
    if (await file.length() > 8192) {
      throw const FormatException('Invalid install record');
    }
    final state = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final value = state[previous ? 'previous' : 'current'];
    if (value == null) return null;
    return _Revision.parse(value);
  }

  Future<String?> currentBuild(int id) async =>
      (await _read(_game(id)))?.version;

  Future<File?> executable(int id) async {
    final game = _game(id);
    final current = await _read(game);
    if (current == null) return null;
    final file = File(path.join(game.path, current.folder, current.executable));
    if (!await file.exists()) return null;
    await _guard(game, file.path);
    return file;
  }

  Future<File> _exclusive(
    int id,
    Future<File> Function(Directory game) body,
  ) async {
    final game = _game(id);
    if (!_busy.add(game.path)) throw StateError('Install already active');
    try {
      await root.create(recursive: true);
      await _guard(root, game.path);
      await game.create();
      final lock = File(path.join(game.path, 'install.lock'));
      await _guard(game, lock.path);
      final handle = await lock.open(mode: FileMode.append);
      try {
        await handle.lock(FileLock.exclusive);
        return await body(game);
      } finally {
        await handle.close();
      }
    } finally {
      _busy.remove(game.path);
    }
  }

  Future<File> _activate(
    Directory game,
    _Revision next,
    _Revision? prior,
  ) async {
    final exe = File(path.join(game.path, next.folder, next.executable));
    await _guard(game, exe.path);
    if (!await exe.exists()) throw StateError('Missing executable');
    final pointer = File(path.join(game.path, 'next.json'));
    await _guard(game, pointer.path);
    if (await pointer.exists()) await pointer.delete();
    await pointer.writeAsString(
      jsonEncode({'current': next, 'previous': prior}),
      flush: true,
    );
    await pointer.rename(path.join(game.path, 'state.json'));
    return exe;
  }

  Future<File> rollback(int id) => _exclusive(id, (game) async {
    final current = await _read(game);
    final old = await _read(game, previous: true);
    if (current == null || old == null) {
      throw StateError('Nothing to roll back');
    }
    final receipt = _receipt(game, old);
    await _guard(game, receipt.path);
    if (await receipt.length() > 32 * 1024 * 1024) {
      throw const FormatException('Invalid rollback manifest');
    }
    final manifest = _Manifest.parse(await receipt.readAsString());
    if (manifest.id != id || !await _intact(game, old, manifest, () {})) {
      throw const FormatException('Previous build failed verification');
    }
    await _carrySaves(game, current, old);
    return _activate(game, old, current);
  });

  File _receipt(Directory game, _Revision revision) =>
      File(path.join(game.path, revision.folder, '.vnvault-manifest.json'));

  Future<bool> _intact(
    Directory game,
    _Revision revision,
    _Manifest manifest,
    void Function() check,
  ) async {
    if (revision.version != manifest.version ||
        revision.executable != manifest.executable) {
      return false;
    }
    for (final part in manifest.files) {
      check();
      final file = File(
        path.joinAll([game.path, revision.folder, ...part.name.split('/')]),
      );
      await _guard(game, file.path);
      if (!await _verified(file, part)) return false;
    }
    return true;
  }

  Future<File> install(
    String raw, {
    DownloadProgress? onProgress,
    bool Function()? cancelled,
  }) async {
    final manifest = _Manifest.parse(raw);
    return _exclusive(manifest.id, (game) async {
      void check() {
        if (cancelled?.call() ?? false) throw const InstallCancelled();
      }

      final prior = await _read(game);
      final isRepair = prior?.version == manifest.version;
      if (prior != null && await _intact(game, prior, manifest, check)) {
        onProgress?.call(manifest.total, manifest.total);
        return File(path.join(game.path, prior.folder, prior.executable));
      }
      final pending = Directory(
        path.join(game.path, 'pending-${manifest.version}'),
      );
      await _guard(game, pending.path);
      await pending.create();
      final stage = await game.createTemp('release-');
      final release = _Revision(
        path.basename(stage.path),
        manifest.version,
        manifest.executable,
      );
      final client = HttpClient()
        ..autoUncompress = false
        ..connectionTimeout = const Duration(seconds: 15);
      var done = 0;

      try {
        onProgress?.call(0, manifest.total);
        for (var i = 0; i < manifest.files.length; i++) {
          check();
          final part = manifest.files[i];
          final segments = part.name.split('/');
          final dest = File(path.joinAll([stage.path, ...segments]));
          await dest.parent.create(recursive: true);
          final cache = File(path.join(pending.path, '$i'));
          await _guard(pending, cache.path);
          if (prior != null) {
            final local = File(
              path.joinAll([game.path, prior.folder, ...segments]),
            );
            await _guard(game, local.path);
            if (await _verified(local, part)) {
              await local.copy(dest.path);
            }
          }
          if (!await dest.exists()) {
            if (!await _verified(cache, part)) {
              await _fetch(
                client,
                manifest.version,
                i,
                part,
                cache,
                check,
                (n) => onProgress?.call(done + n, manifest.total),
              );
            }
            await cache.copy(dest.path);
          }
          if (!await _verified(dest, part)) {
            throw const FormatException('Staged file failed verification');
          }
          done += part.size;
          onProgress?.call(done, manifest.total);
        }
        check();
        await _receipt(game, release).writeAsString(raw, flush: true);
        if (prior != null) await _carrySaves(game, prior, release);
        check();
        final exe = await _activate(
          game,
          release,
          isRepair ? await _read(game, previous: true) : prior,
        );
        try {
          await pending.delete(recursive: true);
        } on FileSystemException {
          // The new version is already active. A later repair can reuse partial data.
        }
        return exe;
      } catch (_) {
        await stage.delete(recursive: true);
        rethrow;
      } finally {
        client.close(force: true);
      }
    });
  }

  Future<void> _fetch(
    HttpClient client,
    String version,
    int index,
    _Part part,
    File cache,
    void Function() check,
    void Function(int) progress,
  ) async {
    if (webBase.host.isEmpty ||
        webBase.hasFragment ||
        webBase.hasQuery ||
        webBase.userInfo.isNotEmpty ||
        !(webBase.scheme == 'https' ||
            webBase.scheme == 'http' &&
                const {
                  '127.0.0.1',
                  '::1',
                  'localhost',
                }.contains(webBase.host))) {
      throw const FormatException('A secure web origin is required');
    }
    final url = webBase.replace(
      pathSegments: [
        ...webBase.pathSegments.where((s) => s.isNotEmpty),
        'api',
        'v1',
        'files',
        version,
        '$index',
      ],
    );
    if (part.size == 0) {
      if (await cache.exists()) await cache.delete();
      await cache.create(exclusive: true);
      return;
    }
    var retries = 0;
    while (true) {
      check();
      var start = await cache.exists() ? await cache.length() : 0;
      if (start >= part.size) {
        await cache.delete();
        start = 0;
      }
      final credential = await authorization();
      if (credential == null || credential.isEmpty) {
        throw StateError('Credentials required');
      }
      final request = await client.getUrl(url);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.authorizationHeader, credential);
      request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      request.headers.set(HttpHeaders.ifMatchHeader, '"${part.hash}"');
      if (start > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-');
      }
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode == 429 && retries++ < 2) {
        final seconds = int.tryParse(
          response.headers.value(HttpHeaders.retryAfterHeader) ?? '',
        );
        if (seconds == null || seconds < 0 || seconds > 60) {
          throw const HttpException('Download throttled');
        }
        await response.timeout(const Duration(seconds: 30)).drain<void>();
        for (var i = 0; i < seconds; i++) {
          check();
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        continue;
      }
      if (response.statusCode == 200) {
        start = 0;
      } else if (response.statusCode != 206 ||
          response.headers.value(HttpHeaders.contentRangeHeader) !=
              'bytes $start-${part.size - 1}/${part.size}') {
        throw HttpException('Download refused (${response.statusCode})');
      }
      if (response.contentLength >= 0 &&
          response.contentLength != part.size - start) {
        throw const HttpException('Incorrect response size');
      }
      var received = start;
      final sink = cache.openWrite(
        mode: start == 0 ? FileMode.write : FileMode.append,
      );
      try {
        await sink.addStream(
          response.timeout(const Duration(seconds: 30)).map((chunk) {
            check();
            if (chunk.length > part.size - received) {
              throw const HttpException('Exceeded file size');
            }
            received += chunk.length;
            progress(received);
            return chunk;
          }),
        );
      } finally {
        await sink.close();
      }
      if (received != part.size) throw const HttpException('Incomplete file');
      if (await _verified(cache, part)) return;
      await cache.delete();
      if (start == 0) break;
    }
    throw const FormatException('Download failed verification');
  }
}

Future<bool> _verified(File file, _Part part) async {
  if (!await file.exists() || await file.length() != part.size) return false;
  return (await sha256.bind(file.openRead()).single).toString() == part.hash;
}

/// Existing ancestors must be real directories under the configured root.
/// The operator selects the root, network messages only name its descendants.
Future<void> _guard(Directory root, String target) async {
  if (!path.isWithin(root.absolute.path, target)) {
    throw const FormatException('Unsafe install path');
  }
  var cursor = root.absolute.path;
  for (final segment in path.split(path.relative(target, from: cursor))) {
    cursor = path.join(cursor, segment);
    final kind = await FileSystemEntity.type(cursor, followLinks: false);
    if (kind == FileSystemEntityType.notFound) break;
    if (kind == FileSystemEntityType.link ||
        cursor != target && kind != FileSystemEntityType.directory) {
      throw const FormatException('Unsafe install path');
    }
  }
}

Future<void> _carrySaves(
  Directory game,
  _Revision source,
  _Revision destination,
) async {
  final previous = Directory(path.join(game.path, source.folder));
  await _guard(game, previous.path);
  if (!await previous.exists()) return;
  await for (final item in previous.list(followLinks: false)) {
    if (item is! Directory ||
        !_saves.contains(path.basename(item.path).toLowerCase())) {
      continue;
    }
    await for (final file in item.list(recursive: true, followLinks: false)) {
      if (file is! File) continue;
      final target = File(
        path.join(
          game.path,
          destination.folder,
          path.relative(file.path, from: previous.path),
        ),
      );
      await _guard(game, target.path);
      await target.parent.create(recursive: true);
      await file.copy(target.path);
    }
  }
}

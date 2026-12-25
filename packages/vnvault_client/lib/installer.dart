import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;

import 'save_recovery.dart';
import 'src/save_paths.dart';
import 'src/storage_paths.dart';

export 'save_recovery.dart' show SaveRecoveryRequired;

typedef DownloadProgress = void Function(int received, int total);

/// Existing game-relative files selected by a trusted local save profile.
/// Return forward-slash paths only. Packaged assets are never migrated.
typedef ExtraSaveFiles = Future<List<String>> Function(
  Directory release,
  String executable,
);

final _hash = RegExp(r'^[0-9a-f]{64}$');
final _reserved = RegExp(
  r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
  caseSensitive: false,
);
const _saves = {'save', 'saves', 'savedata'};

bool _savePath(String relative) {
  final lower = relative.toLowerCase();
  return lower.endsWith('.sav') || lower.split('/').any(_saves.contains);
}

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
  _Manifest(
    this.id,
    this.version,
    this.patch,
    this.executable,
    this.files,
    this.total,
  );
  final int id, total;
  final String version, patch, executable;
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
        patch = data['patch'],
        executable = data['executable'],
        rows = data['files'];
    if (version is! String ||
        !_hash.hasMatch(version) ||
        version != sha256.convert(utf8.encode(jsonEncode(data))).toString() ||
        id is! int ||
        id <= 0 ||
        patch is! String ||
        patch.isNotEmpty && !_validName(patch) ||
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
          _savePath(name) ||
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
    return _Manifest(id, version, patch, executable, files, total);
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

class _Rollback {
  final files = SaveFileChanges();
  Directory? backup;
}

/// Use a separate [root] per library server. No network access is required to
/// resolve installed releases or roll back. Do not update a running game.
class GameInstaller {
  /// Supply [trustedMount] only for an existing, verified volume. Its target
  /// is pinned for this installer and the profile under it must already exist.
  GameInstaller({
    required Directory root,
    Directory? trustedMount,
    Future<void> Function()? verifyStorage,
    Future<void> Function()? verifyCleanup,
    required this.webBase,
    required this.authorization,
  }) : root = root.absolute,
       _paths = StoragePaths(
         trustedMount,
         verifyStorage: verifyStorage,
         verifyCleanup: verifyCleanup,
       );

  final Directory root;
  final StoragePaths _paths;
  final Uri webBase;
  final Future<String?> Function() authorization;
  static final _busy = <String>{};

  static String buildId(String raw) => _Manifest.parse(raw).version;

  Directory _game(int id) {
    if (id <= 0) throw ArgumentError.value(id);
    return Directory(path.join(root.path, '$id'));
  }

  Future<_Revision?> _read(Directory game, {bool previous = false}) async {
    await _paths.verify();
    final file = File(path.join(game.path, 'state.json'));
    await _guard(game, file.path);
    if (!await file.exists()) return null;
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

  /// Shipped files reserved by the active build. Save locations are relative
  /// to the executable, which is always at the release root.
  Future<Set<String>> packagedFiles(int id) async {
    final game = _game(id);
    final current = await _read(game);
    if (current == null) throw StateError('Install missing');
    final receipt = await _readReceipt(game, current, id);
    return {for (final file in receipt.files) file.name};
  }

  Future<File?> executable(int id) async {
    final game = _game(id);
    final current = await _read(game);
    if (current == null) return null;
    final file = File(path.join(game.path, current.folder, current.executable));
    await _guard(game, file.path);
    if (!await file.exists()) return null;
    return file;
  }

  Future<File> _exclusive(
    int id,
    Future<File> Function(Directory game) body,
  ) async {
    final game = _game(id);
    if (!_busy.add(game.path)) throw StateError('Install already active');
    try {
      await _paths.verify();
      await _guard(root, game.path, createParents: true);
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
    await _paths.verify();
    await _guard(game, exe.path);
    if (!await exe.exists()) throw StateError('Missing executable');
    final pointer = File(path.join(game.path, 'next.json'));
    await _guard(game, pointer.path);
    if (await pointer.exists()) await pointer.delete();
    try {
      await pointer.writeAsString(
        jsonEncode({'current': next, 'previous': prior}),
        flush: true,
      );
      await _paths.verify();
      await _guard(game, path.join(game.path, 'state.json'));
      await pointer.rename(path.join(game.path, 'state.json'));
    } catch (_) {
      await _paths.verifyForCleanup();
      await _guard(game, pointer.path);
      if (await pointer.exists()) await pointer.delete();
      rethrow;
    }
    return exe;
  }

  Future<File> rollback(int id, {ExtraSaveFiles? extraSaveFiles}) =>
      _exclusive(id, (game) async {
        final current = await _read(game);
        final old = await _read(game, previous: true);
        if (current == null || old == null) {
          throw StateError('Nothing to roll back');
        }
        final manifest = await _readReceipt(game, old, id);
        if (!await _intact(game, old, manifest, () {})) {
          throw const FormatException('Previous build failed verification');
        }
        final rollback = _Rollback();
        try {
          await _carrySaves(
            game,
            current,
            old,
            manifest,
            extraSaveFiles,
            rollback: rollback,
          );
          return await _activate(game, old, current);
        } catch (_) {
          if (!await rollback.files.undo(_paths)) {
            throw const SaveRecoveryRequired();
          }
          if (rollback.backup case final Directory backup) {
            await _guard(game, backup.path);
            if (await backup
                .list(recursive: true, followLinks: false)
                .any((entry) => entry is! Directory)) {
              throw const SaveRecoveryRequired();
            }
            await backup.delete(recursive: true);
          }
          rethrow;
        }
      });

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
      if (!await _guard(game, file.path, reuse: true) ||
          !await _verified(file, part, check)) {
        return false;
      }
    }
    return true;
  }

  /// Bind remote responses to the queued job before touching any game files.
  Future<File> install(
    String raw, {
    int? expectedId,
    String? expectedPatch,
    ExtraSaveFiles? extraSaveFiles,
    DownloadProgress? onProgress,
    bool Function()? cancelled,
  }) async {
    final manifest = _Manifest.parse(raw);
    if (expectedId != null && expectedId != manifest.id ||
        expectedPatch != null && expectedPatch != manifest.patch) {
      throw const FormatException('Unexpected game or patch');
    }
    return _exclusive(manifest.id, (game) async {
      var aborted = false;
      void check() {
        if (aborted || (cancelled?.call() ?? false)) {
          throw const InstallCancelled();
        }
      }

      check();
      final prior = await _read(game);
      final isRepair = prior?.version == manifest.version;
      if (prior != null &&
          isRepair &&
          await _intact(game, prior, manifest, check) &&
          await _receiptMatches(game, prior, raw)) {
        check();
        onProgress?.call(manifest.total, manifest.total);
        return File(path.join(game.path, prior.folder, prior.executable));
      }
      final pending = Directory(
        path.join(game.path, 'pending-${manifest.version}'),
      );
      await _guard(game, pending.path);
      await pending.create();
      await _guard(game, pending.path);
      final stage = await game.createTemp('release-');
      final release = _Revision(
        path.basename(stage.path),
        manifest.version,
        manifest.executable,
      );
      final client = HttpClient()
        ..autoUncompress = false
        ..connectionTimeout = const Duration(seconds: 15);
      // A stalled socket produces no chunks to run the cancellation check.
      // Closing this job's client interrupts both header and body waits.
      final poll = cancelled == null
          ? null
          : Timer.periodic(const Duration(milliseconds: 250), (timer) {
              if (cancelled()) {
                aborted = true;
                timer.cancel();
                client.close(force: true);
              }
            });
      var done = 0;

      final File exe;
      try {
        onProgress?.call(0, manifest.total);
        for (var i = 0; i < manifest.files.length; i++) {
          check();
          final part = manifest.files[i];
          final segments = part.name.split('/');
          final dest = File(path.joinAll([stage.path, ...segments]));
          await _guard(stage, dest.path, createParents: true);
          final cache = File(path.join(pending.path, '$i'));
          await _guard(pending, cache.path);
          if (prior != null) {
            final local = File(
              path.joinAll([game.path, prior.folder, ...segments]),
            );
            if (await _guard(game, local.path, reuse: true) &&
                await _verified(local, part, check)) {
              await _copy(local, dest, check);
            }
          }
          if (!await dest.exists()) {
            if (!await _verified(cache, part, check)) {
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
            await _copy(cache, dest, check);
          }
          if (!await _verified(dest, part, check)) {
            throw const FormatException('Staged file failed verification');
          }
          done += part.size;
          onProgress?.call(done, manifest.total);
        }
        check();
        await _paths.verify();
        final receipt = _receipt(game, release);
        await _guard(stage, receipt.path);
        await receipt.writeAsString(raw, flush: true);
        if (prior != null) {
          await _carrySaves(
            game,
            prior,
            release,
            manifest,
            extraSaveFiles,
            check: check,
          );
        }
        check();
        await _guard(game, pending.path);
        exe = await _activate(
          game,
          release,
          isRepair ? await _read(game, previous: true) : prior,
        );
      } catch (_) {
        await _paths.verifyForCleanup();
        await _guard(game, stage.path);
        await stage.delete(recursive: true);
        check();
        rethrow;
      } finally {
        poll?.cancel();
        client.close(force: true);
      }
      // Cleanup can fail after activation. Never remove the live release.
      await _paths.verifyForCleanup();
      await _guard(game, pending.path);
      try {
        await pending.delete(recursive: true);
      } on FileSystemException {
        // A later repair can reuse partial data.
      }
      return exe;
    });
  }

  Future<bool> _receiptMatches(
    Directory game,
    _Revision prior,
    String raw,
  ) async {
    final file = _receipt(game, prior);
    await _guard(game, file.path);
    if (!await file.exists() || await file.length() > 32 * 1024 * 1024) {
      return false;
    }
    try {
      return await file.readAsString() == raw;
    } on FormatException {
      return false;
    }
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
      await _guard(cache.parent, cache.path);
      var start = await cache.exists() ? await cache.length() : 0;
      if (start >= part.size) {
        await cache.delete();
        start = 0;
      }
      final credential = await authorization();
      if (credential == null || credential.isEmpty) {
        throw StateError('Credentials required');
      }
      await _guard(cache.parent, cache.path);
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
      await _paths.verify();
      await _guard(cache.parent, cache.path);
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
      await _guard(cache.parent, cache.path);
      if (await _verified(cache, part, check)) return;
      await cache.delete();
      if (start == 0) break;
    }
    throw const FormatException('Download failed verification');
  }
}

Stream<List<int>> _readChecked(File file, void Function() check) =>
    file.openRead().map((chunk) {
      check();
      return chunk;
    });

Future<bool> _verified(File file, _Part part, void Function() check) async {
  if (!await file.exists() || await file.length() != part.size) return false;
  return (await sha256.bind(_readChecked(file, check)).single).toString() ==
      part.hash;
}

extension _InstallPaths on GameInstaller {
  Future<void> _copy(File file, File target, void Function() check) async {
    await _guard(file.parent, file.path);
    await _guard(target.parent, target.path);
    final output = target.openWrite();
    try {
      await output.addStream(_readChecked(file, check));
    } finally {
      await output.close();
    }
  }

  Future<bool> _guard(
    Directory base,
    String target, {
    bool reuse = false,
    bool createParents = false,
  }) async {
    if (!_paths.contains(root.path) ||
        !path.isWithin(root.path, target) ||
        !path.isWithin(base.path, target)) {
      throw const FormatException('Unsafe install path');
    }
    return _paths.check(
      target,
      reuseBelow: reuse ? base.path : null,
      createParents: createParents,
    );
  }

  File _receipt(Directory game, _Revision revision) =>
      File(path.join(game.path, revision.folder, '.vnvault-manifest.json'));

  Future<_Manifest> _readReceipt(
    Directory game,
    _Revision revision,
    int id,
  ) async {
    final receipt = _receipt(game, revision);
    await _guard(game, receipt.path);
    if (await receipt.length() > 32 * 1024 * 1024) {
      throw const FormatException('Invalid install receipt');
    }
    final manifest = _Manifest.parse(await receipt.readAsString());
    if (manifest.id != id ||
        revision.version != manifest.version ||
        revision.executable != manifest.executable) {
      throw const FormatException('Receipt does not match installation');
    }
    return manifest;
  }

  String _saveKey(String name) =>
      Platform.isWindows ? name.toLowerCase() : name;

  Future<Map<String, File>> _embeddedSaves(
    Directory release,
    void Function() check,
    Set<String> extra,
  ) async {
    await _guard(release.parent, release.path);
    final files = <String, File>{};
    await for (final item in release.list(
      recursive: true,
      followLinks: false,
    )) {
      check();
      if (item is Directory) continue;
      if (item is File && isSaveStagingFile(path.basename(item.path))) continue;
      final name = path.relative(item.path, from: release.path);
      final relative = path.split(name).join('/');
      if (!extra.remove(_saveKey(relative)) && !_savePath(relative)) continue;
      if (item is! File || isUnsafeSaveExtension(relative)) {
        throw const FormatException('Unsafe save path');
      }
      files[name] = item;
    }
    if (extra.isNotEmpty) {
      throw const FormatException('Selected save file unavailable');
    }
    return files;
  }

  Future<Set<String>> _selectedSaves(
    Directory game,
    _Revision revision,
    ExtraSaveFiles? select,
    _Manifest target,
  ) async {
    if (select == null) return {};
    final paths = await select(
      Directory(path.join(game.path, revision.folder)),
      revision.executable,
    );
    if (paths.isEmpty) return {};
    final own = revision.version == target.version
        ? target
        : await _readReceipt(game, revision, target.id);
    final assets = own.files.map((f) => f.name.toLowerCase()).toSet();
    final selected = <String>{};
    for (final name in paths) {
      if (name.length > 2048 || !name.split('/').every(_validName)) {
        throw const FormatException('Invalid save selection');
      }
      if (!assets.contains(name.toLowerCase())) selected.add(_saveKey(name));
    }
    if (!identical(own, target) && selected.isNotEmpty) {
      final names = selected.map((s) => s.toLowerCase()).toSet();
      if (target.files.any((f) => names.contains(f.name.toLowerCase()))) {
        throw const FormatException('Selected save conflicts with a game file');
      }
    }
    return selected;
  }

  Future<void> _carrySaves(
    Directory game,
    _Revision source,
    _Revision destination,
    _Manifest manifest,
    ExtraSaveFiles? extraSaveFiles, {
    _Rollback? rollback,
    void Function()? check,
  }) async {
    final previous = Directory(path.join(game.path, source.folder));
    await _guard(game, previous.path);
    if (!await previous.exists()) return;
    final release = Directory(path.join(game.path, destination.folder));
    final verify = check ?? () {};
    final saves = await _embeddedSaves(
      previous,
      verify,
      await _selectedSaves(game, source, extraSaveFiles, manifest),
    );
    await _paths.verify();
    // Updates already target a fresh release. On rollback, stage the entire
    // snapshot before touching the inactive release's previous save slots.
    final stage = rollback != null
        ? await game.createTemp('restore-')
        : release;
    final digests = <String, Digest>{};
    try {
      for (final save in saves.entries) {
        verify();
        final target = File(path.join(stage.path, save.key));
        await _guard(game, target.path, createParents: true);
        await _copy(save.value, target, verify);
        if (rollback != null) {
          await _guard(game, target.path);
          digests[save.key] = await sha256.bind(target.openRead()).single;
        }
      }
      if (rollback == null) return;
      await _paths.verify();
      final stale = await _embeddedSaves(
        release,
        verify,
        await _selectedSaves(game, destination, extraSaveFiles, manifest),
      );
      await _paths.verify();
      if (stale.isNotEmpty) {
        // Preserve any overwritten or deleted slot outside the playable tree.
        final backup = await game.createTemp('prior-saves-');
        rollback.backup = backup;
        for (final file in stale.entries) {
          final target = File(path.join(backup.path, file.key));
          await _guard(backup, target.path, createParents: true);
          await _guard(release, file.value.path);
          rollback.files.previous[file.value.path] = await file.value.rename(
            target.path,
          );
        }
      }
      await _paths.verify();
      for (final name in saves.keys) {
        final target = File(path.join(release.path, name));
        await _guard(game, target.path, createParents: true);
        final staged = File(path.join(stage.path, name));
        await _guard(stage, staged.path);
        if (await FileSystemEntity.type(target.path, followLinks: false) !=
            FileSystemEntityType.notFound) {
          throw const SaveRecoveryRequired();
        }
        rollback.files.installed[await staged.rename(target.path)] =
            digests[name]!;
      }
    } finally {
      if (rollback != null) {
        await _paths.verifyForCleanup();
        await _guard(game, stage.path);
        await stage.delete(recursive: true);
      }
    }
  }
}

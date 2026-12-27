import 'dart:io';

import 'package:path/path.dart' as p;

/// Only the previously verified mount may be a redirect. Lazily resolve and
/// pin its target on first async check, then inspect each child without
/// following links. Directories addressed by Windows short names are allowed.
final class StoragePaths {
  StoragePaths(
    Directory? trustedMount, {
    this.verifyStorage,
    this.verifyCleanup,
  }) : _mount = trustedMount?.absolute;

  final Directory? _mount;
  String? _destination;
  final Future<void> Function()? verifyStorage;
  final Future<void> Function()? verifyCleanup;

  /// Check the owner's live mount identity at operation and commit boundaries.
  /// A FUSE mount and its empty backing directory have the same real path.
  Future<void> verify() async => verifyStorage?.call();

  /// May also accept the same session while it drains after a lock. Only
  /// use for reversing or discarding already-started filesystem work.
  Future<void> verifyForCleanup() async =>
      (verifyCleanup ?? verifyStorage)?.call();

  bool get mounted => _mount != null;

  bool contains(String target) =>
      _mount == null || p.isWithin(_mount.path, target);

  /// [reuseBelow] allows a file-to-directory build change to decline reuse.
  /// A write never enables this exception. Create missing parents one at a
  /// time so the operation cannot recreate a missing mount point.
  Future<bool> check(
    String target, {
    String? reuseBelow,
    bool createParents = false,
  }) async {
    if (!p.isAbsolute(target) ||
        !contains(target) ||
        p.split(target).contains('..') ||
        target.contains('\x00')) {
      throw const FormatException('Unsafe storage path');
    }
    final mount = _mount;
    var cursor = p.rootPrefix(target);
    if (mount != null) {
      if (!await mount.exists()) {
        throw const FormatException('Storage mount changed');
      }
      final resolved = await mount.resolveSymbolicLinks();
      final pinned = _destination ??= resolved;
      if (!p.equals(resolved, pinned)) {
        throw const FormatException('Storage mount changed');
      }
      cursor = mount.path;
    }
    var profile = mounted;
    for (final segment in p.split(p.relative(target, from: cursor))) {
      cursor = p.join(cursor, segment);
      final leaf = p.equals(cursor, target);
      var kind = await FileSystemEntity.type(cursor, followLinks: false);
      if (profile) {
        // Only the authenticated connection may initialize this directory.
        if (kind != FileSystemEntityType.directory) {
          throw const FormatException('Storage profile unavailable');
        }
        profile = false;
      }
      if (kind == FileSystemEntityType.notFound) {
        if (!createParents || leaf) break;
        await Directory(cursor).create();
        kind = await FileSystemEntity.type(cursor, followLinks: false);
      }
      // Apple's fixed system aliases precede the application directory.
      if ((Platform.isMacOS || Platform.isIOS) &&
          !leaf &&
          (cursor == '/var' || cursor == '/tmp') &&
          await Directory(cursor).resolveSymbolicLinks() == '/private$cursor') {
        continue;
      }
      if (reuseBelow != null &&
          !leaf &&
          p.isWithin(reuseBelow, cursor) &&
          kind == FileSystemEntityType.file) {
        return false;
      }
      if (kind == FileSystemEntityType.link ||
          !leaf && kind != FileSystemEntityType.directory) {
        throw const FormatException('Unsafe storage path');
      }
    }
    return true;
  }

  /// Atomically replaces [target] with [content] via guarded [tempFile].
  ///
  /// Verifies live storage ownership and path safety before writing, before
  /// renaming [tempFile] over [target], and during failure cleanup. When
  /// [exclusive] is true, [tempFile] must not already exist; otherwise any
  /// existing file at [tempFile] is deleted before writing.
  Future<void> writeStringAtomic(
    String target,
    String content, {
    required File tempFile,
    bool exclusive = true,
    Future<void> Function(String path)? checkPath,
    Future<void> Function()? verifyTarget,
  }) async {
    Future<void> guard(String candidate) =>
        checkPath != null ? checkPath(candidate) : check(candidate);
    Future<void> verifyLive() =>
        verifyTarget != null ? verifyTarget() : verify();

    await guard(tempFile.path);
    if (exclusive) {
      await tempFile.create(exclusive: true);
    } else if (await tempFile.exists()) {
      await tempFile.delete();
    }
    try {
      await tempFile.writeAsString(content, flush: true);
      await guard(tempFile.path);
      await verifyLive();
      await guard(target);
      await tempFile.rename(target);
    } catch (_) {
      await verifyForCleanup();
      await guard(tempFile.path);
      if (await tempFile.exists()) await tempFile.delete();
      rethrow;
    }
  }
}

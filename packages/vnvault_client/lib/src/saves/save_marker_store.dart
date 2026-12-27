import 'dart:convert';
import 'dart:io';

import '../../validation.dart';
import '../save_paths.dart';
import '../save_recovery.dart';
import '../storage_paths.dart';
import 'save_archive.dart';

typedef SaveMarkerVersion = ({String id, String digest});

/// Persists the last synchronized save revision marker with recovery checks
/// and atomic sibling replacement.
final class SaveMarkerStore {
  const SaveMarkerStore(this.file, this.paths);

  final File file;
  final StoragePaths paths;

  String get path => file.path;

  Future<void> verify({bool create = false}) async {
    await paths.verify();
    await paths.check(file.path, createParents: create);
    if (await FileSystemEntity.type(
          '${file.path}.restore',
          followLinks: false,
        ) !=
        FileSystemEntityType.notFound) {
      throw const SaveRecoveryRequired();
    }
  }

  Future<SaveMarkerVersion?> read() async {
    await verify();
    if (!await file.exists()) return null;
    if (await file.length() > 512) {
      throw const FormatException('Invalid local save marker');
    }
    final marker =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final version = (
      id: marker['id'] as String,
      digest: marker['digest'] as String,
    );
    if (!isSha256Hex(version.id) || !isSha256Hex(version.digest)) {
      throw const FormatException('Invalid local save marker');
    }
    return version;
  }

  Future<SaveSnapshot> write(SaveSnapshot snapshot) async {
    if (snapshot.conflict || !snapshot.current) {
      throw SaveConflict(preserved: snapshot);
    }
    await verify(create: true);
    await paths.writeStringAtomic(
      file.path,
      jsonEncode({'id': snapshot.id, 'digest': snapshot.digest}),
      tempFile: File('${file.path}.${saveNonce()}.part'),
      exclusive: true,
      verifyTarget: verify,
    );
    return snapshot;
  }
}

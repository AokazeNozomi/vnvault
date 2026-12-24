import 'dart:io';

import 'package:serverpod/serverpod.dart';

import '../generated/protocol.dart';
import 'catalog.dart';

/// Resolve titles by database ID. Callers never supply a library path.
class BuildEndpoint extends Endpoint {
  @override
  bool get requireLogin => true;

  @override
  Set<Scope> get requiredScopes => {const Scope('library.download')};

  Future<String> manifest(Session session, int id, String patch) async {
    final entry = await LibraryEntry.db.findById(session, id);
    if (entry == null) throw StateError('Unavailable build');
    return (await BuildCatalog.forRoot(
      Directory(Platform.environment['LIBRARY_ROOT']!),
    ).prepare(entry, patch)).json;
  }

  Future<List<String>> patches(Session session, int id) async {
    final entry = await LibraryEntry.db.findById(session, id);
    if (entry == null) return [];
    return BuildCatalog.forRoot(
      Directory(Platform.environment['LIBRARY_ROOT']!),
    ).patches(entry);
  }
}

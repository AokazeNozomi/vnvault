import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'local_workspace_database_io.dart'
    if (dart.library.js_interop) 'local_workspace_database_web.dart';

export 'local_workspace_database_io.dart'
    if (dart.library.js_interop) 'local_workspace_database_web.dart';

/// Keep-alive provider for the non-vault local workspace database.
final localWorkspaceDatabaseProvider = Provider<LocalWorkspaceDatabase>(
  (ref) => throw StateError('Local workspace database not initialized'),
);

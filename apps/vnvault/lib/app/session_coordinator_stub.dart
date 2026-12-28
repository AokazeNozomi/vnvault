import 'package:flutter/foundation.dart';

import '../features/connections/connection_controller_stub.dart';
import '../features/launcher/runtime_stub.dart';
import '../features/library/library_repository_stub.dart';
import '../features/work/work_repository_stub.dart';

final class LibrarySession {
  const LibrarySession({
    required this.connection,
    required this.runtime,
    required this.database,
    required this.jobs,
  });

  final LibraryConnection connection;
  final GameRuntime runtime;
  final LibraryDatabase database;
  final WorkDatabase jobs;
}

class SessionCoordinator extends ChangeNotifier {}

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'work_repository_stub.dart';

typedef Transfers = ({
  List<Download> queue,
  int? active,
  double? progress,
  int? downloadedBytes,
  int? totalBytes,
});

typedef ExtraSaveFilesForEntry = Future<List<String>> Function(
  int id,
  Object release,
  String executable,
);

final extraSaveFilesProvider = Provider<ExtraSaveFilesForEntry>(
  (ref) => (id, release, executable) async => const [],
);

final transfersControllerProvider =
    NotifierProvider<TransfersController, Transfers>(TransfersController.new);

class TransfersController extends Notifier<Transfers> {
  @override
  Transfers build() => (
    queue: const [],
    active: null,
    progress: null,
    downloadedBytes: null,
    totalBytes: null,
  );

  Future<void> enqueue({
    required int entry,
    required String title,
    String patch = '',
  }) async {}

  Future<void> cancel(int id) async {}
  Future<void> reconcile() async {}
}

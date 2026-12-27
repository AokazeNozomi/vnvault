/// Shared administrative operation identifiers, navigation sections, and outcomes.
library;

import 'json.dart';

class AdminError implements Exception {
  const AdminError(this.status);
  final int status;
}

enum Section {
  overview,
  library,
  extensions,
  stores,
  sessions,
  jobs,
  storage,
  keys,
}

enum Operation {
  overview,
  installApproved,
  credentialApproved,
  configureApproved,
  startStoreOAuth,
  previewCover,
  saveCover,
  removeCover,
  rescan,
  match,
  override,
  import,
  patches,
  compose,
  detach,
  stop,
  download,
  queueDownloads,
  cancelDownload,
  retryDownload,
  inbox,
  verifyStaged,
  removeStaged,
  promoteStaged,
}

class ActionResult {
  const ActionResult({
    this.ok = false,
    this.saved = false,
    this.count,
    this.message,
    this.patches = const [],
  });

  factory ActionResult.fromJson(Json json) => ActionResult(
    ok: json['ok'] == true,
    saved: json['saved'] == true,
    count: json['count'] is int ? json['count'] as int : null,
    message: json['message'] is String ? json['message'] as String : null,
    patches: json.stringifiedList('patches'),
  );

  final bool ok;
  final bool saved;
  final int? count;
  final String? message;
  final List<String> patches;
}

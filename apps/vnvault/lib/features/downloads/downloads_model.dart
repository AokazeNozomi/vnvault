/// Models for server store downloads, staged inbox items, hosts, sessions,
/// storage stats, and combined badge counts.
library;

import '../../core/json.dart';
import '../../i18n/strings.g.dart';

class StorageInfo {
  const StorageInfo({this.bytes, this.freeBytes});

  factory StorageInfo.fromJson(Json json) => StorageInfo(
    bytes: json['bytes'] is num ? json['bytes'] as num : null,
    freeBytes: json['freeBytes'] is num ? json['freeBytes'] as num : null,
  );

  final num? bytes;
  final num? freeBytes;
}

class StreamingHost {
  const StreamingHost({
    required this.id,
    required this.name,
    required this.status,
  });

  factory StreamingHost.fromJson(Json json) => StreamingHost(
    id: json.field('id'),
    name: json.field('name', json.field('id')),
    status: json.field('status'),
  );

  final String id;
  final String name;
  final String status;
}

class ActiveSession {
  const ActiveSession({
    required this.id,
    required this.title,
    required this.state,
    required this.generation,
  });

  factory ActiveSession.fromJson(Json json) => ActiveSession(
    id: json.field('id'),
    title: json.field('title', json.field('id')),
    state: json.field('state'),
    generation: json['generation'],
  );

  final String id;
  final String title;
  final String state;
  final Object? generation;
}

class AdminJob {
  const AdminJob({
    required this.id,
    required this.label,
    required this.state,
    required this.submittedAt,
    required this.finishedAt,
    this.bytes,
    this.sha256,
    this.reason,
    this.canCancel = false,
    this.canRetry = false,
  });

  factory AdminJob.fromJson(Json json) => AdminJob(
    id: json.field('id'),
    label: json.field('label', json.field('id')),
    state: json.field('state'),
    submittedAt: json.field('submittedAt'),
    finishedAt: json.field('finishedAt'),
    bytes: json['bytes'] is num ? json['bytes'] as num : null,
    sha256: json['sha256'] is String ? json['sha256'] as String : null,
    reason: json['reason'] is String ? json['reason'] as String : null,
    canCancel: json['canCancel'] == true,
    canRetry: json['canRetry'] == true,
  );

  final String id;
  final String label;
  final String state;
  final String submittedAt;
  final String finishedAt;
  final num? bytes;
  final String? sha256;
  final String? reason;
  final bool canCancel;
  final bool canRetry;

  bool get isActive => state == 'queued' || state == 'running';

  Object get identity => id.isNotEmpty ? id : (label, state, submittedAt);
}

class AdminOverview {
  const AdminOverview({
    this.storage = const StorageInfo(),
    this.hosts = const [],
    this.sessions = const [],
    this.jobs = const [],
    this.storeCount = 0,
  });

  factory AdminOverview.fromJson(Json json) => AdminOverview(
    storage: StorageInfo.fromJson(json.objectOrEmpty('storage')),
    hosts: json.rows('hosts').map(StreamingHost.fromJson).toList(),
    sessions: json.rows('sessions').map(ActiveSession.fromJson).toList(),
    jobs: json.rows('jobs').map(AdminJob.fromJson).toList(),
    storeCount: json.rows('stores').length,
  );

  final StorageInfo storage;
  final List<StreamingHost> hosts;
  final List<ActiveSession> sessions;
  final List<AdminJob> jobs;
  final int storeCount;
}

class StagedFile {
  const StagedFile({
    required this.id,
    required this.sha256,
    required this.stamp,
    required this.modified,
    this.bytes,
    this.title,
    this.store,
    this.account,
    this.productId,
    this.attentionReason,
  });

  factory StagedFile.fromJson(Json json) => StagedFile(
    id: json.field('id'),
    sha256: json.field('sha256'),
    stamp: json.field('stamp'),
    bytes: json['bytes'] is num ? json['bytes'] as num : null,
    modified: json.field('modified'),
    title: json['title'] is String && (json['title'] as String).isNotEmpty
        ? json['title'] as String
        : null,
    store: json['store'] is String && (json['store'] as String).isNotEmpty
        ? json['store'] as String
        : null,
    account: json['account'] is String && (json['account'] as String).isNotEmpty
        ? json['account'] as String
        : null,
    productId:
        json['productId'] is String && (json['productId'] as String).isNotEmpty
        ? json['productId'] as String
        : null,
    attentionReason:
        json['attentionReason'] is String &&
            (json['attentionReason'] as String).isNotEmpty
        ? json['attentionReason'] as String
        : null,
  );

  final String id;
  final String sha256;
  final String stamp;
  final num? bytes;
  final String modified;
  final String? title;
  final String? store;
  final String? account;
  final String? productId;
  final String? attentionReason;

  Json get identityPayload => {'id': id, 'sha256': sha256, 'stamp': stamp};

  String? localizedAttentionReason([Translations? strings]) {
    final s = strings ?? t;
    return switch (attentionReason) {
      'destinationExists' => s.attentionDestinationExists,
      'patchOrNonGame' => s.attentionPatchOrNonGame,
      'importFailed' => s.attentionImportFailed,
      _ => null,
    };
  }
}

class StoreInbox {
  const StoreInbox({
    required this.configured,
    required this.items,
    required this.count,
    required this.more,
    this.stagedBytes,
    this.freeBytes,
  });

  factory StoreInbox.fromJson(Json json) => StoreInbox(
    configured: json['configured'] == true,
    items: json.rows('items').map(StagedFile.fromJson).toList(),
    count: json.field('count', '0'),
    stagedBytes: json['stagedBytes'] is num ? json['stagedBytes'] as num : null,
    freeBytes: json['freeBytes'] is num ? json['freeBytes'] as num : null,
    more: json['more'] == true,
  );

  final bool configured;
  final List<StagedFile> items;
  final String count;
  final num? stagedBytes;
  final num? freeBytes;
  final bool more;

  int get parsedCount => int.tryParse(count) ?? items.length;
}

class PromotionRequest {
  const PromotionRequest({
    required this.file,
    required this.patch,
    required this.targetName,
    this.entryId,
  });

  final StagedFile file;
  final bool patch;
  final String targetName;
  final int? entryId;

  Json toPayload() => {
    ...file.identityPayload,
    'destinationKind': patch ? 'patch' : 'game',
    'targetName': targetName,
    if (patch) 'entryId': entryId,
  };
}

class AdminActionResult {
  const AdminActionResult({
    this.ok = false,
    this.saved = false,
    this.count,
    this.message,
    this.patches = const [],
  });

  factory AdminActionResult.fromJson(Json json) => AdminActionResult(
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

/// Combined transfer & server attention counts shown on the shell badge.
class DownloadCounts {
  const DownloadCounts({
    this.localCount = 0,
    this.activeServerCount = 0,
    this.attentionCount = 0,
  });

  final int localCount;
  final int activeServerCount;
  final int attentionCount;

  int get totalBadge => localCount + activeServerCount + attentionCount;
}

/// Models for server store downloads, staged inbox items, hosts, sessions,
/// storage stats, and combined badge counts.
library;

import 'package:vnvault_client/validation.dart' show defaultStoreAccountId;

import '../../core/formatting.dart';
import '../../core/json.dart';
import '../../core/store_artwork.dart';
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
    this.store,
    this.account,
    this.productId,
    this.title,
    this.phase,
    this.downloadedBytes,
    this.totalBytes,
    this.progress,
    this.part,
    this.parts,
    this.bytes,
    this.sha256,
    this.reason,
    this.canCancel = false,
    this.canRetry = false,
    this.importing = false,
  });

  factory AdminJob.fromJson(Json json) {
    String? nonEmptyString(String key) {
      final raw = json[key];
      return raw is String && raw.isNotEmpty ? raw : null;
    }

    int? nonNegativeInt(String key) {
      final raw = json[key];
      if (raw is int && raw >= 0) return raw;
      return null;
    }

    int? positiveInt(String key) {
      final raw = json[key];
      if (raw is int && raw > 0) return raw;
      return null;
    }

    final rawProgress = json['progress'];
    final double? progress =
        rawProgress is num && rawProgress.toDouble().isFinite
        ? rawProgress.toDouble().clamp(0.0, 1.0)
        : null;

    return AdminJob(
      id: json.field('id'),
      label: json.field('label', json.field('id')),
      state: json.field('state'),
      submittedAt: json.field('submittedAt'),
      finishedAt: json.field('finishedAt'),
      store: nonEmptyString('store'),
      account: nonEmptyString('account'),
      productId: nonEmptyString('productId'),
      title: nonEmptyString('title'),
      phase: nonEmptyString('phase'),
      downloadedBytes: nonNegativeInt('downloadedBytes'),
      totalBytes: positiveInt('totalBytes'),
      progress: progress,
      part: positiveInt('part'),
      parts: positiveInt('parts'),
      bytes: json['bytes'] is num ? json['bytes'] as num : null,
      sha256: json['sha256'] is String ? json['sha256'] as String : null,
      reason: json['reason'] is String ? json['reason'] as String : null,
      canCancel: json['canCancel'] == true,
      canRetry: json['canRetry'] == true,
      importing: json['importing'] == true,
    );
  }

  final String id;
  final String label;
  final String state;
  final String submittedAt;
  final String finishedAt;
  final String? store;
  final String? account;
  final String? productId;
  final String? title;
  final String? phase;
  final int? downloadedBytes;
  final int? totalBytes;
  final double? progress;
  final int? part;
  final int? parts;
  final num? bytes;
  final String? sha256;
  final String? reason;
  final bool canCancel;
  final bool canRetry;
  final bool importing;

  bool get isActive =>
      state == 'queued' ||
      state == 'running' ||
      state == 'cancelling' ||
      importing;

  double? get effectiveProgress {
    final p = progress;
    if (p != null && p.isFinite) return p.clamp(0.0, 1.0);
    final done = downloadedBytes;
    final total = totalBytes;
    if (done != null && total != null && total > 0) {
      return (done / total).clamp(0.0, 1.0);
    }
    return null;
  }

  bool matchesStoreItem(String storeId, String accountId, String prodId) =>
      store == storeId &&
      (account ?? defaultStoreAccountId) == accountId &&
      productId == prodId;

  Uri? storeCoverUri(Uri webOrigin) {
    final s = store;
    final p = productId;
    if (s == null || p == null) return null;
    return buildStoreArtworkUri(
      webOrigin,
      storeId: s,
      accountId: account ?? defaultStoreAccountId,
      productId: p,
    );
  }

  String localizedPhase([Translations? strings]) {
    final s = strings ?? t;
    if (importing) return s.downloadPhaseImporting;
    if (state == 'cancelling') return s.downloadPhaseCancelling;
    if (state == 'queued') return s.downloadPhaseQueued;
    return switch (phase) {
      'packing' => s.downloadPhasePacking,
      'verifying' => s.downloadPhaseVerifying,
      _ => s.downloadPhaseDownloading,
    };
  }

  String shelfSubtitle([Translations? strings]) {
    final s = strings ?? t;
    final segments = <String>[localizedPhase(s)];
    if (!importing && state != 'queued') {
      final p = part;
      final ps = parts;
      if (p != null && ps != null && ps > 1) {
        segments.add(s.downloadPartProgress(part: '$p', parts: '$ps'));
      }
      final prog = effectiveProgress;
      if (prog != null && prog.isFinite) {
        final pct = (prog.clamp(0.0, 1.0) * 100).round();
        segments.add(s.downloadPercent(percent: '$pct'));
      }
    }
    return segments.join(' · ');
  }

  String progressDetails([Translations? strings]) {
    final s = strings ?? t;
    return formatTransferProgress(
      progress: effectiveProgress,
      downloadedBytes: downloadedBytes,
      totalBytes: totalBytes,
      part: part,
      parts: parts,
      strings: s,
    );
  }

  Object get identity => id.isNotEmpty ? id : (label, state, submittedAt);
}

String formatTransferProgress({
  double? progress,
  int? downloadedBytes,
  int? totalBytes,
  int? part,
  int? parts,
  Translations? strings,
}) {
  final s = strings ?? t;
  final segments = <String>[];
  if (part != null && parts != null && parts > 1) {
    segments.add(s.downloadPartProgress(part: '$part', parts: '$parts'));
  }
  if (progress != null && progress.isFinite) {
    final pct = (progress.clamp(0.0, 1.0) * 100).round();
    segments.add(s.downloadPercent(percent: '$pct'));
  }
  if (downloadedBytes != null && totalBytes != null && totalBytes > 0) {
    segments.add(
      s.downloadBytesProgress(
        downloaded: sizeLabel(downloadedBytes, unknown: s.unknownSize),
        total: sizeLabel(totalBytes, unknown: s.unknownSize),
      ),
    );
  } else if (downloadedBytes != null && downloadedBytes > 0) {
    segments.add(sizeLabel(downloadedBytes, unknown: s.unknownSize));
  }
  return segments.join(' · ');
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

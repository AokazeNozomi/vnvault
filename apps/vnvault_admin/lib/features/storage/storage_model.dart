/// Staged download inbox and promotion models.
library;

import '../../core/json.dart';

class StagedFile {
  const StagedFile({
    required this.id,
    required this.sha256,
    required this.stamp,
    required this.modified,
    this.bytes,
  });

  factory StagedFile.fromJson(Json json) => StagedFile(
    id: json.field('id'),
    sha256: json.field('sha256'),
    stamp: json.field('stamp'),
    bytes: json['bytes'] is num ? json['bytes'] as num : null,
    modified: json.field('modified'),
  );

  final String id;
  final String sha256;
  final String stamp;
  final num? bytes;
  final String modified;

  Json get identityPayload => {'id': id, 'sha256': sha256, 'stamp': stamp};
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

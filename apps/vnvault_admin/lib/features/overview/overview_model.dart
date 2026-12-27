/// Overview, streaming host, active session, and job history models.
library;

import '../../core/json.dart';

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

  Object get identity => id.isNotEmpty ? id : (label, state, submittedAt);
}

class AdminOverview {
  const AdminOverview({
    required this.storage,
    required this.hosts,
    required this.sessions,
    required this.jobs,
    required this.storeCount,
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

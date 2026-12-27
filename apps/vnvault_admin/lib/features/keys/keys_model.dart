/// API key permission and record models.
library;

import '../../core/json.dart';

enum Permission {
  read('library.read'),
  download('library.download'),
  saves('saves.write'),
  sessions('sessions.control'),
  admin('admin'),
  host('host.agent');

  const Permission(this.scope);
  final String scope;
}

class ApiKeyRecord {
  const ApiKeyRecord({
    required this.id,
    required this.name,
    required this.scopes,
    required this.createdAt,
  });

  factory ApiKeyRecord.fromJson(Json json) => ApiKeyRecord(
    id: json.field('id'),
    name: json.field('name'),
    scopes: json.stringifiedList('scopes'),
    createdAt: json.field('createdAt'),
  );

  final String id;
  final String name;
  final List<String> scopes;
  final String createdAt;
}

class ApiKeyList {
  const ApiKeyList({required this.keys});

  factory ApiKeyList.fromJson(Json json) =>
      ApiKeyList(keys: json.rows('keys').map(ApiKeyRecord.fromJson).toList());

  final List<ApiKeyRecord> keys;
}

class CreatedApiKey {
  const CreatedApiKey({required this.id, required this.token});

  factory CreatedApiKey.fromJson(Json json) => CreatedApiKey(
    id: json.field('id'),
    token: json.requiredString('token'),
  );

  final String id;
  final String token;
}

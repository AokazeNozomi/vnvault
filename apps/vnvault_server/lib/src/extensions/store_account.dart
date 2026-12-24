import 'dart:convert';

import 'runner.dart';
import 'transport.dart';

/// An approved export may be the entire catalog, or it may supplement a
/// linked account. In the latter case it does not grant ownership.
final class StoreAccount {
  StoreAccount._(this.token, this.purchases);

  final String? token;
  final Map<String, Json> purchases;

  static bool supported(Json data) =>
      data['repository'] == 'bundled' &&
      data['kind'] == 'store' &&
      (data['authHost'] == null ||
          data['id'] == 'store-itch' ||
          data['id'] == 'store-gog');

  static final _hash = RegExp(r'^[a-f0-9]{64}$');
  static final _number = RegExp(r'^[1-9]\d{0,15}$');

  factory StoreAccount.parse(
    Json data,
    String credential,
    Set<String> allowedHosts,
  ) {
    try {
      if (!supported(data) || utf8.encode(credential).length > 262144) {
        throw const FormatException();
      }
      final linked = data['authHost'] != null;
      final raw = credential.trimLeft();
      final String? token;
      final List<dynamic> entries;
      if (raw.startsWith('[')) {
        token = null;
        entries = jsonDecode(raw) as List<dynamic>;
      } else if (linked && raw.startsWith('{')) {
        final account = jsonDecode(raw) as Json;
        token = account['token'] as String;
        entries = account['purchases'] as List<dynamic>;
      } else if (linked) {
        token = credential;
        entries = const [];
      } else {
        throw const FormatException();
      }
      if (token != null && !RegExp(r'^[\x21-\x7e]{1,4096}$').hasMatch(token)) {
        throw const FormatException();
      }
      final purchases = <String, Json>{};
      for (final row in entries.cast<Json>()) {
        final id = row['id'] as String;
        final title = row['title'] as String;
        if (id.trim().isEmpty ||
            id.length > 256 ||
            (token != null && !_number.hasMatch(id)) ||
            purchases.containsKey(id) ||
            title.trim().isEmpty ||
            title.length > 1024 ||
            row['isAdult'] is! bool ||
            !_hash.hasMatch(row['sha256'] as String)) {
          throw const FormatException();
        }
        if (row.containsKey('uploadId')) {
          if (data['id'] != 'store-itch' ||
              token == null ||
              row.containsKey('url') ||
              !_number.hasMatch(row['uploadId'] as String)) {
            throw const FormatException();
          }
        } else {
          ProviderTransport.allow(
            Uri.parse(row['url'] as String),
            allowedHosts,
          );
        }
        purchases[id] = row;
      }
      return StoreAccount._(token, purchases);
    } on Object {
      // Do not let parser errors expose the credential or signed URLs.
      throw const FormatException(
        'Invalid store credential or purchase export',
      );
    }
  }

  List<Json> redacted({required bool standardOnly}) => [
    for (final row in purchases.values)
      if (!standardOnly || row['isAdult'] == false)
        {
          'id': row['id'],
          'title': row['title'],
          'isAdult': row['isAdult'],
          if (row.containsKey('uploadId')) 'uploadId': row['uploadId'],
        },
  ];
}

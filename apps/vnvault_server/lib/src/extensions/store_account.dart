import 'dart:convert';

import 'runner.dart';
import 'store_credential.dart';
import 'store_policy.dart';

/// An approved export may be the entire catalog, or it may supplement a
/// linked account. In the latter case it does not grant ownership.
final class StoreAccount {
  StoreAccount._(this.credential);

  final StoreCredential credential;

  Map<String, Json> get purchases => credential.purchases;
  bool get hasSession => credential.hasSession;
  String? get staticToken => credential.staticToken;
  String? get token => credential.staticToken;

  static bool supported(Json data) =>
      data['repository'] == 'bundled' &&
      data['kind'] == 'store' &&
      (data['authHost'] == null ||
          BundledStorePolicy.isLinkedStoreId(data['id']));

  factory StoreAccount.parse(
    Json data,
    String rawCredential,
    Set<String> allowedHosts,
  ) {
    try {
      if (!supported(data) || utf8.encode(rawCredential).length > 262144) {
        throw const FormatException();
      }
      return StoreAccount._(
        StoreCredential.parse(data, rawCredential, allowedHosts),
      );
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

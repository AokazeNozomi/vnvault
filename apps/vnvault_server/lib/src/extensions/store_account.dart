import 'dart:convert';

import 'manifest.dart';
import 'runner.dart';
import 'transport.dart';

/// An approved export may be the entire catalog, or it may supplement a
/// linked account. In the latter case it does not grant ownership.
final class StoreAccount {
  StoreAccount._(this.token, this.purchases, {this.cookie});

  final String? token;
  final String? cookie;
  final Map<String, Json> purchases;

  bool get hasSession => token != null || cookie != null;

  static const _linkedStores = {
    'store-itch',
    'store-gog',
    'store-jast',
    'store-dlsite',
    'store-mangagamer',
    'store-denpasoft',
  };

  static bool supported(Json data) =>
      data['repository'] == 'bundled' &&
      data['kind'] == 'store' &&
      (data['authHost'] == null || _linkedStores.contains(data['id']));

  static final _hash = RegExp(r'^[a-f0-9]{64}$');
  static final _number = RegExp(r'^[1-9]\d{0,15}$');
  static final _token = RegExp(r'^[\x21-\x7e]{1,4096}$');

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
      final String? cookie;
      final List<dynamic> entries;
      if (raw.startsWith('[')) {
        token = null;
        cookie = null;
        entries = jsonDecode(raw) as List<dynamic>;
      } else if (linked && raw.startsWith('{')) {
        final account = jsonDecode(raw) as Json;
        final hasToken = account.containsKey('token');
        final hasCookie = account.containsKey('cookie');
        if (hasToken == hasCookie) {
          throw const FormatException();
        }
        if (hasCookie) {
          final rawCookie = account['cookie'] as String;
          final trimmedCookie = rawCookie.trim();
          if (trimmedCookie.isEmpty || !cookiePattern.hasMatch(rawCookie)) {
            throw const FormatException();
          }
          token = null;
          cookie = trimmedCookie;
          entries = account.containsKey('purchases')
              ? account['purchases'] as List<dynamic>
              : const [];
        } else {
          token = account['token'] as String;
          cookie = null;
          entries = account['purchases'] as List<dynamic>;
        }
      } else if (linked) {
        token = credential;
        cookie = null;
        entries = const [];
      } else {
        throw const FormatException();
      }
      if (token != null && !_token.hasMatch(token)) {
        throw const FormatException();
      }
      final numericIds =
          token != null &&
          (data['id'] == 'store-gog' || data['id'] == 'store-itch');
      final purchases = <String, Json>{};
      for (final row in entries.cast<Json>()) {
        final id = row['id'] as String;
        final title = row['title'] as String;
        if (id.trim().isEmpty ||
            id.length > 256 ||
            (numericIds && !_number.hasMatch(id)) ||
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
      return StoreAccount._(token, purchases, cookie: cookie);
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

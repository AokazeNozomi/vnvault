import 'manifest.dart';
import 'runner.dart';
import 'store_account.dart';
import 'transport.dart';

const _denpasoftQueryKeys = {
  'download_file',
  'order',
  'email',
  'key',
  'uid',
  'download_item',
  '_wpnonce',
};

String? checkedDownloadDigest(Json data, Json result) {
  final approved = StoreAccount.supported(data);
  final expectedHash = result['sha256'];
  final allowUnhashed = approved && result['liveDownload'] == true;
  if (!allowUnhashed && (expectedHash is! String || expectedHash.isEmpty)) {
    throw StateError('Missing product digest');
  }
  return expectedHash as String?;
}

void validateResolveUri(
  String storeId,
  String productId,
  String raw,
  Uri uri, {
  bool standardOnly = true,
}) {
  final beforeQuery = raw.split(RegExp(r'[?#]')).first;
  final lowerRaw = beforeQuery.toLowerCase();
  if (lowerRaw.contains('\\') ||
      lowerRaw.contains('%2e') ||
      lowerRaw.contains('%2f') ||
      lowerRaw.contains('%5c') ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(raw)) {
    throw StateError('Invalid download destination');
  }
  final schemeEnd = beforeQuery.indexOf('://');
  final rawPathStart = schemeEnd >= 0
      ? beforeQuery.indexOf('/', schemeEnd + 3)
      : beforeQuery.indexOf('/');
  final rawPath = rawPathStart >= 0 ? beforeQuery.substring(rawPathStart) : '';
  final String decodedPath;
  try {
    decodedPath = Uri.decodeComponent(uri.path);
  } on ArgumentError {
    throw StateError('Invalid download destination');
  }
  if (rawPath.contains('//') ||
      rawPath.split('/').any((seg) => seg == '.' || seg == '..') ||
      decodedPath.contains('\\') ||
      decodedPath.contains('//') ||
      RegExp(r'[\x00-\x1f\x7f]').hasMatch(decodedPath) ||
      decodedPath.split('/').any((seg) => seg == '.' || seg == '..')) {
    throw StateError('Invalid download destination');
  }
  final escapedId = RegExp.escape(productId);
  final queryAll = uri.queryParametersAll;
  final ok = switch (storeId) {
    'store-gog' =>
      queryAll.isEmpty &&
          RegExp(r'^/downloads/[a-zA-Z0-9/_.-]+$').hasMatch(uri.path),
    'store-dlsite' =>
      queryAll.isEmpty &&
          RegExp(
            (standardOnly
                    ? r'^/(?:home|books|soft|eng)'
                    : r'^/(?:home|maniax|pro|books|soft|eng|ecchi-eng)') +
                r'/download/(?:split/)?=/product_id/' +
                escapedId +
                r'(?:\.html|\.part\d+\.exe|/[^/?#]+)?$',
          ).hasMatch(uri.path),
    'store-denpasoft' =>
      const {'/', '/my-account/downloads/'}.contains(decodedPath) &&
          queryAll['download_file']?.length == 1 &&
          queryAll['download_file']!.single == productId &&
          queryAll.keys.every(_denpasoftQueryKeys.contains),
    'store-mangagamer' =>
      queryAll.isEmpty &&
          RegExp(r'^/user/download/' + escapedId + r'(?:/[^/?#]+)?$')
              .hasMatch(uri.path),
    _ => false,
  };
  if (!ok) {
    throw StateError('Invalid download destination');
  }
}

Future<Json> resolveAccountDownload({
  required Json data,
  required StoreAccount account,
  required String? token,
  required Json input,
  required Json result,
  required ProviderTransport transport,
  required bool standardOnly,
}) async {
  if (result['id'] != input['id']) throw StateError('Invalid product');
  final product = account.purchases[input['id']];
  if (account.purchases.isNotEmpty && product == null) {
    throw StateError('No approved product');
  }
  if (product != null) {
    if (product['uploadId'] case final String uploadId) {
      final key = result['downloadKeyId'] as String?;
      if (result['uploadId'] != uploadId ||
          key == null ||
          !RegExp(r'^[1-9]\d{0,15}$').hasMatch(key)) {
        throw StateError('No authorized upload');
      }
      final uri = Uri.https('api.itch.io', '/uploads/$uploadId/download', {
        'download_key_id': key,
      });
      final url = await transport.resolveDownload(
        uri,
        authorization: authorizationHeaderFor(
          data,
          uri,
          token,
          cookie: account.cookie,
        )!,
      );
      return {...product, 'url': url.toString(), 'type': 'https'};
    }
    return {...product, 'type': 'https'};
  }
  if (!account.hasSession) throw StateError('No approved product');
  if (data['id'] == 'store-itch') {
    final uploadId = result['uploadId'] as String?;
    final key = result['downloadKeyId'] as String?;
    if (uploadId == null ||
        key == null ||
        !RegExp(r'^[1-9]\d{0,15}$').hasMatch(uploadId) ||
        !RegExp(r'^[1-9]\d{0,15}$').hasMatch(key)) {
      throw StateError('No authorized upload');
    }
    final uri = Uri.https('api.itch.io', '/uploads/$uploadId/download', {
      'download_key_id': key,
    });
    final url = await transport.resolveDownload(
      uri,
      authorization: authorizationHeaderFor(
        data,
        uri,
        token,
        cookie: account.cookie,
      )!,
    );
    return {
      'id': input['id'],
      'url': url.toString(),
      'sha256': null,
      'type': 'https',
      'liveDownload': true,
    };
  }
  if (result['type'] == 'resolve') {
    final resolveRaw = result['resolveUrl'] as String?;
    final authHost = data['authHost'] as String?;
    if (resolveRaw == null || authHost == null) {
      throw StateError('No supported download');
    }
    final resolveUri = Uri.parse(resolveRaw);
    validateAllowedHttpsOrigin(resolveUri, {authHost});
    validateResolveUri(
      data['id'] as String,
      input['id'] as String,
      resolveRaw,
      resolveUri,
      standardOnly: standardOnly,
    );
    final auth = authorizationHeaderFor(
      data,
      resolveUri,
      token,
      cookie: account.cookie,
    );
    if (auth == null) throw StateError('No authorization for download');
    final url = await transport.resolveDownload(
      resolveUri,
      authorization: auth,
    );
    return {
      'id': input['id'],
      'url': url.toString(),
      'sha256': null,
      'type': 'https',
      'liveDownload': true,
    };
  }
  if (result['type'] == 'https' && result['url'] is String) {
    return {
      'id': input['id'],
      'url': result['url'] as String,
      'sha256': null,
      'type': 'https',
      'liveDownload': true,
    };
  }
  throw StateError('No supported download');
}

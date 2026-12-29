/// Builds authenticated server proxy URLs for store artwork (Steam capsules
/// and generic store covers) while preserving subpath origins and rejecting
/// unsafe product identifiers.
library;

final _numericSteamAppId = RegExp(r'^[1-9][0-9]{0,14}$');
final _controlChars = RegExp(r'[\x00-\x1f\x7f]');

Uri? buildStoreArtworkUri(
  Uri webOrigin, {
  required String storeId,
  required String accountId,
  required String productId,
  bool requireCoverFlag = false,
  Map<String, dynamic>? row,
}) {
  if (storeId == 'store-steam' && _numericSteamAppId.hasMatch(productId)) {
    return webOrigin.resolve('api/v1/artwork/steam/$productId/capsule');
  }
  if (requireCoverFlag) {
    final hasCover =
        row?['coverUrl'] is String &&
        (row!['coverUrl'] as String).trim().isNotEmpty;
    if (!hasCover && storeId != 'store-dlsite') return null;
  }
  if (productId.trim().isEmpty ||
      productId.length > 256 ||
      productId == '.' ||
      productId.contains('..') ||
      productId.contains('/') ||
      productId.contains(r'\') ||
      _controlChars.hasMatch(productId)) {
    return null;
  }
  final base = webOrigin.resolve('api/v1/artwork/store/');
  return Uri(
    scheme: base.scheme,
    host: base.host,
    port: base.hasPort ? base.port : null,
    pathSegments: [
      ...base.pathSegments.where((segment) => segment.isNotEmpty),
      storeId,
      accountId,
      productId,
    ],
  );
}

/// Pure, platform-neutral shelf union keeping manual local games, server
/// catalog entries, and store titles strictly separated by source.
sealed class ShelfEntry {
  const ShelfEntry();

  String get displayTitle;
  String get key;
  bool get isInstalled;
}

final class LocalShelfEntry extends ShelfEntry {
  const LocalShelfEntry({
    required this.id,
    required this.title,
    required this.folderPath,
    required this.executablePath,
    this.coverPath,
    this.steamAppId,
    required this.addedAt,
    this.lastPlayedAt,
  });

  final int id;
  final String title;
  final String folderPath;
  final String executablePath;
  final String? coverPath;
  final int? steamAppId;
  final DateTime addedAt;
  final DateTime? lastPlayedAt;

  @override
  String get displayTitle => title;

  @override
  String get key => 'local:$id';

  @override
  bool get isInstalled => true;
}

final class ServerShelfEntry extends ShelfEntry {
  const ServerShelfEntry({
    required this.entryId,
    required this.title,
    required this.folder,
    required this.installed,
    required this.metadata,
    this.coverUrl,
    this.heroUrl,
  });

  final int entryId;
  final String title;
  final String folder;
  final bool installed;
  final Map<String, dynamic> metadata;
  final String? coverUrl;
  final String? heroUrl;

  @override
  String get displayTitle => title;

  @override
  String get key => 'server:$entryId';

  @override
  bool get isInstalled => installed;
}

final class StoreShelfEntry extends ShelfEntry {
  const StoreShelfEntry({
    required this.storeId,
    required this.accountId,
    required this.productId,
    required this.title,
    this.coverUrl,
    required this.owned,
    required this.installed,
    required this.hidden,
    required this.snapshot,
    required this.metadata,
  });

  final String storeId;
  final String accountId;
  final String productId;
  final String title;
  final String? coverUrl;
  final bool owned;
  final bool installed;
  final bool hidden;
  final String snapshot;
  final Map<String, dynamic> metadata;

  @override
  String get displayTitle => title;

  @override
  String get key => 'store:$storeId:$accountId:$productId';

  @override
  bool get isInstalled => installed;
}

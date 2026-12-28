import 'package:serverpod/serverpod.dart';
import 'package:vnvault_client/validation.dart';

import '../extensions/domain/types.dart';
import '../filesystem/build_paths.dart';

const _maxProductIdLength = 512;

void _validateStore(String store) {
  if (!storeIdPattern.hasMatch(store)) {
    throw const FormatException('Invalid store ID');
  }
}

void _validateAccount(String account) {
  if (!isValidStoreAccountId(account)) {
    throw const FormatException('Invalid account ID');
  }
}

void _validateProductId(String productId) {
  if (productId.trim().isEmpty ||
      productId.length > _maxProductIdLength ||
      controlCharactersPattern.hasMatch(productId)) {
    throw const FormatException('Invalid product ID');
  }
}

final class HiddenStoreItem {
  HiddenStoreItem({
    required this.store,
    required this.account,
    required this.productId,
    DateTime? hiddenAt,
  }) : hiddenAt = (hiddenAt ?? DateTime.now()).toUtc() {
    _validateStore(store);
    _validateAccount(account);
    _validateProductId(productId);
  }

  final String store;
  final String account;
  final String productId;
  final DateTime hiddenAt;

  Map<String, Object> toJson() => {
    'store': store,
    'account': account,
    'productId': productId,
    'hiddenAt': hiddenAt.toUtc().toIso8601String(),
  };
}

abstract interface class HiddenStoreItemsRepository {
  Future<void> initialize();
  Future<List<HiddenStoreItem>> list({String? store, String? account});
  Future<void> hide(String store, String account, String productId);
  Future<void> unhide(String store, String account, String productId);
}

class PostgresHiddenStoreItemsStore implements HiddenStoreItemsRepository {
  PostgresHiddenStoreItemsStore(this.session);

  final Session session;

  @override
  Future<void> initialize() async {
    await session.db.unsafeQuery('''
CREATE TABLE IF NOT EXISTS vv_hidden_store_item(
  store text NOT NULL,
  account text NOT NULL,
  product_id text NOT NULL,
  hidden_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (store, account, product_id)
)
''');
  }

  @override
  Future<List<HiddenStoreItem>> list({String? store, String? account}) async {
    if (store != null) _validateStore(store);
    if (account != null) _validateAccount(account);
    final clauses = <String>[];
    final params = <String, Object?>{};
    if (store != null) {
      clauses.add('store = @store');
      params['store'] = store;
    }
    if (account != null) {
      clauses.add('account = @account');
      params['account'] = account;
    }
    final where = clauses.isEmpty ? '' : ' WHERE ${clauses.join(' AND ')}';
    final rows = await session.db.unsafeQuery(
      'SELECT store, account, product_id, hidden_at '
      'FROM vv_hidden_store_item$where '
      'ORDER BY store, account, product_id',
      parameters: QueryParameters.named(params),
    );
    return [
      for (final row in rows)
        () {
          final map = row.toColumnMap();
          final hiddenAt = map['hidden_at'];
          return HiddenStoreItem(
            store: map['store'] as String,
            account: map['account'] as String,
            productId: map['product_id'] as String,
            hiddenAt: hiddenAt is DateTime
                ? hiddenAt.toUtc()
                : DateTime.parse(hiddenAt as String).toUtc(),
          );
        }(),
    ];
  }

  @override
  Future<void> hide(String store, String account, String productId) async {
    _validateStore(store);
    _validateAccount(account);
    _validateProductId(productId);
    await session.db.unsafeQuery(
      'INSERT INTO vv_hidden_store_item(store, account, product_id) '
      'VALUES (@store, @account, @productId) '
      'ON CONFLICT (store, account, product_id) DO NOTHING',
      parameters: QueryParameters.named({
        'store': store,
        'account': account,
        'productId': productId,
      }),
    );
  }

  @override
  Future<void> unhide(String store, String account, String productId) async {
    _validateStore(store);
    _validateAccount(account);
    _validateProductId(productId);
    await session.db.unsafeQuery(
      'DELETE FROM vv_hidden_store_item '
      'WHERE store = @store AND account = @account AND product_id = @productId',
      parameters: QueryParameters.named({
        'store': store,
        'account': account,
        'productId': productId,
      }),
    );
  }
}

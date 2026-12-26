import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/ui/admin_chrome.dart';
import '../../app/ui/admin_dialogs.dart';
import '../../core/admin_models.dart';
import '../../core/formatting.dart';
import '../../core/translations.g.dart';
import '../extensions/credential_button.dart';
import '../extensions/extensions_controller.dart';
import 'purchase_mirror_dialog.dart';
import 'stores_controller.dart';

class StoreView extends ConsumerStatefulWidget {
  const StoreView({super.key});
  @override
  ConsumerState<StoreView> createState() => _StoreViewState();
}

class _StoreViewState extends ConsumerState<StoreView> {
  String? selected;
  int page = 1;

  Future<void> _sync(String id) async {
    await ref.read(storesControllerProvider.notifier).syncCatalog(id);
    if (!mounted) return;
    setState(() {
      selected = id;
      page = 1;
    });
    notify(context, t.stores.synced);
  }

  Future<void> _uploads(String id, StoreProduct product) async {
    final result = await ref
        .read(storesControllerProvider.notifier)
        .listUploads(id, product.id);
    if (!mounted) return;
    final files = result.items;
    final text = t.stores;
    unawaited(
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(product.title),
          scrollable: true,
          content: SizedBox(
            width: 520,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(files.isEmpty ? text.noUploads : text.uploadHelp),
                for (final file in files) ...[
                  const Divider(),
                  Text(file.title),
                  if (file.size != null)
                    Text(sizeLabel(file.size, unknown: t.common.unknownSize)),
                  SelectableText(text.uploadIdValue(id: file.id)),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(t.common.close),
            ),
          ],
        ),
      ),
    );
  }

  Future<Future<void> Function()?> _prepareDownload(
    String id,
    StoreProduct product,
    String snapshot,
  ) async {
    final text = t.stores;
    final approved = await confirm(
      context,
      text.downloadGame,
      text.downloadPrompt(title: product.title),
    );
    if (!approved) return null;
    return () async {
      final result = await ref
          .read(storesControllerProvider.notifier)
          .download(storeId: id, productId: product.id, snapshot: snapshot);
      if (!mounted) return;
      notify(context, result.message ?? text.downloadRequested);
    };
  }

  @override
  Widget build(BuildContext context) {
    final text = t.stores;
    return Fetch(
      ref.watch(extensionsProvider),
      () => ref.invalidate(extensionsProvider),
      (data) {
        final stores = data.extensions.where((e) => e.kind == 'store');
        final id = selected;
        final selectedStore = stores.where((s) => s.id == id).firstOrNull;
        final bundled = selectedStore?.isBundled == true;
        final catalogOnly = selectedStore?.isCatalogOnly == true;
        String? steamHint(InstalledExtension store) {
          if (!store.isBundled || store.id != 'store-steam') return null;
          if (store.steamDepotAvailable == false) {
            return text.steamDepotUnavailable;
          }
          if (store.configured && store.canMirror == false) {
            return text.steamUsernameRequired;
          }
          return null;
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Pane(
              text.storeAccounts,
              children: [
                if (stores.isEmpty) Text(text.noStores),
                for (final store in stores)
                  RecordRow(
                    store.name,
                    icon: Icons.storefront_outlined,
                    subtitle: [
                      !store.enabled
                          ? text.disabled
                          : store.credentialInvalid
                          ? text.invalidCredential
                          : store.configured
                          ? text.connected
                          : text.noCredential,
                      if (store.enabled && !store.credentialInvalid)
                        ?steamHint(store),
                    ].join(' · '),
                    actions: [
                      CredentialButton(store),
                      if (store.enabled &&
                          store.configured &&
                          !store.credentialInvalid) ...[
                        ActionButton(
                          text.sync,
                          Icons.sync,
                          () => _sync(store.id),
                        ),
                        OutlinedButton(
                          onPressed: () => setState(() {
                            selected = store.id;
                            page = 1;
                          }),
                          child: Text(text.browse),
                        ),
                      ],
                    ],
                  ),
              ],
            ),
            if (id != null &&
                selectedStore != null &&
                selectedStore.enabled &&
                selectedStore.configured &&
                !selectedStore.credentialInvalid)
              Pane(
                text.ownedGames,
                subtitle: catalogOnly
                    ? [
                        text.idCatalogOnly(id: id),
                        ?steamHint(selectedStore),
                      ].join(' · ')
                    : id,
                children: [
                  Fetch(
                    ref.watch(storeProvider(id, page)),
                    () => ref.invalidate(storeProvider(id, page)),
                    (result) {
                      final items = result.items;
                      final synced = localTime(result.syncedAt);
                      final canMirror =
                          bundled && !catalogOnly && items.isNotEmpty;
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (synced.isNotEmpty)
                            Text(text.lastSync(time: synced)),
                          if (canMirror)
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                onPressed: () => showDialog<void>(
                                  context: context,
                                  barrierDismissible: false,
                                  builder: (_) => PurchaseMirrorDialog(
                                    storeId: id,
                                    storeName: selectedStore.name.isNotEmpty
                                        ? selectedStore.name
                                        : id,
                                    initialPage: page,
                                    snapshot: result.snapshot,
                                  ),
                                ),
                                icon: const Icon(
                                  Icons.download_for_offline_outlined,
                                ),
                                label: Text(text.mirror),
                              ),
                            ),
                          if (items.isEmpty) Text(text.noPurchases),
                          for (final product in items)
                            RecordRow(
                              product.title,
                              subtitle: !product.canDownload
                                  ? text.idCatalogOnly(id: product.id)
                                  : product.id,
                              actions: [
                                if (selectedStore.canListUploads)
                                  ActionButton(
                                    text.uploads,
                                    Icons.folder_open,
                                    () => _uploads(id, product),
                                  ),
                                if (!catalogOnly && product.canDownload)
                                  ActionButton.prepared(
                                    text.download,
                                    Icons.download_outlined,
                                    () => _prepareDownload(
                                      id,
                                      product,
                                      result.snapshot,
                                    ),
                                  ),
                              ],
                            ),
                          PageBar(
                            label: t.common.pageNumber(page: page),
                            onPrevious: page > 1
                                ? () => setState(() => page--)
                                : null,
                            onNext: result.more
                                ? () => setState(() => page++)
                                : null,
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ),
          ],
        );
      },
    );
  }
}

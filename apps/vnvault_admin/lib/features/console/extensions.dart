import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/admin.dart';
import '../../core/translations.g.dart';
import 'console_controller.dart';
import 'purchases.dart';
import 'widgets.dart';

class ExtensionView extends ConsumerStatefulWidget {
  const ExtensionView({super.key});
  @override
  ConsumerState<ExtensionView> createState() => _ExtensionState();
}

class _ExtensionState extends ConsumerState<ExtensionView> {
  String? repository;

  Future<void> change(String id, String action) async {
    if (action == 'remove' &&
        (!await confirm(
              context,
              'Remove extension',
              'Remove $id from this server?',
            ) ||
            !mounted)) {
      return;
    }
    await ref.read(backendProvider).configure(id, action);
    if (mounted) ref.invalidate(extensionsProvider);
  }

  Future<void> install(String url, Json item, String label) async {
    final id = item.field('id');
    if (!await confirm(
          context,
          '$label extension',
          'Trust $id ${item.field("version")} from $url? The server will run this extension.',
        ) ||
        !mounted) {
      return;
    }
    await ref.read(backendProvider).install(url, id);
    if (!mounted) return;
    ref.invalidate(extensionsProvider);
    notify(context, '$id installed.');
  }

  @override
  Widget build(BuildContext context) => Fetch(
    ref.watch(extensionsProvider),
    () => ref.invalidate(extensionsProvider),
    (data) {
      final installed = data.rows('extensions');
      final versions = {
        for (final e in installed) e.field('id'): e.field('version'),
      };
      final urls = (data['repositories'] as List<dynamic>? ?? ['bundled'])
          .cast<String>();
      final current = repository;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Pane(
            'Installed extensions',
            children: [
              if (installed.isEmpty)
                const Text(
                  'Choose a repository below to install your first extension.',
                ),
              for (final item in installed)
                RecordRow(
                  item.field('name'),
                  icon: Icons.extension_outlined,
                  subtitle:
                      '${item.field("kind")} · ${item.field("version")} · ${item["enabled"] == true ? "Enabled" : "Disabled"}',
                  actions: [
                    if (item['kind'] == 'metadata') _Credential(item),
                    if (item['enabled'] == true)
                      ActionButton(
                        'Disable',
                        Icons.pause,
                        () => change(item.field('id'), 'disable'),
                      )
                    else
                      ActionButton(
                        'Enable',
                        Icons.play_arrow,
                        () => change(item.field('id'), 'enable'),
                      ),
                    ActionButton(
                      'Remove',
                      Icons.delete_outline,
                      () => change(item.field('id'), 'remove'),
                      destructive: true,
                    ),
                  ],
                ),
            ],
          ),
          Pane(
            'Repositories',
            subtitle: 'Choose a source configured on this server.',
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final url in urls)
                    ChoiceChip(
                      label: Text(url),
                      selected: url == current,
                      onSelected: (enabled) =>
                          setState(() => repository = enabled ? url : null),
                    ),
                ],
              ),
              if (current != null && urls.contains(current))
                Fetch(
                  ref.watch(repositoryProvider(current)),
                  () => ref.invalidate(repositoryProvider(current)),
                  (result) {
                    final items = result.rows('extensions');
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (items.isEmpty)
                          const Text('No extensions available.'),
                        for (final item in items)
                          Builder(
                            builder: (context) {
                              final version = versions[item.field('id')];
                              final label = version == null
                                  ? 'Install'
                                  : version == item.field('version')
                                  ? 'Installed'
                                  : 'Update';
                              return RecordRow(
                                item.field('name'),
                                icon: Icons.inventory_2_outlined,
                                subtitle:
                                    '${item.field("id")} · ${item.field("version")}',
                                actions: [
                                  ActionButton(
                                    label,
                                    Icons.download_outlined,
                                    label == 'Installed'
                                        ? null
                                        : () => install(current, item, label),
                                  ),
                                ],
                              );
                            },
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

class _Credential extends ConsumerWidget {
  const _Credential(this.extension);
  final Json extension;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final configured = extension['configured'] == true;
    final purchases =
        extension['repository'] == 'bundled' &&
        extension['kind'] == 'store' &&
        extension['authHost'] == null;
    if (!purchases && extension['authHost'] == null) {
      return const SizedBox.shrink();
    }
    Future<void> edit(bool clear) async {
      final id = extension.field('id');
      final value = clear
          ? (await confirm(context, 'Clear credential', 'Disconnect $id?')
                ? ''
                : null)
          : await prompt(
              context,
              'Connect $id',
              purchases
                  ? 'Purchase export (JSON)'
                  : switch (id) {
                      'store-steam' => 'SteamID64:Web API key',
                      'metadata-vndb' => 'VNDB API token',
                      'store-itch' => 'Profile ownership token',
                      _ => 'Bearer token',
                    },
              secret: true,
            );
      if (value == null || !context.mounted) return;
      await ref.read(backendProvider).credential(id, value);
      if (context.mounted) {
        ref.invalidate(extensionsProvider);
        ref.invalidate(storeProvider);
      }
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ActionButton(
          purchases
              ? (configured ? 'Replace purchases' : 'Import purchases')
              : configured
              ? 'Replace credential'
              : 'Connect',
          Icons.key_outlined,
          () => edit(false),
        ),
        if (configured)
          ActionButton(
            'Disconnect',
            Icons.link_off,
            () => edit(true),
            destructive: true,
          ),
      ],
    );
  }
}

class StoreView extends ConsumerStatefulWidget {
  const StoreView({super.key});
  @override
  ConsumerState<StoreView> createState() => _StoreState();
}

class _StoreState extends ConsumerState<StoreView> {
  String? selected;
  int page = 1;

  Future<void> sync(String id) async {
    await ref.read(backendProvider).catalog(id, 1, sync: true);
    if (!mounted) return;
    ref.invalidate(storeProvider);
    setState(() {
      selected = id;
      page = 1;
    });
    notify(context, 'Store synchronized.');
  }

  Future<void> download(String id, Json product, String snapshot) async {
    if (!await confirm(
          context,
          'Download game',
          'Download ${product.field("title")} to the server?',
        ) ||
        !mounted) {
      return;
    }
    final data = await ref.read(backendProvider).execute(Operation.download, {
      'id': id,
      'productId': product.field('id'),
      'snapshot': snapshot,
    });
    if (!mounted) return;
    ref.invalidate(gamesProvider);
    notify(context, data.field('message', 'Download requested.'));
  }

  @override
  Widget build(BuildContext context) => Fetch(
    ref.watch(extensionsProvider),
    () => ref.invalidate(extensionsProvider),
    (data) {
      final stores = data.rows('extensions').where((e) => e['kind'] == 'store');
      final id = selected;
      final selectedStore = stores.where((s) => s['id'] == id).firstOrNull;
      final catalogOnly =
          selectedStore?['repository'] == 'bundled' &&
          selectedStore?['authHost'] != null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Pane(
            'Store accounts',
            children: [
              if (stores.isEmpty)
                const Text('Install a store extension to connect an account.'),
              for (final store in stores)
                RecordRow(
                  store.field('name'),
                  icon: Icons.storefront_outlined,
                  subtitle: store['enabled'] != true
                      ? 'Disabled'
                      : store['configured'] == true
                      ? 'Connected'
                      : 'No credential saved',
                  actions: [
                    _Credential(store),
                    if (store['enabled'] == true) ...[
                      ActionButton(
                        'Sync',
                        Icons.sync,
                        () => sync(store.field('id')),
                      ),
                      OutlinedButton(
                        onPressed: () => setState(() {
                          selected = store.field('id');
                          page = 1;
                        }),
                        child: const Text('Browse'),
                      ),
                    ],
                  ],
                ),
            ],
          ),
          if (id != null && selectedStore?['enabled'] == true)
            Pane(
              'Owned games',
              subtitle: catalogOnly ? '$id · Catalog only' : id,
              children: [
                Fetch(
                  ref.watch(storeProvider(id, page)),
                  () => ref.invalidate(storeProvider(id, page)),
                  (result) {
                    final items = result.rows('items');
                    final canMirror =
                        selectedStore?['repository'] == 'bundled' &&
                        selectedStore?['authHost'] == null &&
                        selectedStore?['configured'] == true &&
                        items.isNotEmpty;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (result['syncedAt'] != null)
                          Text('Last sync · ${result.field("syncedAt")}'),
                        if (canMirror)
                          Align(
                            alignment: Alignment.centerLeft,
                            child: OutlinedButton.icon(
                              onPressed: () => showDialog<void>(
                                context: context,
                                barrierDismissible: false,
                                builder: (_) => PurchaseDialog(
                                  storeId: id,
                                  storeName: selectedStore!.field('name', id),
                                  initialPage: page,
                                  snapshot: result.field('snapshot'),
                                ),
                              ),
                              icon: const Icon(
                                Icons.download_for_offline_outlined,
                              ),
                              label: Text(t.console.mirror),
                            ),
                          ),
                        if (items.isEmpty)
                          const Text(
                            'No purchases on this page. Sync to refresh the catalog.',
                          ),
                        for (final product in items)
                          RecordRow(
                            product.field('title'),
                            subtitle: product.field('id'),
                            actions: [
                              if (!catalogOnly)
                                ActionButton(
                                  'Download',
                                  Icons.download_outlined,
                                  () => download(
                                    id,
                                    product,
                                    result.field('snapshot'),
                                  ),
                                ),
                            ],
                          ),
                        Row(
                          children: [
                            Expanded(child: Text('Page $page')),
                            IconButton(
                              onPressed: page > 1
                                  ? () => setState(() => page--)
                                  : null,
                              tooltip: 'Previous page',
                              icon: const Icon(Icons.chevron_left),
                            ),
                            IconButton(
                              onPressed: result['more'] == true
                                  ? () => setState(() => page++)
                                  : null,
                              tooltip: 'Next page',
                              icon: const Icon(Icons.chevron_right),
                            ),
                          ],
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

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/admin.dart';
import '../../core/translations.g.dart';
import 'console_controller.dart';
import 'metadata.dart';
import 'purchases.dart';
import 'widgets.dart';

bool _supportsLookup(Json item) {
  if (item['repository'] != 'bundled' || item['enabled'] != true) return false;
  return switch (item['id']) {
    'metadata-vndb' || 'metadata-bangumi' || 'metadata-dlsite' => true,
    'metadata-steamgriddb' ||
    'metadata-erogamescape' => item['configured'] == true,
    _ => false,
  };
}

class ExtensionView extends ConsumerStatefulWidget {
  const ExtensionView({super.key});
  @override
  ConsumerState<ExtensionView> createState() => _ExtensionState();
}

class _ExtensionState extends ConsumerState<ExtensionView> {
  String? repository;

  Future<void> change(Json item, String action) async {
    final id = item.field('id');
    final approval = item.field('approval');
    final revision = item.field('revision');
    final source = item.field('repository');
    if (approval.isEmpty || revision.isEmpty || source.isEmpty) {
      throw StateError('Missing review information');
    }
    if (action == 'remove' &&
        (!await confirm(
              context,
              'Remove extension',
              'Remove $id ${item.field("version")} from this server? This also deletes its saved credential and cached purchases.\n\nRepository · $source',
            ) ||
            !mounted)) {
      return;
    }
    try {
      await ref.read(backendProvider).execute(Operation.configureApproved, {
        'id': id,
        'action': action,
        'expectedApproval': approval,
        'expectedRevision': revision,
      });
    } finally {
      if (mounted) {
        ref.invalidate(extensionsProvider);
        ref.invalidate(storeProvider);
      }
    }
  }

  Future<void> install(
    String url,
    Json item,
    String label,
    Json? package,
  ) async {
    final id = item.field('id');
    final hosts = (item['hosts'] as List<dynamic>).join(', ');
    final digest = item.field('sha256');
    final approval = item.field('approval');
    final revision = package?.field('revision');
    if (digest.isEmpty || approval.isEmpty || revision == '') {
      throw StateError('Missing review information');
    }
    if (!await confirm(
          context,
          '$label extension',
          [
            'Trust $id ${item.field("version")} from $url? The server will run this extension.',
            if (hosts.isNotEmpty) 'Network access · $hosts',
            if (item['authHost'] != null)
              'Credential destination · ${item.field("authHost")}',
            'SHA-256\n$digest',
          ].join('\n\n'),
        ) ||
        !mounted) {
      return;
    }
    try {
      await ref.read(backendProvider).execute(Operation.installApproved, {
        'url': url,
        'id': id,
        'expectedDigest': digest,
        'expectedApproval': approval,
        'expectedRevision': revision,
      });
    } finally {
      if (mounted) {
        ref.invalidate(repositoryProvider(url));
        ref.invalidate(extensionsProvider);
      }
    }
    if (!mounted) return;
    notify(context, '$id installed.');
  }

  @override
  Widget build(BuildContext context) => Fetch(
    ref.watch(extensionsProvider),
    () => ref.invalidate(extensionsProvider),
    (data) {
      final installed = data.rows('extensions');
      final packages = {for (final e in installed) e.field('id'): e};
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
                    if (_supportsLookup(item))
                      OutlinedButton(
                        onPressed: () => showDialog<void>(
                          context: context,
                          builder: (_) => MetadataLookup(
                            provider: item.field('id'),
                            name: item.field('name'),
                          ),
                        ),
                        child: Text(t.console.lookup),
                      ),
                    if (item['enabled'] == true)
                      ActionButton(
                        'Disable',
                        Icons.pause,
                        () => change(item, 'disable'),
                      )
                    else
                      ActionButton(
                        'Enable',
                        Icons.play_arrow,
                        () => change(item, 'enable'),
                      ),
                    ActionButton(
                      'Remove',
                      Icons.delete_outline,
                      () => change(item, 'remove'),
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
                              final package = packages[item.field('id')];
                              final label = package == null
                                  ? 'Install'
                                  : package['repository'] != current
                                  ? 'Different source'
                                  : package['approval'] == item['approval']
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
                                    label == 'Installed' ||
                                            label == 'Different source'
                                        ? null
                                        : () => install(
                                            current,
                                            item,
                                            label,
                                            package,
                                          ),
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
    final repository = extension.field('repository');
    final approval = extension.field('approval');
    final revision = extension.field('revision');
    final bundled = repository == 'bundled';
    final host = extension.field('authHost');
    final metadata =
        bundled &&
        extension['authHost'] == null &&
        extension['id'] == 'metadata-erogamescape';
    final purchases =
        bundled &&
        extension['kind'] == 'store' &&
        extension['authHost'] == null;
    if (repository.isEmpty ||
        approval.isEmpty ||
        revision.isEmpty ||
        (!purchases && !metadata && host.isEmpty)) {
      return const SizedBox.shrink();
    }
    final description = [
      'Repository · $repository',
      'Credential destination · ${host.isEmpty ? 'Local import only' : host}',
    ].join('\n');
    Future<void> edit(bool clear) async {
      final id = extension.field('id');
      final value = clear
          ? (await confirm(
                  context,
                  'Clear credential',
                  'Disconnect $id?\n\n$description',
                )
                ? ''
                : null)
          : await prompt(
              context,
              'Connect $id',
              metadata
                  ? t.console.metadataExport
                  : purchases
                  ? 'Purchase export (JSON)'
                  : switch (bundled ? id : null) {
                      'store-steam' => 'SteamID64:Web API key',
                      'metadata-vndb' => 'VNDB API token',
                      'store-itch' || 'store-gog' => 'Token or purchase JSON',
                      _ => 'Bearer token',
                    },
              description: description,
              secret: true,
            );
      if (value == null || !context.mounted) return;
      try {
        await ref.read(backendProvider).execute(Operation.credentialApproved, {
          'id': id,
          'credential': value,
          'expectedApproval': approval,
          'expectedRevision': revision,
        });
      } finally {
        if (context.mounted) {
          ref.invalidate(extensionsProvider);
          ref.invalidate(storeProvider);
        }
      }
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ActionButton(
          metadata
              ? (configured
                    ? t.console.replaceMetadata
                    : t.console.importMetadata)
              : purchases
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

  Future<void> uploads(String id, Json product) async {
    final result = await ref
        .read(backendProvider)
        .uploads(id, product.field('id'));
    if (!mounted) return;
    final files = result.rows('items');
    final text = t.console;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(product.field('title')),
        scrollable: true,
        content: SizedBox(
          width: 520,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(files.isEmpty ? text.noUploads : text.uploadHelp),
              for (final file in files) ...[
                const Divider(),
                Text(file.field('title')),
                if (file['size'] is num) Text(sizeLabel(file['size'])),
                SelectableText('${text.uploadId} · ${file.field('id')}'),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(text.close),
          ),
        ],
      ),
    );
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
      final bundled = selectedStore?['repository'] == 'bundled';
      final catalogOnly =
          bundled &&
          !(selectedStore?['canMirror'] as bool? ??
              selectedStore?['authHost'] == null);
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
                      : store['credentialInvalid'] == true
                      ? 'Check the credential and approved download hosts.'
                      : store['configured'] == true
                      ? 'Connected'
                      : 'No credential saved',
                  actions: [
                    _Credential(store),
                    if (store['enabled'] == true &&
                        store['configured'] == true &&
                        store['credentialInvalid'] != true) ...[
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
          if (id != null &&
              selectedStore?['enabled'] == true &&
              selectedStore?['configured'] == true &&
              selectedStore?['credentialInvalid'] != true)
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
                        bundled && !catalogOnly && items.isNotEmpty;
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
                            subtitle: product['canDownload'] == false
                                ? '${product.field('id')} · ${t.console.catalogOnly}'
                                : product.field('id'),
                            actions: [
                              if (selectedStore?['canListUploads'] == true)
                                ActionButton(
                                  t.console.uploads,
                                  Icons.folder_open,
                                  () => uploads(id, product),
                                ),
                              if (!catalogOnly &&
                                  product['canDownload'] != false)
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

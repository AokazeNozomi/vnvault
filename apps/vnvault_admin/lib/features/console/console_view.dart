import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/admin.dart';
import '../../core/translations.g.dart';
import 'console_controller.dart';
import 'extensions.dart';
import 'jobs.dart';
import 'library.dart';
import 'keys.dart';
import 'storage.dart';
import 'widgets.dart';

enum Section {
  overview(Icons.space_dashboard_outlined),
  library(Icons.library_books_outlined),
  extensions(Icons.extension_outlined),
  stores(Icons.storefront_outlined),
  sessions(Icons.desktop_windows_outlined),
  jobs(Icons.pending_actions_outlined),
  storage(Icons.storage_outlined),
  keys(Icons.vpn_key_outlined);

  const Section(this.icon);
  final IconData icon;
  String get label => switch (this) {
    overview => t.console.overview,
    library => t.console.library,
    extensions => t.console.extensions,
    stores => t.console.stores,
    sessions => t.console.sessions,
    jobs => t.console.jobs,
    storage => t.console.storage,
    keys => t.console.keys,
  };
}

class ConsoleView extends ConsumerStatefulWidget {
  const ConsoleView({required this.username, required this.logout, super.key});
  final String username;
  final Future<void> Function() logout;
  @override
  ConsumerState<ConsoleView> createState() => _ConsoleState();
}

class _ConsoleState extends ConsumerState<ConsoleView> {
  Section selected = Section.overview;
  void select(Section page) => setState(() => selected = page);
  void refresh() {
    ref.invalidate(overviewProvider);
    ref.invalidate(gamesProvider);
    ref.invalidate(detailsProvider);
    ref.invalidate(extensionsProvider);
    ref.invalidate(repositoryProvider);
    ref.invalidate(storeProvider);
    ref.invalidate(keysProvider);
    ref.invalidate(inboxProvider);
  }

  Widget menu(bool compact) => Material(
    color: ink,
    child: SafeArea(
      child: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        children: [
          const Padding(
            padding: EdgeInsets.only(left: 10),
            child: Brand(inverse: true),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 36, 12, 12),
            child: Text(
              'ADMINISTRATION',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.4,
                color: Color(0xffabd0c8),
              ),
            ),
          ),
          for (final page in Section.values)
            Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: ListTile(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
                selected: selected == page,
                selectedTileColor: const Color(0xff24534f),
                selectedColor: const Color(0xffabf3cf),
                textColor: Colors.white,
                iconColor: const Color(0xffc5deda),
                leading: Icon(page.icon, size: 21),
                title: Text(
                  page.label,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
                onTap: () {
                  if (compact) Navigator.pop(context);
                  select(page);
                },
              ),
            ),
          const Divider(height: 36, color: Color(0xff416369)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(
              widget.username,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xffb8d9d1),
              alignment: Alignment.centerLeft,
            ),
            onPressed: () async {
              try {
                await widget.logout();
              } on Object catch (e) {
                if (mounted) notify(context, reason(e), error: true);
              }
            },
            icon: const Icon(Icons.logout, size: 18),
            label: Text(t.console.signOut),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 840;
    final gap = compact ? 16.0 : 32.0;
    return Scaffold(
      drawer: compact ? Drawer(child: menu(true)) : null,
      body: Row(
        children: [
          if (!compact) SizedBox(width: 242, child: menu(false)),
          Expanded(
            child: SafeArea(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1300),
                  child: Column(
                    children: [
                      Padding(
                        padding: EdgeInsets.fromLTRB(gap, 22, gap, 20),
                        child: Row(
                          children: [
                            if (compact) const DrawerButton(),
                            Expanded(
                              child: Text(
                                selected.label,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: compact ? 22 : 30,
                                  letterSpacing: -.6,
                                ),
                              ),
                            ),
                            IconButton(
                              onPressed: refresh,
                              tooltip: t.console.refresh,
                              icon: const Icon(Icons.refresh),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: SingleChildScrollView(
                          key: ValueKey(selected),
                          padding: EdgeInsets.symmetric(
                            horizontal: gap,
                            vertical: 4,
                          ),
                          child: switch (selected) {
                            Section.library => const LibraryView(),
                            Section.keys => const KeyView(),
                            Section.extensions => const ExtensionView(),
                            Section.stores => const StoreView(),
                            Section.storage => const StorageView(),
                            _ => Fetch(
                              ref.watch(overviewProvider),
                              () => ref.invalidate(overviewProvider),
                              (data) => _Overview(selected, data, select),
                            ),
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Overview extends ConsumerWidget {
  const _Overview(this.section, this.data, this.select);
  final Section section;
  final Json data;
  final ValueChanged<Section> select;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final storage = data['storage'] as Json? ?? const {};
    final jobs = data.rows('jobs');
    final hosts = data.rows('hosts');
    final sessions = data.rows('sessions');
    final home = section == Section.overview;
    final metrics = <Section, int>{
      Section.sessions: sessions.length,
      Section.jobs: jobs.length,
      Section.stores: data.rows('stores').length,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (home) ...[
          LayoutBuilder(
            builder: (context, box) {
              final columns = box.maxWidth >= 630 ? 3 : 1;
              return Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final item in metrics.entries)
                      SizedBox(
                        width: (box.maxWidth - (columns - 1) * 12) / columns,
                        child: Material(
                          color: item.key == Section.sessions
                              ? ink
                              : Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: const BorderSide(color: border),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => select(item.key),
                            child: Padding(
                              padding: const EdgeInsets.all(20),
                              child: Row(
                                children: [
                                  Icon(
                                    item.key.icon,
                                    color: item.key == Section.sessions
                                        ? const Color(0xffa0eacd)
                                        : green,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      item.key == Section.sessions
                                          ? 'Sessions'
                                          : item.key.label,
                                      style: TextStyle(
                                        color: item.key == Section.sessions
                                            ? Colors.white
                                            : secondary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    item.value.toString(),
                                    style: TextStyle(
                                      fontSize: 26,
                                      fontWeight: FontWeight.w700,
                                      color: item.key == Section.sessions
                                          ? Colors.white
                                          : ink,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
          Pane(
            t.console.storage,
            children: [
              RecordRow(
                'Library',
                icon: Icons.storage_outlined,
                subtitle:
                    '${sizeLabel(storage['bytes'])} capacity · ${sizeLabel(storage['freeBytes'])} free',
                actions: [
                  ActionButton(
                    t.console.library,
                    Icons.arrow_forward,
                    () async => select(Section.library),
                  ),
                  ActionButton(
                    t.console.inbox,
                    Icons.inventory_2_outlined,
                    () async => select(Section.storage),
                  ),
                ],
              ),
            ],
          ),
        ],
        if (home || section == Section.sessions) ...[
          Pane(
            'Streaming hosts',
            subtitle: 'Provisioned through the server configuration.',
            children: [
              if (hosts.isEmpty) const Text('No hosts registered.'),
              for (final row in hosts)
                RecordRow(
                  row.field('name', row.field('id')),
                  icon: Icons.dns_outlined,
                  subtitle: row.field('status'),
                ),
            ],
          ),
          Pane(
            'Sessions',
            children: [
              if (sessions.isEmpty) const Text('No open sessions.'),
              for (final row in sessions)
                RecordRow(
                  row.field('title', row.field('id')),
                  icon: Icons.cast,
                  subtitle: row.field('state'),
                  actions: [
                    for (final op in [Operation.detach, Operation.stop])
                      ActionButton(
                        op == Operation.stop ? 'Stop' : 'Detach',
                        op == Operation.stop
                            ? Icons.stop_circle_outlined
                            : Icons.link_off,
                        () async {
                          if (!await confirm(
                            context,
                            op == Operation.stop
                                ? 'Stop session'
                                : 'Detach controller',
                            [
                              row.field('title', row.field('id')),
                              op == Operation.stop
                                  ? 'The game will close. Unsaved progress may be lost.'
                                  : 'The controller will lose access.',
                            ].join('\n\n'),
                          )) {
                            return;
                          }
                          if (!context.mounted) return;
                          final result = await ref
                              .read(backendProvider)
                              .execute(op, {
                                'id': row['id'],
                                'generation': row['generation'],
                              })
                              .whenComplete(() {
                                if (context.mounted) {
                                  ref.invalidate(overviewProvider);
                                }
                              });
                          if (!context.mounted) return;
                          notify(
                            context,
                            result.field('message', 'Session updated.'),
                          );
                        },
                        destructive: op == Operation.stop,
                      ),
                  ],
                ),
            ],
          ),
        ],
        if (home || section == Section.jobs)
          Pane(
            home ? 'Recent jobs' : t.console.jobHistory,
            subtitle: home ? 'Refreshes every 15 seconds.' : t.console.jobHelp,
            children: [
              if (jobs.isEmpty) Text(t.console.jobEmpty),
              for (final job in jobs.take(home ? 5 : jobs.length))
                JobRow(job, key: ValueKey(job['id'] ?? job)),
            ],
          ),
      ],
    );
  }
}

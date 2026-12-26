import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/translations.g.dart';
import '../features/extensions/extensions_controller.dart';
import '../features/extensions/extensions_view.dart';
import '../features/keys/keys_controller.dart';
import '../features/keys/keys_view.dart';
import '../features/library/library_controller.dart';
import '../features/library/library_view.dart';
import '../features/overview/overview_controller.dart';
import '../features/overview/overview_view.dart';
import '../features/storage/storage_controller.dart';
import '../features/storage/storage_view.dart';
import '../features/stores/stores_controller.dart';
import '../features/stores/stores_view.dart';
import 'ui/admin_chrome.dart';
import 'ui/admin_dialogs.dart';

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
    overview => t.common.overview,
    library => t.common.library,
    extensions => t.common.extensions,
    stores => t.common.stores,
    sessions => t.common.sessions,
    jobs => t.common.jobs,
    storage => t.common.storage,
    keys => t.common.keys,
  };
}

class ConsoleShell extends ConsumerStatefulWidget {
  const ConsoleShell({required this.username, required this.logout, super.key});
  final String username;
  final Future<void> Function() logout;

  @override
  ConsumerState<ConsoleShell> createState() => _ConsoleShellState();
}

class _ConsoleShellState extends ConsumerState<ConsoleShell> {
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
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 36, 12, 12),
            child: Text(
              t.common.administration,
              style: const TextStyle(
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
                if (mounted) notify(context, errorReason(e), error: true);
              }
            },
            icon: const Icon(Icons.logout, size: 18),
            label: Text(t.common.signOut),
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
                              tooltip: t.common.refresh,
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
                            Section.overview => OverviewView(
                              mode: OverviewMode.overview,
                              onNavigate: select,
                            ),
                            Section.sessions => OverviewView(
                              mode: OverviewMode.sessions,
                              onNavigate: select,
                            ),
                            Section.jobs => OverviewView(
                              mode: OverviewMode.jobs,
                              onNavigate: select,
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

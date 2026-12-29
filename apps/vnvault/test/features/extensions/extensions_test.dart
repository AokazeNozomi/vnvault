import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/core/session_providers.dart';
import 'package:vnvault/core/theme.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/extensions/credential_guide.dart';
import 'package:vnvault/features/extensions/credential_text.dart';
import 'package:vnvault/features/extensions/extensions_controller.dart';
import 'package:vnvault/features/settings/extensions_section.dart';
import 'package:vnvault/features/stores/stores_controller.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault_client/vnvault_client.dart';

import '../../support/admin_console_harness.dart';
import '../../support/fakes.dart';

void main() {
  testWidgets(
    'extension Edit mode gates enable/disable/remove and refreshes stores',
    (tester) async {
      final server = ConsoleHarness()
        ..includeStore = true
        ..bundledSteam = true;
      await server.pump(
        tester,
        const SingleChildScrollView(child: ExtensionsSection()),
      );
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ExtensionsSection)),
      );
      // Warm up StoresController and populate a cached catalog slice so we verify
      // automatic invalidation after disabling/enabling the store extension.
      await tester.runAsync(() async {
        await container.read(storesControllerProvider.notifier).loadStores();
        await container
            .read(storesControllerProvider.notifier)
            .selectStore('store-steam');
      });
      await tester.pumpAndSettle();
      expect(container.read(storesControllerProvider).stores, hasLength(1));
      expect(
        container
            .read(storesControllerProvider)
            .catalogs
            .containsKey('store-steam'),
        isTrue,
      );

      // Normal view hides destructive/management actions and raw 'bundled'.
      expect(find.text(t.extDisable), findsNothing);
      expect(find.text(t.remove), findsNothing);
      expect(find.textContaining('bundled'), findsNothing);
      expect(find.textContaining(t.repoBuiltIn), findsOneWidget);

      await tapAndSettle(tester, find.byKey(const ValueKey('ext-edit-installed')));
      expect(find.text(t.done), findsOneWidget);
      expect(find.text(t.extDisable), findsWidgets);
      expect(find.text(t.remove), findsWidgets);

      // Switching sub-tabs exits Edit mode automatically.
      await tapAndSettle(tester, find.byKey(const ValueKey('ext-subtab-browse')));
      await tapAndSettle(
        tester,
        find.byKey(const ValueKey('ext-subtab-installed')),
      );
      expect(find.text(t.extDisable), findsNothing);
      expect(find.text(t.remove), findsNothing);

      // Re-enter Edit mode and disable the first metadata extension (VNDB).
      await tapAndSettle(tester, find.byKey(const ValueKey('ext-edit-installed')));
      await tapAndSettle(tester, find.text(t.extDisable).last);
      expect(server.enabled, isFalse);
      expect(find.text(t.extEnable), findsWidgets);
      // Disabling the store extension clears both stores and its cached catalog slice.
      expect(container.read(storesControllerProvider).stores, isEmpty);
      expect(
        container
            .read(storesControllerProvider)
            .catalogs
            .containsKey('store-steam'),
        isFalse,
      );
      await tapAndSettle(tester, find.text(t.extEnable).last);
      expect(server.enabled, isTrue);
      expect(container.read(storesControllerProvider).stores, hasLength(1));

      // Re-populate the store catalog slice and verify explicit invalidation.
      await tester.runAsync(
        () => container
            .read(storesControllerProvider.notifier)
            .selectStore('store-steam'),
      );
      await tester.pumpAndSettle();
      expect(
        container
            .read(storesControllerProvider)
            .catalogs
            .containsKey('store-steam'),
        isTrue,
      );
      await tester.runAsync(
        () => container.read(storesControllerProvider.notifier).loadStores(),
      );
      container
          .read(storesControllerProvider.notifier)
          .invalidateStore('store-steam');
      expect(
        container
            .read(storesControllerProvider)
            .catalogs
            .containsKey('store-steam'),
        isFalse,
      );

      // Account ID set change in loadStores() prunes stale cached catalog slices.
      server.storeAccounts = [
        {'id': 'main', 'label': 'Main', 'configured': true},
      ];
      await tester.runAsync(() async {
        await container.read(storesControllerProvider.notifier).loadStores();
        await container
            .read(storesControllerProvider.notifier)
            .selectStore('store-steam');
      });
      expect(
        container
            .read(storesControllerProvider)
            .catalogs
            .containsKey('store-steam'),
        isTrue,
      );
      server.storeAccounts = [
        {'id': 'alt', 'label': 'Alt', 'configured': true},
      ];
      await tester.runAsync(
        () => container.read(storesControllerProvider.notifier).loadStores(),
      );
      expect(
        container
            .read(storesControllerProvider)
            .catalogs
            .containsKey('store-steam'),
        isFalse,
      );
      expect(
        server.operations
            .where((op) => op.$1 == 'configureApproved')
            .map((op) => op.$2),
        [
          for (final action in ['disable', 'enable'])
            {
              'id': 'metadata-vndb',
              'action': action,
              'expectedApproval': server.approval,
              'expectedRevision': server.revision,
            },
        ],
      );
    },
  );

  testWidgets(
    'a stale removal confirmation preserves a replaced installation and keeps full third-party URL',
    (tester) async {
      final server = ConsoleHarness();
      await server.pump(
        tester,
        const SingleChildScrollView(child: ExtensionsSection()),
      );
      await tapAndSettle(tester, find.byKey(const ValueKey('ext-edit-installed')));
      await tapAndSettle(tester, find.text(t.remove));
      expect(
        find.textContaining('https://catalog.example/index.json'),
        findsOneWidget,
      );
      server.revision = 'e' * 64;
      await tapAndSettle(tester, inDialog(find.text(t.extRemoveTitle)).last);
      expect(server.installed, isTrue);
      expect(
        find.textContaining('Review the current installation'),
        findsOneWidget,
      );
      expect(
        server.operations.where((op) => op.$1 == 'configureApproved').single.$2,
        {
          'id': 'metadata-vndb',
          'action': 'remove',
          'expectedApproval': 'a' * 64,
          'expectedRevision': 'd' * 64,
        },
      );
      await tapAndSettle(tester, find.text(t.remove));
      await tapAndSettle(tester, inDialog(find.text(t.extRemoveTitle)).last);
      expect(server.installed, isFalse);
      expect(find.text(t.remove), findsNothing);
    },
  );

  testWidgets(
    'missing review info surfaces localized AdminMessageException message',
    (tester) async {
      final server = ConsoleHarness()..approval = '';
      await server.pump(
        tester,
        const SingleChildScrollView(child: ExtensionsSection()),
      );
      await tapAndSettle(tester, find.byKey(const ValueKey('ext-edit-installed')));
      await tapAndSettle(tester, find.text(t.extDisable));
      expect(find.text(t.extMissingReview), findsOneWidget);
      expect(
        server.operations.where((op) => op.$1 == 'configureApproved'),
        isEmpty,
      );
    },
  );

  testWidgets('metadata export stays obscured', (tester) async {
    final server = ConsoleHarness()
      ..includeMetadataExport = true
      ..available = false;
    await server.pump(
      tester,
      const SingleChildScrollView(child: ExtensionsSection()),
    );
    await tapAndSettle(tester, find.text(t.importMetadata));
    expect(
      tester.widget<TextField>(find.byType(TextField)).obscureText,
      isTrue,
    );
    await tester.enterText(
      find.byType(TextField),
      '[{"id":123,"gamename":"Example"}]',
    );
    await tapAndSettle(tester, find.text(t.confirm));
    expect(find.text(t.replaceMetadata), findsNothing);
    await tapAndSettle(tester, find.byKey(const ValueKey('ext-edit-installed')));
    expect(find.text(t.replaceMetadata), findsOneWidget);
    expect(find.text(t.disconnect), findsWidgets);
  });

  testWidgets(
    'Browse installs Built-in extension with Built-in trust label and inline Update/Update all work',
    (tester) async {
      final server = ConsoleHarness();
      await server.pump(
        tester,
        const SingleChildScrollView(child: ExtensionsSection()),
      );
      await tapAndSettle(tester, find.byKey(const ValueKey('ext-subtab-browse')));
      expect(find.text('bundled'), findsNothing);
      await tapAndSettle(tester, find.text(t.install));
      expect(
        find.textContaining('Credential destination · example.org'),
        findsOneWidget,
      );
      expect(inDialog(find.textContaining(t.repoBuiltIn)), findsOneWidget);
      expect(inDialog(find.textContaining('bundled')), findsNothing);
      expect(server.includeSource, isFalse);
      await tapAndSettle(
        tester,
        inDialog(find.text(t.extInstallTitle(action: t.install))).last,
      );
      expect(
        server.operations.where((op) => op.$1 == 'installApproved').single.$2,
        {
          'id': 'metadata-new',
          'url': 'bundled',
          'expectedDigest': 'b' * 64,
          'expectedApproval': 'a' * 64,
          'expectedRevision': null,
        },
      );
      expect(server.includeSource, isTrue);
      expect(find.text(t.installed), findsWidgets);

      // Bump approval so inline Update + Update all surface on Installed tab.
      server.approval = 'c' * 64;
      final container = ProviderScope.containerOf(
        tester.element(find.byType(ExtensionsSection)),
      );
      container.invalidate(extensionCatalogProvider);
      await tester.pumpAndSettle();
      await tapAndSettle(
        tester,
        find.byKey(const ValueKey('ext-subtab-installed')),
      );
      expect(find.byKey(const ValueKey('ext-update-all')), findsOneWidget);
      expect(find.text(t.extUpdate), findsOneWidget);

      await tapAndSettle(tester, find.text(t.extUpdate));
      server.revision = 'e' * 64;
      await tapAndSettle(
        tester,
        inDialog(find.text(t.extInstallTitle(action: t.extUpdate))).last,
      );
      expect(
        server.operations
            .where((op) => op.$1 == 'installApproved')
            .last
            .$2['expectedRevision'],
        'd' * 64,
      );
    },
  );

  testWidgets('Browse source filter dropdown filters repositories', (
    tester,
  ) async {
    final server = ConsoleHarness()
      ..envRepositories.add('https://env.example.org/index.json');
    await server.pump(
      tester,
      const SingleChildScrollView(child: ExtensionsSection()),
    );
    await tapAndSettle(tester, find.byKey(const ValueKey('ext-subtab-browse')));
    expect(find.text('New Metadata'), findsNWidgets(2));

    await tapAndSettle(
      tester,
      find.byKey(const ValueKey('ext-browse-source-filter')),
    );
    await tapAndSettle(tester, find.text('env.example.org').last);
    expect(find.text('New Metadata'), findsOneWidget);
    expect(find.textContaining('env.example.org'), findsWidgets);

    // Switching back to All repositories restores both entries.
    await tapAndSettle(
      tester,
      find.byKey(const ValueKey('ext-browse-source-filter')),
    );
    await tapAndSettle(tester, find.text(t.repoAllSources).last);
    expect(find.text('New Metadata'), findsNWidgets(2));
  });

  testWidgets('failing third-party repo is isolated from healthy repo in Installed and Browse', (
    tester,
  ) async {
    final server = ConsoleHarness()
      ..installed = false
      ..envRepositories.add('https://broken.example.org/index.json')
      ..extraExtensions.add({
        'id': 'store-jast',
        'name': 'JAST USA',
        'version': '2.0.0',
        'repository': 'bundled',
        'approval': '1' * 64,
        'revision': 'r' * 64,
        'authHost': 'app.jaststore.com',
        'enabled': true,
        'configured': true,
        'kind': 'store',
      });
    final client = _CustomRepoClient(
      server,
      repoResponseByUrl: {
        'bundled': jsonEncode({
          'extensions': [
            {
              'id': 'store-jast',
              'name': 'JAST USA',
              'kind': 'store',
              'version': '2.1.0',
              'sha256': 'b' * 64,
              'approval': 'a' * 64,
              'authHost': 'app.jaststore.com',
              'hosts': const ['app.jaststore.com'],
            },
          ],
        }),
      },
      throwForRepo: 'https://broken.example.org/index.json',
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      TranslationProvider(
        child: ProviderScope(
          overrides: [
            hasServerConnectionProvider.overrideWithValue(true),
            isAdminProvider.overrideWithValue(true),
            connectionProvider.overrideWithValue(
              FakeLibraryConnection(online: true, client: client),
            ),
          ],
          child: MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            home: const Scaffold(
              body: SingleChildScrollView(child: ExtensionsSection()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Healthy bundled update still surfaces on Installed despite broken third-party repo.
    expect(find.byKey(const ValueKey('ext-update-all')), findsOneWidget);
    await tapAndSettle(tester, find.byKey(const ValueKey('ext-subtab-browse')));
    expect(find.text('broken.example.org'), findsOneWidget);
    expect(find.text(t.retry), findsOneWidget);
    expect(find.text('JAST USA'), findsOneWidget);
  });

  testWidgets(
    'Update all confirms multiple outdated extensions and applies sequentially',
    (tester) async {
      final server = ConsoleHarness()
        ..installed = false
        ..envRepositories.add('https://third.example.org/index.json')
        ..extraExtensions.addAll([
          {
            'id': 'store-jast',
            'name': 'JAST USA',
            'version': '2.0.0',
            'repository': 'bundled',
            'approval': '1' * 64,
            'revision': 'r' * 64,
            'authHost': 'app.jaststore.com',
            'enabled': true,
            'configured': true,
            'kind': 'store',
          },
          {
            'id': 'metadata-new',
            'name': 'New Metadata',
            'version': '1.0.0',
            'repository': 'https://third.example.org/index.json',
            'approval': '2' * 64,
            'revision': 's' * 64,
            'authHost': 'example.org',
            'enabled': true,
            'configured': false,
            'kind': 'metadata',
          },
        ]);
      final client = _CustomRepoClient(
        server,
        repoResponseByUrl: {
          'bundled': jsonEncode({
            'extensions': [
              {
                'id': 'store-jast',
                'name': 'JAST USA',
                'kind': 'store',
                'version': '2.1.0',
                'sha256': 'b' * 64,
                'approval': 'a' * 64,
                'authHost': 'app.jaststore.com',
                'hosts': const ['app.jaststore.com'],
              },
            ],
          }),
          'https://third.example.org/index.json': jsonEncode({
            'extensions': [
              {
                'id': 'metadata-new',
                'name': 'New Metadata',
                'kind': 'metadata',
                'version': '1.1.0',
                'sha256': 'c' * 64,
                'approval': 'a' * 64,
                'authHost': 'example.org',
                'hosts': const ['example.org'],
              },
            ],
          }),
        },
      );
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 900);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        TranslationProvider(
          child: ProviderScope(
            overrides: [
              hasServerConnectionProvider.overrideWithValue(true),
              isAdminProvider.overrideWithValue(true),
              connectionProvider.overrideWithValue(
                FakeLibraryConnection(online: true, client: client),
              ),
            ],
            child: MaterialApp(
              theme: buildAppTheme(Brightness.dark),
              home: const Scaffold(
                body: SingleChildScrollView(child: ExtensionsSection()),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tapAndSettle(tester, find.byKey(const ValueKey('ext-update-all')));
      expect(
        inDialog(find.text(t.extUpdateAllTitle(count: 2))),
        findsWidgets,
      );
      expect(inDialog(find.textContaining('store-jast 2.1.0')), findsOneWidget);
      expect(
        inDialog(find.textContaining('https://third.example.org/index.json')),
        findsOneWidget,
      );
      expect(
        inDialog(find.textContaining('metadata-new 1.1.0')),
        findsOneWidget,
      );
      await tapAndSettle(
        tester,
        inDialog(find.text(t.extUpdateAllTitle(count: 2))).last,
      );
      final installs = server.operations
          .where((op) => op.$1 == 'installApproved')
          .map((op) => op.$2)
          .toList();
      expect(installs, [
        {
          'url': 'bundled',
          'id': 'store-jast',
          'expectedDigest': 'b' * 64,
          'expectedApproval': 'a' * 64,
          'expectedRevision': 'r' * 64,
        },
        {
          'url': 'https://third.example.org/index.json',
          'id': 'metadata-new',
          'expectedDigest': 'c' * 64,
          'expectedApproval': 'a' * 64,
          'expectedRevision': 's' * 64,
        },
      ]);
      expect(find.text(t.extUpdatedNotice(count: 2)), findsOneWidget);

      // Partial failure reports both updated count and failed extension ID.
      server.operations.clear();
      client.failInstallId = 'metadata-new';
      await tapAndSettle(tester, find.byKey(const ValueKey('ext-update-all')));
      await tapAndSettle(
        tester,
        inDialog(find.text(t.extUpdateAllTitle(count: 2))).last,
      );
      expect(find.textContaining('metadata-new'), findsWidgets);
      expect(find.textContaining('Updated 1'), findsOneWidget);
    },
  );

  testWidgets(
    'bundled extension dialogs show instructions and open official HTTPS links only',
    (tester) async {
      final server = ConsoleHarness()
        ..installed = false
        ..includeMetadataExport = true
        ..available = false
        ..extraExtensions.addAll([
          {
            'id': 'metadata-vndb',
            'name': 'VNDB',
            'version': '1.1.0',
            'repository': 'bundled',
            'approval': 'a' * 64,
            'revision': 'd' * 64,
            'authHost': 'api.vndb.org',
            'enabled': true,
            'configured': false,
            'kind': 'metadata',
          },
          {
            'id': 'metadata-steamgriddb',
            'name': 'SteamGridDB',
            'version': '1.0.0',
            'repository': 'bundled',
            'approval': 'a' * 64,
            'revision': 'd' * 64,
            'authHost': 'www.steamgriddb.com',
            'enabled': true,
            'configured': false,
            'kind': 'metadata',
          },
        ]);
      await server.pump(
        tester,
        const SingleChildScrollView(child: ExtensionsSection()),
      );

      await tapAndSettle(tester, find.text(t.extApiKeyButton).first);
      expect(inDialog(find.text(t.vndbCredentialHelp)), findsOneWidget);
      expect(inDialog(find.textContaining(t.repoBuiltIn)), findsOneWidget);
      await tapAndSettle(
        tester,
        inDialog(
          find.byKey(const ValueKey('credential-link-https://vndb.org/u/tokens')),
        ),
      );
      expect(server.openedUrls.last, 'https://vndb.org/u/tokens');
      await tapAndSettle(tester, inDialog(find.text(t.cancel)));

      await tapAndSettle(tester, find.text(t.extApiKeyButton).last);
      expect(inDialog(find.text(t.steamGridDbCredentialHelp)), findsOneWidget);
      await tapAndSettle(
        tester,
        inDialog(
          find.byKey(
            const ValueKey(
              'credential-link-https://www.steamgriddb.com/profile/preferences/api',
            ),
          ),
        ),
      );
      expect(
        server.openedUrls.last,
        'https://www.steamgriddb.com/profile/preferences/api',
      );
      await tapAndSettle(tester, inDialog(find.text(t.cancel)));

      await tapAndSettle(tester, find.text(t.importMetadata));
      expect(inDialog(find.text(t.erogamescapeExportHelp)), findsOneWidget);
      await tapAndSettle(
        tester,
        inDialog(
          find.byKey(
            const ValueKey(
              'credential-link-https://erogamescape.org/~ap2/ero/toukei_kaiseki/sql_for_erogamer_tablelist.php',
            ),
          ),
        ),
      );
      expect(
        server.openedUrls.last,
        'https://erogamescape.org/~ap2/ero/toukei_kaiseki/sql_for_erogamer_tablelist.php',
      );
      await tapAndSettle(tester, inDialog(find.text(t.cancel)));
    },
  );

  testWidgets(
    'non-bundled extension with matching ID hides bundled guide and CredentialGuideCard filters non-HTTPS links',
    (tester) async {
      final server = ConsoleHarness()
        ..installed = false
        ..extraExtensions.add({
          'id': 'metadata-vndb',
          'name': 'Custom VNDB',
          'version': '1.0.0',
          'repository': 'https://third.example/index.json',
          'approval': 'a' * 64,
          'revision': 'd' * 64,
          'authHost': 'api.vndb.org',
          'enabled': true,
          'configured': false,
          'kind': 'metadata',
        });
      await server.pump(
        tester,
        const SingleChildScrollView(child: ExtensionsSection()),
      );
      await tapAndSettle(tester, find.text(t.extApiKeyButton));
      expect(inDialog(find.text(t.vndbCredentialHelp)), findsNothing);
      expect(inDialog(find.text(t.bearerCredentialLabel)), findsOneWidget);
      expect(
        inDialog(find.textContaining('https://third.example/index.json')),
        findsOneWidget,
      );
      await tapAndSettle(tester, inDialog(find.text(t.cancel)));

      await server.pump(
        tester,
        const CredentialGuideCard(
          CredentialGuide(
            instructions: 'Guide test',
            links: [
              CredentialGuideLink(label: 'HTTP', url: 'http://insecure.example'),
              CredentialGuideLink(label: 'JS', url: 'javascript:alert(1)'),
              CredentialGuideLink(
                label: 'UserInfo',
                url: 'https://user:pass@example.org',
              ),
              CredentialGuideLink(label: 'Valid', url: 'https://safe.example/doc'),
            ],
          ),
        ),
      );
      expect(find.text('HTTP'), findsNothing);
      expect(find.text('JS'), findsNothing);
      expect(find.text('UserInfo'), findsNothing);
      expect(find.text('Valid'), findsOneWidget);
      await tapAndSettle(tester, find.text('Valid'));
      expect(server.openedUrls, ['https://safe.example/doc']);
    },
  );

  testWidgets(
    'Repositories tab previews index, approves hosts, gates Remove behind Edit mode, and displays Built-in',
    (tester) async {
      final server = ConsoleHarness()
        ..envRepositories.add('https://env.example.org/index.json');
      await server.pump(
        tester,
        const SingleChildScrollView(child: ExtensionsSection()),
      );
      await tapAndSettle(tester, find.byKey(const ValueKey('ext-subtab-repos')));

      expect(find.text(t.repoBuiltIn), findsOneWidget);
      expect(find.textContaining('bundled'), findsNothing);
      expect(find.textContaining(t.repoSourceEnv), findsOneWidget);
      expect(find.byKey(const ValueKey('remove-repository-button')), findsNothing);

      // Open Add repository dialog and validate invalid HTTP and %5c URLs first.
      await tapAndSettle(tester, find.byKey(const ValueKey('add-repository-button')));
      await tester.enterText(
        find.byKey(const ValueKey('add-repo-url-field')),
        'http://insecure.example.org/index.json',
      );
      await tapAndSettle(tester, find.byKey(const ValueKey('add-repo-preview-button')));
      expect(inDialog(find.text(t.repoUrlInvalid)), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('add-repo-url-field')),
        'https://community.example.org/%5cfoo/index.json',
      );
      await tapAndSettle(tester, find.byKey(const ValueKey('add-repo-preview-button')));
      expect(inDialog(find.text(t.repoUrlInvalid)), findsOneWidget);

      // Valid HTTPS index.json URL advances to review step.
      const uiUrl = 'https://community.example.org/index.json';
      await tester.enterText(
        find.byKey(const ValueKey('add-repo-url-field')),
        uiUrl,
      );
      await tapAndSettle(tester, find.byKey(const ValueKey('add-repo-preview-button')));
      expect(inDialog(find.text(t.repoReviewTitle)), findsOneWidget);
      expect(inDialog(find.textContaining('Community')), findsOneWidget);
      expect(
        inDialog(find.text('api.community.example (${t.repoHostNew})')),
        findsOneWidget,
      );

      // Going Back clears extra hosts so stale entries do not carry over.
      await tester.enterText(
        find.byKey(const ValueKey('add-repo-extra-hosts-field')),
        'stale.community.example',
      );
      await tapAndSettle(tester, inDialog(find.text(t.back)));
      await tapAndSettle(tester, find.byKey(const ValueKey('add-repo-preview-button')));
      expect(
        tester
            .widget<TextFormField>(
              find.byKey(const ValueKey('add-repo-extra-hosts-field')),
            )
            .controller!
            .text,
        isEmpty,
      );

      await tester.enterText(
        find.byKey(const ValueKey('add-repo-extra-hosts-field')),
        'cdn.community.example',
      );
      await tapAndSettle(tester, find.byKey(const ValueKey('add-repo-confirm-button')));
      expect(find.text(t.repoAddedNotice), findsOneWidget);
      expect(server.addedRepositories, hasLength(1));
      expect(
        server.operations.where((op) => op.$1 == 'addRepository').single.$2,
        {
          'url': uiUrl,
          'hosts': ['api.community.example', 'cdn.community.example'],
        },
      );
      expect(find.textContaining(t.repoSourceUi), findsOneWidget);
      expect(
        find.textContaining(
          t.repoHostsLine(hosts: 'api.community.example, cdn.community.example'),
        ),
        findsOneWidget,
      );

      // Remove button is hidden until Edit mode is enabled.
      expect(find.byKey(const ValueKey('remove-repository-button')), findsNothing);
      await tapAndSettle(tester, find.byKey(const ValueKey('ext-edit-repos')));

      // repository_in_use maps to localized message and preserves repo.
      server.rejectRemoveRepositoryError = 'repository_in_use';
      await tapAndSettle(tester, find.byKey(const ValueKey('remove-repository-button')));
      expect(inDialog(find.textContaining(uiUrl)), findsOneWidget);
      await tapAndSettle(tester, inDialog(find.text(t.removeRepositoryTitle)).last);
      expect(find.text(t.repoInUseError), findsOneWidget);
      expect(server.addedRepositories, hasLength(1));

      // Selecting the UI-added repo in Browse then removing it falls back cleanly.
      await tapAndSettle(tester, find.byKey(const ValueKey('ext-subtab-browse')));
      await tapAndSettle(
        tester,
        find.byKey(const ValueKey('ext-browse-source-filter')),
      );
      await tapAndSettle(tester, find.text('community.example.org').last);
      await tapAndSettle(tester, find.byKey(const ValueKey('ext-subtab-repos')));
      await tapAndSettle(tester, find.byKey(const ValueKey('ext-edit-repos')));

      // Clearing error allows removal.
      server.rejectRemoveRepositoryError = null;
      await tapAndSettle(tester, find.byKey(const ValueKey('remove-repository-button')));
      await tapAndSettle(tester, inDialog(find.text(t.removeRepositoryTitle)).last);
      expect(server.addedRepositories, isEmpty);
      expect(find.text(t.repoRemovedNotice), findsOneWidget);
      await tapAndSettle(tester, find.byKey(const ValueKey('ext-subtab-browse')));
      expect(find.text(t.repoAllSources), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Add repository button is disabled when offline', (tester) async {
    final server = ConsoleHarness();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      TranslationProvider(
        child: ProviderScope(
          overrides: [
            hasServerConnectionProvider.overrideWithValue(true),
            isAdminProvider.overrideWithValue(true),
            connectionProvider.overrideWithValue(
              FakeLibraryConnection(online: false, client: server.client),
            ),
          ],
          child: MaterialApp(
            theme: buildAppTheme(Brightness.light),
            darkTheme: buildAppTheme(Brightness.dark),
            themeMode: ThemeMode.dark,
            home: const Scaffold(
              body: SingleChildScrollView(child: ExtensionsSection()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapAndSettle(tester, find.byKey(const ValueKey('ext-subtab-repos')));
    final button = tester.widget<FilledButton>(
      find.byKey(const ValueKey('add-repository-button')),
    );
    expect(button.onPressed, isNull);
  });
}

class _CustomRepoClient extends FakeConsoleClient {
  _CustomRepoClient(
    super.harness, {
    required this.repoResponseByUrl,
    this.throwForRepo,
  });

  final Map<String, String> repoResponseByUrl;
  final String? throwForRepo;
  String? failInstallId;

  @override
  EndpointAdmin get admin => _CustomAdminEndpoint(this);

  @override
  EndpointExtension get extension =>
      _CustomRepoEndpoint(harness, repoResponseByUrl, throwForRepo);
}

class _CustomAdminEndpoint extends Fake implements EndpointAdmin {
  _CustomAdminEndpoint(this.repoClient);

  final _CustomRepoClient repoClient;

  @override
  Future<String> execute(String action, String payload) async {
    if (action == 'installApproved') {
      final decoded = jsonDecode(payload) as Map<String, dynamic>;
      if (repoClient.failInstallId != null &&
          decoded['id'] == repoClient.failInstallId) {
        throw ServerpodClientBadRequest('stale_extension_review');
      }
      repoClient.harness.operations.add((action, decoded));
      return jsonEncode({});
    }
    return repoClient.harness.handleAdminExecute(action, payload);
  }
}

class _CustomRepoEndpoint extends Fake implements EndpointExtension {
  _CustomRepoEndpoint(this.harness, this.repoResponseByUrl, this.throwForRepo);

  final ConsoleHarness harness;
  final Map<String, String> repoResponseByUrl;
  final String? throwForRepo;

  @override
  Future<String> catalog() => harness.handleExtensionCatalog();
  @override
  Future<String> repository(String url) async {
    if (throwForRepo == url) throw Exception('repo unreachable');
    return repoResponseByUrl[url] ?? jsonEncode({'extensions': const <Object?>[]});
  }

  @override
  Future<String> invoke(String id, String operation, String input) =>
      harness.handleExtensionInvoke(id, operation, input);
}

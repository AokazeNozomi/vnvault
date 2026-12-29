import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/core/session_providers.dart';
import 'package:vnvault/core/theme.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/extensions/credential_guide.dart';
import 'package:vnvault/features/extensions/credential_text.dart';
import 'package:vnvault/features/settings/extensions_section.dart';
import 'package:vnvault/features/stores/stores_controller.dart';
import 'package:vnvault/i18n/strings.g.dart';

import '../../support/admin_console_harness.dart';
import '../../support/fakes.dart';

void main() {
  testWidgets('extension state refreshes after enable/disable and updates stores', (
    tester,
  ) async {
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
      container.read(storesControllerProvider).catalogs.containsKey('store-steam'),
      isTrue,
    );

    await tapAndSettle(tester, find.text(t.extDisable).first);
    expect(server.enabled, isFalse);
    expect(find.text(t.extEnable), findsWidgets);
    // Disabling the store extension clears both stores and its cached catalog slice.
    expect(container.read(storesControllerProvider).stores, isEmpty);
    expect(
      container.read(storesControllerProvider).catalogs.containsKey('store-steam'),
      isFalse,
    );
    await tapAndSettle(tester, find.text(t.extEnable).first);
    expect(server.enabled, isTrue);
    expect(container.read(storesControllerProvider).stores, hasLength(1));

    // Re-populate the store catalog slice and verify credential update invalidates it.
    await tester.runAsync(
      () => container
          .read(storesControllerProvider.notifier)
          .selectStore('store-steam'),
    );
    await tester.pumpAndSettle();
    expect(
      container.read(storesControllerProvider).catalogs.containsKey('store-steam'),
      isTrue,
    );
    await tester.runAsync(
      () => container
          .read(storesControllerProvider.notifier)
          .loadStores(),
    );
    // Explicit invalidateStore clears only the targeted slice.
    container
        .read(storesControllerProvider.notifier)
        .invalidateStore('store-steam');
    expect(
      container.read(storesControllerProvider).catalogs.containsKey('store-steam'),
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
      container.read(storesControllerProvider).catalogs.containsKey('store-steam'),
      isTrue,
    );
    server.storeAccounts = [
      {'id': 'alt', 'label': 'Alt', 'configured': true},
    ];
    await tester.runAsync(
      () => container.read(storesControllerProvider.notifier).loadStores(),
    );
    expect(
      container.read(storesControllerProvider).catalogs.containsKey('store-steam'),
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
  });

  testWidgets(
    'a stale removal confirmation preserves a replaced installation',
    (tester) async {
      final server = ConsoleHarness();
      await server.pump(
        tester,
        const SingleChildScrollView(child: ExtensionsSection()),
      );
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
    expect(find.text(t.replaceMetadata), findsOneWidget);
  });

  testWidgets(
    'installation asks for approval of a configured source and updates on approval change',
    (tester) async {
      final server = ConsoleHarness();
      await server.pump(
        tester,
        const SingleChildScrollView(child: ExtensionsSection()),
      );
      await tapAndSettle(tester, find.text('bundled'));
      await tapAndSettle(tester, find.text(t.install));
      expect(
        find.textContaining('Credential destination · example.org'),
        findsOneWidget,
      );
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
      expect(find.text(t.installed), findsOneWidget);

      server.approval = 'c' * 64;
      await tapAndSettle(tester, find.text('bundled'));
      await tapAndSettle(tester, find.text('bundled'));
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

      await tapAndSettle(tester, find.text(t.connect).first);
      expect(inDialog(find.text(t.vndbCredentialHelp)), findsOneWidget);
      await tapAndSettle(
        tester,
        inDialog(
          find.byKey(const ValueKey('credential-link-https://vndb.org/u/tokens')),
        ),
      );
      expect(server.openedUrls.last, 'https://vndb.org/u/tokens');
      await tapAndSettle(tester, inDialog(find.text(t.cancel)));

      await tapAndSettle(tester, find.text(t.connect).last);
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
      await tapAndSettle(tester, find.text(t.connect));
      expect(inDialog(find.text(t.vndbCredentialHelp)), findsNothing);
      expect(inDialog(find.text(t.bearerCredentialLabel)), findsOneWidget);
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
    'Add repository previews index, approves hosts, selects source, and removes UI-added repos',
    (tester) async {
      final server = ConsoleHarness()
        ..envRepositories.add('https://env.example.org/index.json');
      await server.pump(
        tester,
        const SingleChildScrollView(child: ExtensionsSection()),
      );

      // Env repository shows Server config badge and no Remove button.
      await tapAndSettle(tester, find.text('https://env.example.org/index.json'));
      expect(find.text(t.repoSourceEnv), findsOneWidget);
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
      expect(find.text(t.repoSourceUi), findsOneWidget);
      expect(
        find.text(t.repoHostsLine(hosts: 'api.community.example, cdn.community.example')),
        findsOneWidget,
      );

      // repository_in_use maps to localized message and preserves repo.
      server.rejectRemoveRepositoryError = 'repository_in_use';
      await tapAndSettle(tester, find.byKey(const ValueKey('remove-repository-button')));
      await tapAndSettle(tester, inDialog(find.text(t.removeRepositoryTitle)).last);
      expect(find.text(t.repoInUseError), findsOneWidget);
      expect(server.addedRepositories, hasLength(1));

      // Clearing error allows removal.
      server.rejectRemoveRepositoryError = null;
      await tapAndSettle(tester, find.byKey(const ValueKey('remove-repository-button')));
      await tapAndSettle(tester, inDialog(find.text(t.removeRepositoryTitle)).last);
      expect(server.addedRepositories, isEmpty);
      expect(find.text(t.repoRemovedNotice), findsOneWidget);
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
    final button = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('add-repository-button')),
    );
    expect(button.onPressed, isNull);
  });
}

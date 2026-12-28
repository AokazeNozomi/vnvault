import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/core/json.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/library/cover_picker_dialog.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault/ui/admin_error.dart';
import 'package:vnvault_client/vnvault_client.dart';

import '../../support/fakes.dart';

final _pixelPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
    '+A8AAQUBAScY42YAAAAASUVORK5CYII=';

class _FakeCoverServer {
  final calls = <int>[];
  final savedVersions = <String?>[];
  int? previewStatus;
  int? saveStatus;
  String? serverVersion = 'v1';
  bool includeVersion = true;

  late final connection = FakeLibraryConnection(
    online: true,
    client: _FakeClient(this),
  );

  Future<String> execute(String action, String rawPayload) async {
    final payload = decodeJsonObject(rawPayload);
    if (action == 'previewCover') {
      final index = payload['index'] as int;
      calls.add(index);
      if (previewStatus != null) {
        throw AdminStatusError(previewStatus!);
      }
      return jsonEncode({
        'index': index,
        'game': '42',
        'count': 2,
        'available': index == 1,
        if (includeVersion) 'version': serverVersion,
        if (index == 1) ...{
          'digest': 'second-$serverVersion',
          'bytes': _pixelPngBase64,
        },
      });
    }
    if (action == 'saveCover') {
      savedVersions.add(payload['version'] as String?);
      if (saveStatus != null) {
        throw AdminStatusError(saveStatus!);
      }
      return jsonEncode({'saved': true});
    }
    return jsonEncode({});
  }
}

class _FakeClient extends Fake implements Client {
  _FakeClient(this.server);
  final _FakeCoverServer server;

  @override
  EndpointAdmin get admin => _FakeAdmin(server);
}

class _FakeAdmin extends Fake implements EndpointAdmin {
  _FakeAdmin(this.server);
  final _FakeCoverServer server;

  @override
  Future<String> execute(String action, String payload) =>
      server.execute(action, payload);
}

Future<void> _waitForRatings(WidgetTester tester) async {
  for (var i = 0; i < 60 && find.byType(ChoiceChip).evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(find.byType(ChoiceChip), findsWidgets);
}

void main() {
  testWidgets('next cover stays reachable when the first cannot load', (
    tester,
  ) async {
    final server = _FakeCoverServer()..includeVersion = false;
    await tester.pumpWidget(
      TranslationProvider(
        child: ProviderScope(
          overrides: [connectionProvider.overrideWithValue(server.connection)],
          child: const MaterialApp(
            home: Scaffold(
              body: CoverPickerDialog(entryId: 7, game: '42', initialIndex: 0),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(t.coverPosition(current: 1, total: 2)), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    await tester.tap(find.byIcon(Icons.chevron_right_rounded));
    await tester.pump();
    await _waitForRatings(tester);
    expect(server.calls, [0, 1]);
    expect(find.text(t.coverPosition(current: 2, total: 2)), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNWidgets(4));
  });

  testWidgets('surfaces mapped RPC error reasons inside CoverPickerDialog', (
    tester,
  ) async {
    final server = _FakeCoverServer()..previewStatus = 403;
    await tester.pumpWidget(
      TranslationProvider(
        child: ProviderScope(
          overrides: [connectionProvider.overrideWithValue(server.connection)],
          child: const MaterialApp(
            home: Scaffold(
              body: CoverPickerDialog(
                entryId: 7,
                game: '42',
                initialIndex: 1,
                coverVersion: 'v0',
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(t.adminForbidden), findsOneWidget);
  });

  testWidgets('updates version from previewCover and recovers after conflict', (
    tester,
  ) async {
    final server = _FakeCoverServer()
      ..serverVersion = 'v2'
      ..saveStatus = 503;
    bool? dialogResult;
    await tester.pumpWidget(
      TranslationProvider(
        child: ProviderScope(
          overrides: [connectionProvider.overrideWithValue(server.connection)],
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    dialogResult = await CoverPickerDialog.show(
                      context,
                      entryId: 7,
                      game: '42',
                      initialIndex: 1,
                      coverVersion: 'v1',
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await _waitForRatings(tester);

    Future<void> tapVisible(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pump();
    }

    await tapVisible(find.byType(ChoiceChip).first);
    await tapVisible(find.byType(ChoiceChip).last);
    await tapVisible(find.widgetWithText(FilledButton, t.saveCover));
    await tester.pumpAndSettle();

    expect(server.savedVersions, ['v2']);
    expect(find.textContaining(t.adminUnavailable), findsOneWidget);
    expect(find.textContaining(t.coverConflictHint), findsOneWidget);

    server
      ..serverVersion = 'v3'
      ..saveStatus = null;
    await tapVisible(find.byTooltip(t.refresh));
    await _waitForRatings(tester);
    await tapVisible(find.byType(ChoiceChip).first);
    await tapVisible(find.byType(ChoiceChip).last);
    await tapVisible(find.widgetWithText(FilledButton, t.saveCover));
    await tester.pumpAndSettle();

    expect(server.savedVersions, ['v2', 'v3']);
    expect(dialogResult, isTrue);
  });
}

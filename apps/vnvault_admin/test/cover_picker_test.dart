import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_admin/core/json.dart';
import 'package:vnvault_admin/features/auth/admin_client.dart';
import 'package:vnvault_admin/features/auth/auth_controller.dart';
import 'package:vnvault_admin/features/library/cover_picker_dialog.dart';

import 'support/cover_test_helpers.dart';

final _origin = Uri.parse('https://console.example');

class _MockServer {
  final calls = <int>[];
  final savedVersions = <String?>[];
  int? previewStatus;
  int? saveStatus;
  String? serverVersion = 'v1';
  bool includeVersion = true;

  late final api = Admin(
    _origin,
    onExpired: () {},
    httpClient: MockClient((req) async {
      final params = jsonDecode(req.body) as Json;
      final action = params['action'] as String;
      final payload = jsonDecode(params['payload'] as String) as Json;
      http.Response rpc(Json data) => http.Response(
        jsonEncode(jsonEncode(data)),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
      if (action == 'previewCover') {
        final index = payload['index'] as int;
        calls.add(index);
        if (previewStatus != null) {
          return http.Response('error', previewStatus!);
        }
        return rpc({
          'index': index,
          'game': '42',
          'count': 2,
          'available': index == 1,
          if (includeVersion) 'version': serverVersion,
          if (index == 1) ...{
            'digest': 'second-$serverVersion',
            'bytes': oneByOnePngBase64,
          },
        });
      }
      if (action == 'saveCover') {
        savedVersions.add(payload['version'] as String?);
        if (saveStatus != null) return http.Response('error', saveStatus!);
        return rpc({'saved': true});
      }
      return http.Response('', 404);
    }),
  );
}

void main() {
  testWidgets('the next cover stays reachable when the first cannot load', (
    tester,
  ) async {
    final server = _MockServer()..includeVersion = false;
    addTearDown(server.api.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [adminClientProvider.overrideWithValue(server.api)],
        child: const MaterialApp(
          home: Scaffold(
            body: CoverPickerDialog(
              entry: 7,
              game: '42',
              index: 0,
              version: null,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Image 1 of 2'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pump();
    await waitForPreview(tester);
    expect(server.calls, [0, 1]);
    expect(find.text('Image 2 of 2'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNWidgets(4));
  });

  testWidgets('surfaces mapped RPC error reasons inside CoverPickerDialog', (
    tester,
  ) async {
    final server = _MockServer()..previewStatus = 403;
    addTearDown(server.api.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [adminClientProvider.overrideWithValue(server.api)],
        child: const MaterialApp(
          home: Scaffold(
            body: CoverPickerDialog(
              entry: 7,
              game: '42',
              index: 1,
              version: 'v0',
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('This account or browser origin does not have access.'),
      findsOneWidget,
    );
    expect(find.textContaining('Try another image or refresh.'), findsNothing);
  });

  testWidgets('updates version from previewCover and recovers after conflict', (
    tester,
  ) async {
    final server = _MockServer()
      ..serverVersion = 'v2'
      ..saveStatus = 503;
    addTearDown(server.api.close);
    bool? dialogResult;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [adminClientProvider.overrideWithValue(server.api)],
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  dialogResult = await showDialog<bool>(
                    context: context,
                    builder: (_) => const CoverPickerDialog(
                      entry: 7,
                      game: '42',
                      index: 1,
                      version: 'v1',
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    await waitForPreview(tester);

    Future<void> tapVisible(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pump();
    }

    // Select both ratings and hit Save while server returns 503.
    await tapVisible(find.byType(ChoiceChip).first);
    await tapVisible(find.byType(ChoiceChip).last);
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save cover'));
    await tester.tap(find.widgetWithText(FilledButton, 'Save cover'));
    await tester.pumpAndSettle();

    expect(server.savedVersions, ['v2']);
    expect(
      find.textContaining('Browser access is unavailable.'),
      findsOneWidget,
    );
    expect(find.textContaining('close and reload this title'), findsOneWidget);

    // Refresh preview picks up v3 and allows saving successfully.
    server
      ..serverVersion = 'v3'
      ..saveStatus = null;
    await tester.ensureVisible(find.byTooltip('Refresh cover'));
    await tester.tap(find.byTooltip('Refresh cover'));
    await tester.pump();
    await waitForPreview(tester);
    await tapVisible(find.byType(ChoiceChip).first);
    await tapVisible(find.byType(ChoiceChip).last);
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save cover'));
    await tester.tap(find.widgetWithText(FilledButton, 'Save cover'));
    await tester.pumpAndSettle();

    expect(server.savedVersions, ['v2', 'v3']);
    expect(dialogResult, isTrue);
  });
}

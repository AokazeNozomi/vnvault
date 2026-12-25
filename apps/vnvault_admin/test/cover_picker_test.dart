import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault_admin/core/admin.dart';
import 'package:vnvault_admin/features/console/console_controller.dart';
import 'package:vnvault_admin/features/console/cover_picker.dart';

class _Api extends Fake implements Admin {
  final calls = <int>[];

  @override
  Future<Json> execute(Operation action, [Json payload = const {}]) async {
    expect(action, Operation.previewCover);
    final index = payload['index'] as int;
    calls.add(index);
    return {
      'index': index,
      'game': '42',
      'count': 2,
      'available': index == 1,
      if (index == 1) ...{
        'digest': 'second',
        'bytes': 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      },
    };
  }
}

void main() {
  testWidgets('the next cover stays reachable when the first cannot load', (
    tester,
  ) async {
    final api = _Api();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [backendProvider.overrideWithValue(api)],
        child: const MaterialApp(
          home: Scaffold(
            body: CoverPicker(entry: 7, game: '42', index: 0, version: null),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Image 1 of 2'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pump();
    for (var i = 0; i < 40 && find.byType(ChoiceChip).evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(api.calls, [0, 1]);
    expect(find.text('Image 2 of 2'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNWidgets(4));
  });
}

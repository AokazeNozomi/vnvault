import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/admin_harness.dart';

void main() {
  testWidgets(
    'key creation defaults to read-only, displays secret once, and only spins after confirmation',
    (tester) async {
      final server = Harness();
      await server.open(tester);
      await tap(tester, find.text('API keys'));
      await tap(tester, find.text('Create key'));
      await tester.enterText(find.byType(TextField), 'Tablet');
      await tester.pumpAndSettle();
      await tap(tester, find.text('Create key').last);
      expect(server.issued?['scopes'], ['library.read']);
      expect(find.text('one-time-key'), findsOneWidget);
      await tap(tester, find.text('Close'));
      expect(find.text('one-time-key'), findsNothing);

      // Revoke does not spin while the confirmation dialog is open.
      final pendingRevoke = server.pendingAction = Completer<void>();
      await openDialog(tester, find.text('Revoke'));
      expect(find.byType(CircularProgressIndicator), findsNothing);
      await tester.tap(find.text('Revoke key').last);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      pendingRevoke.complete();
      await tester.pumpAndSettle();
      expect(server.issued, isNull);
      expect(find.text('No API keys issued.'), findsOneWidget);
    },
  );
}

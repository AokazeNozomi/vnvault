import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/core/preferences.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/launcher_controller.dart';
import 'package:vnvault/features/launcher/launcher_view.dart';
import 'package:vnvault/features/launcher/resume_strip_view.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/library/library_controller.dart';
import 'package:vnvault/features/library/library_model.dart';
import 'package:vnvault/features/library/library_repository.dart';
import 'package:vnvault/features/library/library_view.dart';
import 'package:vnvault/features/settings/settings_controller.dart';
import 'package:vnvault/features/work/work_controller.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault_client/vnvault_client.dart';

import '../../support/fakes.dart';

Fields _host(String name, String state, {int? entry = 1, bool online = true}) =>
    {
      'id': name,
      'name': name,
      'state': state,
      'entryId': entry,
      'generation': 'reviewed',
      'online': online,
    };

class _Play extends Fake implements EndpointPlay {
  List<Fields> data = [_host('Desk', 'suspended')];
  final actions = <String>[];
  int reads = 0;
  Completer<String>? pending;
  @override
  Future<String> hosts() async {
    reads++;
    return pending == null ? jsonEncode(data) : await pending!.future;
  }

  @override
  Future<String> control(String host, int id, String action) async {
    actions.add('$host/$id/$action');
    // Fail endpoint validation after the server has granted a lease.
    return jsonEncode({'lease': 'this-attempt', 'endpoint': 'file:///invalid'});
  }
}

class _Connection extends FakeLibraryConnection {
  _Connection()
    : super(
        online: true,
        client: FakeClient(play: _Play()),
        controlClient: FakeClient(play: _Play()),
      );

  _Play get play => client.play as _Play;
  _Play get controlPlay => controlClient.play as _Play;

  @override
  bool get closed => !online;
}

Future<void> _mount(
  WidgetTester tester,
  _Connection session, {
  bool picker = false,
  bool installed = false,
}) async {
  final novel = Novel(1, 'Juniper', 'Juniper', false, {});
  final database = FakeLibraryDatabase();
  await tester.pumpWidget(
    TranslationProvider(
      child: ProviderScope(
        key: ObjectKey(session),
        overrides: [
          connectionProvider.overrideWithValue(session),
          gameRuntimeProvider.overrideWithValue(GameRuntime()),
          libraryDatabaseProvider.overrideWithValue(database),
          saveMappingStoreProvider.overrideWithValue(database),
          settingsProvider.overrideWithBuild(
            (ref, controller) => const Preferences(),
          ),
          libraryProvider.overrideWithBuild(
            (ref, controller) async =>
                (novels: [novel], refreshing: false, stale: false),
          ),
          transfersControllerProvider.overrideWithBuild(
            (ref, controller) => (
              queue: const [],
              active: null,
              progress: null,
              downloadedBytes: null,
              totalBytes: null,
            ),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: picker
                ? LauncherView(novel: novel)
                : LibraryView(
                    installed: installed,
                    topBanner: (_, novels, revision) => ResumeStrip(
                      key: ObjectKey(session),
                      novels: novels,
                      revision: revision,
                    ),
                  ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'Resume rechecks an authorized suspension and releases the precise lease on connection failure',
    (tester) async {
      final session = _Connection();
      await _mount(tester, session);
      expect(find.text('Resume'), findsOneWidget);
      expect(find.text('Desk'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ResumeStrip),
          matching: find.text('Juniper'),
        ),
        findsOneWidget,
      );
      await tester.pump(const Duration(minutes: 2));
      expect(session.play.reads, 1);
      await tester.tap(find.text('Resume'));
      await tester.pumpAndSettle();
      expect(session.controlPlay.actions, ['Desk/1/resume:reviewed']);
      expect(session.play.actions, isEmpty);
      expect(session.leases, [
        'attach:Desk/1/this-attempt',
        'detach:this-attempt',
      ]);
      expect(find.text('Take over'), findsNothing);
    },
  );

  testWidgets(
    'Unavailable, active, mismatched and missing sessions never appear as quick resume',
    (tester) async {
      final session = _Connection();
      session.play.data = [
        _host('Other', 'suspended', entry: 5),
        _host('Away', 'suspended', online: false),
        _host('Busy', 'running'),
        _host('Connecting', 'waiting'),
        _host('Unknown', 'unknown'),
        _host('NoGame', 'suspended', entry: null),
      ];
      await _mount(tester, session);
      expect(find.text('Resume'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(ResumeStrip),
          matching: find.text('Juniper'),
        ),
        findsNothing,
      );
      session.play.data = [_host('Ready', 'suspended')];
      await tester.fling(
        find.byType(RefreshIndicator),
        const Offset(0, 300),
        1000,
      );
      await tester.pumpAndSettle();
      expect(find.text('Resume'), findsOneWidget);
      expect(session.play.reads, 2);
    },
  );

  testWidgets(
    'A suspension claimed by another client requires explicit takeover',
    (tester) async {
      final session = _Connection();
      await _mount(tester, session);
      session.play.data = [_host('Desk', 'running')];
      await tester.tap(find.text('Resume'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(FilledButton, 'Take over'), findsOneWidget);
      expect(session.controlPlay.actions, isEmpty);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(session.controlPlay.actions, isEmpty);
      expect(find.text('Resume'), findsNothing);
    },
  );

  testWidgets(
    'A claimed but unconnected session also needs a deliberate takeover',
    (tester) async {
      final session = _Connection();
      await _mount(tester, session);
      session.play.data = [_host('Desk', 'waiting')];
      await tester.tap(find.text('Resume'));
      await tester.pumpAndSettle();
      expect(session.controlPlay.actions, isEmpty);
      await tester.tap(find.widgetWithText(FilledButton, 'Take over'));
      await tester.pumpAndSettle();
      expect(session.controlPlay.actions, ['Desk/1/takeover:reviewed']);
    },
  );

  testWidgets(
    'A host reused by another game cannot be resumed from an old selection',
    (tester) async {
      final session = _Connection();
      await _mount(tester, session);
      session.play.data = [_host('Desk', 'suspended', entry: 2)];
      await tester.tap(find.text('Resume'));
      await tester.pumpAndSettle();
      expect(session.controlPlay.actions, isEmpty);
      expect(find.text('Resume'), findsNothing);
      expect(find.textContaining('session has changed'), findsOneWidget);
    },
  );

  testWidgets(
    'The picker distinguishes states and confirms before interrupting a player',
    (tester) async {
      final session = _Connection();
      session.play.data = [
        _host('Desk', 'running'),
        _host('Work', 'waiting'),
        _host('Deck', 'suspended'),
        _host('Other', 'idle', entry: null),
      ];
      await _mount(tester, session, picker: true);
      await tester.tap(find.text('Stream'));
      // The busy indicator continues animating behind the dialog.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Resume · Deck · Suspended'), findsOneWidget);
      expect(
        find.text('Take over · Work · Awaiting connection'),
        findsOneWidget,
      );
      expect(find.text('Stream · Other'), findsOneWidget);
      await tester.tap(find.text('Take over · Desk · Playing now'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(session.controlPlay.actions, isEmpty);
      await tester.tap(find.widgetWithText(FilledButton, 'Take over'));
      await tester.pumpAndSettle();
      expect(session.controlPlay.actions, ['Desk/1/takeover:reviewed']);
    },
  );

  testWidgets(
    'A late response cannot cross the lock boundary, offline and installed views skip discovery',
    (tester) async {
      final previous = _Connection();
      final pending = previous.play.pending = Completer<String>();
      await _mount(tester, previous);
      previous.online = false;
      final current = _Connection()..online = false;
      await _mount(tester, current);
      pending.complete(jsonEncode([_host('Restricted', 'suspended')]));
      await tester.pumpAndSettle();
      expect(find.text('Restricted'), findsNothing);
      expect(find.text('Resume'), findsNothing);
      expect(current.play.reads, 0);
      final installed = _Connection();
      await _mount(tester, installed, installed: true);
      expect(installed.play.reads, 0);
    },
  );
}

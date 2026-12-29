import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gstreamer_flutter/selkies_player.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';
import 'package:selkies_dart/selkies_dart.dart' show SelkiesControls;
import 'package:vnvault/app/app_shell.dart';
import 'package:vnvault/core/preferences.dart';
import 'package:vnvault/core/theme.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/launcher_controller.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/library/library_controller.dart';
import 'package:vnvault/features/library/library_model.dart';
import 'package:vnvault/features/library/library_repository.dart';
import 'package:vnvault/features/settings/settings_controller.dart';
import 'package:vnvault/features/work/work_controller.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault/main.dart';
import 'package:vnvault/ui/gamepad.dart';
import 'package:vnvault_client/vnvault_client.dart';

import '../support/fakes.dart';
import '../support/native_pad.dart';

typedef _Key = LogicalKeyboardKey;
const _desktop = TargetPlatformVariant({
  TargetPlatform.linux,
  TargetPlatform.windows,
});

class _Play extends Fake implements EndpointPlay {
  final commands = <String>[];
  Completer<String>? pending;
  @override
  Future<String> hosts() =>
      pending?.future ??
      Future.value(
        '[{"id":"desk","name":"Desk","online":true,"state":"idle"}]',
      );

  @override
  Future<String> control(String host, int id, String action) async {
    commands.add('$host/$id/$action');
    return jsonEncode({
      'lease': 'test-lease',
      'endpoint': 'wss://example.invalid/stream',
      'token': 'test',
    });
  }
}

Fields _metadata(int id) => {'id': 'v$id', 'description': 'Story $id'};

class _Library extends Fake implements EndpointLibrary {
  @override
  Future<String> details(int id) async => jsonEncode(_metadata(id));
}

class _Session extends FakeLibraryConnection {
  _Session({
    super.online = false,
    super.preferences = const Preferences(solid: true),
  }) : super(
         client: FakeClient(play: _Play(), library: _Library()),
       );

  final database = FakeLibraryDatabase();
  _Play get play => client.play as _Play;
}

Future<void> _mount(
  WidgetTester tester,
  _Session session, {
  bool installed = true,
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1280, 800);
  addTearDown(tester.view.reset);
  final library = Completer<Catalog>();
  await tester.pumpWidget(
    TranslationProvider(
      child: ProviderScope(
        key: ObjectKey(session),
        overrides: [
          connectionProvider.overrideWithValue(session),
          gameRuntimeProvider.overrideWithValue(GameRuntime()),
          libraryDatabaseProvider.overrideWithValue(session.database),
          preferencesStoreProvider.overrideWithValue(session.database),
          saveMappingStoreProvider.overrideWithValue(session.database),
          libraryProvider.overrideWithBuild(
            (ref, controller) => library.future,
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
        child: GamepadNavigation(
          child: MaterialApp(
            shortcuts: VNVault.shortcuts,
            theme: buildAppTheme(Brightness.dark),
            builder: (_, child) => GlassTheme(
              data: const GlassThemeData(),
              child: InheritedGlassSurfaceStyle(
                surfaceStyle: session.preferences.solid
                    ? GlassSurfaceStyle.solid
                    : GlassSurfaceStyle.glass,
                child: child!,
              ),
            ),
            home: AppShell(onDisconnect: () async {}),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  library.complete((
    novels: [
      for (var id = 1; id <= 12; id++)
        Novel(
          id,
          id == 3 ? 'Orchid' : 'Cedar $id',
          'title-$id',
          installed,
          _metadata(id),
        ),
    ],
    refreshing: false,
    stale: false,
  ));
  await tester.pumpAndSettle();
}

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  // Flutter's desktop test key tables have no physical controller codes.
  // Use the gamepad-capable table only to inject those logical buttons.
  const buttons = [
    _Key.gameButtonA,
    _Key.gameButtonB,
    _Key.gameButtonX,
    _Key.gameButtonY,
    _Key.gameButtonLeft1,
    _Key.gameButtonRight1,
    _Key.gameButtonSelect,
  ];
  await tester.sendKeyEvent(
    key,
    platform: buttons.contains(key) ? 'android' : null,
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 450));
  await tester.pump();
}

void main() {
  test(
    'Steam Input keeps keyboard navigation unless explicitly overridden',
    () {
      expect(nativeNavigationFor({}), isTrue);
      expect(nativeNavigationFor({'SteamAppId': '0'}), isFalse);
      expect(nativeNavigationFor({'SteamGameId': 'fixture'}), isFalse);
      expect(
        nativeNavigationFor({'VNV_GAMEPAD_NAVIGATION': 'keyboard'}),
        isFalse,
      );
      expect(
        nativeNavigationFor({
          'SteamAppId': '0',
          'VNV_GAMEPAD_NAVIGATION': 'native',
        }),
        isTrue,
      );
    },
  );

  for (final linux in [false, true]) {
    final platform = linux ? 'Linux' : 'Windows';
    testWidgets(
      '$platform native buttons navigate, search and cross sections',
      (tester) async {
        final pad = NativePad(tester, linux: linux);
        final session = _Session();
        await _mount(tester, session);
        await pad.tap('dpadRight');
        await pad.tap('a');
        expect(find.text('Story 2'), findsOneWidget);
        await pad.tap('b');
        await pad.tap('x');
        expect(tester.testTextInput.isVisible, isTrue);
        await pad.tap('b');
        expect(tester.testTextInput.isVisible, isFalse);
        await pad.tap('y');
        expect(session.database.saved, hasLength(1));
        await pad.tap('rightShoulder');
        await pad.tap('rightShoulder');
        await pad.tap('rightShoulder');
        expect(find.text('No pending downloads'), findsOneWidget);
        await pad.tap('leftShoulder');
        expect(find.text('No pending downloads'), findsNothing);
      },
      skip: !GameRuntime.supported,
    );

    testWidgets(
      '$platform held buttons do not repeat or activate in the background',
      (tester) async {
        final pad = NativePad(tester, linux: linux);
        final session = _Session();
        await _mount(tester, session);
        await pad.input('y');
        await pad.input('y');
        expect(session.database.saved, hasLength(1));
        await pad.input('disconnected');
        await pad.tap('y');
        expect(session.database.saved, hasLength(2));
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        await pad.input('y');
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await pad.input('y');
        expect(session.database.saved, hasLength(2));
        await pad.input('y', down: false);
        await pad.tap('y');
        expect(session.database.saved, hasLength(3));
        expect(HardwareKeyboard.instance.logicalKeysPressed, isEmpty);
      },
    );

    testWidgets('$platform forwards play exactly once and keeps Select local', (
      tester,
    ) async {
      final pad = NativePad(tester, linux: linux);
      final events = <String>[];
      final session = SelkiesControls(events.add)..grant(true);
      final actions = <String>[];
      await tester.pumpWidget(
        GamepadNavigation(
          child: MaterialApp(
            home: GamepadPlayback(
              child: CallbackShortcuts(
                bindings: {
                  const SingleActivator(_Key.gameButtonSelect): () =>
                      actions.add('exit'),
                  const SingleActivator(_Key.gameButtonA): () =>
                      actions.add('activate'),
                  const SingleActivator(_Key.gameButtonB): () =>
                      actions.add('back'),
                  const SingleActivator(_Key.arrowRight): () =>
                      actions.add('next'),
                },
                child: RemoteInput(
                  controls: session,
                  reserveSelect: true,
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await pad.tap('a');
      await pad.tap('b');
      await pad.tap('dpadRight');
      await pad.tap('view');
      expect(actions, ['exit']);
      expect(events.where((line) => line.startsWith('js,c,')), hasLength(1));
      expect(events.where((line) => line.startsWith('js,b,0,0,')), [
        'js,b,0,0,1.0',
        'js,b,0,0,0.0',
      ]);
      expect(events.where((line) => line.startsWith('js,b,0,1,')), [
        'js,b,0,1,1.0',
        'js,b,0,1,0.0',
      ]);
      expect(events.where((line) => line.startsWith('js,b,0,15,')), [
        'js,b,0,15,1.0',
        'js,b,0,15,0.0',
      ]);
      expect(events.where((line) => line.startsWith('js,b,0,8,')), isEmpty);
      expect(events.where((line) => line.startsWith('kd,')), isEmpty);
    });
  }

  testWidgets(
    'First activation, d-pad and back work after connecting and reconnecting',
    (tester) async {
      for (final (confirm, back) in [
        (_Key.enter, _Key.escape),
        (_Key.gameButtonA, _Key.gameButtonB),
      ]) {
        await _mount(tester, _Session());
        await _press(tester, confirm);
        expect(find.text('Story 1'), findsOneWidget);
        await _press(tester, back);
        await _press(tester, _Key.arrowRight);
        await _press(tester, confirm);
        expect(find.text('Story 2'), findsOneWidget);
        await _press(tester, back);
        await _press(tester, confirm);
        expect(find.text('Story 2'), findsOneWidget);
      }
    },
    variant: _desktop,
  );

  testWidgets(
    'Shoulders can cross empty tabs and return to a playable library',
    (tester) async {
      final session = _Session();
      await _mount(tester, session, installed: false);
      await _press(tester, _Key.gameButtonRight1);
      expect(find.text('No games installed on this device.'), findsOneWidget);
      await _press(tester, _Key.gameButtonX);
      expect(tester.testTextInput.isVisible, isTrue);
      await _press(tester, _Key.gameButtonB);
      expect(tester.testTextInput.isVisible, isFalse);
      await _press(tester, _Key.gameButtonRight1);
      await _press(tester, _Key.gameButtonRight1);
      expect(find.text('No pending downloads'), findsOneWidget);
      await _press(tester, _Key.gameButtonRight1);
      expect(find.text('Reduce transparency'), findsOneWidget);
      await _press(tester, _Key.gameButtonA);
      expect(session.database.saved.single.solid, isFalse);
      await _press(tester, _Key.gameButtonRight1);
      await _press(tester, _Key.gameButtonA);
      expect(find.text('Story 1'), findsOneWidget);
    },
    variant: _desktop,
    skip: !GameRuntime.supported,
  );

  testWidgets(
    'Steam Input arrows and Enter can navigate the sidebar and Settings',
    (tester) async {
      final session = _Session();
      await _mount(tester, session);
      bool settingsFocused() {
        final focused = FocusManager.instance.primaryFocus?.context;
        if (focused == null) return false;
        return find
            .descendant(
              of: find.byElementPredicate((e) => e == focused),
              matching: find.text('Settings'),
            )
            .evaluate()
            .isNotEmpty;
      }

      await _press(tester, _Key.arrowLeft);
      // Spatial focus enters the sidebar on the row nearest the first card;
      // step until the Settings row is focused, then activate it.
      for (var step = 0; step < 6 && !settingsFocused(); step++) {
        await _press(tester, _Key.arrowDown);
      }
      for (var step = 0; step < 6 && !settingsFocused(); step++) {
        await _press(tester, _Key.arrowUp);
      }
      expect(settingsFocused(), isTrue);
      await _press(tester, _Key.enter);
      expect(find.text('Reduce transparency'), findsOneWidget);
      await _press(tester, _Key.arrowDown);
      await _press(tester, _Key.enter);
      expect(session.database.saved.single.content, isFalse);
    },
    variant: _desktop,
    skip: !GameRuntime.supported,
  );

  testWidgets(
    'Search submission selects a result and Escape recovers from an empty search',
    (tester) async {
      await _mount(tester, _Session());
      await _press(tester, _Key.arrowUp);
      expect(tester.testTextInput.isVisible, isTrue);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'Orchid',
          selection: TextSelection.collapsed(offset: 6),
          composing: TextRange(start: 0, end: 6),
        ),
      );
      await tester.pumpAndSettle();
      await _press(tester, _Key.enter);
      expect(tester.testTextInput.isVisible, isTrue);
      // Confirm the same text. Only the input method's composing range changes.
      tester.testTextInput.enterText('Orchid');
      await tester.pumpAndSettle();
      await _press(tester, _Key.enter);
      await _press(tester, _Key.enter);
      expect(find.text('Story 3'), findsOneWidget);
      await _press(tester, _Key.escape);
      await _press(tester, _Key.arrowUp);
      tester.testTextInput.enterText('missing');
      await tester.pumpAndSettle();
      expect(find.text('No matches'), findsOneWidget);
      await _press(tester, _Key.escape);
      await _press(tester, _Key.enter);
      expect(find.text('Story 1'), findsOneWidget);
    },
    variant: _desktop,
  );

  testWidgets(
    'Gamepad search and layout shortcuts keep the library navigable',
    (tester) async {
      final session = _Session();
      await _mount(tester, session);
      await _press(tester, _Key.gameButtonY);
      expect(session.database.saved.single.grid, isFalse);
      await _press(tester, _Key.arrowRight);
      await _press(tester, _Key.gameButtonA);
      expect(find.text('Story 2'), findsOneWidget);
      await _press(tester, _Key.gameButtonB);
      await _press(tester, _Key.gameButtonX);
      tester.testTextInput.enterText('Orchid');
      await tester.pumpAndSettle();
      await _press(tester, _Key.arrowDown);
      await _press(tester, _Key.gameButtonA);
      expect(find.text('Story 3'), findsOneWidget);
      await _press(tester, _Key.gameButtonB);
      await _press(tester, _Key.gameButtonB);
      await _press(tester, _Key.gameButtonA);
      expect(find.text('Story 1'), findsOneWidget);
    },
    variant: _desktop,
  );

  testWidgets(
    'Back leaves busy details and ignores a late host list',
    (tester) async {
      final session = _Session(online: true);
      await _mount(tester, session);
      await _press(tester, _Key.enter);
      final pending = session.play.pending = Completer<String>();
      await _press(tester, _Key.arrowRight);
      await _press(tester, _Key.enter);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await _press(tester, _Key.escape);
      expect(find.text('Story 1'), findsNothing);
      pending.complete(
        '[{"id":"desk","name":"Desk","online":true,"state":"idle"}]',
      );
      await tester.pumpAndSettle();
      expect(find.byType(SimpleDialog), findsNothing);
      expect(session.play.commands, isEmpty);
      await _press(tester, _Key.enter);
      expect(find.text('Story 1'), findsOneWidget);
    },
    variant: _desktop,
    skip: !GameRuntime.supported,
  );

  testWidgets(
    'native Select detaches while waiting for the first video frame',
    (tester) async {
      final pad = NativePad(tester);
      final session = _Session(online: true);
      const channel = MethodChannel('gstreamer_flutter/player');
      final messenger = tester.binding.defaultBinaryMessenger;
      final decoder = Completer<Map<String, Object>>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'open') return decoder.future;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await _mount(tester, session);
      await pad.tap('a');
      await pad.tap('dpadRight');
      await pad.tap('a');
      expect(find.text('Stream · Desk'), findsOneWidget);
      await pad.tap('a');
      expect(find.byType(SelkiesPlayer), findsOneWidget);
      expect(
        tester.widget<SelkiesPlayer>(find.byType(SelkiesPlayer)).reserveSelect,
        isTrue,
      );
      await pad.tap('b');
      expect(find.byType(SelkiesPlayer), findsOneWidget);
      await pad.tap('view');
      await tester.pumpAndSettle();
      expect(find.byType(SelkiesPlayer), findsNothing);
      decoder.completeError(PlatformException(code: 'fixture'));
      await tester.pumpAndSettle();
      expect(session.leases, ['attach:desk/1/test-lease', 'detach:test-lease']);
      expect(find.text('Story 1'), findsOneWidget);
    },
    skip: !useNativeGamepad,
  );

  testWidgets(
    'Stream picker, detachment while connecting, and retry need no pointer',
    (tester) async {
      final session = _Session(
        online: true,
        preferences: const Preferences(solid: true, highFrameRate: true),
      );
      const channel = MethodChannel('gstreamer_flutter/player');
      final messenger = tester.binding.defaultBinaryMessenger;
      final decoder = Completer<Map<String, Object>>();
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'open') return decoder.future;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await _mount(tester, session);
      await _press(tester, _Key.enter);
      await _press(tester, _Key.arrowRight);
      await _press(tester, _Key.enter);
      expect(find.text('Stream · Desk'), findsOneWidget);
      await _press(tester, _Key.gameButtonA);
      expect(find.byType(SelkiesPlayer), findsOneWidget);
      SelkiesPlayer player() => tester.widget(find.byType(SelkiesPlayer));
      expect(player().frameRate, SelkiesFrameRate.fps60);
      await _press(tester, _Key.gameButtonSelect);
      await tester.pumpAndSettle();
      expect(find.byType(SelkiesPlayer), findsNothing);
      expect(session.leases, ['attach:desk/1/test-lease', 'detach:test-lease']);
      await _press(tester, _Key.enter);
      expect(find.text('Stream · Desk'), findsOneWidget);
      await _press(tester, _Key.gameButtonB);
      await tester.pumpAndSettle();
      expect(find.text('Story 1'), findsOneWidget);
      expect(session.play.commands, ['desk/1/start']);
      await _press(tester, _Key.enter);
      await _press(tester, _Key.enter);
      expect(find.byType(SelkiesPlayer), findsOneWidget);
      expect(player().frameRate, SelkiesFrameRate.fps60);
      await tester.sendKeyDownEvent(_Key.shiftLeft);
      await _press(tester, _Key.escape);
      await tester.sendKeyUpEvent(_Key.shiftLeft);
      await tester.pumpAndSettle();
      expect(find.byType(SelkiesPlayer), findsNothing);
      await _press(tester, _Key.enter);
      await _press(tester, _Key.enter);
      expect(find.byType(SelkiesPlayer), findsOneWidget);
      decoder.completeError(PlatformException(code: 'fixture'));
      await tester.pumpAndSettle();
      expect(
        find.text('Stream disconnected. Choose Stream to reconnect.'),
        findsOneWidget,
      );
      expect(session.leases, [
        for (var i = 0; i < 3; i++) ...[
          'attach:desk/1/test-lease',
          'detach:test-lease',
        ],
      ]);
      await _press(tester, _Key.escape);
      await tester.pumpAndSettle();
      expect(find.text('Story 1'), findsNothing);
    },
    variant: _desktop,
    skip: !GameRuntime.supported,
  );
}

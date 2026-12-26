import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamepads/gamepads.dart';
import 'package:gstreamer_flutter/src/remote_input.dart';
import 'package:selkies_dart/selkies_dart.dart';

Widget _video(SelkiesControls controls) => Directionality(
  textDirection: TextDirection.ltr,
  child: RemoteInput(controls: controls, child: const SizedBox.expand()),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<String> sent;
  late SelkiesControls controls;
  setUp(() {
    sent = [];
    controls = SelkiesControls(sent.add)..grant(true);
  });

  testWidgets('a held touch and key cannot resume after a fresh grant', (
    tester,
  ) async {
    await tester.pumpWidget(_video(controls));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    final drag = await tester.startGesture(const Offset(400, 300));
    expect(sent, ['kd,32', 'm,640,400,1,0']);
    controls
      ..grant(false)
      ..grant(true);
    expect(sent.sublist(2), ['m,640,400,0,0', 'kr']);
    sent.clear();
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    await drag.moveBy(const Offset(60, 40));
    await drag.up();
    expect(sent, isEmpty);
    await tester.tapAt(const Offset(400, 300));
    expect(sent, ['m,640,400,1,0', 'm,640,400,0,0']);
  });

  testWidgets('Shift cannot swallow a pending Escape release', (tester) async {
    await tester.pumpWidget(_video(controls));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    controls.heartbeat();
    expect(sent, ['kd,65307', 'kd,65505', 'ku,65307', 'ku,65505']);

    sent.clear();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    expect(sent, ['kd,65505', 'ku,65505']);
  });

  testWidgets('a synthesized modifier press cannot cross a focus change', (
    tester,
  ) async {
    await tester.pumpWidget(_video(controls));
    await tester.pump();
    final focus = tester.widget<Focus>(
      find.descendant(
        of: find.byType(RemoteInput),
        matching: find.byType(Focus),
      ),
    );
    focus.onKeyEvent!(
      focus.focusNode!,
      const KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.shiftLeft,
        logicalKey: LogicalKeyboardKey.shiftLeft,
        timeStamp: Duration.zero,
        synthesized: true,
      ),
    );
    controls.heartbeat();
    expect(sent, isEmpty);
  });

  testWidgets('focus loss and widget replacement release held input', (
    tester,
  ) async {
    await tester.pumpWidget(_video(controls));
    await tester.pump();
    final drag = await tester.startGesture(const Offset(400, 300));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    sent.clear();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(sent, ['m,640,400,0,0', 'kr']);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await drag.moveBy(const Offset(15, 30));
    await drag.up();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    expect(sent, hasLength(2));
    final next = <String>[];
    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await tester.pumpWidget(_video(SelkiesControls(next.add)..grant(true)));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    expect(sent.sublist(2), ['kd,32', 'kr']);
    expect(next, isEmpty);
  });

  testWidgets('gamepad uses standard button and axis layout and disconnects', (
    tester,
  ) async {
    final original = Gamepads.normalizer;
    addTearDown(() => Gamepads.normalizer = original);
    Gamepads.normalizer = GamepadNormalizer.forPlatform(
      GamepadPlatform.windows,
    );
    await tester.pumpWidget(_video(controls));
    await tester.pump();
    Future<void> send(String key, String type, double value) async {
      final isDisconnect = type == 'disconnected';
      final call = MethodCall(
        isDisconnect ? 'onGamepadConnectionEvent' : 'onGamepadEvent',
        {
          'gamepadId': 'a',
          'name': 'Controller',
          'key': key,
          'time': 1,
          'type': type,
          'value': value,
        },
      );
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'xyz.luan/gamepads',
        const StandardMethodCodec().encodeMethodCall(call),
        null,
      );
      await tester.pump();
    }

    await send('a', 'button', 1);
    await send('a', 'button', 0);
    await send('rightTrigger', 'analog', 0.5);
    await send('leftThumbstickY', 'analog', 1);
    await send('', 'disconnected', 0);
    expect(sent, [
      startsWith('js,c,0,'),
      'js,b,0,0,1.0',
      'js,b,0,0,0.0',
      'js,b,0,7,0.5',
      'js,a,0,1,-1.0',
      'js,d,0',
    ]);
  });

  test('maps every GamepadButton and GamepadAxis exhaustively', () {
    expect(
      {
        for (final button in GamepadButton.values)
          button: mapGamepadButton(button),
      },
      {
        GamepadButton.a: 0,
        GamepadButton.b: 1,
        GamepadButton.x: 2,
        GamepadButton.y: 3,
        GamepadButton.leftBumper: 4,
        GamepadButton.rightBumper: 5,
        GamepadButton.leftTrigger: 6,
        GamepadButton.rightTrigger: 7,
        GamepadButton.back: 8,
        GamepadButton.start: 9,
        GamepadButton.home: 16,
        GamepadButton.leftStick: 10,
        GamepadButton.rightStick: 11,
        GamepadButton.dpadUp: 12,
        GamepadButton.dpadDown: 13,
        GamepadButton.dpadLeft: 14,
        GamepadButton.dpadRight: 15,
        GamepadButton.touchpad: null,
      },
    );
    expect(
      {for (final axis in GamepadAxis.values) axis: mapGamepadAxis(axis, 0.75)},
      {
        GamepadAxis.leftStickX: (index: 0, value: 0.75, isAxis: true),
        GamepadAxis.leftStickY: (index: 1, value: -0.75, isAxis: true),
        GamepadAxis.rightStickX: (index: 2, value: 0.75, isAxis: true),
        GamepadAxis.rightStickY: (index: 3, value: -0.75, isAxis: true),
        GamepadAxis.leftTrigger: (index: 6, value: 0.75, isAxis: false),
        GamepadAxis.rightTrigger: (index: 7, value: 0.75, isAxis: false),
      },
    );
  });
}

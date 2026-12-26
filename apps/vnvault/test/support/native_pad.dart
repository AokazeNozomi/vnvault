import 'dart:ui' show AppLifecycleState;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamepads/gamepads.dart';

/// Drive the same method channel as the controller plugin, including Linux
/// joystick axes and Windows button names. This never injects host input.
class NativePad {
  NativePad(this.tester, {this.linux = false}) {
    final original = Gamepads.normalizer;
    addTearDown(() => Gamepads.normalizer = original);
    Gamepads.normalizer = GamepadNormalizer.forPlatform(
      linux ? GamepadPlatform.linux : GamepadPlatform.windows,
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  }

  final WidgetTester tester;
  final bool linux;
  static const _linux = {
    'a': ('0', 1.0),
    'b': ('1', 1.0),
    'x': ('2', 1.0),
    'y': ('3', 1.0),
    'leftShoulder': ('4', 1.0),
    'rightShoulder': ('5', 1.0),
    'view': ('6', 1.0),
    'dpadLeft': ('6', -32767.0),
    'dpadRight': ('6', 32767.0),
    'dpadUp': ('7', -32767.0),
    'dpadDown': ('7', 32767.0),
  };

  Future<void> input(String name, {bool down = true}) async {
    final disconnect = name == 'disconnected';
    final axis = linux && name.startsWith('dpad');
    final (key, value) = linux && !disconnect ? _linux[name]! : (name, 1.0);
    final call = MethodCall(
      disconnect ? 'onGamepadConnectionEvent' : 'onGamepadEvent',
      {
        'gamepadId': 'fixture',
        'name': 'Controller',
        'key': key,
        'time': 1,
        'type': disconnect
            ? 'disconnected'
            : axis
            ? 'analog'
            : 'button',
        'value': down ? value : 0.0,
      },
    );
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'xyz.luan/gamepads',
      const StandardMethodCodec().encodeMethodCall(call),
      null,
    );
    await tester.pump();
  }

  Future<void> tap(String name) async {
    await input(name);
    await input(name, down: false);
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump();
  }
}

import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:gamepads/gamepads.dart';

/// A Steam Input keyboard layout already drives Flutter's normal shortcuts.
/// Accept only one source of launcher navigation for each session.
bool nativeNavigationFor(Map<String, String> environment) =>
    switch (environment['VNV_GAMEPAD_NAVIGATION']) {
      'native' => true,
      'keyboard' => false,
      _ =>
        !environment.containsKey('SteamAppId') &&
            !environment.containsKey('SteamGameId'),
    };

final useNativeGamepad =
    (Platform.isWindows || Platform.isLinux) &&
    nativeNavigationFor(Platform.environment);

/// Inside a player, the stream receives the controller directly. Only the
/// launcher's detach shortcut stays active, including during decoder startup.
class GamepadPlayback extends InheritedWidget {
  const GamepadPlayback({required super.child, super.key});

  @override
  bool updateShouldNotify(GamepadPlayback oldWidget) => false;
}

/// Translate native button edges to the same focus shortcuts as a keyboard.
/// These taps stay inside this widget tree and never change OS keyboard state.
class GamepadNavigation extends StatefulWidget {
  const GamepadNavigation({required this.child, this.onPress, super.key});

  final Widget child;
  final bool Function(KeyDownEvent)? onPress;

  @override
  State<GamepadNavigation> createState() => _GamepadNavigationState();
}

typedef _Key = LogicalKeyboardKey;
typedef _Physical = PhysicalKeyboardKey;

class _GamepadNavigationState extends State<GamepadNavigation> {
  static const _keys = {
    GamepadButton.a: (_Key.gameButtonA, _Physical.gameButtonA),
    GamepadButton.b: (_Key.gameButtonB, _Physical.gameButtonB),
    GamepadButton.x: (_Key.gameButtonX, _Physical.gameButtonX),
    GamepadButton.y: (_Key.gameButtonY, _Physical.gameButtonY),
    GamepadButton.leftBumper: (_Key.gameButtonLeft1, _Physical.gameButtonLeft1),
    GamepadButton.rightBumper: (
      _Key.gameButtonRight1,
      _Physical.gameButtonRight1,
    ),
    GamepadButton.back: (_Key.gameButtonSelect, _Physical.gameButtonSelect),
    GamepadButton.dpadUp: (_Key.arrowUp, _Physical.arrowUp),
    GamepadButton.dpadDown: (_Key.arrowDown, _Physical.arrowDown),
    GamepadButton.dpadLeft: (_Key.arrowLeft, _Physical.arrowLeft),
    GamepadButton.dpadRight: (_Key.arrowRight, _Physical.arrowRight),
  };

  final _pressed = <(String, GamepadButton)>{};
  final _clock = Stopwatch()..start();
  late final StreamSubscription<NormalizedGamepadEvent> _buttons;
  late final StreamSubscription<GamepadConnectionEvent> _disconnects;

  @override
  void initState() {
    super.initState();
    _buttons = Gamepads.normalizedEvents.listen(
      _input,
      onError: (Object _) => _pressed.clear(),
    );
    _disconnects = Gamepads.onDisconnected.listen(
      (event) => _pressed.removeWhere((key) => key.$1 == event.gamepadId),
      onError: (Object _) => _pressed.clear(),
    );
  }

  void _input(NormalizedGamepadEvent input) {
    final button = input.button;
    final keys = _keys[button];
    if (button == null || keys == null || !input.value.isFinite) return;
    final id = (input.gamepadId, button);
    if (input.value < 0.5) {
      _pressed.remove(id);
      return;
    }
    if (!_pressed.add(id) ||
        !mounted ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    final focus = FocusManager.instance.primaryFocus;
    final target = focus?.context;
    if (focus == null ||
        target == null ||
        !target.mounted ||
        target.findAncestorWidgetOfExactType<GamepadNavigation>() != widget) {
      return;
    }
    final event = KeyDownEvent(
      logicalKey: keys.$1,
      physicalKey: keys.$2,
      timeStamp: _clock.elapsed,
      synthesized: true,
    );
    if (widget.onPress?.call(event) == true) return;
    if (button != GamepadButton.back &&
        target.getInheritedWidgetOfExactType<GamepadPlayback>() != null) {
      return;
    }
    // Keep the focus chain from the start of this press. Activating a button
    // may immediately open a dialog or change the current route.
    for (final node in [focus, ...focus.ancestors]) {
      final handle = node.onKeyEvent;
      if (handle != null && handle(node, event) != KeyEventResult.ignored) {
        return;
      }
    }
  }

  @override
  void dispose() {
    unawaited(_buttons.cancel());
    unawaited(_disconnects.cancel());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

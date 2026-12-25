import 'dart:async';

import 'package:gamepads/gamepads.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:selkies_dart/selkies_dart.dart';

/// Capture input only while the video has keyboard focus.
class RemoteInput extends StatefulWidget {
  const RemoteInput({
    required this.session,
    required this.child,
    this.reserveSelect = false,
    super.key,
  });
  final SelkiesControls session;
  final Widget child;
  final bool reserveSelect;

  @override
  State<RemoteInput> createState() => _RemoteInputState();
}

class _RemoteInputState extends State<RemoteInput> with WidgetsBindingObserver {
  final _focus = FocusNode();
  int? _pointer;
  int? _generation;
  String? _device;
  late final StreamSubscription<NormalizedGamepadEvent> _pads;
  late final StreamSubscription<GamepadConnectionEvent> _disconnects;
  bool _active = true;

  void _pad(NormalizedGamepadEvent event) {
    final session = widget.session;
    if (!_active || !_focus.hasFocus || !session.hasInput) return;
    if (widget.reserveSelect && event.button == GamepadButton.back) return;
    _checkGeneration();
    if ((_device ??= event.gamepadId) != event.gamepadId) return;
    final value = event.value;
    final axis = event.axis;
    if (axis != null) {
      if (axis == GamepadAxis.leftTrigger || axis == GamepadAxis.rightTrigger) {
        session.gamepad(axis == GamepadAxis.leftTrigger ? 6 : 7, value);
      } else {
        // gamepads uses positive up, browser axes use positive down.
        session.gamepad(
          axis.index,
          axis.index.isOdd ? -value : value,
          axis: true,
        );
      }
      return;
    }
    final button = event.button;
    if (button == null || button == GamepadButton.touchpad) return;
    const mapping = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 16, 10, 11, 12, 13, 14, 15];
    session.gamepad(mapping[button.index], value);
  }

  static final _symbols = <LogicalKeyboardKey, int>{
    LogicalKeyboardKey.enter: 0xff0d,
    LogicalKeyboardKey.numpadEnter: 0xff8d,
    LogicalKeyboardKey.escape: 0xff1b,
    LogicalKeyboardKey.backspace: 0xff08,
    LogicalKeyboardKey.tab: 0xff09,
    LogicalKeyboardKey.delete: 0xffff,
    LogicalKeyboardKey.arrowLeft: 0xff51,
    LogicalKeyboardKey.arrowUp: 0xff52,
    LogicalKeyboardKey.arrowRight: 0xff53,
    LogicalKeyboardKey.arrowDown: 0xff54,
    LogicalKeyboardKey.pageUp: 0xff55,
    LogicalKeyboardKey.pageDown: 0xff56,
    LogicalKeyboardKey.home: 0xff50,
    LogicalKeyboardKey.end: 0xff57,
    LogicalKeyboardKey.shiftLeft: 0xffe1,
    LogicalKeyboardKey.shiftRight: 0xffe2,
    LogicalKeyboardKey.controlLeft: 0xffe3,
    LogicalKeyboardKey.controlRight: 0xffe4,
    LogicalKeyboardKey.altLeft: 0xffe9,
    LogicalKeyboardKey.altRight: 0xffea,
    for (var i = 0; i < 12; i++)
      LogicalKeyboardKey(LogicalKeyboardKey.f1.keyId + i): 0xffbe + i,
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pads = Gamepads.normalizedEvents.listen(
      _pad,
      onError: (Object _) => _release(),
    );
    _disconnects = Gamepads.onDisconnected.listen((event) {
      if (event.gamepadId == _device) {
        _device = null;
        widget.session.unplug();
      }
    }, onError: (Object _) => _release());
  }

  @override
  void didUpdateWidget(RemoteInput oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.session != oldWidget.session) {
      _release(oldWidget.session);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    if (!_active) _release();
  }

  void _release([SelkiesControls? previous]) {
    _device = null;
    _pointer = null;
    (previous ?? widget.session).releaseInput();
  }

  void _checkGeneration() {
    if (_generation == widget.session.inputGeneration) return;
    _generation = widget.session.inputGeneration;
    _pointer = null;
    _device = null;
  }

  @override
  void dispose() {
    unawaited(_pads.cancel());
    unawaited(_disconnects.cancel());
    WidgetsBinding.instance.removeObserver(this);
    _release();
    _focus.dispose();
    super.dispose();
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (!_active) return KeyEventResult.ignored;
    final key = event.logicalKey;
    // Leave Shift+Escape to the launcher. Escape may already be held on
    // the host if Shift was pressed later, so always process key releases.
    if (key == LogicalKeyboardKey.escape &&
        event is! KeyUpEvent &&
        HardwareKeyboard.instance.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final symbol =
        _symbols[key] ??
        (key.keyId >= 32 && key.keyId <= 255 ? key.keyId : null);
    if (symbol == null) return KeyEventResult.ignored;
    // The host handles repeats. Flutter also synthesizes modifier presses
    // when focus returns. Neither represents a new press in this session.
    if (event is KeyRepeatEvent || event is KeyDownEvent && event.synthesized) {
      return KeyEventResult.handled;
    }
    widget.session.key(symbol, down: event is! KeyUpEvent);
    return KeyEventResult.handled;
  }

  void _move(PointerEvent event) {
    if (!_active) return;
    _checkGeneration();
    // A continued drag after focus loss must not press a button again.
    if (event is PointerHoverEvent) {
      if (!_focus.hasFocus || _pointer != null) return;
    } else if (_pointer != event.pointer) {
      return;
    }
    final size = context.size!;
    if (size.isEmpty) return;
    final stream = widget.session;
    final buttons = event.buttons;
    stream.pointer(
      (event.localPosition.dx * stream.width / size.width).floor(),
      (event.localPosition.dy * stream.height / size.height).floor(),
      (buttons & 1) | ((buttons & 2) << 1) | ((buttons & 4) >> 1),
    );
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _focus,
    autofocus: true,
    onKeyEvent: _key,
    onFocusChange: (focused) {
      if (!focused) _release();
    },
    child: Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: (event) {
        if (!_active || !widget.session.hasInput) return;
        _checkGeneration();
        _focus.requestFocus();
        _pointer ??= event.pointer;
        _move(event);
      },
      onPointerHover: _move,
      onPointerMove: _move,
      onPointerUp: (event) {
        _move(event);
        if (_pointer == event.pointer) _pointer = null;
      },
      onPointerCancel: (event) {
        if (_pointer == event.pointer) _release();
      },
      child: widget.child,
    ),
  );
}

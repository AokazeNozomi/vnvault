import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:dbus/dbus.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../core/gamepad.dart';
import 'vault.dart';

/// No lock affordances or private navigation are built in the standard UI.
class VaultGuard extends StatefulWidget {
  const VaultGuard({
    required this.controller,
    required this.onUnlock,
    this.onLock,
    this.onExit,
    required this.child,
    super.key,
  });
  final VaultController controller;
  final VoidCallback onUnlock;
  final VoidCallback? onLock;
  final Future<void> Function()? onExit;
  final Widget child;
  @override
  State<VaultGuard> createState() => _VaultGuardState();
}

class _VaultGuardState extends State<VaultGuard> with WidgetsBindingObserver {
  static const sequence = [
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.enter,
  ];
  int _matched = 0;
  Duration? _lastKey;
  DBusClient? _bus;
  StreamSubscription<DBusSignal>? _signals;
  Timer? _timer;
  bool _checking = false;
  bool _exiting = false;
  DateTime _lastTick = DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    HardwareKeyboard.instance.addHandler(_key);
    widget.controller.addListener(_changed);
    _changed();
  }

  @override
  void didUpdateWidget(VaultGuard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_changed);
      unawaited(oldWidget.controller.lock().catchError((Object _) {}));
      widget.controller.addListener(_changed);
      _changed();
    }
  }

  void _changed() {
    if (widget.controller.session == null && !widget.controller.opening) {
      _cancelWatch();
      return;
    }
    if (_timer != null) return;
    // Fallback after a suspend that delivered no lifecycle notification.
    _lastTick = DateTime.now();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final now = DateTime.now();
      if (now.difference(_lastTick).abs() > const Duration(seconds: 5)) {
        _lock();
      } else if (!_checking) {
        _checking = true;
        unawaited(
          widget.controller
              .checkStorage()
              .catchError((Object _) {})
              .whenComplete(() => _checking = false),
        );
      }
      _lastTick = now;
    });
    if (Platform.isLinux && widget.controller.usesDesktopStorage) {
      final bus = _bus = DBusClient.system();
      _signals =
          DBusSignalStream(
            bus,
            sender: 'org.freedesktop.login1',
            path: DBusObjectPath('/org/freedesktop/login1'),
            interface: 'org.freedesktop.login1.Manager',
            name: 'PrepareForSleep',
            signature: DBusSignature('b'),
          ).listen(
            (signal) {
              if (_bus == bus && signal.values.first.asBoolean()) _lock();
            },
            onError: (Object _) {
              if (_bus == bus) _lock();
            },
          );
    }
  }

  void _cancelWatch() {
    _timer?.cancel();
    _timer = null;
    final signals = _signals;
    final bus = _bus;
    _bus = null;
    _signals = null;
    unawaited(
      () async {
        try {
          await signals?.cancel();
        } finally {
          await bus?.close();
        }
      }().catchError((Object _) {}),
    );
  }

  void _lock() {
    if (!mounted) return;
    _matched = 0;
    _lastKey = null;
    try {
      widget.onLock?.call();
    } finally {
      unawaited(widget.controller.lock().catchError((Object _) {}));
    }
  }

  bool _key(KeyEvent event) {
    if (event is! KeyDownEvent) return false;
    final keyboard = HardwareKeyboard.instance;
    final key = event.logicalKey;
    if (keyboard.isControlPressed && keyboard.isShiftPressed) {
      if (key == LogicalKeyboardKey.f12) {
        _lock();
        return true;
      }
      if (key == LogicalKeyboardKey.f9) {
        if (!_exiting &&
            widget.controller.session == null &&
            !widget.controller.opening &&
            !widget.controller.cleanupRequired) {
          widget.onUnlock();
        }
        return true;
      }
    }
    // Native controllers send A where the Steam Input layout sends Enter.
    final step = key == LogicalKeyboardKey.gameButtonA
        ? LogicalKeyboardKey.enter
        : key;
    if (_lastKey == null ||
        event.timeStamp < _lastKey! ||
        event.timeStamp - _lastKey! > const Duration(seconds: 2)) {
      _matched = 0;
    }
    _lastKey = event.timeStamp;
    _matched = step == sequence[_matched]
        ? _matched + 1
        : step == sequence.first
        ? 1
        : 0;
    if (_matched != sequence.length) return false;
    _matched = 0;
    if (_exiting) return true;
    if (widget.controller.session == null &&
        !widget.controller.opening &&
        !widget.controller.cleanupRequired) {
      widget.onUnlock();
    } else {
      _lock();
    }
    return true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        (state == AppLifecycleState.hidden &&
            !widget.controller.runtime.running)) {
      _lock();
    }
  }

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    if (_exiting) return AppExitResponse.cancel;
    _exiting = true;
    try {
      widget.onLock?.call();
      await widget.controller.lock();
      await widget.onExit?.call();
      return AppExitResponse.exit;
    } catch (_) {
      return AppExitResponse.cancel;
    } finally {
      _exiting = false;
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    HardwareKeyboard.instance.removeHandler(_key);
    WidgetsBinding.instance.removeObserver(this);
    _cancelWatch();
    unawaited(widget.controller.lock().catchError((Object _) {}));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => useNativeGamepad
      ? GamepadNavigation(onPress: _key, child: widget.child)
      : widget.child;
}

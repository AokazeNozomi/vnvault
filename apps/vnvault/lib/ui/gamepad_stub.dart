import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

bool nativeNavigationFor(Map<String, String> environment) => false;

const bool useNativeGamepad = false;

class GamepadPlayback extends InheritedWidget {
  const GamepadPlayback({required super.child, super.key});

  @override
  bool updateShouldNotify(GamepadPlayback oldWidget) => false;
}

class GamepadNavigation extends StatelessWidget {
  const GamepadNavigation({required this.child, this.onPress, super.key});

  final Widget child;
  final bool Function(KeyDownEvent)? onPress;

  @override
  Widget build(BuildContext context) => child;
}

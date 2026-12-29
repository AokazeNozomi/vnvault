import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

/// Applies iOS touch scrolling physics and fling velocity tracking on Web for
/// both iOS and macOS targets (since iPadOS Safari defaults to a Desktop
/// `MacIntel` user agent).
class WebScrollBehavior extends MaterialScrollBehavior {
  const WebScrollBehavior();

  static bool _isApple(TargetPlatform platform) =>
      platform == TargetPlatform.iOS || platform == TargetPlatform.macOS;

  @override
  GestureVelocityTrackerBuilder velocityTrackerBuilder(BuildContext context) {
    if (_isApple(getPlatform(context))) {
      return (PointerEvent event) => event.kind == PointerDeviceKind.touch
          ? IOSScrollViewFlingVelocityTracker(event.kind)
          : super.velocityTrackerBuilder(context)(event);
    }
    return super.velocityTrackerBuilder(context);
  }

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    if (_isApple(getPlatform(context))) {
      return const BouncingScrollPhysics(
        parent: RangeMaintainingScrollPhysics(),
      );
    }
    return super.getScrollPhysics(context);
  }
}

/// Absorbs vertical touch drags starting inside the bottom Home Indicator strip
/// before `Scrollable`'s 18px touch slop claims them, preventing iPadOS/iOS
/// Safari swipe-ups from scrolling the page while keeping taps interactive.
class WebBottomEdgeScrollGuard extends StatelessWidget {
  const WebBottomEdgeScrollGuard({
    required this.child,
    this.enabled = true,
    this.minEdgeHeight = 28,
    super.key,
  });

  final Widget child;
  final bool enabled;
  final double minEdgeHeight;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return child;
    final edgeHeight = math.max(
      MediaQuery.viewPaddingOf(context).bottom,
      minEdgeHeight,
    );
    return Stack(
      children: [
        child,
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: edgeHeight,
          child: RawGestureDetector(
            behavior: HitTestBehavior.translucent,
            gestures: {
              _BottomEdgeVerticalDragGuard:
                  GestureRecognizerFactoryWithHandlers<
                    _BottomEdgeVerticalDragGuard
                  >(_BottomEdgeVerticalDragGuard.new, (_) {}),
            },
          ),
        ),
      ],
    );
  }
}

class _BottomEdgeVerticalDragGuard extends OneSequenceGestureRecognizer {
  _BottomEdgeVerticalDragGuard()
    : super(supportedDevices: const {PointerDeviceKind.touch});

  final Map<int, Offset> _starts = {};

  @override
  void addAllowedPointer(PointerDownEvent event) {
    _starts[event.pointer] = event.position;
    startTrackingPointer(event.pointer, event.transform);
  }

  @override
  void handleEvent(PointerEvent event) {
    final start = _starts[event.pointer];
    if (start == null) return;
    if (event is PointerMoveEvent) {
      final dy = (event.position.dy - start.dy).abs();
      final dx = (event.position.dx - start.dx).abs();
      if (dy >= 4.0 && dy > dx) {
        resolve(GestureDisposition.accepted);
        stopTrackingPointer(event.pointer);
        _starts.remove(event.pointer);
      } else if (dx >= 12.0) {
        resolve(GestureDisposition.rejected);
        stopTrackingPointer(event.pointer);
        _starts.remove(event.pointer);
      }
    } else if (event is PointerUpEvent || event is PointerCancelEvent) {
      resolve(GestureDisposition.rejected);
      stopTrackingPointer(event.pointer);
      _starts.remove(event.pointer);
    }
  }

  @override
  String get debugDescription => 'web bottom edge vertical drag guard';

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void rejectGesture(int pointer) {
    _starts.remove(pointer);
    stopTrackingPointer(pointer);
    super.rejectGesture(pointer);
  }

  @override
  void dispose() {
    _starts.clear();
    super.dispose();
  }
}

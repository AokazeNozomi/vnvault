import 'dart:math' as math;

import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';

const ink = Color(0xff0c1121);
const mist = Color(0xffb9c3dd);
const accent = Color(0xff9ce6d2);

bool get useFallbackGlass => isDesktop;

void clearImageCache() {
  PaintingBinding.instance.imageCache
    ..clear()
    ..clearLiveImages();
}

/// Keep the layer below the route transition so the surface and its contents
/// fade together. Desktop embedders lack the Flutter GPU shader path.
class RouteGlass extends StatelessWidget {
  const RouteGlass({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      useFallbackGlass ? GlassLayer(fake: true, child: child) : child;
}

/// Vector scenery for the welcome screen and uncatalogued titles.
class Dusk extends CustomPainter {
  const Dusk({this.seed = 0});
  final int seed;
  @override
  void paint(Canvas canvas, Size size) {
    final rng = math.Random(seed);
    final w = size.width, h = size.height;
    final hue = seed == 0 ? 222.0 : 185.0 + rng.nextInt(115);
    Color tone(double offset, double lightness) =>
        HSLColor.fromAHSL(1, (hue + offset) % 360, .47, lightness).toColor();
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            tone(0, .13),
            tone(4, .44),
            tone(80, .69),
            tone(110, .81),
            tone(6, .4),
            tone(0, .14),
          ],
          stops: const [0, .35, .58, .666, .67, 1],
        ).createShader(rect),
    );
    final moon = Offset(w * (.58 + .23 * rng.nextDouble()), h * .34);
    final radius = math.min(w, h) * .087;
    final glow = Rect.fromCircle(center: moon, radius: radius * 3.8);
    canvas.drawCircle(
      moon,
      radius * 3.8,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0x8affd8ab), Color(0x00fff1c6)],
        ).createShader(glow),
    );
    canvas.drawCircle(moon, radius, Paint()..color = const Color(0xffffedcf));
    for (var i = 0; i < 115; i++) {
      canvas.drawCircle(
        Offset(w * rng.nextDouble(), h * .48 * rng.nextDouble()),
        rng.nextDouble() * 1.2,
        Paint()..color = Colors.white.withValues(alpha: rng.nextDouble() * .75),
      );
    }
    for (var layer = 0; layer < 4; layer++) {
      final phase = rng.nextDouble() * 5;
      final path = Path()..moveTo(0, h * .67);
      for (var i = 0; i <= 180; i++) {
        final x = i / 180;
        final y =
            .54 +
            layer * .039 +
            .047 * math.sin(x * 9 + phase) +
            .025 * math.cos(x * 18 + phase) +
            .012 * math.sin(x * 52 + phase) +
            rng.nextDouble() * .008;
        path.lineTo(x * w, h * math.min(.668, y));
      }
      path.lineTo(w, h * .67);
      path.close();
      canvas.drawPath(
        path,
        Paint()..color = tone(16 - layer * 3, .40 - layer * .086),
      );
    }
    for (var i = 0; i < 120; i++) {
      final y = rng.nextDouble();
      final x = moon.dx + radius * (rng.nextDouble() - .5) * (2 + 6 * y);
      canvas.drawLine(
        Offset(x, h * (.67 + .33 * y)),
        Offset(x + radius * rng.nextDouble() * .65, h * (.67 + .33 * y)),
        Paint()
          ..strokeWidth = 1.4
          ..color = const Color(0xffffdfaf).withValues(alpha: (1 - y) * .5),
      );
    }
  }

  @override
  bool shouldRepaint(Dusk oldDelegate) => oldDelegate.seed != seed;
}

class Cover extends StatelessWidget {
  const Cover({required this.id, required this.image, super.key});
  final int id;
  final ImageProvider? image;
  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      CustomPaint(painter: Dusk(seed: id)),
      if (image != null)
        Image(
          image: image!,
          fit: BoxFit.cover,
          excludeFromSemantics: true,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      const DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.transparent, Color(0x24000000), Color(0xfc070b18)],
            stops: [0, .46, 1],
          ),
        ),
      ),
    ],
  );
}

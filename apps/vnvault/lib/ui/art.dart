import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';

import '../core/platform.dart';
import '../core/theme.dart';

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

/// Neutral matte `2:3` game box cover with zero overlay badges or text on top
/// of loaded artwork. Falls back to a calm typographic box cover when artwork
/// is missing or fails to decode.
class GameBoxCover extends StatelessWidget {
  const GameBoxCover({
    required this.title,
    this.image,
    this.seed = 0,
    this.borderRadius = 10,
    super.key,
  });

  final String title;
  final ImageProvider? image;
  final int seed;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final radius = BorderRadius.circular(borderRadius);
    return AspectRatio(
      aspectRatio: 2 / 3,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: radius,
          border: Border.all(color: colors.hairline),
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: image != null
              ? Image(
                  image: image!,
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                  errorBuilder: (_, _, _) =>
                      _TypographicCover(title: title, seed: seed),
                )
              : _TypographicCover(title: title, seed: seed),
        ),
      ),
    );
  }
}

class _TypographicCover extends StatelessWidget {
  const _TypographicCover({required this.title, required this.seed});

  final String title;
  final int seed;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // Very subtle monochrome/neutral tonal variance by title hash.
    final shift = (seed.abs() % 5) * 0.014;
    final top = isDark
        ? Color.lerp(colors.elevated, const Color(0xFF2B2B33), shift + 0.2)!
        : Color.lerp(colors.elevated, const Color(0xFFDCDCE2), shift + 0.15)!;
    final bottom = isDark
        ? Color.lerp(colors.surface, const Color(0xFF101014), 0.35)!
        : Color.lerp(colors.surface, const Color(0xFFE6E6EC), 0.65)!;
    final label = title.trim();
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [top, bottom],
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Center(
          child: Text(
            label.isEmpty ? 'VNVault' : label,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: colors.ink.withValues(alpha: 0.78),
              fontSize: 13.5,
              height: 1.25,
              fontWeight: FontWeight.w600,
              letterSpacing: -0.2,
            ),
          ),
        ),
      ),
    );
  }
}

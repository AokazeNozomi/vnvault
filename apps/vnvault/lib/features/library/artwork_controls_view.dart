import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/preferences.dart';
import '../../core/theme.dart';
import '../../ui/art.dart';
import 'library_model.dart';

/// Resolves the permitted cover image provider for [novel], preferring the
/// locally cached reviewed rendition before querying remote artwork.
/// Returns `null` when both `image` and `reviewedCover` are absent or fail
/// content-rating validation so unhydrated entries never bypass rating gates.
ImageProvider? resolveNovelCover(
  Novel novel,
  Preferences prefs, {
  required bool online,
  required ImageProvider Function(Uri url) resolveRemote,
  Uri? proxyOrigin,
  bool small = false,
}) {
  final reviewed = novel.reviewedCover(prefs);
  if (reviewed != null) return MemoryImage(reviewed);
  if (!online) return null;
  final rawReviewed = novel.metadata['reviewedCover'];
  if (rawReviewed != null) {
    if (proxyOrigin != null &&
        rawReviewed is Fields &&
        rawReviewed['bytes'] == null &&
        isAllowedArtworkRating(rawReviewed, prefs)) {
      return resolveRemote(
        proxyOrigin.resolve('api/v1/artwork/entry/${novel.id}/cover'),
      );
    }
    // Blocked by content-rating threshold or malformed; never bypass via proxy
    // or fall back to unreviewed remote artwork.
    return null;
  }
  final rawImage = novel.metadata['image'];
  if (rawImage is! Fields ||
      !isAllowedArtworkRating(rawImage, prefs, requireVotes: true)) {
    return null;
  }
  final poster = artwork(rawImage, prefs, small: small);
  if (poster == null) return null;
  return resolveRemote(
    proxyOrigin != null
        ? proxyOrigin.resolve('api/v1/artwork/entry/${novel.id}/cover')
        : poster,
  );
}

/// Resolves the wide hero backdrop image for [novel] via the server proxy only
/// when `reviewedHero` exists and passes strict content-rating validation.
ImageProvider? resolveNovelHero(
  Novel novel,
  Preferences prefs, {
  required bool online,
  required Uri? proxyOrigin,
  required ImageProvider Function(Uri url) resolveRemote,
}) {
  if (!online || proxyOrigin == null) return null;
  final rawHero = novel.metadata['reviewedHero'];
  if (rawHero is! Fields || !isAllowedArtworkRating(rawHero, prefs)) {
    return null;
  }
  return resolveRemote(
    proxyOrigin.resolve('api/v1/artwork/entry/${novel.id}/hero'),
  );
}

/// Scope subtle neutral or cover-tinted surface styling to the current game's
/// action controls.
class ArtworkControls extends StatefulWidget {
  const ArtworkControls({
    required this.cover,
    required this.solid,
    required this.child,
    super.key,
  });

  final ImageProvider? cover;
  final bool solid;
  final Widget child;

  @override
  State<ArtworkControls> createState() => _ArtworkControlsState();
}

class _ArtworkControlsState extends State<ArtworkControls> {
  ColorScheme? _palette;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ArtworkControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.cover != oldWidget.cover) {
      _palette = null;
      _load();
    }
  }

  Future<void> _load() async {
    final cover = widget.cover;
    if (cover == null) return;
    try {
      final brightness = Theme.of(context).brightness;
      final colors = await ColorScheme.fromImageProvider(
        provider: cover,
        brightness: brightness,
      );
      if (mounted && cover == widget.cover) setState(() => _palette = colors);
    } on Object {
      // Missing or undecodable artwork must never prevent launching a game.
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final appColors = AppColors.of(context);
    final contrast = MediaQuery.highContrastOf(context);
    final colors = contrast ? theme.colorScheme : _palette ?? theme.colorScheme;
    final solid = widget.solid || contrast;
    return Theme(
      data: theme.copyWith(colorScheme: colors),
      child: GlassTheme(
        data: GlassTheme.of(context).copyWith(accentColor: colors.primary),
        child: RouteGlass(
          child: GlassContainer(
            padding: const EdgeInsets.all(12),
            surfaceStyle: GlassSurfaceStyle.solid,
            shape: const LiquidRoundedSuperellipse(borderRadius: 12),
            tintColor: _palette == null
                ? appColors.surface
                : Color.alphaBlend(
                    colors.primary.withValues(alpha: .06),
                    appColors.surface,
                  ).withValues(alpha: solid ? 1 : .92),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

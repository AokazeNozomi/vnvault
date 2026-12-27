import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/preferences.dart';
import '../../ui/art.dart';
import 'library_model.dart';

/// Resolves the permitted cover image provider for [novel], preferring the
/// locally cached reviewed rendition before querying remote artwork.
ImageProvider? resolveNovelCover(
  Novel novel,
  Preferences prefs, {
  required bool online,
  required ImageProvider Function(Uri url) resolveRemote,
  bool small = false,
}) {
  final reviewed = novel.reviewedCover(prefs);
  if (reviewed != null) return MemoryImage(reviewed);
  if (!online) return null;
  final poster = artwork(novel.metadata['image'], prefs, small: small);
  return poster == null ? null : resolveRemote(poster);
}

/// Scope cover colors to the current game's controls. The caller passes the
/// same permitted image provider used by the cover, or null when offline.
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
      final colors = await ColorScheme.fromImageProvider(
        provider: cover,
        brightness: Brightness.dark,
      );
      if (mounted && cover == widget.cover) setState(() => _palette = colors);
    } on Object {
      // Missing or undecodable artwork must never prevent launching a game.
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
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
            surfaceStyle: solid
                ? GlassSurfaceStyle.solid
                : GlassSurfaceStyle.glass,
            tintColor: Color.alphaBlend(
              colors.primary.withValues(alpha: .08),
              colors.surface,
            ).withValues(alpha: solid ? 1 : .85),
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

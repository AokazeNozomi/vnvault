import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/core/preferences.dart';
import 'package:vnvault/features/library/artwork_controls_view.dart';
import 'package:vnvault/features/library/library_model.dart';

void main() {
  testWidgets('cover tint stays local and resets when the cover is hidden', (
    tester,
  ) async {
    final original = ThemeData.dark();
    final image = await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      ui.Canvas(recorder).drawColor(const Color(0xffff4400), ui.BlendMode.src);
      final picture = recorder.endRecording();
      final frame = await picture.toImage(8, 8);
      final png = await frame.toByteData(format: ui.ImageByteFormat.png);
      frame.dispose();
      picture.dispose();
      return MemoryImage(png!.buffer.asUint8List());
    });
    expect(image, isNotNull);
    Widget panel(ImageProvider? cover) => MaterialApp(
      theme: original,
      home: Scaffold(
        body: ArtworkControls(
          cover: cover,
          solid: true,
          child: const Text('Play'),
        ),
      ),
    );
    ColorScheme palette() =>
        Theme.of(tester.element(find.text('Play'))).colorScheme;
    await tester.pumpWidget(panel(null));
    expect(palette(), original.colorScheme);
    expect(
      tester.widget<GlassContainer>(find.byType(GlassContainer)).surfaceStyle,
      GlassSurfaceStyle.solid,
    );
    await tester.runAsync(() async {
      await precacheImage(image!, tester.element(find.text('Play')));
    });
    await tester.pumpWidget(panel(image));
    for (
      var i = 0;
      i < 50 && palette().primary == original.colorScheme.primary;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    final colors = palette();
    expect(colors.primary, isNot(original.colorScheme.primary));
    final contrast =
        (colors.primary.computeLuminance() + .05) /
        (colors.onPrimary.computeLuminance() + .05);
    expect(contrast, greaterThanOrEqualTo(4.5));
    expect(
      Theme.of(tester.element(find.byType(ArtworkControls))).colorScheme,
      original.colorScheme,
    );
    await tester.pumpWidget(panel(null));
    expect(palette(), original.colorScheme);
  });

  test('resolveNovelCover falls back to storeCover safely and never bypasses blocked higher-priority sources', () {
    final origin = Uri.parse('https://library.example/vnvault/');
    final requested = <Uri>[];
    ImageProvider resolve(Uri url) {
      requested.add(url);
      return NetworkImage(url.toString());
    }

    final safeStore = Novel(42, 'Steam Game', 'managed/steam-42', false, {
      'storeCover': {
        'store': 'store-steam',
        'account': 'default',
        'productId': '1234',
        'available': true,
      },
    });
    expect(
      resolveNovelCover(
        safeStore,
        const Preferences(sexual: 0, violence: 0),
        online: true,
        proxyOrigin: origin,
        resolveRemote: resolve,
      ),
      isNotNull,
    );
    expect(
      requested.last.toString(),
      'https://library.example/vnvault/api/v1/artwork/entry/42/cover',
    );
    expect(requested.last.hasQuery, isFalse);

    // Adult storeCover requires prefs.sexual == 2.
    final adultStore = Novel(43, 'Adult Work', 'managed/adult-43', false, {
      'storeCover': {
        'store': 'store-dlsite',
        'account': 'default',
        'productId': 'RJ123456',
        'available': true,
        'isAdult': true,
      },
    });
    expect(
      resolveNovelCover(
        adultStore,
        const Preferences(sexual: 0),
        online: true,
        proxyOrigin: origin,
        resolveRemote: resolve,
      ),
      isNull,
    );
    expect(
      resolveNovelCover(
        adultStore,
        const Preferences(sexual: 1),
        online: true,
        proxyOrigin: origin,
        resolveRemote: resolve,
      ),
      isNull,
    );
    expect(
      resolveNovelCover(
        adultStore,
        const Preferences(sexual: 2),
        online: true,
        proxyOrigin: origin,
        resolveRemote: resolve,
      ),
      isNotNull,
    );

    // Unavailable storeCover or missing proxyOrigin returns null.
    final unavailable = Novel(44, 'No Cover', 'managed/no-cover', false, {
      'storeCover': {
        'store': 'store-dlsite',
        'account': 'default',
        'productId': 'RJ999999',
        'available': false,
      },
    });
    expect(
      resolveNovelCover(
        unavailable,
        const Preferences(sexual: 2),
        online: true,
        proxyOrigin: origin,
        resolveRemote: resolve,
      ),
      isNull,
    );
    expect(
      resolveNovelCover(
        safeStore,
        const Preferences(sexual: 2),
        online: true,
        proxyOrigin: null,
        resolveRemote: resolve,
      ),
      isNull,
    );

    // Blocked reviewedCover must NEVER fall through to storeCover.
    final blockedReviewed = Novel(45, 'Blocked Reviewed', 'managed/b1', false, {
      'reviewedCover': {'version': 'v1', 'sexual': 2, 'violence': 0},
      'storeCover': {
        'store': 'store-steam',
        'account': 'default',
        'productId': '555',
        'available': true,
      },
    });
    expect(
      resolveNovelCover(
        blockedReviewed,
        const Preferences(sexual: 0),
        online: true,
        proxyOrigin: origin,
        resolveRemote: resolve,
      ),
      isNull,
    );

    // Blocked VNDB image must NEVER fall through to storeCover.
    final blockedVndb = Novel(46, 'Blocked VNDB', 'managed/b2', false, {
      'image': {
        'url': 'https://vndb.example/img.jpg',
        'sexual': 2,
        'violence': 0,
        'votecount': 10,
      },
      'storeCover': {
        'store': 'store-steam',
        'account': 'default',
        'productId': '556',
        'available': true,
      },
    });
    expect(
      resolveNovelCover(
        blockedVndb,
        const Preferences(sexual: 0),
        online: true,
        proxyOrigin: origin,
        resolveRemote: resolve,
      ),
      isNull,
    );
  });

  test('novelCoverCacheKey changes across storeCover, VNDB image, and reviewedCover', () {
    final none = Novel(1, 'A', 'a', false, {});
    final store = Novel(1, 'A', 'a', false, {
      'storeCover': {
        'store': 'store-dlsite',
        'account': 'main',
        'productId': 'RJ111111',
        'available': true,
      },
    });
    final vndb = Novel(1, 'A', 'a', false, {
      'image': {
        'url': 'https://vndb.example/full.jpg',
        'thumbnail': 'https://vndb.example/thumb.jpg',
      },
      'storeCover': {
        'store': 'store-dlsite',
        'account': 'main',
        'productId': 'RJ111111',
        'available': true,
      },
    });
    final reviewed = Novel(1, 'A', 'a', false, {
      'reviewedCover': {'version': 'v2', 'digest': 'abc123'},
      'image': {
        'url': 'https://vndb.example/full.jpg',
        'thumbnail': 'https://vndb.example/thumb.jpg',
      },
      'storeCover': {
        'store': 'store-dlsite',
        'account': 'main',
        'productId': 'RJ111111',
        'available': true,
      },
    });

    final keys = [
      novelCoverCacheKey(none),
      novelCoverCacheKey(store),
      novelCoverCacheKey(vndb),
      novelCoverCacheKey(reviewed),
    ];
    expect(keys[0], isNull);
    expect(keys.toSet(), hasLength(4));
  });
}

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/core/preferences.dart';
import 'package:vnvault/features/connections/artwork_client.dart';
import 'package:vnvault/features/connections/connection_controller.dart';
import 'package:vnvault/features/launcher/launcher_controller.dart';
import 'package:vnvault/features/launcher/runtime.dart';
import 'package:vnvault/features/library/details_view.dart';
import 'package:vnvault/features/library/library_controller.dart';
import 'package:vnvault/features/library/library_model.dart';
import 'package:vnvault/features/settings/settings_controller.dart';
import 'package:vnvault/features/settings/settings_view.dart';
import 'package:vnvault/features/work/work_controller.dart';
import 'package:vnvault/i18n/strings.g.dart';

import '../../support/fakes.dart';

class _Catalog extends Library {
  _Catalog(this.novels);
  final List<Novel> novels;

  @override
  Future<Catalog> build() async =>
      (novels: novels, refreshing: false, stale: false);

  @override
  Future<Fields> details(Novel novel) async => novel.metadata;
}

// Each URI gets a distinct local image provider, including the thumbnail.
// A forbidden image must never reach this boundary, even if hidden later.
class _Artwork extends Fake implements ArtworkClient {
  final requested = <String, MemoryImage>{};
  final _local = <String, MemoryImage>{};

  Future<void> prepare(String path) async {
    final pixel = MemoryImage(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
        '+A8AAQUBAScY42YAAAAASUVORK5CYII=',
      ),
    );
    await precacheTestImage(pixel);
    _local[path] = pixel;
  }

  @override
  MemoryImage image(Uri url) {
    final image = _local[url.path];
    if (image == null) throw TestFailure('Unexpected artwork: ${url.path}');
    return requested[url.path] = image;
  }
}

Future<_Artwork> _open(
  WidgetTester tester,
  Fields metadata, {
  Size size = const Size(1280, 800),
  Preferences preferences = const Preferences(solid: true),
  List<Novel> related = const [],
  List<String> images = const [],
}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  final art = _Artwork();
  final connection = FakeLibraryConnection(
    online: true,
    preferences: preferences,
    origin: Uri.parse('https://library.invalid'),
    artwork: art,
  );
  for (final path in images) {
    await art.prepare(path);
  }
  final book = Novel(1, 'Tide Letters', 'Tide', false, metadata);
  final database = FakeLibraryDatabase();
  await tester.pumpWidget(
    TranslationProvider(
      child: ProviderScope(
        overrides: [
          connectionProvider.overrideWithValue(connection),
          gameRuntimeProvider.overrideWithValue(GameRuntime()),
          preferencesStoreProvider.overrideWithValue(database),
          saveMappingStoreProvider.overrideWithValue(database),
          libraryProvider.overrideWith(() => _Catalog([book, ...related])),
          transfersControllerProvider.overrideWithBuild(
            (ref, controller) =>
                (queue: const [], active: null, progress: null),
          ),
        ],
        child: MaterialApp(
          theme: ThemeData.dark(),
          builder: (_, child) => GlassTheme(
            data: const GlassThemeData(),
            child: InheritedGlassSurfaceStyle(
              surfaceStyle: preferences.solid
                  ? GlassSurfaceStyle.solid
                  : GlassSurfaceStyle.glass,
              child: child!,
            ),
          ),
          home: DetailsView(novel: book),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  expect(tester.takeException(), isNull);
  return art;
}

Future<void> _show(WidgetTester tester, String text) async {
  await tester.scrollUntilVisible(
    find.text(text),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.pumpAndSettle();
}

Future<void> _toggle(WidgetTester tester, String title) async {
  final navigator = Navigator.of(tester.element(find.byType(DetailsView)));
  unawaited(
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(body: SettingsView(onDisconnect: () async {})),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text(title));
  await tester.pumpAndSettle();
  navigator.pop();
  await tester.pumpAndSettle();
}

Fields _image(String name, int sexual, int violence) => {
  'url': 'https://art.invalid/$name',
  'thumbnail': 'https://art.invalid/$name-thumb',
  'sexual': sexual,
  'violence': violence,
  'votecount': 5,
};

void main() {
  for (final width in [390, 1280]) {
    testWidgets('Title, releases and owned relations at width $width', (
      tester,
    ) async {
      await _open(
        tester,
        {
          'id': 'v41',
          'title': 'Lighthouse Letters',
          'original': '潮の便り',
          'romaji': 'Shio no Tayori',
          'aliases': [
            'Cape Mail',
            'Shio no Tayori',
            'Tide Letters',
            '潮の便り',
            'Beacon Post',
            ' Cape Mail ',
            '',
          ],
          'developers': <Fields>[
            {'name': 'Cove Studio'},
          ],
          'publishers': <Fields>[
            {'name': 'Kite'},
          ],
          'released': '2020-01-02',
          'length': 135,
          'rating': 83.5,
          'releases': <Fields>[
            {
              'title': 'First edition',
              'released': '2020-03-04',
              'producers': <Fields>[
                {'name': 'Kite', 'publisher': true},
                {'name': 'Cove Studio', 'publisher': false},
              ],
            },
            {
              'title': 'Translation',
              'released': '2022-05-06',
              'patch': true,
              'producers': <Fields>[
                {'name': 'Moss', 'publisher': true},
              ],
            },
          ],
          'relations': <Fields>[
            {'id': 'v42', 'title': 'Later', 'relation': 'sequel'},
            {'id': 'v43', 'title': 'Earlier', 'relation': 'prequel'},
          ],
          'links': <Fields>[
            {'label': 'Homepage', 'url': 'https://studio.invalid/tide'},
          ],
        },
        size: Size(width.toDouble(), 800),
        related: [
          Novel(7, 'Local sequel', 'Next', false, {'id': 'v42'}),
        ],
      );
      for (final text in [
        'Tide Letters',
        '潮の便り',
        'Shio no Tayori',
        'Lighthouse Letters · Cape Mail · Beacon Post',
        'Cove Studio',
        'Publishers · Kite, Moss',
        '2020-01-02',
        '★  83.5 / 100',
        '135 min',
      ]) {
        expect(find.text(text), findsOneWidget);
      }
      await _show(tester, 'Releases & patches');
      expect(find.text('2020-03-04 · Kite, Cove Studio'), findsOneWidget);
      expect(find.text('2022-05-06 · Moss'), findsOneWidget);
      ListTile tile(String text) =>
          tester.widget<ListTile>(find.widgetWithText(ListTile, text));
      expect(
        (tile('First edition').leading! as Icon).icon,
        Icons.album_outlined,
      );
      expect(
        (tile('Translation').leading! as Icon).icon,
        Icons.extension_rounded,
      );

      await _show(tester, 'Related titles');
      expect(find.text('https://studio.invalid/tide'), findsOneWidget);
      expect(find.text('prequel'), findsOneWidget);
      expect(tile('Earlier').onTap, isNull);
      expect(tile('Earlier').trailing, isNull);
      expect(
        (tile('Later').trailing! as Icon).icon,
        Icons.chevron_right_rounded,
      );
      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();
      expect(find.text('Local sequel'), findsOneWidget);
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Related titles'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('The three tag switches independently update the rated chips', (
    tester,
  ) async {
    await _open(tester, {
      'tags': <Fields>[
        {'name': 'Coast', 'category': 'cont', 'rating': 2.7, 'spoiler': 0},
        {'name': 'Voiced', 'category': 'tech', 'rating': 1.5, 'spoiler': 0},
        {'name': 'Romance', 'category': 'ero', 'rating': 2, 'spoiler': 0},
      ],
    });
    final content = find.widgetWithText(Chip, 'Coast · 2.7');
    final technical = find.widgetWithText(Chip, 'Voiced · 1.5');
    final sensitive = find.widgetWithText(Chip, 'Romance · 2');
    expect(content, findsOneWidget);
    expect(technical, findsOneWidget);
    expect(sensitive, findsNothing);
    await _toggle(tester, 'Show content tags');
    expect(content, findsNothing);
    expect(technical, findsOneWidget);
    await _toggle(tester, 'Show sexual tags');
    expect(sensitive, findsOneWidget);
    expect(technical, findsOneWidget);
    await _toggle(tester, 'Show technical tags');
    expect(technical, findsNothing);
    expect(sensitive, findsOneWidget);
    expect(content, findsNothing);
  });

  for (final width in [390, 1280]) {
    for (final level in [0, 1, 2]) {
      testWidgets(
        'Description, cast, voices and traits at level $level, width $width',
        (tester) async {
          await _open(
            tester,
            {
              'description':
                  'A letter arrives. [spoiler]The keeper wrote it.[/spoiler] '
                  'It is raining.',
              'tags': <Fields>[
                for (var i = 0; i <= 2; i++) {'name': 'Theme $i', 'spoiler': i},
              ],
              'characters': <Fields>[
                for (var i = 0; i <= 2; i++)
                  {
                    'name': 'Reader $i',
                    'role': 'main',
                    'voices': <Fields>[
                      {'name': 'Voice $i'},
                    ],
                    'description':
                        'At the pier. [SPOILER]Keeper of the key.[/SPOILER] '
                        'Likes to sail.',
                    'spoiler': i,
                    'traits': <Fields>[
                      for (var j = 0; j <= 2; j++)
                        {'name': 'Trait $j', 'spoiler': j},
                    ],
                  },
              ],
            },
            preferences: Preferences(solid: true, spoiler: level),
            size: Size(width.toDouble(), 800),
          );
          await _show(tester, 'Details');
          final visible = level == 2 ? findsOneWidget : findsNothing;
          final hidden = level < 2 ? findsOneWidget : findsNothing;
          expect(find.textContaining('A letter arrives.'), findsOneWidget);
          expect(find.textContaining('The keeper wrote it.'), visible);
          expect(find.textContaining('[Spoiler hidden]'), hidden);
          expect(find.textContaining('It is raining.'), findsOneWidget);
          expect(find.textContaining('[spoiler]'), findsNothing);
          expect(find.textContaining('[/spoiler]'), findsNothing);
          for (var i = 0; i <= 2; i++) {
            expect(
              find.text('Theme $i'),
              i <= level ? findsOneWidget : findsNothing,
            );
          }
          // Inspect the collapsed cast before expanding the first card moves
          // later entries beyond the phone's lazy list viewport.
          await _show(tester, 'Reader $level');
          expect(find.byType(ExpansionTile), findsNWidgets(level + 1));
          for (var i = 0; i <= 2; i++) {
            final allowed = i <= level ? findsOneWidget : findsNothing;
            expect(find.text('Reader $i'), allowed);
            expect(find.text('main · Voice $i'), allowed);
          }
          expect(find.textContaining('Keeper of the key.'), findsNothing);
          await tester.tap(find.text('Reader 0'));
          await tester.pumpAndSettle();
          expect(find.textContaining('At the pier.'), findsOneWidget);
          expect(
            find.text('At the pier. [Spoiler hidden] Likes to sail.'),
            hidden,
          );
          expect(find.textContaining('Keeper of the key.'), visible);
          expect(find.textContaining('Likes to sail.'), findsOneWidget);
          expect(find.textContaining('[SPOILER]'), findsNothing);
          expect(find.textContaining('[/SPOILER]'), findsNothing);
          for (var i = 0; i <= 2; i++) {
            final allowed = i <= level ? findsOneWidget : findsNothing;
            expect(find.widgetWithText(Chip, 'Trait $i'), allowed);
          }
        },
      );
    }
  }

  for (final (sexual, violence, allowed) in [
    (0, 0, ['/safe']),
    (1, 0, ['/safe', '/east']),
    (2, 0, ['/safe', '/east']),
    (0, 1, ['/safe', '/west']),
    (1, 1, ['/safe', '/east', '/west']),
    (2, 1, ['/safe', '/east', '/west', '/cover']),
    (0, 2, ['/safe', '/west']),
    (1, 2, ['/safe', '/east', '/west', '/reader-thumb']),
    (2, 2, ['/safe', '/east', '/west', '/cover', '/reader-thumb', '/both']),
  ]) {
    testWidgets('Artwork limits $sexual / $violence filter before loading', (
      tester,
    ) async {
      final art = await _open(
        tester,
        {
          'image': _image('cover', 2, 1),
          'screenshots': <Fields>[
            _image('safe', 0, 0),
            _image('east', 1, 0),
            _image('west', 0, 1),
            _image('both', 2, 2),
            {..._image('unrated', 0, 0), 'votecount': 0},
            {'url': 'https://art.invalid/missing', 'sexual': 0},
          ],
          'characters': <Fields>[
            {'name': 'Reader', 'spoiler': 0, 'image': _image('reader', 1, 2)},
          ],
        },
        preferences: Preferences(
          solid: true,
          sexual: sexual,
          violence: violence,
        ),
        size: const Size(1280, 1000),
        images: allowed,
      );
      expect(art.requested.keys, unorderedEquals(allowed));
      final shots = tester
          .widgetList<Image>(find.byType(Image))
          .where(
            (image) => image.semanticLabel?.startsWith('Screenshot ') == true,
          );
      expect(shots.map((image) => image.image), [
        art.requested['/safe'],
        if (sexual >= 1) art.requested['/east'],
        if (violence >= 1) art.requested['/west'],
        if (sexual == 2 && violence == 2) art.requested['/both'],
      ]);
      if (sexual == 0 && violence == 1) {
        final west = art.requested['/west']!;
        await tester.tap(find.image(west));
        await tester.pumpAndSettle();
        expect(
          find.descendant(
            of: find.byType(InteractiveViewer),
            matching: find.image(west),
          ),
          findsOneWidget,
        );
      }
    });
  }
}

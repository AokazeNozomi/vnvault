import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vnvault/core/theme.dart';
import 'package:vnvault/core/web_scroll_behavior.dart';
import 'package:vnvault/features/auth/auth_model.dart';
import 'package:vnvault/features/connections/web_rpc_transport.dart';
import 'package:vnvault/i18n/strings.g.dart';
import 'package:vnvault/ui/admin_error.dart';
import 'package:vnvault/ui/console_chrome.dart';
import 'package:vnvault/ui/glass_controls.dart';

final _failingProvider = FutureProvider<String>((ref) async {
  throw const AdminStatusError(500);
});

void main() {
  test('WebRpcTransport enforces same-origin, JSON POST, no redirects, and 401 callback', () async {
    http.BaseRequest? seen;
    var unauthorizedCalls = 0;
    final transport = WebRpcTransport(
      origin: Uri.parse('https://vnvault.example'),
      onUnauthorized: () => unauthorizedCalls++,
      inner: MockClient((request) async {
        seen = request;
        if (request.url.path == '/api/rpc/unauthorized') {
          return http.Response('', 401);
        }
        return http.Response('{}', 200);
      }),
    );
    addTearDown(transport.close);

    final ok = await transport.post(
      Uri.parse('https://vnvault.example/api/rpc/admin/execute'),
      body: '{}',
    );
    expect(ok.statusCode, 200);
    expect(seen?.followRedirects, isFalse);
    expect(
      seen?.headers['content-type'],
      'application/json; charset=utf-8',
    );
    expect(unauthorizedCalls, 0);

    await expectLater(
      transport.post(
        Uri.parse('https://evil.example/api/rpc/admin/execute'),
        body: '{}',
      ),
      throwsA(isA<AdminStatusError>().having((e) => e.status, 'code', 403)),
    );

    final unauth = await transport.post(
      Uri.parse('https://vnvault.example/api/rpc/unauthorized'),
      body: '{}',
    );
    expect(unauth.statusCode, 401);
    await Future<void>.delayed(Duration.zero);
    expect(unauthorizedCalls, 1);
  });

  testWidgets('ConsoleFetch shows error and Retry immediately when retry is disabled', (
    tester,
  ) async {
    await tester.pumpWidget(
      TranslationProvider(
        child: ProviderScope(
          retry: (_, _) => null,
          child: MaterialApp(
            theme: buildAppTheme(Brightness.dark),
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => ConsoleFetch<String>(
                  value: ref.watch(_failingProvider),
                  onRetry: () => ref.invalidate(_failingProvider),
                  builder: Text.new,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('FocusableGlassSwitchRow hides focus outline in touch mode and shows rounded ring in traditional mode', (
    tester,
  ) async {
    addTearDown(
      () => FocusManager.instance.highlightStrategy =
          FocusHighlightStrategy.automatic,
    );
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTouch;

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.dark),
        builder: (_, child) => GlassTheme(
          data: const GlassThemeData(),
          child: InheritedGlassSurfaceStyle(
            surfaceStyle: GlassSurfaceStyle.solid,
            child: child!,
          ),
        ),
        home: Scaffold(
          body: FocusableGlassSwitchRow(
            title: const Text('Reduce transparency'),
            value: false,
            onChanged: (_) {},
            autofocus: true,
          ),
        ),
      ),
    );
    await tester.pump();

    BoxDecoration? rowDecoration() {
      final box = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byType(FocusableGlassSwitchRow),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      return box.decoration is BoxDecoration
          ? box.decoration as BoxDecoration
          : null;
    }

    expect(rowDecoration()?.border, isNull);

    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    await tester.pump();
    final traditional = rowDecoration();
    expect(traditional?.border, isNotNull);
    expect(traditional?.borderRadius, BorderRadius.circular(10));
  });

  test('AuthStatus and AuthApiKey format display labels without exposing oidc hashes', () {
    const hashUser = 'oidc:2e35ceeeba4b1dfa4f829eb3b0bee2a34f98b2a38b2c0016c96de5537afd5354';
    final withName = AuthStatus.fromJson({
      'mode': 'oidc',
      'providerName': 'Authelia',
      'user': hashUser,
      'displayName': 'boolean',
    });
    expect(withName.userDisplayLabel, 'boolean');

    final legacyOidc = AuthStatus.fromJson({
      'mode': 'oidc',
      'providerName': 'Authelia',
      'user': hashUser,
    });
    expect(legacyOidc.userDisplayLabel, 'Authelia');

    final local = AuthStatus.fromJson({
      'mode': 'local',
      'user': 'local:admin',
    });
    expect(local.userDisplayLabel, 'admin');

    final external = AuthStatus.fromJson({
      'mode': 'external',
      'user': 'external:proxyuser',
    });
    expect(external.userDisplayLabel, 'proxyuser');

    final keyWithName = AuthApiKey.fromJson({
      'id': 'k1',
      'name': 'iPad',
      'owner': hashUser,
      'displayName': 'boolean',
      'scopes': ['admin'],
    });
    expect(keyWithName.ownerDisplayLabel, 'boolean');

    final legacyKey = AuthApiKey.fromJson({
      'id': 'k2',
      'name': 'Deck',
      'owner': hashUser,
      'scopes': ['admin'],
    });
    expect(legacyKey.ownerDisplayLabel, 'SSO');
    expect(legacyKey.ownerDisplayLabel, isNot(contains('2e35ceeeba')));
  });

  testWidgets('WebBottomEdgeScrollGuard absorbs bottom-edge drags while allowing mid-screen drags and bottom taps', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 600);
    addTearDown(tester.view.reset);

    final controller = ScrollController();
    addTearDown(controller.dispose);
    var tapped = 0;

    await tester.pumpWidget(
      MaterialApp(
        scrollBehavior: const WebScrollBehavior(),
        home: WebBottomEdgeScrollGuard(
          child: Scaffold(
            body: Stack(
              children: [
                ListView.builder(
                  controller: controller,
                  itemCount: 40,
                  itemBuilder: (_, i) => SizedBox(
                    height: 60,
                    child: Text('Item $i'),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 28,
                  child: GestureDetector(
                    onTap: () => tapped++,
                    child: const ColoredBox(color: Colors.transparent),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    // Touch drag starting in the bottom 28px strip must not scroll the ListView.
    final edgeGesture = await tester.startGesture(
      const Offset(200, 592),
      kind: PointerDeviceKind.touch,
    );
    await edgeGesture.moveBy(const Offset(0, -120));
    await edgeGesture.up();
    await tester.pumpAndSettle();
    expect(controller.offset, 0);

    // Simple tap inside the bottom strip still reaches underlying controls.
    await tester.tapAt(const Offset(200, 592));
    await tester.pump();
    expect(tapped, 1);

    // Touch drag starting above the strip scrolls normally.
    final midGesture = await tester.startGesture(
      const Offset(200, 350),
      kind: PointerDeviceKind.touch,
    );
    await midGesture.moveBy(const Offset(0, -120));
    await midGesture.up();
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(0));
  });
}

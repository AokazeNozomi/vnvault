import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Platform-provided opener for external links (overridden in `main.dart`).
final externalUrlOpenerProvider = Provider<void Function(Uri)>((_) => (_) {});

/// Opens [uri] through [externalUrlOpenerProvider] only when its scheme is HTTPS.
void openExternalHttpsUrl(WidgetRef ref, Uri uri) {
  if (uri.scheme == 'https') {
    ref.read(externalUrlOpenerProvider)(uri);
  }
}

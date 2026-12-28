import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import 'app/admin_app.dart';
import 'ui/external_links.dart';

void main() {
  runApp(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        externalUrlOpenerProvider.overrideWithValue((target) {
          if (target.scheme == 'https') {
            web.window.open(target.toString(), '_blank', 'noopener,noreferrer');
          }
        }),
      ],
      child: AdminApp(
        navigate: (target) => web.window.location.assign(target.toString()),
      ),
    ),
  );
}

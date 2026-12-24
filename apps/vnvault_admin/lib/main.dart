import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:web/web.dart' as web;

import 'app/admin_app.dart';

void main() {
  runApp(
    ProviderScope(
      retry: (_, _) => null,
      child: AdminApp(
        navigate: (target) => web.window.location.assign(target.toString()),
      ),
    ),
  );
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/translations.g.dart';
import '../features/auth/auth_controller.dart';
import '../features/auth/sign_in_view.dart';
import '../ui/admin_chrome.dart';
import 'console_shell.dart';

class AdminApp extends ConsumerWidget {
  const AdminApp({required this.navigate, super.key});
  final void Function(Uri) navigate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(identityProvider);
    final ready = session.asData?.value;
    final authorized = ready?.authorized == true;

    Future<void> logout() async {
      final next = await ref.read(authControllerProvider.notifier).logout();
      if (context.mounted && next != null) navigate(next);
    }

    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
    );
    return MaterialApp(
      // Drop every route, including secret dialogs, on session changes.
      key: ValueKey((authorized, ready?.user)),
      title: t.common.adminTitle,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: green,
          primary: green,
          surface: Colors.white,
          onSurface: ink,
          error: fault,
        ),
        scaffoldBackgroundColor: const Color(0xfff4f6f6),
        inputDecorationTheme: InputDecorationTheme(
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            shape: shape,
            minimumSize: const Size(48, 44),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            shape: shape,
            minimumSize: const Size(48, 42),
            side: const BorderSide(color: border),
          ),
        ),
        visualDensity: VisualDensity.standard,
      ),
      home: authorized
          ? ConsoleShell(
              username: ready!.user ?? t.common.administrator,
              logout: logout,
            )
          : Scaffold(
              body: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: Fetch(
                      session,
                      () => ref.invalidate(identityProvider),
                      (status) => SignInView(
                        status: status,
                        navigate: navigate,
                        logout: logout,
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

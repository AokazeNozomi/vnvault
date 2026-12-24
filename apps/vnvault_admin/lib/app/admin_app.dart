import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/admin.dart';
import '../core/translations.g.dart';
import '../features/console/console_controller.dart';
import '../features/console/console_view.dart';
import '../features/console/widgets.dart';

class AdminApp extends ConsumerWidget {
  const AdminApp({required this.navigate, super.key});
  final void Function(Uri) navigate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(identityProvider);
    final ready = session.asData?.value;
    final authorized =
        ready?['authenticated'] == true && ready?['admin'] == true;
    Future<void> logout() async {
      final result = await ref.read(backendProvider).logout();
      if (!context.mounted) return;
      ref.invalidate(backendProvider);
      final next = Uri.tryParse(result.field('redirect'));
      if (next != null &&
          next.scheme == 'https' &&
          next.userInfo.isEmpty &&
          next.host.isNotEmpty) {
        navigate(next);
      }
    }

    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(10),
    );
    return MaterialApp(
      // Drop every route, including secret dialogs, on session changes.
      key: ValueKey((authorized, ready?['user'])),
      title: 'VNVault Admin',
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
          ? ConsoleView(
              username: ready!.field('user', 'Administrator'),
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
                      (status) => _SignIn(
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

class _SignIn extends ConsumerStatefulWidget {
  const _SignIn({
    required this.status,
    required this.navigate,
    required this.logout,
  });
  final Json status;
  final void Function(Uri) navigate;
  final Future<void> Function() logout;
  @override
  ConsumerState<_SignIn> createState() => _SignInState();
}

class _SignInState extends ConsumerState<_SignIn> {
  final name = TextEditingController();
  final secret = TextEditingController();
  bool pending = false;
  String? warning;

  bool get setup => widget.status['setupRequired'] == true;
  void oidc() => widget.navigate(
    ref.read(backendProvider).origin.resolve('/auth/oidc/login'),
  );

  @override
  void initState() {
    super.initState();
    if (widget.status['mode'] == 'oidc' &&
        widget.status['autoLogin'] == true &&
        widget.status['authenticated'] != true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) oidc();
      });
    }
  }

  Future<void> login() async {
    if (pending) return;
    if (name.text.trim().isEmpty || secret.text.isEmpty) {
      setState(() => warning = 'Enter a username and password.');
      return;
    }
    if (setup &&
        (!RegExp(r'^[A-Za-z0-9._-]{1,64}$').hasMatch(name.text.trim()) ||
            secret.text.length < 12 ||
            secret.text.length > 256)) {
      setState(
        () => warning = 'Use 1–64 letters, digits, dots, underscores or hyphens for the username and 12–256 characters for the password.',
      );
      return;
    }
    setState(() {
      pending = true;
      warning = null;
    });
    try {
      final submit = ref
          .read(backendProvider)
          .login(setup, name.text.trim(), secret.text);
      secret.clear();
      await submit;
      if (mounted) ref.invalidate(identityProvider);
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => warning = e is AdminError && e.status == 401
              ? 'Check your username and password.'
              : reason(e),
        );
      }
    } finally {
      if (mounted) setState(() => pending = false);
    }
  }

  @override
  void dispose() {
    name.dispose();
    secret.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mode = widget.status.field('mode');
    final denied = widget.status['authenticated'] == true;
    final title = setup ? t.console.create : t.console.signIn;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Brand(),
        const SizedBox(height: 26),
        Pane(
          'Server administration',
          children: [
            if (denied) ...[
              const Text('This account does not have administrator access.'),
              ActionButton(t.console.signOut, Icons.logout, widget.logout),
            ] else if (mode == 'oidc')
              FilledButton(
                onPressed: oidc,
                child: const Text('Continue with single sign-on'),
              )
            else if (mode == 'external') ...[
              const Text(
                'Sign in through the configured proxy, then try again.',
              ),
              OutlinedButton(
                onPressed: () => ref.invalidate(identityProvider),
                child: Text(t.console.retry),
              ),
            ] else if (mode == 'local') ...[
              if (setup)
                const Padding(
                  padding: EdgeInsets.only(bottom: 18),
                  child: Text(
                    'Set up the first administrator with a password of at least 12 characters.',
                  ),
                ),
              TextField(
                controller: name,
                enabled: !pending,
                autofillHints: const [AutofillHints.username],
                decoration: InputDecoration(labelText: t.console.username),
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 16),
              TextField(
                controller: secret,
                enabled: !pending,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                autofillHints: [
                  setup ? AutofillHints.newPassword : AutofillHints.password,
                ],
                onSubmitted: (_) => login(),
                decoration: InputDecoration(labelText: t.console.password),
              ),
              const SizedBox(height: 18),
              FilledButton(
                onPressed: pending ? null : login,
                child: Text(pending ? 'Signing in…' : title),
              ),
              if (warning != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(warning!, style: const TextStyle(color: fault)),
                ),
            ] else
              const Text(
                'Browser access is unavailable. Check the server configuration.',
              ),
          ],
        ),
      ],
    );
  }
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/admin_client.dart';
import '../../app/ui/admin_chrome.dart';
import '../../app/ui/admin_dialogs.dart';
import '../../core/admin_models.dart';
import '../../core/translations.g.dart';
import 'auth_controller.dart';

final _validSetupUsername = RegExp(r'^[A-Za-z0-9._-]{1,64}$');

class SignInView extends ConsumerStatefulWidget {
  const SignInView({
    required this.status,
    required this.navigate,
    required this.logout,
    super.key,
  });

  final AuthStatus status;
  final void Function(Uri) navigate;
  final Future<void> Function() logout;

  @override
  ConsumerState<SignInView> createState() => _SignInViewState();
}

class _SignInViewState extends ConsumerState<SignInView> {
  final name = TextEditingController();
  final secret = TextEditingController();
  bool pending = false;
  String? warning;

  bool get setup => widget.status.setupRequired;

  void oidc() => widget.navigate(
    ref
        .read(authControllerProvider.notifier)
        .origin
        .resolve('/auth/oidc/login'),
  );

  @override
  void initState() {
    super.initState();
    if (widget.status.mode == 'oidc' &&
        widget.status.autoLogin &&
        !widget.status.authenticated) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) oidc();
      });
    }
  }

  Future<void> login() async {
    if (pending) return;
    final text = t.auth;
    if (name.text.trim().isEmpty || secret.text.isEmpty) {
      setState(() => warning = text.missingCredentials);
      return;
    }
    if (setup &&
        (!_validSetupUsername.hasMatch(name.text.trim()) ||
            secret.text.length < 12 ||
            secret.text.length > 256)) {
      setState(() => warning = text.invalidSetupCredentials);
      return;
    }
    setState(() {
      pending = true;
      warning = null;
    });
    try {
      final submit = ref
          .read(authControllerProvider.notifier)
          .login(
            setup: setup,
            username: name.text.trim(),
            password: secret.text,
          );
      secret.clear();
      await submit;
    } on Object catch (e) {
      if (mounted) {
        setState(
          () => warning = e is AdminError && e.status == 401
              ? text.invalidCredentials
              : errorReason(e),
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
    final text = t.auth;
    final mode = widget.status.mode;
    final denied = widget.status.authenticated;
    final title = setup ? text.create : text.signIn;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Brand(),
        const SizedBox(height: 26),
        Pane(
          text.heading,
          children: [
            if (denied) ...[
              Text(text.denied),
              ActionButton(t.common.signOut, Icons.logout, widget.logout),
            ] else if (mode == 'oidc')
              FilledButton(onPressed: oidc, child: Text(text.ssoButton))
            else if (mode == 'external') ...[
              Text(text.externalHelp),
              OutlinedButton(
                onPressed: () => ref.invalidate(identityProvider),
                child: Text(t.common.retry),
              ),
            ] else if (mode == 'local') ...[
              if (setup)
                Padding(
                  padding: const EdgeInsets.only(bottom: 18),
                  child: Text(text.setupHelp),
                ),
              TextField(
                controller: name,
                enabled: !pending,
                autofillHints: const [AutofillHints.username],
                decoration: InputDecoration(labelText: text.username),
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
                decoration: InputDecoration(labelText: text.password),
              ),
              const SizedBox(height: 18),
              FilledButton(
                onPressed: pending ? null : login,
                child: Text(pending ? text.signingIn : title),
              ),
              if (warning != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(warning!, style: const TextStyle(color: fault)),
                ),
            ] else
              Text(t.common.unavailable),
          ],
        ),
      ],
    );
  }
}

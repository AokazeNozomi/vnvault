import 'package:adaptive_fold_kit/adaptive_fold_kit.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/origins.dart';
import '../../i18n/strings.g.dart';
import '../../ui/art.dart';

class ConnectForm extends StatefulWidget {
  const ConnectForm({
    required this.onConnect,
    this.initialServer,
    this.initialProfile,
    super.key,
  });
  final String? initialServer;
  final String? initialProfile;
  final Future<void> Function(Uri, String, String) onConnect;
  @override
  State<ConnectForm> createState() => _ConnectFormState();
}

class _ConnectFormState extends State<ConnectForm> {
  late final _server = TextEditingController(text: widget.initialServer ?? ''),
      _token = TextEditingController(),
      _profile = TextEditingController(text: widget.initialProfile ?? 'Player');
  String? _error;
  bool _busy = false;

  @override
  void didUpdateWidget(ConnectForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_server.text.isEmpty &&
        widget.initialServer != null &&
        widget.initialServer != oldWidget.initialServer) {
      _server.text = widget.initialServer!;
      if (widget.initialProfile != null) {
        _profile.text = widget.initialProfile!;
      }
    }
  }

  @override
  void dispose() {
    _token.dispose();
    _server.dispose();
    _profile.dispose();
    super.dispose();
  }

  Future<void> _submit(bool offline) async {
    if (_busy) return;
    if (_profile.text.trim().isEmpty ||
        (_token.text.trim().isEmpty && !offline)) {
      setState(() => _error = context.t.profileRequired);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final uri = parseServerOrigin(_server.text);
      final token = offline ? '' : _token.text.trim();
      _token.clear();
      await widget.onConnect(uri, token, _profile.text.trim());
    } on FormatException {
      if (mounted) _error = context.t.invalidServer;
    } on Object {
      if (mounted) _error = context.t.error;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final compact = AdaptiveLayoutSpec.of(context).usesBottomDock;
    final welcome = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Row(
          children: [
            Icon(Icons.auto_stories_rounded, color: accent, size: 34),
            SizedBox(width: 12),
            Text(
              'VNVault',
              style: TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w700,
                letterSpacing: -.8,
              ),
            ),
          ],
        ),
        SizedBox(height: compact ? 22 : 124),
        Text(
          context.t.welcomeHeading,
          style: TextStyle(
            fontSize: compact ? 35 : 52,
            height: 1.05,
            fontWeight: FontWeight.w700,
            letterSpacing: -1.6,
          ),
        ),
        const SizedBox(height: 14),
        Text(
          context.t.welcomeBody,
          style: TextStyle(fontSize: 16, height: 1.5),
        ),
      ],
    );
    final form = GlassContainer(
      padding: const EdgeInsets.all(28),
      tintColor: const Color(0xdd11172a),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.t.openLibrary,
            style: Theme.of(context).textTheme.headlineSmall
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 22),
          TextField(
            controller: _server,
            autofocus: true,
            enabled: !_busy,
            keyboardType: TextInputType.url,
            autocorrect: false,
            enableSuggestions: false,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: context.t.serverAddress,
              hintText: 'https://library.example.org',
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _profile,
            enabled: !_busy,
            textInputAction: TextInputAction.next,
            decoration: InputDecoration(
              labelText: context.t.profileName,
              helperText: context.t.profileHelp,
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _token,
            enabled: !_busy,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            onSubmitted: (_) => _submit(false),
            decoration: InputDecoration(
              labelText: context.t.accessToken,
              helperText: context.t.tokenHelp,
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                _error!,
                style: const TextStyle(color: Color(0xffffc0ba)),
              ),
            ),
          const SizedBox(height: 22),
          FilledButton.icon(
            onPressed: _busy ? null : () => _submit(false),
            icon: const Icon(Icons.arrow_forward_rounded),
            label: Text(context.t.connect),
          ),
          TextButton(
            onPressed: _busy ? null : () => _submit(true),
            child: Text(context.t.openOffline),
          ),
        ],
      ),
    );
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const CustomPaint(painter: Dusk()),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [Color(0xdf070a17), Color(0x48070a17)],
              ),
            ),
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: EdgeInsets.all(compact ? 18 : 48),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1100),
                  child: compact
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [welcome, const SizedBox(height: 26), form],
                        )
                      : Row(
                          children: [
                            Expanded(child: welcome),
                            const SizedBox(width: 24),
                            Expanded(child: form),
                          ],
                        ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

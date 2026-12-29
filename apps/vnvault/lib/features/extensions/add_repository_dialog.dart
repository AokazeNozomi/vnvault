import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../i18n/strings.g.dart';
import '../../ui/admin_error.dart';
import 'extensions_controller.dart';
import 'extensions_model.dart';

final _hostPattern = RegExp(r'^[a-z0-9][a-z0-9.-]*\.[a-z]{2,63}$');
final _controlChars = RegExp(r'[\x00-\x1f\x7f]');

/// Two-step dialog to preview a third-party HTTPS `index.json` repository and
/// explicitly approve its declared network hosts before saving it.
class AddRepositoryDialog extends ConsumerStatefulWidget {
  const AddRepositoryDialog({super.key});

  /// Returns the canonical added repository URL, or `null` if cancelled.
  static Future<String?> show(BuildContext context) => showDialog<String>(
    context: context,
    builder: (_) => const AddRepositoryDialog(),
  );

  @override
  ConsumerState<AddRepositoryDialog> createState() =>
      _AddRepositoryDialogState();
}

class _AddRepositoryDialogState extends ConsumerState<AddRepositoryDialog> {
  final _urlFormKey = GlobalKey<FormState>();
  final _hostsFormKey = GlobalKey<FormState>();
  final _urlController = TextEditingController();
  final _extraHostsController = TextEditingController();

  RepositoryPreview? _preview;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _urlController.dispose();
    _extraHostsController.dispose();
    super.dispose();
  }

  String? _validateUrl(String? raw) {
    final s = context.t;
    final value = raw?.trim() ?? '';
    if (value.isEmpty) return s.valueRequired;
    if (value.length > 2048 ||
        _controlChars.hasMatch(value) ||
        value.contains(r'\') ||
        value.toLowerCase().contains('%5c')) {
      return s.repoUrlInvalid;
    }
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.scheme.toLowerCase() != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.authority.contains('@') ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.hasPort && uri.port != 443) ||
        !uri.path.endsWith('/index.json') ||
        !_hostPattern.hasMatch(uri.host.toLowerCase())) {
      return s.repoUrlInvalid;
    }
    return null;
  }

  List<String> _parseExtraHosts(String raw) => raw
      .split(RegExp(r'[\s,;]+'))
      .map((entry) => entry.trim().toLowerCase())
      .where((entry) => entry.isNotEmpty)
      .toList();

  String? _validateExtraHosts(String? raw) {
    final hosts = _parseExtraHosts(raw ?? '');
    for (final host in hosts) {
      if (host.length > 255 ||
          _controlChars.hasMatch(host) ||
          !_hostPattern.hasMatch(host)) {
        return context.t.repoHostInvalid(host: host);
      }
    }
    final declared = _preview?.declaredHosts.toSet() ?? const <String>{};
    if ({...declared, ...hosts}.length > 32) {
      return context.t.repoTooManyHosts;
    }
    return null;
  }

  Future<void> _runPreview() async {
    if (_busy || !_urlFormKey.currentState!.validate()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final preview = await ref
          .read(extensionsControllerProvider.notifier)
          .previewRepository(_urlController.text.trim());
      if (!mounted) return;
      if (preview.alreadyConfigured) {
        setState(() {
          _error = context.t.repoAlreadyExistsError;
        });
        return;
      }
      setState(() {
        _preview = preview;
      });
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = errorReason(error, context.t);
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmAdd() async {
    final preview = _preview;
    if (preview == null || _busy || !_hostsFormKey.currentState!.validate()) {
      return;
    }
    final hosts = <String>{
      ...preview.declaredHosts,
      ..._parseExtraHosts(_extraHostsController.text),
    }.toList()..sort();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(extensionsControllerProvider.notifier)
          .addRepository(url: preview.url, hosts: hosts);
      if (!mounted) return;
      Navigator.pop(context, preview.url);
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _error = errorReason(error, context.t);
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.t;
    final colors = AppColors.of(context);
    final preview = _preview;

    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        title: Text(preview == null ? s.addRepository : s.repoReviewTitle),
      scrollable: true,
      content: SizedBox(
        width: 500,
        child: preview == null
            ? Form(
                key: _urlFormKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      s.addRepositoryHelp,
                      style: TextStyle(color: colors.muted, fontSize: 13),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey('add-repo-url-field'),
                      controller: _urlController,
                      autofocus: true,
                      enableSuggestions: false,
                      autocorrect: false,
                      decoration: InputDecoration(
                        labelText: s.repoUrlLabel,
                        hintText: 'https://example.org/extensions/index.json',
                      ),
                      validator: _validateUrl,
                      onFieldSubmitted: (_) => _runPreview(),
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        _error!,
                        style: TextStyle(
                          color: colors.statusError,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ],
                ),
              )
            : Form(
                key: _hostsFormKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      preview.url,
                      style: TextStyle(
                        color: colors.ink,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: colors.elevated,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: colors.hairline),
                      ),
                      child: Text(
                        s.repoTrustWarning,
                        style: TextStyle(color: colors.muted, fontSize: 12),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      s.repoExtensionsFound(count: preview.extensions.length),
                      style: TextStyle(
                        color: colors.ink,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    if (preview.extensions.isEmpty)
                      Text(
                        s.noExtensionsAvailable,
                        style: TextStyle(color: colors.muted, fontSize: 12.5),
                      )
                    else
                      for (final ext in preview.extensions)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(
                            '${ext.name} · ${ext.id} · ${ext.version}',
                            style: TextStyle(
                              color: colors.muted,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                    const SizedBox(height: 12),
                    Text(
                      s.repoApprovedHostsTitle,
                      style: TextStyle(
                        color: colors.ink,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    if (preview.declaredHosts.isEmpty)
                      Text(
                        s.repoNoHostsDeclared,
                        style: TextStyle(color: colors.muted, fontSize: 12.5),
                      )
                    else
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final host in preview.declaredHosts)
                            Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text(
                                preview.newHosts.contains(host)
                                    ? '$host (${s.repoHostNew})'
                                    : host,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                        ],
                      ),
                    const SizedBox(height: 12),
                    TextFormField(
                      key: const ValueKey('add-repo-extra-hosts-field'),
                      controller: _extraHostsController,
                      maxLines: 2,
                      enableSuggestions: false,
                      autocorrect: false,
                      decoration: InputDecoration(
                        labelText: s.repoExtraHostsLabel,
                        hintText: 'cdn.example.org, downloads.example.org',
                      ),
                      validator: _validateExtraHosts,
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        _error!,
                        style: TextStyle(
                          color: colors.statusError,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
      ),
      actions: [
        if (preview != null)
          TextButton(
            onPressed: _busy
                ? null
                : () => setState(() {
                    _extraHostsController.clear();
                    _preview = null;
                    _error = null;
                  }),
            child: Text(s.back),
          ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        FilledButton(
          key: ValueKey(
            preview == null
                ? 'add-repo-preview-button'
                : 'add-repo-confirm-button',
          ),
          onPressed: _busy ? null : (preview == null ? _runPreview : _confirmAdd),
          child: _busy
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(preview == null ? s.continueAction : s.addRepository),
        ),
      ],
      ),
    );
  }
}

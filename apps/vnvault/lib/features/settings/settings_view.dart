import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../../core/preferences.dart';
import '../../core/session_providers.dart';
import '../../core/theme.dart';
import '../../i18n/strings.g.dart';
import '../../ui/console_chrome.dart';
import '../../ui/glass_controls.dart';
import '../auth/auth_controller.dart';
import '../auth/connect_server_dialog.dart';
import '../connections/connection_controller.dart';
import '../launcher/runtime.dart';
import '../launcher/steam_view.dart';
import 'api_keys_section.dart';
import 'extensions_section.dart';
import 'hosts_section.dart';
import 'settings_controller.dart';
import 'storage_section.dart';
import 'stores_section.dart';

class ProtonPathField extends StatefulWidget {
  const ProtonPathField({
    required this.initialValue,
    required this.label,
    required this.onCommit,
    super.key,
  });

  final String initialValue;
  final String label;
  final ValueChanged<String> onCommit;

  @override
  State<ProtonPathField> createState() => _ProtonPathFieldState();
}

class _ProtonPathFieldState extends State<ProtonPathField> {
  static const _debounceDuration = Duration(milliseconds: 400);
  Timer? _timer;
  String? _pendingPath;
  ValueChanged<String>? _pendingCommit;

  void _schedule(String raw) {
    _pendingPath = raw.trim();
    _pendingCommit = widget.onCommit;
    _timer?.cancel();
    _timer = Timer(_debounceDuration, _flush);
  }

  void _flush({bool defer = false}) {
    _timer?.cancel();
    _timer = null;
    final path = _pendingPath;
    final commit = _pendingCommit;
    _pendingPath = null;
    _pendingCommit = null;
    if (path == null || commit == null) return;
    if (defer) {
      Future.microtask(() => commit(path));
    } else {
      commit(path);
    }
  }

  @override
  void dispose() {
    _flush(defer: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextFormField(
    initialValue: widget.initialValue,
    decoration: InputDecoration(labelText: widget.label),
    onChanged: _schedule,
  );
}

enum _SettingsGroup { general, serverAdmin }

class SettingsView extends ConsumerStatefulWidget {
  const SettingsView({super.key, required this.onDisconnect});
  final Future<void> Function() onDisconnect;
  static const _revision = String.fromEnvironment('VNV_REVISION');

  @override
  ConsumerState<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends ConsumerState<SettingsView> {
  _SettingsGroup _narrowGroup = _SettingsGroup.general;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final s = context.t;
    final p = ref.watch(settingsProvider);
    final update = ref.read(settingsProvider.notifier).update;
    final isWebPlatform = ref.watch(isWebPlatformProvider);
    final hasServer = ref.watch(hasServerConnectionProvider);
    final isAdmin = ref.watch(isAdminProvider);
    final isPrivate = ref.watch(isPrivateVaultProvider);
    final server = hasServer ? ref.watch(connectionProvider) : null;
    final runtime = ref.watch(gameRuntimeProvider);
    final auth = ref.watch(optionalAuthControllerProvider);
    final showAdmin = hasServer && isAdmin;
    final openConnect =
        ref.watch(openConnectDialogProvider) ??
        (auth == null
            ? null
            : () => ConnectServerDialog.show(context, auth: auth));

    final segments = [
      GlassSegment(label: s.none),
      GlassSegment(label: s.mild),
      GlassSegment(label: s.all),
    ];
    final themeSegments = [
      GlassSegment(label: s.themeDark),
      GlassSegment(label: s.themeLight),
      GlassSegment(label: s.themeSystem),
    ];

    Widget toggle(
      String title,
      bool value,
      void Function(bool value) onChanged, {
      bool autofocus = false,
    }) => FocusableGlassSwitchRow(
      title: Text(title),
      value: value,
      onChanged: onChanged,
      autofocus: autofocus,
    );

    Widget level(String title, int value, void Function(int value) onChanged) =>
        FocusableGlassSegmentedRow(
          title: Text(title),
          segments: segments,
          selectedIndex: value,
          onChanged: onChanged,
        );

    final caps = auth?.state.capabilities;
    final owner = caps?.user ?? '';
    final isLocalOwner = owner.startsWith('local:');
    final isOidcOwner = owner.startsWith('oidc:');
    final showPasswordCard =
        isWebPlatform &&
        isAdmin &&
        auth != null &&
        caps != null &&
        caps.allowLocalFallback &&
        (isLocalOwner || isOidcOwner);
    final showRemotePlay = true;

    final generalWidgets = <Widget>[
      _GroupHeader(s.general),
      GlassGroupedSection(
        margin: const EdgeInsets.only(bottom: 12),
        surfaceStyle: GlassSurfaceStyle.solid,
        header: Text(s.server),
        children: [
          if (server != null)
            GlassListTile(
              title: Text(server.origin.host),
              subtitle: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    [
                      server.online ? s.connected : s.offline,
                      if (caps?.userDisplayLabel != null &&
                          caps!.userDisplayLabel!.isNotEmpty)
                        caps.userDisplayLabel!,
                    ].join(' · '),
                  ),
                  StatusBadge(
                    isAdmin ? s.admin : s.player,
                    color: isAdmin ? colors.ink : colors.muted,
                  ),
                ],
              ),
              trailing: FocusableGlassButton(
                style: GlassButtonStyle.plain,
                surfaceStyle: GlassSurfaceStyle.solid,
                height: 36,
                label: isWebPlatform ? s.signOut : s.disconnect,
                onPressed: widget.onDisconnect,
              ),
            )
          else
            GlassListTile(
              title: Text(s.notConnected),
              trailing: openConnect == null
                  ? null
                  : FocusableGlassButton(
                      style: GlassButtonStyle.prominent,
                      surfaceStyle: GlassSurfaceStyle.solid,
                      height: 36,
                      label: s.connectServer,
                      onPressed: openConnect,
                    ),
            ),
        ],
      ),
      if (showPasswordCard)
        _PasswordCard(
          auth: auth,
          isOidcFallback: isOidcOwner,
        ),
      GlassGroupedSection(
        margin: const EdgeInsets.only(bottom: 12),
        surfaceStyle: GlassSurfaceStyle.solid,
        header: Text(s.appearance),
        children: [
          FocusableGlassSegmentedRow(
            title: Text(s.theme),
            segments: themeSegments,
            selectedIndex: p.theme.index,
            onChanged: (index) => update(
              (current) =>
                  current.copyWith(theme: ThemePreference.values[index]),
            ),
          ),
          toggle(
            s.reduceTransparency,
            p.solid,
            (v) => update((current) => current.copyWith(solid: v)),
            autofocus: true,
          ),
        ],
      ),
      GlassGroupedSection(
        margin: const EdgeInsets.only(bottom: 12),
        surfaceStyle: GlassSurfaceStyle.solid,
        header: Text(s.contentAndSpoilers),
        children: [
          toggle(
            s.contentTags,
            p.content,
            (v) => update((current) => current.copyWith(content: v)),
          ),
          toggle(
            s.technicalTags,
            p.technical,
            (v) => update((current) => current.copyWith(technical: v)),
          ),
          toggle(
            s.sexualTags,
            p.sensitive,
            (v) => update((current) => current.copyWith(sensitive: v)),
          ),
          level(
            s.spoilers,
            p.spoiler,
            (v) => update((current) => current.copyWith(spoiler: v)),
          ),
          level(
            s.sexualImages,
            p.sexual,
            (v) => update((current) => current.copyWith(sexual: v)),
          ),
          level(
            s.violentImages,
            p.violence,
            (v) => update((current) => current.copyWith(violence: v)),
          ),
        ],
      ),
      if (isDesktop || showRemotePlay)
        GlassGroupedSection(
          margin: const EdgeInsets.only(bottom: 12),
          surfaceStyle: GlassSurfaceStyle.solid,
          header: Text(isDesktop ? s.runner : s.remotePlay),
          children: [
            if (isDesktop)
              toggle(
                s.syncAutomatically,
                p.sync,
                (v) => update((current) => current.copyWith(sync: v)),
              ),
            if (isDesktop && isLinux) ...[
              toggle(
                s.useWine,
                p.wine,
                (v) => update((current) => current.copyWith(wine: v)),
              ),
              toggle(
                s.japaneseLocale,
                p.japanese,
                (v) => update((current) => current.copyWith(japanese: v)),
              ),
              toggle(
                'DXVK',
                p.dxvk,
                (v) => update((current) => current.copyWith(dxvk: v)),
              ),
              toggle(
                'Gamescope',
                p.gamescope,
                (v) => update((current) => current.copyWith(gamescope: v)),
              ),
              if (!p.wine)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: ProtonPathField(
                    initialValue: p.protonPath,
                    label: s.protonPath,
                    onCommit: (path) => unawaited(
                      update((current) => current.copyWith(protonPath: path)),
                    ),
                  ),
                ),
            ],
            toggle(
              s.preferWebRtc,
              p.webRtc,
              (v) => update((current) => current.copyWith(webRtc: v)),
            ),
            toggle(
              s.highFrameRate,
              p.highFrameRate,
              (v) => update((current) => current.copyWith(highFrameRate: v)),
            ),
            if (!p.webRtc)
              toggle(
                s.softwareDecode,
                p.software,
                (v) => update((current) => current.copyWith(software: v)),
              ),
            if (isDesktop && !runtime.private && !isPrivate)
              GlassListTile(
                title: Text(s.steamLibrary),
                leading: Icon(Icons.sports_esports_outlined, color: colors.ink),
                trailing: Icon(
                  Icons.chevron_right_rounded,
                  color: colors.muted,
                ),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SteamLibrary(runtime: runtime),
                  ),
                ),
              ),
          ],
        ),
    ];

    final adminWidgets = <Widget>[
      _GroupHeader(s.serverAdmin),
      const ConnectedStoresSection(),
      const ExtensionsSection(),
      const StorageSection(),
      const HostsSection(),
      if (isWebPlatform) const ApiKeysSection(),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 680;
        final visibleChildren = showAdmin
            ? (narrow
                  ? (_narrowGroup == _SettingsGroup.general
                        ? generalWidgets
                        : adminWidgets)
                  : [...generalWidgets, const SizedBox(height: 12), ...adminWidgets])
            : generalWidgets;

        return ListView(
          padding: const EdgeInsets.only(bottom: 96),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 6,
                children: [
                  Text(
                    s.settings,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      color: colors.ink,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.5,
                    ),
                  ),
                  if (RegExp(r'^[0-9a-f]{40}$').hasMatch(SettingsView._revision))
                    Tooltip(
                      message: SettingsView._revision,
                      child: Text(
                        'VNVault · ${SettingsView._revision.substring(0, 12)}',
                        style: Theme.of(
                          context,
                        ).textTheme.labelMedium?.copyWith(color: colors.muted),
                      ),
                    ),
                ],
              ),
            ),
            if (showAdmin && narrow)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: SegmentedButton<_SettingsGroup>(
                  segments: [
                    ButtonSegment(
                      value: _SettingsGroup.general,
                      label: Text(s.general),
                    ),
                    ButtonSegment(
                      value: _SettingsGroup.serverAdmin,
                      label: Text(s.serverAdmin),
                    ),
                  ],
                  selected: {_narrowGroup},
                  onSelectionChanged: (selection) =>
                      setState(() => _narrowGroup = selection.first),
                ),
              ),
            ...visibleChildren,
          ],
        );
      },
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
    child: Text(
      text.toUpperCase(),
      style: TextStyle(
        color: AppColors.of(context).muted,
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.0,
      ),
    ),
  );
}

class _PasswordCard extends StatefulWidget {
  const _PasswordCard({
    required this.auth,
    required this.isOidcFallback,
  });

  final AuthController auth;
  final bool isOidcFallback;

  @override
  State<_PasswordCard> createState() => _PasswordCardState();
}

class _PasswordCardState extends State<_PasswordCard> {
  final _formKey = GlobalKey<FormState>();
  final _currentPasswordController = TextEditingController();
  final _usernameController = TextEditingController();
  final _newPasswordController = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _currentPasswordController.dispose();
    _usernameController.dispose();
    _newPasswordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final ok = await widget.auth.changePassword(
        password: _newPasswordController.text,
        currentPassword: widget.isOidcFallback
            ? null
            : _currentPasswordController.text,
        username: widget.isOidcFallback ? _usernameController.text : null,
      );
      if (!mounted) return;
      final s = context.t;
      if (ok) {
        _currentPasswordController.clear();
        _newPasswordController.clear();
        notifyMessage(context, s.passwordUpdated);
      } else {
        notifyMessage(context, s.passwordUpdateFailed, error: true);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.t;
    final title = widget.isOidcFallback
        ? s.setFallbackPassword
        : s.changePassword;
    return ConsoleSectionCard(
      title: title,
      subtitle: widget.isOidcFallback
          ? s.fallbackPasswordDescription
          : s.passwordDescription,
      children: [
        Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (widget.isOidcFallback)
                TextFormField(
                  key: const ValueKey('settings-fallback-username'),
                  controller: _usernameController,
                  decoration: InputDecoration(labelText: s.username),
                  enableSuggestions: false,
                  autocorrect: false,
                  validator: (value) =>
                      (value?.trim().isEmpty ?? true) ? s.valueRequired : null,
                )
              else
                TextFormField(
                  key: const ValueKey('settings-current-password'),
                  controller: _currentPasswordController,
                  decoration: InputDecoration(labelText: s.currentPassword),
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  validator: (value) =>
                      (value?.isEmpty ?? true) ? s.valueRequired : null,
                ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('settings-new-password'),
                controller: _newPasswordController,
                decoration: InputDecoration(labelText: s.newPassword),
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                validator: (value) => (value == null || value.length < 12)
                    ? s.passwordMinimum
                    : null,
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton(
                  key: const ValueKey('settings-password-submit'),
                  onPressed: _saving ? null : _submit,
                  child: _saving
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(title),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

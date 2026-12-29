import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/platform.dart';
import '../../core/preferences.dart';
import '../../core/session_providers.dart';
import '../../core/theme.dart';
import '../../i18n/strings.g.dart';
import '../auth/auth_controller.dart';
import '../auth/connect_server_dialog.dart';
import '../connections/connection_controller.dart';
import '../extensions/extensions_controller.dart';
import '../launcher/runtime.dart';
import '../launcher/steam_view.dart';
import 'api_keys_section.dart';
import 'extensions_section.dart';
import 'hosts_section.dart';
import 'settings_chrome.dart';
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

enum SettingsTab { general, stores, extensions, storageAndHosts, security }

class SettingsView extends ConsumerStatefulWidget {
  const SettingsView({super.key, required this.onDisconnect});
  final Future<void> Function() onDisconnect;
  static const _revision = String.fromEnvironment('VNV_REVISION');

  @override
  ConsumerState<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends ConsumerState<SettingsView> {
  SettingsTab _tab = SettingsTab.general;
  ExtensionsSubTab _extensionsSubTab = ExtensionsSubTab.installed;
  int _extensionsNavVersion = 0;

  void _openExtensions(ExtensionsSubTab subTab) {
    setState(() {
      _tab = SettingsTab.extensions;
      _extensionsSubTab = subTab;
      _extensionsNavVersion++;
    });
  }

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
    final showSecurityTab = showAdmin && (isWebPlatform || showPasswordCard);
    final hasExtUpdates =
        showAdmin && ref.watch(extensionUpdatesProvider).isNotEmpty;

    final visibleTabs = showAdmin
        ? [
            SettingsTab.general,
            SettingsTab.stores,
            SettingsTab.extensions,
            SettingsTab.storageAndHosts,
            if (showSecurityTab) SettingsTab.security,
          ]
        : const [SettingsTab.general];
    final activeTab = visibleTabs.contains(_tab) ? _tab : SettingsTab.general;

    final levelLabels = [s.none, s.mild, s.all];
    final themeLabels = [s.themeDark, s.themeLight, s.themeSystem];

    final generalChildren = <Widget>[
      SettingsGroupLabel(s.server, first: true),
      SettingsCard(
        children: [
          if (server != null)
            SettingsRow(
              title: server.origin.host,
              statusDotColor: server.online
                  ? colors.statusReady
                  : colors.muted,
              subtitle: [
                server.online ? s.connected : s.offline,
                if (caps?.userDisplayLabel != null &&
                    caps!.userDisplayLabel!.isNotEmpty)
                  caps.userDisplayLabel!,
                isAdmin ? s.admin : s.player,
              ].join(' · '),
              actions: [
                OutlinedButton(
                  onPressed: widget.onDisconnect,
                  child: Text(isWebPlatform ? s.signOut : s.disconnect),
                ),
              ],
            )
          else
            SettingsRow(
              title: s.notConnected,
              actions: [
                if (openConnect != null)
                  FilledButton(
                    onPressed: openConnect,
                    child: Text(s.connectServer),
                  ),
              ],
            ),
        ],
      ),
      SettingsGroupLabel(s.appearance),
      SettingsCard(
        children: [
          SettingsSegmentRow(
            title: s.theme,
            labels: themeLabels,
            selectedIndex: p.theme.index,
            onChanged: (index) => update(
              (current) =>
                  current.copyWith(theme: ThemePreference.values[index]),
            ),
          ),
          SettingsToggleRow(
            title: s.reduceTransparency,
            value: p.solid,
            autofocus: true,
            onChanged: (v) => update((current) => current.copyWith(solid: v)),
          ),
        ],
      ),
      SettingsGroupLabel(s.contentAndSpoilers),
      SettingsCard(
        children: [
          SettingsToggleRow(
            title: s.contentTags,
            value: p.content,
            onChanged: (v) => update((current) => current.copyWith(content: v)),
          ),
          SettingsToggleRow(
            title: s.technicalTags,
            value: p.technical,
            onChanged: (v) =>
                update((current) => current.copyWith(technical: v)),
          ),
          SettingsToggleRow(
            title: s.sexualTags,
            value: p.sensitive,
            onChanged: (v) =>
                update((current) => current.copyWith(sensitive: v)),
          ),
          SettingsSegmentRow(
            title: s.spoilers,
            labels: levelLabels,
            selectedIndex: p.spoiler,
            onChanged: (v) => update((current) => current.copyWith(spoiler: v)),
          ),
          SettingsSegmentRow(
            title: s.sexualImages,
            labels: levelLabels,
            selectedIndex: p.sexual,
            onChanged: (v) => update((current) => current.copyWith(sexual: v)),
          ),
          SettingsSegmentRow(
            title: s.violentImages,
            labels: levelLabels,
            selectedIndex: p.violence,
            onChanged: (v) =>
                update((current) => current.copyWith(violence: v)),
          ),
        ],
      ),
      SettingsGroupLabel(isDesktop ? s.runner : s.remotePlay),
      SettingsCard(
        children: [
          if (isDesktop)
            SettingsToggleRow(
              title: s.syncAutomatically,
              value: p.sync,
              onChanged: (v) => update((current) => current.copyWith(sync: v)),
            ),
          if (isDesktop && isLinux) ...[
            SettingsToggleRow(
              title: s.useWine,
              value: p.wine,
              onChanged: (v) => update((current) => current.copyWith(wine: v)),
            ),
            SettingsToggleRow(
              title: s.japaneseLocale,
              value: p.japanese,
              onChanged: (v) =>
                  update((current) => current.copyWith(japanese: v)),
            ),
            SettingsToggleRow(
              title: 'DXVK',
              value: p.dxvk,
              onChanged: (v) => update((current) => current.copyWith(dxvk: v)),
            ),
            SettingsToggleRow(
              title: 'Gamescope',
              value: p.gamescope,
              onChanged: (v) =>
                  update((current) => current.copyWith(gamescope: v)),
            ),
            if (!p.wine)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: ProtonPathField(
                  initialValue: p.protonPath,
                  label: s.protonPath,
                  onCommit: (path) => unawaited(
                    update((current) => current.copyWith(protonPath: path)),
                  ),
                ),
              ),
          ],
          SettingsToggleRow(
            title: s.preferWebRtc,
            value: p.webRtc,
            onChanged: (v) => update((current) => current.copyWith(webRtc: v)),
          ),
          SettingsToggleRow(
            title: s.highFrameRate,
            value: p.highFrameRate,
            onChanged: (v) =>
                update((current) => current.copyWith(highFrameRate: v)),
          ),
          if (!p.webRtc)
            SettingsToggleRow(
              title: s.softwareDecode,
              value: p.software,
              onChanged: (v) =>
                  update((current) => current.copyWith(software: v)),
            ),
          if (isDesktop && !runtime.private && !isPrivate)
            SettingsRow(
              title: s.steamLibrary,
              trailing: Icon(Icons.chevron_right_rounded, color: colors.muted),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => SteamLibrary(runtime: runtime),
                ),
              ),
            ),
        ],
      ),
    ];

    final tabChildren = switch (activeTab) {
      SettingsTab.general => generalChildren,
      SettingsTab.stores => [
        ConnectedStoresSection(
          onBrowseStores: () => _openExtensions(ExtensionsSubTab.browse),
          onOpenUpdates: () => _openExtensions(ExtensionsSubTab.installed),
        ),
      ],
      SettingsTab.extensions => [
        ExtensionsSection(
          key: ValueKey('ext-tab-$_extensionsNavVersion'),
          initialSubTab: _extensionsSubTab,
        ),
      ],
      SettingsTab.storageAndHosts => const [StorageSection(), HostsSection()],
      SettingsTab.security => [
        if (showPasswordCard) ...[
          SettingsGroupLabel(s.signInSection, first: true),
          SettingsCard(
            children: [
              SettingsRow(
                title: isOidcOwner ? s.setFallbackPassword : s.changePassword,
                subtitle: isOidcOwner
                    ? s.fallbackPasswordDescription
                    : s.passwordDescription,
                actions: [
                  OutlinedButton(
                    key: const ValueKey('settings-open-password-dialog'),
                    onPressed: () => _PasswordDialog.show(
                      context,
                      auth: auth,
                      isOidcFallback: isOidcOwner,
                    ),
                    child: Text(
                      isOidcOwner
                          ? s.setPasswordAction
                          : s.changePasswordAction,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
        if (isWebPlatform) ApiKeysSection(first: !showPasswordCard),
      ],
    };

    String tabLabel(SettingsTab tab) => switch (tab) {
      SettingsTab.general => s.general,
      SettingsTab.stores => s.stores,
      SettingsTab.extensions => s.extensions,
      SettingsTab.storageAndHosts => s.storageAndHosts,
      SettingsTab.security => s.security,
    };

    Key tabKey(SettingsTab tab) => ValueKey(
      switch (tab) {
        SettingsTab.general => 'settings-tab-general',
        SettingsTab.stores => 'settings-tab-stores',
        SettingsTab.extensions => 'settings-tab-extensions',
        SettingsTab.storageAndHosts => 'settings-tab-server',
        SettingsTab.security => 'settings-tab-security',
      },
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          decoration: BoxDecoration(
            border: showAdmin
                ? Border(bottom: BorderSide(color: colors.hairline))
                : null,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: EdgeInsets.fromLTRB(4, 0, 4, showAdmin ? 8 : 12),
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
                          style: TextStyle(
                            color: colors.muted,
                            fontSize: 11.5,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (showAdmin)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final tab in visibleTabs)
                        _SettingsTopTabButton(
                          key: tabKey(tab),
                          label: tabLabel(tab),
                          selected: tab == activeTab,
                          showDot:
                              tab == SettingsTab.extensions && hasExtUpdates,
                          dotSemanticLabel:
                              tab == SettingsTab.extensions && hasExtUpdates
                              ? s.extUpdateAvailableDot
                              : null,
                          onTap: () => setState(() => _tab = tab),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(top: 16, bottom: 96),
            children: tabChildren,
          ),
        ),
      ],
    );
  }
}

class _SettingsTopTabButton extends StatelessWidget {
  const _SettingsTopTabButton({
    required this.label,
    required this.selected,
    required this.onTap,
    this.showDot = false,
    this.dotSemanticLabel,
    super.key,
  });

  final String label;
  final bool selected;
  final bool showDot;
  final String? dotSemanticLabel;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Semantics(
      button: true,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      label: dotSemanticLabel != null ? '$label, $dotSemanticLabel' : null,
      child: InkWell(
        onTap: onTap,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
        child: Container(
          padding: const EdgeInsets.fromLTRB(11, 7, 11, 9),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? colors.ink : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: selected ? colors.ink : colors.muted,
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
              if (showDot) ...[
                const SizedBox(width: 6),
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: colors.statusWarning,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({
    required this.auth,
    required this.isOidcFallback,
  });

  final AuthController auth;
  final bool isOidcFallback;

  static Future<void> show(
    BuildContext context, {
    required AuthController auth,
    required bool isOidcFallback,
  }) => showDialog<void>(
    context: context,
    builder: (_) => _PasswordDialog(
      auth: auth,
      isOidcFallback: isOidcFallback,
    ),
  );

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _formKey = GlobalKey<FormState>();
  final _currentPasswordController = TextEditingController();
  final _usernameController = TextEditingController();
  final _newPasswordController = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _currentPasswordController.dispose();
    _usernameController.dispose();
    _newPasswordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving || !_formKey.currentState!.validate()) return;
    setState(() {
      _saving = true;
      _error = null;
    });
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
        final messenger = ScaffoldMessenger.of(context);
        final colors = AppColors.of(context);
        Navigator.pop(context);
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              backgroundColor: colors.elevated,
              content: Text(
                s.passwordUpdated,
                style: TextStyle(color: colors.ink),
              ),
            ),
          );
      } else {
        setState(() => _error = s.passwordUpdateFailed);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.t;
    final colors = AppColors.of(context);
    final title = widget.isOidcFallback
        ? s.setFallbackPassword
        : s.changePassword;
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        scrollable: true,
        title: Text(title),
        content: SizedBox(
          width: 420,
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  widget.isOidcFallback
                      ? s.fallbackPasswordDescription
                      : s.passwordDescription,
                  style: TextStyle(color: colors.muted, fontSize: 12.5),
                ),
                const SizedBox(height: 12),
                if (widget.isOidcFallback)
                  TextFormField(
                    key: const ValueKey('settings-fallback-username'),
                    controller: _usernameController,
                    autofocus: true,
                    enabled: !_saving,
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
                    autofocus: true,
                    enabled: !_saving,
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
                  enabled: !_saving,
                  decoration: InputDecoration(labelText: s.newPassword),
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  validator: (value) => (value == null || value.length < 12)
                      ? s.passwordMinimum
                      : null,
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    _error!,
                    style: TextStyle(color: colors.statusError, fontSize: 12.5),
                  ),
                ],
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: Text(s.cancel),
          ),
          FilledButton(
            key: const ValueKey('settings-password-submit'),
            onPressed: _saving ? null : _submit,
            child: _saving
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(title),
          ),
        ],
      ),
    );
  }
}

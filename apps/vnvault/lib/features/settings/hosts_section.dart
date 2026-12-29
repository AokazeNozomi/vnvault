import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../i18n/strings.g.dart';
import '../../ui/console_chrome.dart';
import '../downloads/downloads_controller.dart';
import '../downloads/downloads_model.dart';
import 'settings_chrome.dart';

/// Tag-free Settings section listing active streaming hosts and running remote
/// sessions with confirmation-gated `Detach` and `Stop` (`generation` lock).
class HostsSection extends ConsumerWidget {
  const HostsSection({super.key});

  Future<Future<void> Function()?> _prepareAction(
    BuildContext context,
    WidgetRef ref,
    ActiveSession session,
    String operation,
  ) async {
    final s = context.t;
    final stopping = operation == 'stop';
    final approved = await confirmAction(
      context,
      title: stopping ? s.stopSession : s.detachController,
      message: [
        session.title,
        stopping ? s.stopSessionWarning : s.detachWarning,
      ].join('\n\n'),
      destructive: stopping,
    );
    if (!approved) return null;
    return () async {
      final result = await ref
          .read(downloadsControllerProvider.notifier)
          .sessionAction(operation, session);
      if (!context.mounted) return;
      notifyMessage(context, result.message ?? context.t.sessionUpdated);
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = context.t;
    final colors = AppColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsGroupLabel(s.hostsAndSessions),
        SettingsCard(
          children: [
            ConsoleFetch(
              value: ref.watch(adminOverviewProvider),
              onRetry: () => ref.invalidate(adminOverviewProvider),
              builder: (overview) {
                if (overview.hosts.isEmpty && overview.sessions.isEmpty) {
                  return SettingsRow(
                    title: s.noHostsRegistered,
                    subtitle:
                        '${s.streamingHostsSubtitle} · ${s.noOpenSessions}',
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < overview.hosts.length; i++) ...[
                      if (i > 0)
                        Divider(height: 1, thickness: 1, color: colors.hairline),
                      SettingsRow(
                        title: overview.hosts[i].name,
                        subtitle:
                            '${s.streamingHosts} · ${overview.hosts[i].status}',
                        statusDotColor: overview.hosts[i].status == 'online'
                            ? colors.statusReady
                            : colors.muted,
                      ),
                    ],
                    if (overview.sessions.isEmpty) ...[
                      Divider(height: 1, thickness: 1, color: colors.hairline),
                      SettingsRow(title: s.noOpenSessions),
                    ],
                    for (var i = 0; i < overview.sessions.length; i++) ...[
                      if (overview.hosts.isNotEmpty || i > 0)
                        Divider(height: 1, thickness: 1, color: colors.hairline),
                      SettingsRow(
                        title: overview.sessions[i].title,
                        subtitle:
                            '${s.activeSessions} · ${overview.sessions[i].state}',
                        statusDotColor: colors.statusReady,
                        actions: [
                          ConsoleActionButton.prepared(
                            s.detachShort,
                            null,
                            () => _prepareAction(
                              context,
                              ref,
                              overview.sessions[i],
                              'detach',
                            ),
                          ),
                          ConsoleActionButton.prepared(
                            s.stop,
                            null,
                            () => _prepareAction(
                              context,
                              ref,
                              overview.sessions[i],
                              'stop',
                            ),
                            destructive: true,
                          ),
                        ],
                      ),
                    ],
                  ],
                );
              },
            ),
          ],
        ),
      ],
    );
  }
}

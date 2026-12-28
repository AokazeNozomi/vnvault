import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme.dart';
import '../../i18n/strings.g.dart';
import '../../ui/console_chrome.dart';
import '../downloads/downloads_controller.dart';
import '../downloads/downloads_model.dart';

/// Admin Settings section listing active streaming hosts and running remote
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
    return ConsoleSectionCard(
      title: s.hostsAndSessions,
      subtitle: s.streamingHostsSubtitle,
      children: [
        ConsoleFetch(
          value: ref.watch(adminOverviewProvider),
          onRetry: () => ref.invalidate(adminOverviewProvider),
          builder: (overview) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                s.streamingHosts,
                style: TextStyle(
                  color: colors.ink,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              if (overview.hosts.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    s.noHostsRegistered,
                    style: TextStyle(color: colors.muted, fontSize: 13),
                  ),
                ),
              for (final host in overview.hosts)
                ConsoleRow(
                  title: host.name,
                  icon: Icons.dns_outlined,
                  iconColor: host.status == 'online'
                      ? colors.statusReady
                      : colors.muted,
                  badges: [StatusBadge(host.status)],
                ),
              const SizedBox(height: 12),
              Text(
                s.activeSessions,
                style: TextStyle(
                  color: colors.ink,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              if (overview.sessions.isEmpty)
                Text(
                  s.noOpenSessions,
                  style: TextStyle(color: colors.muted, fontSize: 13),
                ),
              for (final session in overview.sessions)
                ConsoleRow(
                  title: session.title,
                  icon: Icons.cast_rounded,
                  iconColor: colors.statusReady,
                  badges: [StatusBadge(session.state)],
                  actions: [
                    ConsoleActionButton.prepared(
                      s.detachShort,
                      Icons.link_off,
                      () => _prepareAction(context, ref, session, 'detach'),
                    ),
                    ConsoleActionButton.prepared(
                      s.stop,
                      Icons.stop_circle_outlined,
                      () => _prepareAction(context, ref, session, 'stop'),
                      destructive: true,
                    ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }
}

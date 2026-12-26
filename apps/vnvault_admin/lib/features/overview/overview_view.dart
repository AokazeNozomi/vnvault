import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/console_shell.dart';
import '../../app/ui/admin_chrome.dart';
import '../../app/ui/admin_dialogs.dart';
import '../../core/admin_models.dart';
import '../../core/formatting.dart';
import '../../core/translations.g.dart';
import 'job_row.dart';
import 'overview_controller.dart';

enum OverviewMode { overview, sessions, jobs }

class OverviewView extends ConsumerWidget {
  const OverviewView({required this.mode, required this.onNavigate, super.key});

  final OverviewMode mode;
  final ValueChanged<Section> onNavigate;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Fetch(
    ref.watch(overviewProvider),
    () => ref.invalidate(overviewProvider),
    (data) => _OverviewBody(mode: mode, data: data, onNavigate: onNavigate),
  );
}

class _OverviewBody extends ConsumerWidget {
  const _OverviewBody({
    required this.mode,
    required this.data,
    required this.onNavigate,
  });

  final OverviewMode mode;
  final AdminOverview data;
  final ValueChanged<Section> onNavigate;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = t.overview;
    final home = mode == OverviewMode.overview;
    final metrics = <Section, int>{
      Section.sessions: data.sessions.length,
      Section.jobs: data.jobs.length,
      Section.stores: data.storeCount,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (home) ...[
          LayoutBuilder(
            builder: (context, box) {
              final columns = box.maxWidth >= 630 ? 3 : 1;
              return Padding(
                padding: const EdgeInsets.only(bottom: 18),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final item in metrics.entries)
                      SizedBox(
                        width: (box.maxWidth - (columns - 1) * 12) / columns,
                        child: Material(
                          color: item.key == Section.sessions
                              ? ink
                              : Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: const BorderSide(color: border),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => onNavigate(item.key),
                            child: Padding(
                              padding: const EdgeInsets.all(20),
                              child: Row(
                                children: [
                                  Icon(
                                    item.key.icon,
                                    color: item.key == Section.sessions
                                        ? const Color(0xffa0eacd)
                                        : green,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      item.key == Section.sessions
                                          ? text.sessionsCard
                                          : item.key.label,
                                      style: TextStyle(
                                        color: item.key == Section.sessions
                                            ? Colors.white
                                            : secondary,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    item.value.toString(),
                                    style: TextStyle(
                                      fontSize: 26,
                                      fontWeight: FontWeight.w700,
                                      color: item.key == Section.sessions
                                          ? Colors.white
                                          : ink,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
          Pane(
            t.common.storage,
            children: [
              RecordRow(
                t.common.library,
                icon: Icons.storage_outlined,
                subtitle: text.capacity(
                  total: sizeLabel(
                    data.storage.bytes,
                    unknown: t.common.unknownSize,
                  ),
                  free: sizeLabel(
                    data.storage.freeBytes,
                    unknown: t.common.unknownSize,
                  ),
                ),
                actions: [
                  ActionButton(
                    t.common.library,
                    Icons.arrow_forward,
                    () async => onNavigate(Section.library),
                  ),
                  ActionButton(
                    t.storage.inbox,
                    Icons.inventory_2_outlined,
                    () async => onNavigate(Section.storage),
                  ),
                ],
              ),
            ],
          ),
        ],
        if (home || mode == OverviewMode.sessions) ...[
          Pane(
            text.streamingHosts,
            subtitle: text.streamingHostsSubtitle,
            children: [
              if (data.hosts.isEmpty) Text(text.noHosts),
              for (final host in data.hosts)
                RecordRow(
                  host.name,
                  icon: Icons.dns_outlined,
                  subtitle: host.status,
                ),
            ],
          ),
          Pane(
            text.sessionsCard,
            children: [
              if (data.sessions.isEmpty) Text(text.noSessions),
              for (final session in data.sessions)
                RecordRow(
                  session.title,
                  icon: Icons.cast,
                  subtitle: session.state,
                  actions: [
                    for (final op in [Operation.detach, Operation.stop])
                      ActionButton.prepared(
                        op == Operation.stop ? text.stop : text.detach,
                        op == Operation.stop
                            ? Icons.stop_circle_outlined
                            : Icons.link_off,
                        () async {
                          final approved = await confirm(
                            context,
                            op == Operation.stop
                                ? text.stopSession
                                : text.detachController,
                            [
                              session.title,
                              op == Operation.stop
                                  ? text.stopWarning
                                  : text.detachWarning,
                            ].join('\n\n'),
                          );
                          if (!approved) return null;
                          return () async {
                            final result = await ref
                                .read(overviewControllerProvider.notifier)
                                .sessionAction(op, session);
                            if (!context.mounted) return;
                            notify(
                              context,
                              result.message ?? text.sessionUpdated,
                            );
                          };
                        },
                        destructive: op == Operation.stop,
                      ),
                  ],
                ),
            ],
          ),
        ],
        if (home || mode == OverviewMode.jobs)
          Pane(
            home ? text.recentJobs : text.jobHistory,
            subtitle: home ? text.recentJobsSubtitle : text.jobHelp,
            children: [
              if (data.jobs.isEmpty) Text(text.jobEmpty),
              for (final job in data.jobs.take(home ? 5 : data.jobs.length))
                JobRow(job, key: ValueKey(job.identity)),
            ],
          ),
      ],
    );
  }
}

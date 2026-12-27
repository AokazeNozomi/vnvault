import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/formatting.dart';
import '../../core/operations.dart';
import '../../core/translations.g.dart';
import '../../ui/admin_chrome.dart';
import '../../ui/admin_dialogs.dart';
import 'job_row.dart';
import 'overview_controller.dart';
import 'overview_model.dart';

enum OverviewMode { overview, sessions, jobs }

class OverviewView extends ConsumerWidget {
  const OverviewView({required this.mode, required this.onNavigate, super.key});

  final OverviewMode mode;
  final ValueChanged<Section> onNavigate;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Fetch(
    ref.watch(overviewProvider),
    () => ref.invalidate(overviewProvider),
    (data) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (mode == OverviewMode.overview) ...[
          _MetricCards(data: data, onNavigate: onNavigate),
          _StorageSummaryPane(storage: data.storage, onNavigate: onNavigate),
        ],
        if (mode == OverviewMode.overview || mode == OverviewMode.sessions) ...[
          _HostsPane(hosts: data.hosts),
          _SessionsPane(sessions: data.sessions),
        ],
        if (mode == OverviewMode.overview || mode == OverviewMode.jobs)
          _JobsPane(jobs: data.jobs, isHome: mode == OverviewMode.overview),
      ],
    ),
  );
}

class _MetricCards extends StatelessWidget {
  const _MetricCards({required this.data, required this.onNavigate});

  final AdminOverview data;
  final ValueChanged<Section> onNavigate;

  @override
  Widget build(BuildContext context) {
    final text = t.overview;
    final metrics = <Section, int>{
      Section.sessions: data.sessions.length,
      Section.jobs: data.jobs.length,
      Section.stores: data.storeCount,
    };
    return LayoutBuilder(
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
                  child: _MetricCard(
                    section: item.key,
                    label: item.key == Section.sessions
                        ? text.sessionsCard
                        : item.key.label,
                    count: item.value,
                    emphasized: item.key == Section.sessions,
                    onTap: () => onNavigate(item.key),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.section,
    required this.label,
    required this.count,
    required this.emphasized,
    required this.onTap,
  });

  final Section section;
  final String label;
  final int count;
  final bool emphasized;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: emphasized ? ink : Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(16),
      side: const BorderSide(color: border),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Row(
          children: [
            Icon(
              section.icon,
              color: emphasized ? const Color(0xffa0eacd) : green,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: emphasized ? Colors.white : secondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              count.toString(),
              style: TextStyle(
                fontSize: 26,
                fontWeight: FontWeight.w700,
                color: emphasized ? Colors.white : ink,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _StorageSummaryPane extends StatelessWidget {
  const _StorageSummaryPane({required this.storage, required this.onNavigate});

  final StorageInfo storage;
  final ValueChanged<Section> onNavigate;

  @override
  Widget build(BuildContext context) => Pane(
    t.common.storage,
    children: [
      RecordRow(
        t.common.library,
        icon: Icons.storage_outlined,
        subtitle: t.overview.capacity(
          total: sizeLabel(storage.bytes, unknown: t.common.unknownSize),
          free: sizeLabel(storage.freeBytes, unknown: t.common.unknownSize),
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
  );
}

class _HostsPane extends StatelessWidget {
  const _HostsPane({required this.hosts});

  final List<StreamingHost> hosts;

  @override
  Widget build(BuildContext context) {
    final text = t.overview;
    return Pane(
      text.streamingHosts,
      subtitle: text.streamingHostsSubtitle,
      children: [
        if (hosts.isEmpty) Text(text.noHosts),
        for (final host in hosts)
          RecordRow(host.name, icon: Icons.dns_outlined, subtitle: host.status),
      ],
    );
  }
}

class _SessionsPane extends ConsumerWidget {
  const _SessionsPane({required this.sessions});

  final List<ActiveSession> sessions;

  Future<Future<void> Function()?> _prepareAction(
    BuildContext context,
    WidgetRef ref,
    ActiveSession session,
    Operation operation,
  ) async {
    final text = t.overview;
    final stopping = operation == Operation.stop;
    final approved = await confirm(
      context,
      stopping ? text.stopSession : text.detachController,
      [
        session.title,
        stopping ? text.stopWarning : text.detachWarning,
      ].join('\n\n'),
    );
    if (!approved) return null;
    return () async {
      final result = await ref
          .read(overviewControllerProvider.notifier)
          .sessionAction(operation, session);
      if (!context.mounted) return;
      notify(context, result.message ?? text.sessionUpdated);
    };
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final text = t.overview;
    return Pane(
      text.sessionsCard,
      children: [
        if (sessions.isEmpty) Text(text.noSessions),
        for (final session in sessions)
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
                  () => _prepareAction(context, ref, session, op),
                  destructive: op == Operation.stop,
                ),
            ],
          ),
      ],
    );
  }
}

class _JobsPane extends StatelessWidget {
  const _JobsPane({required this.jobs, required this.isHome});

  final List<AdminJob> jobs;
  final bool isHome;

  @override
  Widget build(BuildContext context) {
    final text = t.overview;
    return Pane(
      isHome ? text.recentJobs : text.jobHistory,
      subtitle: isHome ? text.recentJobsSubtitle : text.jobHelp,
      children: [
        if (jobs.isEmpty) Text(text.jobEmpty),
        for (final job in jobs.take(isHome ? 5 : jobs.length))
          JobRow(job, key: ValueKey(job.identity)),
      ],
    );
  }
}

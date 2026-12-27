import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_suite/liquid_glass_suite.dart';
import 'package:material_ui/material_ui.dart';

import '../../i18n/strings.g.dart';
import '../../ui/glass_controls.dart';
import '../library/library_model.dart';
import 'stream_controller.dart';
import 'stream_player_view.dart';

/// A read-only snapshot refreshed on entry, user refresh and player return.
/// Never persist session information in the library or a global provider.
class ResumeStrip extends ConsumerStatefulWidget {
  const ResumeStrip({super.key, required this.novels, required this.revision});
  final List<Novel> novels;
  final int revision;

  @override
  ConsumerState<ResumeStrip> createState() => _ResumeStripState();
}

class _ResumeStripState extends ConsumerState<ResumeStrip> {
  late Future<List<StreamHost>> _hosts;
  bool _busy = false;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _hosts = ref.read(remoteStreamProvider.notifier).hosts();
  }

  @override
  void didUpdateWidget(ResumeStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revision != widget.revision) {
      _notice = null;
      _hosts = ref.read(remoteStreamProvider.notifier).hosts();
    }
  }

  Future<void> _resume(Novel novel, StreamHost host) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _notice = null;
    });
    final stream = ref.read(remoteStreamProvider.notifier);
    try {
      _notice = await playRemoteStream(context, stream, novel.id, host);
    } on Object {
      if (mounted) _notice = context.t.error;
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _hosts = stream.hosts();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final stream = ref.watch(remoteStreamProvider.notifier);
    return FutureBuilder<List<StreamHost>>(
      future: _hosts,
      builder: (context, snapshot) {
        if (!stream.connected ||
            snapshot.connectionState != ConnectionState.done) {
          return const SizedBox.shrink();
        }
        for (final host in snapshot.data ?? const <StreamHost>[]) {
          if (host.state != HostState.suspended) continue;
          final novel = widget.novels
              .where((n) => n.id == host.entry)
              .firstOrNull;
          if (novel == null) continue;
          return Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            novel.title,
                            style: Theme.of(context).textTheme.titleMedium,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            host.name,
                            style: Theme.of(context).textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    FocusableGlassButton(
                      style: GlassButtonStyle.prominent,
                      height: 40,
                      enabled: !_busy,
                      onPressed: _busy ? null : () => _resume(novel, host),
                      icon: const Icon(Icons.play_arrow_rounded),
                      label: context.t.resume,
                    ),
                  ],
                ),
                if (_notice != null) Text(_notice!),
              ],
            ),
          );
        }
        return _notice == null ? const SizedBox.shrink() : Text(_notice!);
      },
    );
  }
}

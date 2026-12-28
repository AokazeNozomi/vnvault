import 'package:flutter/services.dart';
import 'package:gstreamer_flutter/selkies_player.dart';
import 'package:material_ui/material_ui.dart';

import '../../i18n/strings.g.dart';
import '../../ui/gamepad.dart';
import 'stream_controller.dart';

Future<bool> confirmLauncherAction(
  BuildContext context,
  String title,
  String body,
) async {
  if (!context.mounted || ModalRoute.of(context)?.isCurrent == false) {
    return false;
  }
  return await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [
            TextButton(
              autofocus: true,
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.t.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(title),
            ),
          ],
        ),
      ) ??
      false;
}

/// Recheck before consuming a saved selection. The server can reassign a host
/// while the user is browsing, or while another client is connecting.
Future<String?> playRemoteStream(
  BuildContext context,
  RemoteStream stream,
  int entryId,
  StreamHost selected,
) async {
  var preparation = await stream.prepare(entryId, selected);
  if (!context.mounted) {
    if (preparation is StreamReady) await stream.detach(preparation.lease);
    return null;
  }
  if (preparation is StreamTakeoverRequired) {
    final confirmed = await confirmLauncherAction(
      context,
      context.t.takeOver,
      context.t.takeOverPrompt(host: preparation.host.name),
    );
    if (!confirmed || !context.mounted) return null;
    preparation = await stream.prepare(
      entryId,
      preparation.host,
      confirmedTakeover: true,
    );
    if (!context.mounted) {
      if (preparation is StreamReady) await stream.detach(preparation.lease);
      return null;
    }
  }
  switch (preparation) {
    case StreamCancelled():
    case StreamTakeoverRequired():
      return null;
    case StreamChanged():
      return context.t.sessionChanged;
    case StreamReady(:final endpoint, :final token, :final lease):
      try {
        if (ModalRoute.of(context)?.isCurrent == false || !stream.connected) {
          return null;
        }
        final prefs = stream.preferences;
        final lost = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            // The outgoing surface must clear as soon as playback stops.
            allowSnapshotting: false,
            builder: (context) => GamepadPlayback(
              child: StreamPlayer(
                endpoint: endpoint,
                token: token,
                webRtc: prefs.webRtc,
                software: prefs.software,
                frameRate: prefs.highFrameRate
                    ? SelkiesFrameRate.fps60
                    : SelkiesFrameRate.fps30,
              ),
            ),
          ),
        );
        return lost == true && context.mounted ? context.t.streamLost : null;
      } finally {
        await stream.detach(lease);
      }
  }
}

class StreamPlayer extends StatelessWidget {
  const StreamPlayer({
    required this.endpoint,
    required this.token,
    required this.webRtc,
    required this.software,
    required this.frameRate,
    super.key,
  });

  final Uri endpoint;
  final String token;
  final bool webRtc, software;
  final SelkiesFrameRate frameRate;

  @override
  Widget build(BuildContext context) {
    void exit([bool lost = false]) {
      if (context.mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop(lost);
      }
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape, shift: true): exit,
        const SingleActivator(LogicalKeyboardKey.gameButtonSelect): exit,
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        // Keep detach shortcuts live while the decoder opens. RemoteInput
        // can still autofocus when its first frame becomes available.
        body: FocusScope(
          autofocus: true,
          child: Stack(
            fit: StackFit.expand,
            children: [
              SelkiesPlayer(
                reserveSelect: useNativeGamepad,
                endpoint: endpoint,
                auth: token.isEmpty
                    ? const SelkiesAnonymousAuth()
                    : SelkiesTokenAuth(token),
                webRtc: webRtc,
                software: software,
                frameRate: frameRate,
                onDisconnected: (_) => exit(true),
              ),
              Align(
                alignment: Alignment.topLeft,
                child: SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: IconButton.filledTonal(
                      tooltip: context.t.detach,
                      onPressed: exit,
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

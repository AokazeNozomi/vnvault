import 'package:material_ui/material_ui.dart';

import 'stream_controller.dart';

enum SelkiesFrameRate { fps30, fps60 }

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
              child: const Text('Cancel'),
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

Future<String?> playRemoteStream(
  BuildContext context,
  RemoteStream stream,
  int entryId,
  StreamHost selected,
) async => 'Remote streaming is not yet enabled in the web client.';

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
  Widget build(BuildContext context) => const Scaffold(
    body: Center(
      child: Text('Remote streaming is not yet enabled in the web client.'),
    ),
  );
}

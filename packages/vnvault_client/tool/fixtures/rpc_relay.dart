// A one-connection Windows loopback relay launched over WSL's standard I/O.
// The Linux side only listens inside the disposable test on 127.0.0.1.
import 'dart:async';
import 'dart:io';

Future<void> main(List<String> args) async {
  if (!Platform.isWindows || stdin.hasTerminal) exit(2);
  final socket = await Socket.connect(
    InternetAddress.loopbackIPv4,
    int.parse(args.single),
    timeout: const Duration(seconds: 3),
  );
  await Future.any([stdin.pipe(socket), stdout.addStream(socket)]);
  socket.destroy();
  exit(0);
}

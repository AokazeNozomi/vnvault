import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:selkies_dart/selkies_dart.dart';
import 'package:test/test.dart';

/// Requires a dedicated secure Selkies instance and an isolated test app.
/// The command array may use docker exec -i to launch the supervisor.
void main() {
  final command = Platform.environment['VNVAULT_TEST_SUPERVISOR'];
  test(
    'two attachments resume the same Linux process with distinct credentials',
    () async {
      final args = (jsonDecode(command!) as List<dynamic>).cast<String>();
      final endpoint = Uri.parse(Platform.environment['VNVAULT_TEST_HOST']!);
      final host = await Process.start(args.first, args.skip(1).toList());
      final events = StreamIterator(
        host.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      );
      unawaited(host.stderr.drain<void>());
      SelkiesSession? connection;
      addTearDown(() async {
        connection?.close();
        await host.stdin.close();
        await events.cancel();
        expect(await host.exitCode.timeout(const Duration(seconds: 10)), 0);
      });

      Future<Map<String, dynamic>> next(String expected) async {
        expect(
          await events.moveNext().timeout(const Duration(seconds: 10)),
          isTrue,
        );
        final message = jsonDecode(events.current) as Map<String, dynamic>;
        expect(message['state'], expected);
        return message;
      }

      final pid = (await next('suspended'))['pid'] as int;
      String? previous;
      for (var i = 0; i < 2; i++) {
        host.stdin.writeln('attach');
        final token = (await next('waiting'))['token'] as String;
        expect(token != previous, isTrue);
        previous = token;
        final received = Completer<void>();
        final session = await SelkiesSession.connect(
          endpoint,
          token: token,
          audio: false,
          accept: (packet) {
            if (packet is H264Frame && !received.isCompleted) {
              received.complete();
            }
            return true;
          },
        );
        connection = session;
        expect((await next('running'))['pid'], pid);
        await received.future.timeout(const Duration(seconds: 8));
        expect(session.hasInput, isTrue);
        if (i == 0) {
          session.close();
        } else {
          host.stdin.writeln('detach');
          await session.done.timeout(const Duration(seconds: 5));
        }
        expect((await next('suspended'))['pid'], pid);
        await Future<void>.delayed(const Duration(seconds: 1));
        // A token from the previous attachment must never resume the game.
        final stale = await SelkiesSession.connect(
          endpoint,
          token: token,
          audio: false,
          accept: (_) => true,
        );
        connection = stale;
        await stale.done.timeout(const Duration(seconds: 5));
        expect(stale.acceptedFrames, 0);
        host.stdin.writeln('status');
        expect((await next('suspended'))['pid'], pid);
      }
      host.stdin.writeln('stop');
    },
    skip: command == null,
  );
}

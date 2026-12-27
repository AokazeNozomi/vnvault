import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:html/parser.dart' as html;

import '../domain/types.dart';

typedef Fetch = Future<String> Function(Uri uri, String? postBody);

const maxHtmlResults = 4000;
const _maxHtmlBytes = 262144;

void _parseHtml((SendPort, String, String) args) {
  final (port, raw, selector) = args;
  try {
    final output = <Json>[];
    var byteLength = 0;
    for (final element in html.parse(raw).querySelectorAll(selector)) {
      if (output.length >= maxHtmlResults) {
        throw const FormatException();
      }
      final text = element.text.trim();
      final href = element.attributes['href'];
      byteLength += utf8.encode(text).length;
      if (href != null) byteLength += utf8.encode(href).length;
      if (byteLength > _maxHtmlBytes) throw const FormatException();
      output.add({'text': text, 'href': href});
    }
    port.send(output);
  } catch (_) {
    port.send(null);
  }
}

Future<List<Json>> queryHtml(String raw, String selector) async {
  if (utf8.encode(raw).length > _maxHtmlBytes ||
      selector.length > 64 ||
      !RegExp(r'^[.#]?[a-zA-Z_][a-zA-Z0-9_-]*$').hasMatch(selector)) {
    throw const FormatException('Invalid HTML query');
  }
  final reply = ReceivePort();
  Isolate? parser;
  try {
    parser = await Isolate.spawn(
      _parseHtml,
      (reply.sendPort, raw, selector),
      onExit: reply.sendPort,
      onError: reply.sendPort,
    );
    final value = await reply.first.timeout(const Duration(seconds: 2));
    if (value is! List<Json>) throw const FormatException('Invalid HTML');
    return value;
  } finally {
    parser?.kill(priority: Isolate.immediate);
    reply.close();
  }
}

/// Run one synchronous provider in a disposable, syscall-filtered worker.
/// Credentials stay on the Dart side. Child errors never include provider data.
final class ExtensionWorker {
  ExtensionWorker(this.executable);
  final String executable;
  static int _running = 0;
  static const maxBytes = 8 << 20;

  Future<Json> invoke({
    required String script,
    required String operation,
    required Json input,
    required Fetch fetch,
    required bool configured,
  }) async {
    if (!Platform.isLinux || !executable.startsWith('/')) {
      throw StateError('Set EXTENSION_WORKER to the Linux QuickJS worker');
    }
    if (_running >= 4) throw StateError('Workers busy');
    final code =
        '''
      (() => {
        const api = Object.freeze({
          http: (url, body = null) => bridge(['http', url, body]),
          html: (text, selector) => bridge(['html', text, selector]),
          secrets: () => bridge(['secrets']),
          emitBatch: rows => bridge(['emitBatch', rows]),
        });
        const provider = (
          $script
        );
        return provider(api, ${jsonEncode(operation)}, JSON.parse(${jsonEncode(jsonEncode(input))}));
      })()
    ''';
    final line = jsonEncode(code);
    if (utf8.encode(line).length >= maxBytes) {
      throw const FormatException('Oversized input');
    }
    _running++;
    Process? process;
    var exited = false;
    try {
      final child = await Process.start(
        executable,
        [],
        includeParentEnvironment: false,
      );
      process = child;
      unawaited(child.exitCode.then((_) => exited = true));
      unawaited(child.stderr.drain<void>());
      // Observe EPIPE if resource enforcement terminates the process mid-call.
      unawaited(child.stdin.done.then<void>((_) {}, onError: (Object _) {}));
      child.stdin.writeln(line);
      await child.stdin.flush();
      return await _exchange(
        child,
        fetch,
        configured,
      ).timeout(const Duration(seconds: 35));
    } finally {
      if (process != null) {
        process.kill(ProcessSignal.sigkill);
        try {
          await process.stdin.close();
        } on IOException {
          // The worker has already closed the pipe.
        }
        if (!exited) {
          await process.exitCode.timeout(
            const Duration(seconds: 5),
            onTimeout: () => -9,
          );
        }
      }
      _running--;
    }
  }

  Future<Json> _exchange(Process child, Fetch fetch, bool configured) async {
    final items = <Object?>[];
    var calls = 0;
    var batchBytes = 0;
    var requests = 0;
    var htmlQueries = 0;
    await for (final line
        in child.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
      if (line.isEmpty || utf8.encode(line).length > maxBytes + 1 || ++calls > 128) {
        throw const FormatException('Invalid worker response');
      }
      final data = jsonDecode(line.substring(1));
      if (line.startsWith('!') && data is Json) {
        if (await child.exitCode != 0) throw StateError('Extension failed');
        if (batchBytes > 0) data['items'] = items;
        return data;
      }
      if (!line.startsWith('?')) {
        throw const FormatException('Unknown worker message');
      }
      final Object? response;
      switch (data) {
        case ['http', final String url, final Object? body]:
          if (++requests > 16 || utf8.encode(url).length > 4096) {
            throw StateError('Request limit reached');
          }
          final post = body == null ? null : jsonEncode(body);
          if (post != null && utf8.encode(post).length > 65536) {
            throw StateError('Request too large');
          }
          response = await fetch(Uri.parse(url), post);
        case ['html', final String raw, final String selector]:
          if (++htmlQueries > 16) throw StateError('HTML query limit reached');
          response = await queryHtml(raw, selector);
        case ['secrets']:
          response = configured;
        case ['emitBatch', final List<dynamic> batch]:
          batchBytes += utf8.encode(line).length;
          if (batchBytes > maxBytes ||
              items.length + batch.length > 5000 ||
              !batch.every((item) => item is Json)) {
            throw const FormatException('Invalid batch');
          }
          items.addAll(batch);
          response = batch.length;
        default:
          throw const FormatException('Unknown extension operation');
      }
      final reply = jsonEncode(response);
      if (utf8.encode(reply).length >= maxBytes) {
        throw StateError('Response too large');
      }
      child.stdin.writeln(reply);
      await child.stdin.flush();
    }
    throw StateError('Extension failed or exceeded its resource limits');
  }
}

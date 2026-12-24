import 'dart:async';
import 'dart:io' show Directory, FileSystemException;
import 'dart:typed_data';

import 'package:serverpod/serverpod.dart';

import 'catalog.dart';

typedef FileAuthorization = Future<AuthenticationInfo?> Function(
  Session,
  Request,
);

class BuildFiles extends Route {
  BuildFiles({required Directory root, required this.authorize})
    : catalog = BuildCatalog.forRoot(root),
      super(path: '/**', methods: const {Method.get, Method.head});

  final FileAuthorization authorize;
  final BuildCatalog catalog;

  @override
  Future<Response> handleCall(Session session, Request request) async {
    final caller = await authorize(session, request);
    if (caller == null) return Response(401);
    if (!caller.scopes.contains(const Scope('library.download'))) {
      return Response(403);
    }
    return serve(request.url, request.headers);
  }

  /// Only a cached manifest and an ordinal can identify a file. Never accept
  /// filesystem paths or establish existence outside an authorized build.
  Future<Response> serve(Uri url, Headers input) async {
    final match = RegExp(r'^/api/v1/files/([0-9a-f]{64})/([0-9]{1,6})$')
        .firstMatch(url.path);
    if (match == null || url.hasQuery) return Response(403);
    final read = catalog.acquire(match[1]!, int.parse(match[2]!));
    if (read == null) return Response(403);
    final source = read.file;
    var release = read.release;
    try {
      final file = await source.checked();
      final etag = '"${source.hash}"';
      final conditions = input['if-match'];
      if (conditions != null &&
          (conditions.length != 1 || conditions.single != etag)) {
        return Response(412);
      }
      final ranges = input['range'];
      var start = 0, end = source.size;
      if (ranges != null) {
        final range = ranges.length == 1
            ? _range(ranges.single, source.size)
            : null;
        if (range == null) {
          return Response(
            416,
            headers: Headers.fromMap({
              'content-range': ['bytes */${source.size}'],
            }),
          );
        }
        start = range.$1;
        end = range.$2;
      }
      final headers = Headers.fromMap({
        'accept-ranges': ['bytes'],
        'etag': [etag],
        'cache-control': ['private, no-store'],
        'content-disposition': ['attachment'],
        'x-content-type-options': ['nosniff'],
        'content-security-policy': ['sandbox'],
        if (ranges != null)
          'content-range': ['bytes $start-${end - 1}/${source.size}'],
      });
      final stream = file
          .openRead(start, end)
          .map(
            (bytes) => bytes is Uint8List ? bytes : Uint8List.fromList(bytes),
          );
      final response = Response(
        ranges == null ? 200 : 206,
        headers: headers,
        body: Body.fromDataStream(
          release == null ? stream : _holdWorkspace(stream, release),
          contentLength: end - start,
        ),
      );
      release = null; // The response stream now owns the workspace.
      return response;
    } on FileSystemException {
      return Response(403);
    } on FormatException {
      return Response(403);
    } finally {
      if (release != null) await release();
    }
  }

  // Relic cancels an unread stream immediately for HEAD. An async* generator
  // may never enter its try/finally in that case. A single-subscription
  // controller runs onCancel even then, after closing any active file read.
  static Stream<Uint8List> _holdWorkspace(
    Stream<Uint8List> source,
    Future<void> Function() release,
  ) {
    late final StreamController<Uint8List> controller;
    controller = StreamController<Uint8List>(
      sync: true,
      onListen: () async {
        await controller.addStream(source);
        await controller.close();
      },
      onCancel: release,
    );
    return controller.stream;
  }

  static (int, int)? _range(String text, int size) {
    final parts = RegExp(r'^bytes=([0-9]{0,15})-([0-9]{0,15})$')
        .firstMatch(text);
    if (parts == null || size == 0) return null;
    final first = int.tryParse(parts[1]!);
    final last = int.tryParse(parts[2]!);
    if (first == null) {
      return last == null || last == 0
          ? null
          : ((size - last).clamp(0, size), size);
    }
    if (first >= size || last != null && last < first) return null;
    return (first, last == null ? size : (last + 1).clamp(first, size));
  }
}

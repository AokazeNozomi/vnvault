import 'dart:io';

import 'package:vnvault_server/src/access.dart';
import 'package:vnvault_server/src/builds/files.dart';
import 'package:vnvault_server/src/extensions/extensions.dart';
import 'package:vnvault_server/src/play/broker.dart';
import 'package:vnvault_server/src/generated/serverpod.dart';
import 'package:vnvault_server/src/library/scan.dart';

String _required(String name) {
  final value = Platform.environment[name];
  if (value == null || value.isEmpty) throw StateError('Missing $name');
  return value;
}

class _Health extends Route {
  @override
  Result handleCall(Session session, Request request) =>
      Response.ok(body: Body.fromString('ok'));
}

Future<void> main(List<String> args) async {
  final access = LibraryAccess.fromEnvironment(Platform.environment);
  final root = Directory(_required('LIBRARY_ROOT'));
  if (!await root.exists()) throw StateError('Library root unavailable');
  final pod = Serverpod(
    args,
    config: ServerpodConfig(
      apiServer: ServerConfig(
        port: 8080,
        publicHost: 'localhost',
        publicPort: 8080,
        publicScheme: 'http',
      ),
      webServer: ServerConfig(
        port: 8082,
        publicHost: 'localhost',
        publicPort: 8082,
        publicScheme: 'http',
      ),
      database: DatabaseConfig(
        host: _required('DB_HOST'),
        port: 5432,
        user: 'vnvault',
        name: 'vnvault',
        password: _required('DB_PASSWORD'),
      ),
      maxRequestSize: 1024 * 1024,
      allowedOrigins: [access.origin.origin],
      futureCallExecutionEnabled: false,
    ),
    authenticationHandler: access.authenticate,
    httpResponseHeaders: access.rpcHeaders,
  );
  HostBroker.instance.overview();
  access.mount(pod);
  pod.webServer.addRoute(_Health(), '/healthz');
  pod.webServer.addRoute(
    BuildFiles(root: root, authorize: access.authorize),
    '/api/v1/files',
  );
  final web = Platform.environment['ADMIN_ROOT'];
  if (web != null) {
    if (!Directory(web).isAbsolute || !await File('$web/index.html').exists()) {
      throw StateError('ADMIN_ROOT must contain a Flutter Web build');
    }
    pod.webServer.addRoute(
      StaticRoute.file(
        File('$web/index.html'),
        cacheControlFactory: StaticRoute.noStore(),
      ),
      '/',
    );
    pod.webServer.addRoute(
      StaticRoute.directory(
        Directory(web),
        cacheControlFactory: StaticRoute.noStore(),
      ),
    );
  }
  await pod.start(runInGuardedZone: false);
  try {
    await access.initialize(pod);
    Extensions.instance.startStoreSync();
    final count = await pod.withSession(
      (session) => importLibrary(session, root),
      enableLogging: false,
    );
    stdout.writeln('Library scan complete ($count candidates).');
  } catch (_) {
    await pod.shutdown();
    rethrow;
  }
}

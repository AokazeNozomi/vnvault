import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:vnvault_server/src/admin/operations.dart';
import 'package:vnvault_server/src/auth/access.dart';
import 'package:vnvault_server/src/auth/routes.dart';
import 'package:vnvault_server/src/builds/catalog.dart';
import 'package:vnvault_server/src/builds/files.dart';
import 'package:vnvault_server/src/extensions/extensions.dart';
import 'package:vnvault_server/src/generated/serverpod.dart';
import 'package:vnvault_server/src/library/artwork_cache.dart';
import 'package:vnvault_server/src/library/artwork_route.dart';
import 'package:vnvault_server/src/library/entry_source_backfill.dart';
import 'package:vnvault_server/src/library/entry_source_store.dart';
import 'package:vnvault_server/src/library/scan.dart';
import 'package:vnvault_server/src/play/broker.dart';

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
  final digestCachePath = Platform.environment['BUILD_DIGEST_CACHE']?.trim();
  if (digestCachePath != null && digestCachePath.isNotEmpty) {
    if (!path.isAbsolute(digestCachePath)) {
      throw StateError('BUILD_DIGEST_CACHE must be an absolute path');
    }
    BuildCatalog.forRoot(root, digestCacheFile: File(digestCachePath));
  }
  final extensions = Extensions.instance;
  final broker = HostBroker.instance;
  AdminService.configure(
    AdminService.fromEnvironment(
      Platform.environment,
      extensions: extensions,
      broker: broker,
    ),
  );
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
  access.mount(pod, authRoutes: AuthRoutes(access));
  pod.webServer.addRoute(_Health(), '/healthz');
  pod.webServer.addRoute(
    BuildFiles(root: root, authorize: access.authorize),
    '/api/v1/files',
  );
  pod.webServer.addRoute(
    ArtworkRoute(
      authorize: access.authorize,
      cache: ArtworkCache.fromEnvironment(Platform.environment),
      readStoreProduct: extensions.readCachedStoreProduct,
      readExtraArtworkHosts: extensions.effectiveAllowedHosts,
    ),
    '/api/v1/artwork',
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
  Timer? storeSyncTimer;
  await pod.start(runInGuardedZone: false);
  try {
    AdminService.instance.attachSessionFactory(
      <T>(action) => pod.withSession(action, enableLogging: false),
    );
    await AdminService.instance.initialize();
    await access.initialize(pod);
    final count = await pod.withSession(
      (session) => importLibrary(session, root),
      enableLogging: false,
    );
    stdout.writeln('Library scan complete ($count candidates).');
    try {
      final backfilled = await pod.withSession(
        (session) => backfillEntrySources(
          session,
          libraryRoot: root,
          extensions: extensions,
          sourceStore: PostgresEntrySourceStore(session),
        ),
        enableLogging: false,
      );
      if (backfilled > 0) {
        stdout.writeln('Backfilled $backfilled store entry source(s).');
      }
    } on Object catch (error) {
      stderr.writeln(
        'Store entry source backfill skipped: ${error.runtimeType}',
      );
    }
    storeSyncTimer = extensions.startStoreSync();
  } catch (_) {
    storeSyncTimer?.cancel();
    await pod.shutdown();
    rethrow;
  }
}

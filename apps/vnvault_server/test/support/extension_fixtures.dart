import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' show SecretKey;
import 'package:path/path.dart' as p;
import 'package:vnvault_server/src/extensions/domain/types.dart';
import 'package:vnvault_server/src/extensions/extensions.dart';
import 'package:vnvault_server/src/extensions/runtime/provider_transport.dart';
import 'package:vnvault_server/src/extensions/runtime/quickjs_worker.dart';
import 'package:vnvault_server/src/extensions/stores/dlsite_worker.dart';
import 'package:vnvault_server/src/extensions/stores/steam_depot.dart';
import 'package:vnvault_server/src/extensions/stores/store_auth_client.dart';

const extensionTestId = 'metadata-test';
const extensionTestHost = 'api.example.com';
const extensionTestTrustedRepo = 'https://plugins.example.org/index.json';
final String extensionTestDigest = sha256.convert([1, 2, 3]).toString();

ExtensionWorker extensionWorker() =>
    ExtensionWorker(Platform.environment['EXTENSION_WORKER'] ?? '');

Directory extensionSources() =>
    Directory(Platform.environment['EXTENSION_BUNDLED'] ?? '../../extensions');

bool hasNativeWorker(ExtensionWorker worker) =>
    Platform.isLinux && File(worker.executable).existsSync();

bool hasBundledExtensions(Directory sources) =>
    File(p.join(sources.path, 'index.json')).existsSync();

Json approvedPurchase(
  String id, {
  bool adult = false,
  bool direct = false,
  String host = extensionTestHost,
  String? digest,
}) => {
  'id': id,
  'title': 'Approved $id',
  'isAdult': adult,
  'sha256': digest ?? extensionTestDigest,
  if (direct) 'uploadId': '234' else 'url': 'https://$host/game?signed=hidden',
};

Future<File> fakeExtensionPackage(
  Directory directory, {
  String id = extensionTestId,
  String host = extensionTestHost,
  String script = '()=>({ok:true})',
  bool isAdult = false,
}) async {
  final scripts = await Directory(p.join(directory.path, 'sources')).create();
  final source = await File(p.join(scripts.path, '$id.js'))
      .writeAsString(script);
  await File(p.join(directory.path, 'index.json')).writeAsString(
    jsonEncode({
      'schema': 1,
      'extensions': [
        {
          'id': id,
          'name': 'Test',
          'version': '1.0.0',
          'kind': 'metadata',
          'isAdult': isAdult,
          'hosts': [host],
          'authHost': host,
          'sha256': sha256.convert(utf8.encode(script)).toString(),
        },
      ],
    }),
  );
  return source;
}

Extensions buildExtensions({
  required Directory root,
  required Directory bundled,
  required ExtensionWorker worker,
  required ProviderTransport transport,
  SecretKey? secretKey,
  bool standardOnly = true,
  Set<String> allowedHosts = const {extensionTestHost},
  Set<String> repositories = const {extensionTestTrustedRepo},
  SteamDepotDownloader? steamDepot,
  StoreAuthClient? storeAuth,
  DlsiteWorker? dlsiteWorker,
}) => Extensions(
  root: root,
  bundled: bundled,
  worker: worker,
  standardOnly: standardOnly,
  transport: transport,
  secretKey: secretKey ?? SecretKey(List<int>.generate(32, (i) => i)),
  allowedHosts: allowedHosts,
  repositories: repositories,
  steamDepot: steamDepot,
  storeAuth: storeAuth,
  dlsiteWorker: dlsiteWorker,
);

class FakeTransport extends ProviderTransport {
  String? auth;
  Uri? requested;
  String? lastMethod;
  String? lastBody;
  ContentType? lastContentType;
  Uri? resolved;
  String? resolveAuthorization;
  String signedUrl = 'https://api.example.com/package?opaque=signature';
  Future<String> Function(Uri, String?)? route;
  Future<String> Function(Uri, String?, String?)? routeWithAuth;
  Future<({int statusCode, String body})> Function(Uri, String?, String?)?
  routeStatus;

  @override
  Future<({int statusCode, String body})> readWithStatus(
    Uri uri, {
    required Set<int> acceptedStatuses,
    String? method,
    String? body,
    String? authorization,
    ContentType? contentType,
    Map<String, String>? headers,
    int limit = 3 << 20,
  }) async {
    auth = authorization;
    requested = uri;
    lastMethod = method ?? (body == null ? 'GET' : 'POST');
    lastBody = body;
    lastContentType = contentType;
    final ({int statusCode, String body}) result;
    if (routeStatus != null) {
      result = await routeStatus!(uri, body, authorization);
    } else if (routeWithAuth != null) {
      result = (
        statusCode: HttpStatus.ok,
        body: await routeWithAuth!(uri, body, authorization),
      );
    } else {
      result = (
        statusCode: HttpStatus.ok,
        body: await route?.call(uri, body) ?? 'hello',
      );
    }
    if (!acceptedStatuses.contains(result.statusCode)) {
      throw UpstreamHttpException(result.statusCode);
    }
    return result;
  }

  @override
  Future<String> read(
    Uri uri, {
    String? body,
    String? authorization,
    ContentType? contentType,
    Map<String, String>? headers,
    int limit = 3 << 20,
  }) async => (await readWithStatus(
    uri,
    acceptedStatuses: body == null
        ? const {HttpStatus.ok}
        : const {HttpStatus.ok, HttpStatus.created},
    body: body,
    authorization: authorization,
    contentType: contentType,
    headers: headers,
    limit: limit,
  )).body;

  @override
  Future<Uri> resolveDownload(Uri uri, {required String authorization}) async {
    resolved = uri;
    resolveAuthorization = authorization;
    return Uri.parse(signedUrl);
  }

  @override
  Future<File> download(
    Uri uri,
    String? expectedHash,
    Directory stage, {
    String? authorization,
    bool Function()? cancelled,
    DownloadProgressCallback? onProgress,
  }) async {
    auth = authorization;
    requested = uri;
    return File(p.join(stage.path, expectedHash ?? '0' * 64));
  }
}

class _SinkConsumer implements StreamConsumer<List<int>> {
  _SinkConsumer(this.buffer);
  final List<int> buffer;

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      buffer.addAll(chunk);
    }
  }

  @override
  Future<void> close() async {}
}

class FakeProcess implements Process {
  FakeProcess(
    List<int> stdinBuffer, {
    int? exitCodeValue,
    Future<int>? exitCodeFuture,
    this.stdoutText = '',
    this.stderrText = '',
  }) : stdin = IOSink(_SinkConsumer(stdinBuffer)),
       _completer = exitCodeValue == null ? Completer<int>() : null,
       _exitCodeFuture = exitCodeFuture ?? Future.value(exitCodeValue ?? 0);

  @override
  final IOSink stdin;
  final String stdoutText;
  final String stderrText;
  final Completer<int>? _completer;
  final Future<int> _exitCodeFuture;
  bool killed = false;

  @override
  Future<int> get exitCode => _completer?.future ?? _exitCodeFuture;

  @override
  Stream<List<int>> get stdout => stdoutText.isEmpty
      ? const Stream.empty()
      : Stream.value(utf8.encode(stdoutText));

  @override
  Stream<List<int>> get stderr => stderrText.isEmpty
      ? const Stream.empty()
      : Stream.value(utf8.encode(stderrText));

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    final completer = _completer;
    if (completer != null && !completer.isCompleted) {
      completer.complete(-9);
    }
    return true;
  }

  @override
  int get pid => 0;
}

class _FakeIOSink implements IOSink {
  _FakeIOSink(this._onClose);
  final Future<void> Function(String) _onClose;
  final _bytes = <int>[];
  final _done = Completer<void>();

  @override
  void add(List<int> data) => _bytes.addAll(data);

  @override
  Future<void> close() async {
    await _onClose(utf8.decode(_bytes));
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<void> get done => _done.future;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeDlsiteProcess implements Process {
  FakeDlsiteProcess(this._handler);
  final Future<(int, Json)> Function(Json) _handler;
  final _stdout = StreamController<List<int>>();
  final _stderr = StreamController<List<int>>();
  final _exit = Completer<int>();
  late final IOSink _stdin = _FakeIOSink((raw) async {
    final (code, response) = await _handler(jsonDecode(raw) as Json);
    _stdout.add(utf8.encode(jsonEncode(response)));
    await _stdout.close();
    await _stderr.close();
    if (!_exit.isCompleted) _exit.complete(code);
  });

  @override
  IOSink get stdin => _stdin;
  @override
  Stream<List<int>> get stdout => _stdout.stream;
  @override
  Stream<List<int>> get stderr => _stderr.stream;
  @override
  Future<int> get exitCode => _exit.future;
  @override
  int get pid => 12345;
  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    if (!_exit.isCompleted) _exit.complete(-9);
    return true;
  }
}

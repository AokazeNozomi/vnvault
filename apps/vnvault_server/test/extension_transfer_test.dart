import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:test/test.dart';
import 'package:vnvault_client/validation.dart';
import 'package:vnvault_server/src/extensions/domain/types.dart';
import 'package:vnvault_server/src/extensions/runtime/provider_transport.dart';

import 'support/test_folder.dart';

/// Exercise the production request, response, staging and digest paths without
/// an external account, DNS or a publicly bound HTTP origin.
class _Headers implements HttpHeaders {
  final values = <String, String>{};

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    values[name] = value.toString();
  }

  @override
  String? value(String name) => values[name];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(
    this.statusCode,
    this.contentLength,
    this.chunks, {
    String? range,
    String? location,
    this.interrupted = false,
  }) {
    if (range != null) headers.set(HttpHeaders.contentRangeHeader, range);
    if (location != null) headers.set(HttpHeaders.locationHeader, location);
  }

  @override
  final int statusCode;
  @override
  final int contentLength;
  @override
  final headers = _Headers();
  final List<List<int>> chunks;
  final bool interrupted;

  Stream<List<int>> _body() async* {
    for (final chunk in chunks) {
      yield chunk;
    }
    if (interrupted) {
      throw const HttpException('Closed before the end of the body');
    }
  }

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => _body().listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Request implements HttpClientRequest {
  _Request(this.response);
  final _Response response;

  @override
  bool followRedirects = true;
  @override
  final headers = _Headers();

  @override
  Future<HttpClientResponse> close() async => response;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Client implements HttpClient {
  _Client(this.request);
  final _Request request;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async => request;

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isSetter) return;
    return super.noSuchMethod(invocation);
  }
}

void main() {
  final server = ProviderTransport();
  final url = Uri.parse('https://files.example.com/file');
  final hash = sha256.convert([1, 2, 3, 4]).toString();
  late Directory temp;
  late List<_Request> calls;

  setUp(() async {
    temp = testFolder('store-transfer-');
    calls = [];
  });

  Future<T> fixture<T>(
    List<_Response> responses,
    Future<T> Function() action,
  ) => HttpOverrides.runZoned(
    action,
    createHttpClient: (_) {
      final next = _Request(responses[calls.length]);
      calls.add(next);
      return _Client(next);
    },
  );

  test(
    'redirect resolution is explicit and does not follow the destination',
    () async {
      final signed = await fixture([
        _Response(
          302,
          0,
          [],
          location: 'https://files.example.com/archive?signature=hidden',
        ),
      ], () => server.resolveDownload(url, authorization: 'Bearer token'));
      expect(signed.path, '/archive');
      expect(calls, hasLength(1));
      expect(calls.single.followRedirects, isFalse);
      expect(
        calls.single.headers.value(HttpHeaders.authorizationHeader),
        'Bearer token',
      );
    },
  );

  test('truncated response resumes at the verified byte offset', () async {
    final result = await fixture([
      _Response(200, 4, [
        [1, 2],
      ]),
      _Response(206, 2, [
        [3, 4],
      ], range: 'bytes 2-3/4'),
    ], () => server.download(url, hash, temp));
    expect(await result.readAsBytes(), [1, 2, 3, 4]);
    expect(calls, hasLength(2));
    expect(calls[0].headers.value(HttpHeaders.rangeHeader), isNull);
    expect(calls[1].headers.value(HttpHeaders.rangeHeader), 'bytes=2-');
    for (final request in calls) {
      expect(request.followRedirects, isFalse);
      expect(
        request.headers.value(HttpHeaders.acceptEncodingHeader),
        'identity',
      );
      expect(request.headers.value(HttpHeaders.authorizationHeader), isNull);
    }
  });

  test('an actual HTTP interruption also resumes by range', () async {
    final result = await fixture([
      _Response(200, 4, [
        [1, 2],
      ], interrupted: true),
      _Response(206, 2, [
        [3, 4],
      ], range: 'bytes 2-3/4'),
    ], () => server.download(url, hash, temp));
    expect(await result.readAsBytes(), [1, 2, 3, 4]);
    expect(calls.last.headers.value(HttpHeaders.rangeHeader), 'bytes=2-');
  });

  test(
    'only complete matching bytes survive retries, redirects and limits',
    () async {
      for (final responses in [
        [
          _Response(200, 4, [
            [1, 2, 3, 5],
          ]),
        ],
        [_Response(302, 0, [], location: 'https://untrusted.example.net/file')],
        [_Response(200, (32 << 30) + 1, [])],
        [
          _Response(200, 2, [
            [1, 2, 3, 4],
          ]),
        ],
        [
          _Response(200, 4, [
            [1, 2],
          ]),
          _Response(200, 2, [
            [3, 4],
          ]),
        ],
        [
          _Response(200, 4, [
            [1, 2],
          ]),
          _Response(206, 2, [
            [3, 4],
          ], range: 'bytes 2-3/5'),
        ],
        [
          _Response(200, 4, [
            [1, 2],
          ]),
          _Response(206, 2, [
            [3, 4],
          ], range: 'bytes 1-3/4'),
        ],
        [
          _Response(200, 4, [
            [1],
          ]),
          _Response(206, 3, [
            [2],
          ], range: 'bytes 1-3/4'),
          _Response(206, 2, [
            [3],
          ], range: 'bytes 2-3/4'),
        ],
      ]) {
        calls.clear();
        final isOversize =
            responses.length == 1 && responses.first.contentLength > (32 << 30);
        await expectLater(
          fixture(responses, () => server.download(url, hash, temp)),
          isOversize
              ? throwsA(
                  isA<DownloadFailureException>().having(
                    (e) => e.reason,
                    'reason',
                    DownloadFailureReason.quotaExceeded,
                  ),
                )
              : throwsStateError,
        );
        expect(calls, hasLength(responses.length));
        expect(await temp.list().toList(), isEmpty);
      }
    },
  );

  test(
    'cancellation before transfer, during writes and verification cleans up',
    () async {
      for (final threshold in [1, 3, 4, 5, 6, 7]) {
        calls.clear();
        var checks = 0;
        await expectLater(
          fixture(
            [
              _Response(200, 4, [
                [1, 2],
                [3, 4],
              ]),
            ],
            () => server.download(
              url,
              hash,
              temp,
              cancelled: () => ++checks >= threshold,
            ),
          ),
          throwsStateError,
        );
        expect(await temp.list().toList(), isEmpty);
        expect(calls.length, threshold == 1 ? 0 : 1);
      }
    },
  );

  test(
    'expectedHash null computes streaming SHA-256 and renames atomically',
    () async {
      final events = <DownloadProgress>[];
      final result = await fixture(
        [
          _Response(200, 4, [
            [1, 2],
            [3, 4],
          ]),
        ],
        () => server.download(url, null, temp, onProgress: events.add),
      );
      expect(result.path, endsWith(hash));
      expect(await result.readAsBytes(), [1, 2, 3, 4]);
      expect(await result.parent.list().toList(), hasLength(1));
      expect(
        calls.single.headers.value(HttpHeaders.authorizationHeader),
        isNull,
      );
      expect(calls.single.headers.value(HttpHeaders.cookieHeader), isNull);
      expect(
        events.any(
          (e) =>
              e.phase == DownloadPhase.downloading &&
              e.downloadedBytes == 4 &&
              e.totalBytes == 4 &&
              e.fraction == 1.0,
        ),
        isTrue,
      );
      expect(
        events.any(
          (e) =>
              e.phase == DownloadPhase.verifying &&
              e.downloadedBytes == 4 &&
              e.totalBytes == 4 &&
              e.fraction == 1.0,
        ),
        isTrue,
      );
    },
  );

  test(
    'expectedHash null cleans up pending file on interruption or cancel',
    () async {
      var checks = 0;
      await expectLater(
        fixture(
          [
            _Response(200, 4, [
              [1, 2],
              [3, 4],
            ]),
          ],
          () =>
              server.download(url, null, temp, cancelled: () => ++checks >= 4),
        ),
        throwsStateError,
      );
      expect(await temp.list().toList(), isEmpty);
    },
  );

  test(
    'cookie header injection is removed',
    () async {
      final signed = await fixture(
        [
          _Response(
            302,
            0,
            [],
            location: 'https://files.example.com/archive?signature=hidden',
          ),
        ],
        () => server.resolveDownload(
          url,
          authorization: 'Bearer token-value',
        ),
      );
      expect(signed.path, '/archive');
      expect(calls.single.followRedirects, isFalse);
      expect(calls.single.headers.value(HttpHeaders.cookieHeader), isNull);
      expect(
        calls.single.headers.value(HttpHeaders.authorizationHeader),
        'Bearer token-value',
      );
    },
  );

  test(
    'resolveDownload surfaces UpstreamHttpException(401)',
    () async {
      await expectLater(
        () => fixture(
          [_Response(401, 0, [])],
          () => server.resolveDownload(
            url,
            authorization: 'Bearer expired',
          ),
        ),
        throwsA(
          isA<UpstreamHttpException>().having(
            (e) => e.statusCode,
            'statusCode',
            401,
          ),
        ),
      );
    },
  );
}

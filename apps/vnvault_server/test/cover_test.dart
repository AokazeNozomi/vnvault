import 'dart:convert';

import 'package:serverpod/serverpod.dart' show Session;
import 'package:test/test.dart';
import 'package:vnvault_server/src/extensions/runtime/provider_transport.dart';
import 'package:vnvault_server/src/generated/protocol.dart';
import 'package:vnvault_server/src/library/cover.dart';

class _FakeSession implements Session {
  @override
  Never noSuchMethod(Invocation invocation) => throw UnsupportedError('unused');
}

class _Images extends ProviderTransport {
  final requests = <Uri>[];
  List<int> bytes = [7, 8, 9];

  @override
  Future<List<int>> artwork(Uri uri, {required int limit}) async {
    expect(limit, CoverReview.maxBytes);
    requests.add(uri);
    return bytes;
  }
}

void main() {
  test(
    'a bad first image leaves later choices available, without approval',
    () async {
      final review = CoverReview(
        transport: _Images(),
        standardOnly: true,
        lookup: (id) async => {
          'id': id,
          'artwork': [
            {'thumbnail': 'https://invalid.test/thumb/first.png', 'sexual': 0},
            {
              'thumbnail': 'https://cdn2.steamgriddb.com/thumb/second.png',
              'sexual': 0,
            },
          ],
        },
      );
      final first = await review.preview(1, '11', 0, allowSkip: true);
      expect(first, {'game': '11', 'index': 0, 'count': 2, 'available': false});
      expect(
        () => review.approve(first, {'sexual': 0, 'violence': 0}),
        throwsStateError,
      );
      final next = await review.preview(1, '11', 1, allowSkip: true);
      expect(next['bytes'], 'BwgJ');
    },
  );

  late _Images images;
  late CoverReview review;
  var thumb = '';
  var returnedId = '11';
  var classification = 0;

  setUp(() {
    images = _Images();
    thumb = 'https://cdn2.steamgriddb.com/thumb/example.png';
    returnedId = '11';
    classification = 0;
    review = CoverReview(
      transport: images,
      standardOnly: true,
      lookup: (id) async => {
        'id': returnedId,
        'artwork': [
          {'sexual': classification, 'thumbnail': thumb, 'violence': null},
        ],
      },
    );
  });

  test('unrated source needs both reviews and unchanged bytes', () async {
    final preview = await review.preview(1, '11', 0);
    final request = {'digest': preview['digest'], 'sexual': 0, 'violence': 1};
    expect(review.approve(preview, request)['bytes'], 'BwgJ');
    for (final change in [
      {'violence': null},
      {'sexual': 1},
      {'sexual': -1},
      {'violence': 3},
    ]) {
      expect(
        () => review.approve(preview, {...request, ...change}),
        throwsFormatException,
      );
    }
    final other = await review.preview(2, '11', 0);
    expect(() => review.approve(other, request), throwsStateError);
    images.bytes = [1, 2];
    final updated = await review.preview(1, '11', 0);
    expect(() => review.approve(updated, request), throwsStateError);
  });

  test(
    'denied origins, unusable choices and content never request artwork',
    () async {
      for (final bad in [
        'https://example.test/thumb/1.jpg',
        'http://cdn2.steamgriddb.com/thumb/image.png',
        'https://cdn2.steamgriddb.com/thumb/example.png?key=bad',
        'https://cdn2.steamgriddb.com/other/path',
      ]) {
        thumb = bad;
        await expectLater(review.preview(1, '11', 0), throwsFormatException);
      }
      await expectLater(review.preview(1, '11', 1), throwsStateError);
      returnedId = 'other';
      await expectLater(review.preview(1, '11', 0), throwsStateError);
      returnedId = '11';
      classification = 1;
      await expectLater(review.preview(1, '11', 0), throwsStateError);
      expect(images.requests, isEmpty);
    },
  );

  test('manual cover remains independent of metadata and untrusted fields', () {
    const approved = {
      'version': 'v1',
      'bytes': 'BwgJ',
      'sexual': 0,
      'violence': 1,
    };
    for (final title in ['Original', 'Refreshed']) {
      final data = jsonEncode({
        'title': title,
        'reviewedCover': {'bytes': 'other'},
      });
      expect(jsonDecode(combineCover(data, approved)), {
        'title': title,
        'reviewedCover': approved,
      });
      expect(jsonDecode(combineCover(data, null)), {'title': title});
    }
    expect(jsonDecode(combineCover('{}', approved)), {
      'reviewedCover': approved,
    });
  });

  test(
    'bounded size and missing payloads are checked after transport',
    () async {
      for (final size in [0, CoverReview.maxBytes + 1]) {
        images.bytes = List.filled(size, 1);
        await expectLater(review.preview(1, '11', 0), throwsStateError);
      }
    },
  );

  test(
    'CoverService.preview returns existing cover version and propagates standardOnly',
    () async {
      bool? seenStandardOnly;
      final service = CoverService(
        findEntry: (_, id) async => LibraryEntry(
          id: id,
          folder: 'Game',
          executable: 'game.exe',
          title: 'Game',
        ),
        readExistingCover: (_, _, {transaction, standardOnly}) async {
          seenStandardOnly = standardOnly;
          return {'version': 'nonce-abc123'};
        },
        coverReview: review,
        standardOnlyOverride: true,
      );
      final result = await service.preview(
        _FakeSession(),
        id: 1,
        game: '11',
        index: 0,
      );
      expect(seenStandardOnly, isTrue);
      expect(result['version'], 'nonce-abc123');
      expect(result['standardOnly'], isTrue);
      expect(result['bytes'], 'BwgJ');

      // When coverReview is provided alone, inherit its standardOnly policy.
      final unrestrictedReview = CoverReview(
        transport: images,
        standardOnly: false,
        lookup: (id) async => {
          'id': id,
          'artwork': [
            {'sexual': 0, 'thumbnail': thumb, 'violence': null},
          ],
        },
      );
      final unrestrictedService = CoverService(
        findEntry: (_, id) async => LibraryEntry(
          id: id,
          folder: 'Game',
          executable: 'game.exe',
          title: 'Game',
        ),
        readExistingCover: (_, _, {transaction, standardOnly}) async {
          seenStandardOnly = standardOnly;
          return null;
        },
        coverReview: unrestrictedReview,
      );
      final unrestrictedResult = await unrestrictedService.preview(
        _FakeSession(),
        id: 1,
        game: '11',
        index: 0,
      );
      expect(seenStandardOnly, isFalse);
      expect(unrestrictedResult['standardOnly'], isFalse);
    },
  );
}

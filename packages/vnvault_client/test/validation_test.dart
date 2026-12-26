import 'dart:convert';

import 'package:test/test.dart';
import 'package:vnvault_client/validation.dart';

void main() {
  test('isPortableName validates cross-platform single path segments', () {
    for (final valid in ['game.exe', 'Game v1.0', 'com.studio.vn', 'slot_1']) {
      expect(isPortableName(valid), isTrue, reason: valid);
    }
    for (final invalid in [
      '',
      '.hidden',
      'trailing.',
      'trailing ',
      'a/b',
      r'a\b',
      'bad:name',
      'CON',
      'com1.txt',
      'nul.sav',
      'a' * 256,
    ]) {
      expect(isPortableName(invalid), isFalse, reason: invalid);
    }
    expect(isPortableName('a' * 201, maxLength: 200), isFalse);
  });

  test('validVndbId and isSha256Hex enforce canonical formats', () {
    expect(validVndbId.hasMatch('v1'), isTrue);
    expect(validVndbId.hasMatch('v1234567890'), isTrue);
    expect(validVndbId.hasMatch('v0'), isFalse);
    expect(validVndbId.hasMatch('v12345678901'), isFalse);
    expect(validVndbId.hasMatch('123'), isFalse);

    final digest = 'a' * 64;
    expect(isSha256Hex(digest), isTrue);
    expect(sha256HexPattern.hasMatch(digest), isTrue);
    expect(isSha256Hex('A' * 64), isFalse);
    expect(isSha256Hex('a' * 63), isFalse);
  });

  test('parsePlayniteMatches normalizes separators and rejects ambiguity', () {
    expect(
      parsePlayniteMatches(
        jsonEncode([
          {'folder': r'JP\Title', 'vndbId': 'v42'},
          {'folder': 'JP/Title', 'vndbId': 'v42'},
        ]),
      ),
      [
        {'folder': 'JP/Title', 'vndbId': 'v42'},
      ],
    );
    expect(parsePlayniteMatches(const <Object>[], allowEmpty: true), isEmpty);
    expect(() => parsePlayniteMatches('[]'), throwsFormatException);
    for (final bad in <Object>[
      [
        {'folder': 'JP/Title', 'vndbId': 'v1'},
        {'folder': 'JP/Title', 'vndbId': 'v2'},
      ],
      [
        {'folder': '../Title', 'vndbId': 'v1'},
      ],
      [
        {'folder': 'C:/Title', 'vndbId': 'v1'},
      ],
      [
        {'folder': 'JP//Title', 'vndbId': 'v1'},
      ],
      [
        {'folder': ' ', 'vndbId': 'v1'},
      ],
      [
        {'folder': 'JP/Title', 'vndbId': 'v0'},
      ],
    ]) {
      expect(() => parsePlayniteMatches(bad), throwsFormatException);
    }
  });

  test('validateSecureOrigin permits https and loopback http only', () {
    for (final valid in [
      'https://vnvault.example',
      'http://127.0.0.1:8082',
      'http://[::1]:8082',
      'http://localhost:8082',
    ]) {
      final uri = Uri.parse(valid);
      expect(validateSecureOrigin(uri), same(uri));
    }
    for (final invalid in [
      'http://example.org',
      'https://user@example.org',
      'https://example.org?token=x',
      'https://example.org#frag',
      'https://',
      'ftp://example.org',
    ]) {
      expect(
        () => validateSecureOrigin(Uri.parse(invalid)),
        throwsFormatException,
        reason: invalid,
      );
    }
  });

  test('hasCaseInsensitivePathCollision catches duplicates and nesting', () {
    expect(hasCaseInsensitivePathCollision(['a/b', 'a/bc', 'c']), isFalse);
    expect(hasCaseInsensitivePathCollision(['Data/slot', 'data/SLOT']), isTrue);
    expect(hasCaseInsensitivePathCollision(['data', 'DATA/script']), isTrue);
    expect(hasCaseInsensitivePathCollision(['data/script', 'DATA']), isTrue);
    expect(
      hasCaseInsensitivePathCollision([r'data\script', 'data/script/sub']),
      isTrue,
    );
  });

  test(
    'store account validators and slugification enforce canonical rules',
    () {
      for (final valid in ['default', 'jp', 'alt-2', 'a', 'a' * 32]) {
        expect(isValidStoreAccountId(valid), isTrue, reason: valid);
      }
      for (final invalid in [
        '',
        '-bad',
        'Upper',
        'has space',
        'has_underscore',
        'a.b',
        'a/b',
        'a' * 33,
      ]) {
        expect(isValidStoreAccountId(invalid), isFalse, reason: invalid);
      }

      expect(isValidStoreAccountLabel(''), isTrue);
      expect(isValidStoreAccountLabel('Main JP Account'), isTrue);
      expect(isValidStoreAccountLabel('a' * 64), isTrue);
      expect(isValidStoreAccountLabel('a' * 65), isFalse);
      expect(isValidStoreAccountLabel('bad\nlabel'), isFalse);
      expect(isValidStoreAccountLabel('bad\x00label'), isFalse);

      expect(slugifyStoreAccountLabel('JP Main!'), 'jp-main');
      expect(slugifyStoreAccountLabel('Default'), 'default-2');
      expect(
        slugifyStoreAccountLabel('JP Main', existing: ['jp-main']),
        'jp-main-2',
      );
      expect(
        slugifyStoreAccountLabel('日本語', existing: ['account']),
        'account-2',
      );
      final longSlug = slugifyStoreAccountLabel(
        'very long account label exceeding thirty two characters',
        existing: ['very-long-account-label-exceedin'],
      );
      expect(isValidStoreAccountId(longSlug), isTrue);
      expect(longSlug.endsWith('-2'), isTrue);
    },
  );
}

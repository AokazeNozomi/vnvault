import 'package:flutter_test/flutter_test.dart';
import 'package:vnvault/features/vault/linux_mount.dart';

void main() {
  test(
    'mount parsing distinguishes exact escaped paths and directory prefixes',
    () {
      const mounts =
          r'101 90 0:5 / /tmp/A\040B rw - fuse.gocryptfs gocryptfs rw';
      expect(mountedLinux(mounts, '/tmp/A B'), isTrue);
      expect(mountedLinux(mounts, '/tmp/A'), isFalse);
      final replacement = mounts.replaceFirst('101', '103');
      expect(
        linuxMountIdentity(mounts, '/tmp/A B'),
        isNot(linuxMountIdentity(replacement, '/tmp/A B')),
      );
      expect(
        () => mountedLinux('$mounts\n$replacement', '/tmp/A B'),
        throwsStateError,
      );
    },
  );

  test('reused Linux device and mount IDs cannot identify a new volume', () {
    const path = '/tmp/mounted';
    const row =
        '101 90 0:5 / /tmp/mounted rw shared:7 - fuse.gocryptfs local-one rw';
    String? identity(String table, {String? source}) =>
        linuxMountIdentity(table, path, expectedSource: source);
    final original = identity(row, source: 'local-one');
    expect(original, isNotNull);
    expect(identity(row), original);
    final replacement = row.replaceFirst('local-one', 'local-two');
    expect(identity(replacement), isNot(original));
    expect(() => identity(replacement, source: 'local-one'), throwsStateError);
    expect(
      () => identity(
        row.replaceFirst('fuse.gocryptfs', 'tmpfs'),
        source: 'local-one',
      ),
      throwsStateError,
    );
    expect(
      () => identity(row.replaceFirst(' / ', ' /subdir '), source: 'local-one'),
      throwsStateError,
    );
    expect(() => identity(row.split(' - ').first), throwsStateError);
  });
}

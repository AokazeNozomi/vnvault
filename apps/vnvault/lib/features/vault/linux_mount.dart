import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// fusermount can forward the source as a positional argument to mount.
/// Prefix the entire nonce so a leading base64url '-' cannot be an option.
String linuxMountSource(List<int> nonce) => 'm${base64Url.encode(nonce)}';

bool mountedLinux(String table, String path) =>
    linuxMountIdentity(table, path) != null;

String? linuxMountIdentity(
  String table,
  String path, {
  String? expectedSource,
}) {
  final escaped = path
      .replaceAll('\\', r'\134')
      .replaceAll(' ', r'\040')
      .replaceAll('\t', r'\011')
      .replaceAll('\n', r'\012');
  String? identity;
  for (final row in const LineSplitter().convert(table)) {
    final fields = row.split(' ');
    if (fields.length < 6 || fields[4] != escaped) continue;
    if (identity != null) throw StateError('Ambiguous mount');
    // The kernel may reuse the mount ID and device immediately on remount.
    // Also pin the opaque source assigned to this invocation of gocryptfs.
    final separator = fields.indexOf('-', 6);
    if (separator < 6 || fields.length < separator + 4) {
      throw StateError('Cannot verify mount');
    }
    final type = fields[separator + 1];
    final source = fields[separator + 2];
    if (expectedSource != null &&
        (fields[3] != '/' ||
            type != 'fuse.gocryptfs' ||
            source != expectedSource)) {
      throw StateError('Unexpected mount');
    }
    identity = jsonEncode([fields[0], fields[2], fields[3], type, source]);
  }
  return identity;
}

Future<String?> linuxIdentityAt(
  Directory point, {
  String? expectedSource,
}) async {
  final table = await File('/proc/self/mountinfo').readAsString();
  if (table.trim().isEmpty) throw StateError('Cannot read mount table');
  return linuxMountIdentity(
    table,
    p.normalize(point.absolute.path),
    expectedSource: expectedSource,
  );
}

---
title: Read a library and download files
description: Use a native Dart client with scoped API access and resume a verified file transfer.
---

Create a key with only `library.read` and `library.download` (from **Settings → Server (Admin) → Devices & API Keys** or device pairing). Keep it in the platform's secret store. Do not send browser cookies or an Origin header alongside a machine credential. Configure the RPC and web endpoints with the URLs exposed by your deployment.

Cached provider artwork is served on the web endpoint under `GET /api/v1/artwork/*` with the same authentication and content-policy rules.

## Select a build

Use the [generated Dart client](/dart/) against a matching server version. The following example requests one unpatched manifest without printing the credential or library names.

```dart
import 'dart:convert';
import 'package:vnvault_client/vnvault_client.dart';

Future<Map<String, dynamic>?> firstBuild(
  String rpcUrl,
  ClientAuthKeyProvider credentials,
) async {
  final client = Client(rpcUrl)..authKeyProvider = credentials;
  try {
    final page = await client.library.list(offset: 0);
    if (page.isEmpty) return null;
    final raw = await client.build.manifest(page.first.id!, '');
    return jsonDecode(raw) as Map<String, dynamic>;
  } finally {
    client.close();
  }
}
```

A page contains up to 100 entries. Advance the offset by the number returned. For a patch, pass one of the values from `client.build.patches(id)` instead of an empty string.

## Resume a file

1. Read the `build` digest and the `files` array from the manifest. Each entry contains `path`, `size` and `sha256`. The zero-based array position is the ordinal.
2. Request `GET /api/v1/files/{manifest}/{ordinal}` on the web endpoint. Replace `{manifest}` with the build digest. Never put a local path in the URL.
3. To resume at byte 1024, set `Range: bytes=1024-` and `If-Match` to the quoted ETag from the earlier response. Check for 206 and the expected range before appending. A 200 response contains the whole file.
4. Verify the byte count and SHA-256 digest before replacing an installed file. If the precondition fails, fetch the manifest again and discard partial bytes belonging to a different version.

The [HTTP reference](/http/) describes each response. The [client installer](/dart/) handles path checks, staging and rollback for managed installations.

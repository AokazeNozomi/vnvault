---
title: Administration API
description: Review extensions and artwork, manage downloads and control hosted games.
---

Use a browser session with administrator privileges or a dedicated key with the `admin` scope. In the unified VNVault app (including the web build served at the instance origin), these controls live under **Settings → Server (Admin)**. Keep machine credentials separate from browser cookies. The [HTTP reference](/http/) covers setup and key management. The [Dart client](/dart/) exposes one operation for structured administrative changes.

```dart
import 'dart:convert';
import 'package:vnvault_client/vnvault_client.dart';

Future<Map<String, dynamic>> execute(
  Client client,
  String action,
  Map<String, Object?> fields,
) async {
  final result = await client.admin.execute(action, jsonEncode(fields));
  return jsonDecode(result) as Map<String, dynamic>;
}
```

The payload and response are each a JSON object encoded as a string. Send `{}` for an empty payload. Keep the payload out of logs, especially when it contains an account credential, a purchase export or a private library path.

Unknown actions, invalid JSON and incorrect field types return HTTP 400 before a job starts. Read the `jobs` array from `overview` to inspect activity. There is no separate `jobs` action.

## Review an extension

Call `client.extension.repository(url)` with `bundled` or an approved index URL. Decode its `extensions` array. For installed packages, decode the same array from `client.extension.catalog()`. Review the repository, ID, source digest, version, hosts and credential host before making a change.

| Action | Payload |
| --- | --- |
| `installApproved` | Send the repository `url`, extension `id`, the repository row's `sha256` as `expectedDigest`, its `approval` as `expectedApproval` and the installed row's `revision` as `expectedRevision`. For a new installation explicitly send `expectedRevision: null`. |
| `configureApproved` | Send `id`, `action` (`enable`, `disable` or `remove`), `expectedApproval` and `expectedRevision` from the reviewed installation. |
| `credentialApproved` | Send `id`, `credential`, `expectedApproval` and `expectedRevision` from the reviewed installation. Store extensions accept optional `account` (lowercase slug `^[a-z0-9][a-z0-9-]{0,31}$`, defaulting to `default`) and `label` (up to 64 characters). Use an empty credential only after confirming removal; clearing a secondary store account removes its record, cached catalog, runtime `.session` file and isolated Steam session directory. |
| `startStoreOAuth` | Send store `id` (`store-gog` or `store-itch` when `ITCH_OAUTH_CLIENT_ID` is set). Returns `authorizeUrl`, `redirectUri`, `mode` and (for PKCE) single-use `state`. Complete sign-in by submitting the exchanged JSON payload (`{"auth":"gog_oauth_code","code":"..."}` or `{"auth":"itch_oauth_code","code":"...","state":"..."}`) via `credentialApproved`. |

These actions return an empty object. Reload the catalog after success. A change to the installation or its credential invalidates an open confirmation even when the source digest stays the same. Serverpod reports an obsolete review as HTTP 400 with the plain text `stale_extension_review`. Reload and ask the operator to review the new state. Never silently retry a destructive action with new review values.

Use `client.extension.invoke(id, operation, jsonEncode(input))` for [provider operations](/generated/extensions/). Store operations accept optional `account` (defaulting to `default`), which the server strips before invoking the provider script. A store refresh returns a `snapshot` that identifies the exact catalog on which a selection was made.

## Manage a library

| Action | Payload and result |
| --- | --- |
| `overview` | Send an empty object to get recent jobs, storage information, stores and active sessions. |
| `rescan` | Send an empty object to rescan the server's read-only source. Returns `count`. |
| `match` | Send the numeric library `id` and a `vndbId` such as `v17`. Returns matched details. |
| `override` | Send `id` and a non-empty `title` of at most 512 characters. |
| `import` | Send `matches`, an array of up to 2,000 objects with `folder` and `vndbId`. Returns the number of new matches as `count`. Existing matches are retained. |
| `patches` | Send `id` to list the available patch selections. |
| `compose` | Send `id` and a `patch` selection, or an empty string for the base game. Returns a verified `build` digest. |

Use `client.library.details(id)` to read the current `reviewedCover` and its opaque `version`. Use null for the version when there is no reviewed cover.

1. Call `previewCover` with the numeric library `id`, the SteamGridDB `game` ID as a decimal string and a zero-based `index`. Use `count` to navigate the first 100 candidates. Skip an entry returning `available: false`.
2. Display the returned base64 `bytes` for review. Send `saveCover` with the same selection, its `digest`, the previous `version` and integer `sexual` and `violence` ratings from 0 to 2. Standard servers accept only zero for the sexual rating. The server fetches the rendition again and compares the digest.
3. To clear the selection send `removeCover` with `id` and `version`. The mutation returns `saved`, which is true for selection and false for removal. Reload after either change.

## Manage downloads and sessions

| Action | Payload and result |
| --- | --- |
| `queueDownloads` | Send the store `id`, `productIds`, the reviewed `snapshot` and optional `account` (default `default`). Returns the queued `count`. |
| `download` | Send store `id`, a single `productId`, `snapshot` and optional `account` (default `default`). Waits for the staged transfer. |
| `cancelDownload`, `retryDownload` | Send a queue job `id`. Retry returns the new job ID. |
| `inbox` | Send a one-based `page` for staged transfers. Check `configured` before displaying controls. |
| `verifyStaged`, `removeStaged` | Send the staged item's `id`, `sha256` and `stamp` from the current inbox listing. Check `ok` and reload the page. |
| `detach`, `stop` | Send the host `id` and `generation` from the session in `overview`. Confirm the choice again if control has changed. Stopping may lose unsaved progress. |

Recheck the current item on ambiguous failures. A lost network response can follow a successful operation.

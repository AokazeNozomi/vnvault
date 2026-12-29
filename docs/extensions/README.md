# Server extensions

Each extension is a UTF-8 JavaScript function expression. The server executes it once in a disposable Linux [QuickJS](https://bellard.org/quickjs/) process. No Node, browser, filesystem or shell bindings are available. Use synchronous calls and return a JSON object. A thrown exception aborts the operation and discards the batch.

## Install and update

1. Build the Linux worker with `sh extensions/runtime/build.sh /tmp/vnvault-worker`. Install that executable read-only and set `EXTENSION_WORKER` to its absolute path. The worker uses Linux seccomp on x86-64 or arm64.
2. Set `EXTENSION_BUNDLED` to the read-only directory containing the [bundled repository](../../extensions/index.json). Set `EXTENSION_ROOT` to a server-private, persistent writable directory. Use a separate directory and key for every instance.
3. For credentials, configure `EXTENSION_SECRET_KEY` with a base64-encoded random 32-byte value supplied by the deployment secret manager. Keep the key separate from the state directory. Losing or rotating it requires re-entering credentials. Never put a credential in a repository URL or extension source.
4. To permit additional repositories, add them from **Settings → Extensions & Metadata → Repositories → Add repository** (which previews `index.json` and prompts for explicit HTTPS host approval), or list their exact HTTPS URLs ending in `/index.json` in `EXTENSION_REPOSITORIES` and approved provider or purchase download hostnames in `EXTENSION_HOSTS` (both comma-separated). UI-added repositories persist in `<EXTENSION_ROOT>/repositories.json`; environment-configured repositories are read-only in Settings. Approve a repository only after reviewing its code and hosting account. An index hash detects mismatched files. It cannot establish publisher trust.
5. In the admin interface, select the repository, inspect the provider and install it. Reinstall from the same repository to update and keep the prior enabled state. To change the repository or credential host, remove the old installation first. Removing a provider deletes its credential. Disabling it preserves the credential.

The console submits the reviewed source digest and a separate server-computed manifest digest. It also includes a revision of the installed package and its credential. A reinstall, credential change or state change invalidates an old confirmation even if the package version is identical. Reload the catalog and review the new state before confirming. Existing installations remain active on a failed update. Refresh store catalogs after upgrading to the manifest-bound snapshot format.

Custom clients use `admin.execute` with `installApproved`, `configureApproved` or `credentialApproved`. Include `expectedApproval` and `expectedRevision` in all three. Installation also requires `expectedDigest`. Set `expectedRevision` explicitly to null for a first installation. The previous extension endpoints reject unreviewed changes.

An installation with `CONTENT_POLICY=standard_only` (the default) omits adult providers and rejects flagged content. Only `unrestricted` opts out. Store APIs may omit content ratings. Review purchases before exposing them in a shared library.

## Repository format

Validate the index against [index.schema.json](index.schema.json). Store each script at `sources/<id>.js` relative to the index. Every ID must be unique and begin with its kind followed by a hyphen. If supplied, `authHost` must belong to `hosts`. Publish LF line endings without a BOM. For this repository, add the provider to [build_index.ps1](../../extensions/tool/build_index.ps1) and run `pwsh -File extensions/tool/build_index.ps1` after changing a script.

### Metadata example

```js
(api, operation, input) => {
  if (operation !== 'search') throw Error('Unsupported operation');
  const url = 'https://catalog.example.org/search?q=' + encodeURIComponent(input.query);
  const result = JSON.parse(api.http(url));
  api.emitBatch(result.games.map(g => ({
    id: String(g.id), title: g.title, isAdult: g.adult !== false
  })));
  return {more: false};
}
```

- `api.http(url)` returns text from a GET. Pass a JSON value as the second argument for POST. Requests must use HTTPS on port 443 and exactly match a manifest host. The server checks resolved addresses, connects to the checked address and rejects redirects from scripts. It sets the credential header only for the provider's designated host. Choose the least privileged read-only credential. An approved script can exercise that account's permissions through that host.
- `api.html(text, selector)` returns up to 4,000 objects containing `text` and `href` (throwing instead of silently truncating beyond that limit or the 256 KiB input/output caps). Simple element, class and ID selectors are supported.
- `api.secrets()` indicates whether the administrator configured a credential. The bridge never returns the credential.
- `api.emitBatch(rows)` stages JSON objects. On success the host appends all batches to `items`. Use one-based `input.page` and return `more` for pagination.

Use `search` with `query`, `details` with `id`, or `sync` for an owned catalog. The host sets `input.standardOnly`. The worker budget is 35 seconds of elapsed time, at most three CPU seconds, 64 MiB of JavaScript heap and 128 MiB of virtual memory. Keep below 128 protocol messages, 16 HTTP requests, 3 MiB per ordinary HTTP response, 8 MiB per bridge message and 5,000 staged rows. The server allows four concurrent workers and serializes operations for each provider by rejecting overlap.

## Accounts and downloads

| Provider | Credential | Supported operations |
| --- | --- | --- |
| [VNDB Kana](https://api.vndb.org/kana) | Optional [API token](https://vndb.org/u/tokens) | Search and details, plus `tags` and `traits` from the [daily gzip dumps](https://dl.vndb.org/dump/) |
| [Bangumi](https://github.com/bangumi/server/blob/master/openapi/v0.yaml) | None | Search and details |
| [ErogameScape](https://erogamescape.org/~ap2/ero/toukei_kaiseki/sql_for_erogamer_tablelist.php) | Authorized metadata export | Offline search and exact ID lookup on unrestricted instances |
| DLsite metadata | None | Experimental RJ or VJ product lookup with `CONTENT_POLICY=unrestricted`. Version 1.1.0 returns `available: true` for a matching product and `{"id":"VJ002737","available":false,"reason":"unavailable"}` for an absent ID. Six-digit IDs retain their original digits. A missing record does not establish whether the game was withdrawn or is unavailable in your region. |
| [SteamGridDB](https://www.steamgriddb.com/api/v2) | [API key](https://www.steamgriddb.com/profile/preferences/api) | Search and artwork lookup |
| [Steam](https://partner.steamgames.com/doc/webapi/IPlayerService) | [SteamID64](https://store.steampowered.com/account/) + [Web API key](https://steamcommunity.com/dev/apikey) (optional Steam login username and depot OS) | Owned game catalog and optional DepotDownloader staging (`DEPOT_DOWNLOADER_BIN` + `DEPOT_DOWNLOADER_DATA_DIR`). The Web API key goes only to `api.steampowered.com` in the [Web API header](https://partner.steamgames.com/doc/webapi_overview/auth). |
| [itch.io](https://itch.io/docs/api/serverside) | [API key](https://itch.io/user/settings/api-keys) (`profile:owned`, `game:view:uploads`), optional OAuth2 PKCE (`ITCH_OAUTH_CLIENT_ID`), or purchase export | Owned keys catalog and live or pinned upload downloads. |
| [GOG](https://support.gog.com/hc/en-us/articles/360003934757-How-to-download-the-backup-installers-or-bonus-content-for-my-GOG-games) | Official OAuth2 refresh token (`startStoreOAuth`, optional `GOG_OAUTH_CLIENT_ID` / `GOG_OAUTH_CLIENT_SECRET`), or purchase export | Owned library query, automatic token refresh, and live or operator-supplied HTTPS downloads. |
| [JAST USA](https://jastusa.com) (`app.jaststore.com`) | Email sign-in link with pairing number (`send-link` / `magic-link/poll`), email and password with optional authenticator/email two-factor sign-in (persists an encrypted `refresh_token` when returned), or purchase export | Owned library sync (`user-games`), automatic JWT refresh (`authentication-refresh`), and live downloads (`generate-link`). |
| [DLsite](https://www.dlsite.com) | Login ID and password via bundled Python `dlsite-async` worker (`DLSITE_WORKER_BIN` / `DLSITE_WORKER_SCRIPT`), or purchase export | Play purchase sync and original archive staging (single or multi-part ZIP). Fails closed with `dlsite_challenge_required` on browser challenges. |

MangaGamer and Denpasoft are not bundled store extensions because their sign-in flows require interactive CAPTCHA or browser challenges. Add games from those stores as manual library or Storage inbox imports.

Reinstall older bundled stores to use these features. `store-jast` `2.0.0` changed its `authHost` from `app.jastusa.com` to `app.jaststore.com`, so remove older `store-jast` installations before installing `2.0.0`. For live HTTPS downloads from store extensions (such as JAST USA, GOG, or itch.io), add the exact download CDN hostname(s) to `EXTENSION_HOSTS`—the server rejects redirects or signed URLs pointing to unlisted hosts. Live-session stores advertise `canMirror` when configured (Steam when `DEPOT_DOWNLOADER_BIN` is configured and a Steam login username is saved; DLsite when `DLSITE_WORKER_BIN` and `DLSITE_WORKER_SCRIPT` are configured). Runtime tokens and cookies live in encrypted `<id>[.acct-<accountId>].session` files separate from static `.secret` credentials so silent refreshes never bump `revision` or invalidate open reviews. Do not supply Steam passwords or browser cookies.

### Steam depot downloads

The server image bundles a pinned, SHA-256-verified `SteamRE/DepotDownloader` Linux x64 binary at `/usr/local/bin/DepotDownloader` with persistent session storage at `/data/steam` (`DEPOT_DOWNLOADER_BIN` and `DEPOT_DOWNLOADER_DATA_DIR`). Set `DEPOT_DOWNLOADER_BIN=` in `.env.server` to keep Steam catalog-only.

- **Credential format:** Legacy `SteamID64:WebApiKey` keeps catalog sync working without depot downloads. In **Stores** or **Extensions**, the Steam dialog saves a JSON object when you supply a Steam login username, non-default OS, or private App IDs:
  ```json
  {"steamId":"76561198012345678","apiKey":"replace-in-the-console","username":"steamaccount","os":"windows","privateAppIds":["123456"]}
  ```
  Raw Steam passwords are rejected. The `apiKey` is sent only to `api.steampowered.com` (never to `store.steampowered.com` or `DepotDownloader`). Reinstall `store-steam` to `1.4.0` to include hidden/unvetted apps (`skip_unvetted_apps=0`) and optional `privateAppIds` (up to 100 unique numeric App IDs merged into sync in batches of 10 per page to stay within the worker request limit). When editing an existing valid Steam account in the console, leave both `SteamID64` and `Web API key` blank to keep the saved credentials while updating username, OS, or `privateAppIds`.
- **Content policy:** Under `CONTENT_POLICY=standard_only`, `store-steam` flags Steam content descriptors `1` (nudity/sexual content), `3` (adult-only sexual content), and `4` (gratuitous sexual content) as adult on sync and re-checks both ownership (`GetOwnedGames` `input_json`) and full Storefront `appdetails` at download time, failing closed if the app is unverified or restricted. Apps listed in `privateAppIds` skip the `GetOwnedGames` ownership gate because Valve omits Private games from Web API responses; `DepotDownloader` verifies the Steam3 license directly during download.
- **One-time QR sign-in:** Seed a `-remember-password` refresh token inside the server container using the Steam Mobile App (no password stored in VNVault). Use `/data/steam` for the default account and `/data/steam/accounts/<accountId>` for each additional Steam account:
  ```sh
  docker exec -it <container> sh -c 'mkdir -p /data/steam && HOME=/data/steam XDG_DATA_HOME=/data/steam XDG_CONFIG_HOME=/data/steam DOTNET_BUNDLE_EXTRACT_BASE_DIR=/scratch /usr/local/bin/DepotDownloader -app <ownedAppId> -qr -remember-password -manifest-only -dir /scratch/steam-auth'
  ```
  Automated runs close `stdin` immediately so an expired or missing session fails fast with `steam_session_required` instead of waiting for a prompt.
- **Read-only containers:** Keep `/scratch` writable and exec-enabled for .NET single-file bundle extraction (`DOTNET_BUNDLE_EXTRACT_BASE_DIR=/scratch`) and `/data/steam` persistent. Mount a small writable `/tmp` tmpfs (`tmpfs: [/tmp:noexec,nosuid,nodev,size=64m]`, already configured in [compose.yaml](../../deploy/compose.yaml)) for CoreCLR's `IsolatedStorage` lock directory.
- **Packaging and DRM:** Downloaded depots exclude dotfiles (including `.DepotDownloader`) and build-excluded save/log folders, fail closed on symlinks, and are staged as stored ZIP archives ready for **Promote to library** (up to 32 GiB). DRM-free Steam visual novels run directly after promotion; titles protected by SteamStub DRM still require the Steam client.

### Reviewed covers

Install and configure the SteamGridDB metadata extension. In the console, open a library entry, choose a cover and search by game name. Select a provider result and inspect the available thumbnails. The server accepts SteamGridDB thumbnails up to 512 KiB from its approved CDN hosts. An unavailable or excluded candidate can be skipped. The provider credential stays on the server.

Review the image and assign both the sexual-content and violence levels from 0 to 2. Standard instances require a sexual-content level of zero. A changed rendition or a competing edit requires another review. A successful selection caches the exact reviewed thumbnail for that library entry. A VNDB match is optional, and another edition keeps its own selection.

Use **Refresh cover** to review a new rendition or **Remove cover** to return to provider artwork. Refresh the launcher library or open the entry while online to update a cached selection. Offline clients keep their last synchronized copy and apply the current image filters on every display.

### ErogameScape records

On an unrestricted instance, configure `metadata-erogamescape` with a JSON array of records you have permission to use. Import the relevant [game table fields](https://erogamescape.org/~ap2/ero/toukei_kaiseki/sql_for_erogamer_tablelist.php) using the names below. Only `id` and `gamename` are required. Use a numeric brand ID or a joined brand name. An unknown release date of `2050-01-01` maps to an empty date.

```json
[
  {"id": 42, "gamename": "Example", "furigana": "カナ", "brandname": "Studio", "median": 85, "count2": 30, "sellday": "2024-01-01"}
]
```

The import is limited to 256 KiB and 5,000 records. Extra fields, duplicate IDs and invalid values reject the replacement. Search by name, reading or numeric ID, then use `details` for an exact ID. These records are encrypted with the provider credential key. The script has no network hosts and cannot fetch live ratings. Clearing its credential removes the records.

### Purchase exports

Import only purchases you are authorized to download. A purchase export replaces the provider's current credential. Place a JSON array in the credential field. Each entry needs a unique product ID, title, rating flag, a direct HTTPS URL on an approved host and a trustworthy artifact SHA-256 digest. Replace expired URLs by updating the credential. This is an operator-supplied format. It does not sign into the store or claim that the store publishes this format.

```json
[
  {
    "id": "example-1",
    "title": "Example",
    "isAdult": false,
    "url": "https://downloads.example.org/example.zip",
    "sha256": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
  }
]
```

Only the redacted catalog reaches the purchase-export script. The host resolves the selected ID back to the encrypted purchase record. For other store extensions, a `download` operation returns `{type:"https", id, url, sha256}`. The server validates snapshot membership, requested ID, host and digest format and stages the verified file under a generated directory. No extension chooses an installation path or launches an executable.

### Link approved files to an account

For itch.io and GOG, a plain token loads the owned catalog. To enable transfers while keeping account sync, replace that credential with a JSON object containing `token` and a `purchases` array using numeric product IDs as strings. Use the same HTTPS export entries as above or use an itch.io upload ID in place of a URL.

```json
{
  "token": "replace-in-the-console",
  "purchases": [
    {
      "id": "123",
      "title": "Example",
      "isAdult": false,
      "uploadId": "456",
      "sha256": "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
    }
  ]
}
```

1. Sync the account and select an owned game. For itch.io use the `uploads` operation with its game ID to list eligible files. Pin one file per product with its upload ID and an independently trusted digest. The download server must be on the operator's exact `EXTENSION_HOSTS` allowlist.
2. Save the combined credential and sync again. The server reports `canMirror` for approved files and `canDownload` on matching account entries. A file entry cannot add an unowned game to an account. Removing the credential invalidates its cached catalog.
3. Each linked transfer rechecks the game in the store. For GOG, if the game moved to a different page, refresh the catalog and review it again. For itch.io the provider verifies the current [game key](https://github.com/itchio/itch/issues/3406) and [upload list](https://github.com/itchio/go-itchio/blob/master/endpoints_uploads.go). The server requests the [signed location](https://github.com/itchio/go-itchio/blob/master/downloads.go) once, validates its host and retrieves the file without forwarding the API token. A second redirect is rejected.

Transfers allow up to 32 GiB per artifact. An interrupted body with a known length can resume twice within the same operation. The server checks HTTP 206 and the exact range, then verifies the entire file against the expected SHA-256. Cancellation, a digest mismatch or a failed retry removes the partial transfer. After a restart or expired URL, start a new transfer.

### Multiple store accounts

Every installed store extension supports up to 16 independent accounts (identified by a lowercase slug `^[a-z0-9][a-z0-9-]{0,31}$`).

- The initial `default` account keeps its legacy `<id>.secret` and `<id>.purchases` filenames and `/data/steam` session directory for zero-migration compatibility.
- Additional accounts use `<id>.acct-<accountId>.secret`, `<id>.acct-<accountId>.purchases`, account-bound authenticated encryption data, and (for Steam) isolated `/data/steam/accounts/<accountId>` directories.
- Rotatable runtime tokens and sessions (GOG OAuth access/refresh tokens, JAST JWTs and refresh tokens, DLsite Play/storefront sessions) are persisted separately in encrypted `<id>[.acct-<accountId>].session` files excluded from `revision` hashes, and deleted whenever the account credential is replaced, cleared, or removed. When JAST, GOG, or itch.io rotates a refresh token, the server updates the encrypted `.secret` envelope while preserving `.session`.
- Non-secret labels are stored in `<id>.accounts.json`. Adding, editing, disconnecting, or removing any account advances the extension's `revision` so stale review confirmations are rejected.
- Clearing a secondary account removes its account entry, encrypted credential, cached catalog, and isolated Steam session directory. Removing a store extension deletes all account files and secondary Steam session directories.
- Periodic sync (`STORE_SYNC_MINUTES`) refreshes every enabled, configured account independently so one failing or invalid account never blocks another.

### Store synchronization

Both single and batch download requests include the `snapshot` identifier of the reviewed encrypted catalog (and optional `account`, defaulting to `default`). If the server refreshes the catalog or the operator replaces its credentials during a batch, the next request stops before staging a file. Reopen the store and review the remaining items against the new catalog.

`BUILD_DIGEST_CACHE` opts in to persisting SHA-256 file stamps for unpacked library files (defaulting to `/data/build-digests.json` in the container image) so multi-GB games do not stall on cold restarts or after promotion.

`STORE_SYNC_MINUTES` opts in to refreshing all enabled stores and accounts with credentials at startup and periodically. Values from 15 to 10080 are accepted. Polling is disabled by default. The `refresh` operation reads all pages, validates product IDs and titles and commits an encrypted snapshot on success. A failed refresh preserves the preceding snapshot. The `cached` operation reads the last successful snapshot in 100-item pages with `syncedAt` in UTC. Changing the credential drops the snapshot. A package or policy change requires a new refresh. The server accepts up to 100 source pages, 10,000 items and 8 MiB per snapshot. The [itch.io owned keys API](https://itch.io/docs/api/serverside) can repeat a game across pages and requires one final empty page. Duplicate keys are combined by game ID.

### Mirror selected purchases

Set `STORE_INBOX` to an absolute, private, writable server directory. In **Stores**, import a purchase export or link reviewed files and choose **Sync**, then **Mirror purchases**.

1. Select individual products or use **Select this page**. Your selections carry across pages in the same catalog. If the catalog changes while paging, close the dialog and refresh.
2. Choose **Review selection**, check the store and titles, then confirm with **Download selected**. No file transfer starts before confirmation.
3. Keep the console open. The server stages and verifies one file at a time. **Stop after this file** skips the remaining purchases and lets the current request finish.
4. If a download is unconfirmed, check **Jobs** and the inbox first. A timed-out request can still finish on the server. **Review remaining files** excludes confirmed downloads. Use **Change selection** to remove any others you already have before confirming again.

The foreground selection lasts only for the open dialog. Closing the browser stops new foreground requests. For up to 100 selected files, **Queue on server** runs one transfer at a time and survives browser reloads. Use **Jobs** to cancel or retry queued transfers. Retry requires the same reviewed snapshot. The queue lives in the server process. After a restart, **Storage** lists verified files in the private inbox and supports confirmed removal. Review staged files before installing them.

## Test locally on Linux

From the repository root after resolving the Dart workspace, run the following commands.

```sh
sh extensions/runtime/build.sh /tmp/vnvault-worker
export EXTENSION_WORKER=/tmp/vnvault-worker EXTENSION_BUNDLED="$PWD/extensions"
cd apps/vnvault_server
dart test test/extensions_test.dart test/extension_transfer_test.dart
```

The native tests use a fake transport and synthetic purchases. They skip when the worker is unavailable. Index integrity checks also require the bundled directory.

For optional public checks, keep the worker settings above and run these commands in `apps/vnvault_server`. The first checks VNDB metadata and dictionaries. The second checks Bangumi search and details and DLsite exact product lookups. Both use public records without credentials. A product can become unavailable, so review the reported match counts as well as the test result.

```sh
VNVAULT_TEST_VNDB=1 dart test test/extensions_test.dart -r expanded
VNVAULT_TEST_PUBLIC_METADATA=1 dart test test/public_metadata_live_test.dart -r expanded
```

# VNVault server

The server indexes a read-only library, stores its catalog and saves in PostgreSQL, and coordinates installs, extensions and hosted play. Use [the reverse proxy configuration](../../deploy/README.md) for a single browser origin. Keep the internal ports private. Restrict access during initial account setup.

## Run the isolated check

With Docker running, execute `dart tool/check_server.dart` from the repository root. It uses a temporary Docker network and an in-memory PostgreSQL data volume, with no published ports. The Dart container runs as UID 1000 and GID 10000. It resolves the two packages independently of Flutter, builds the native Linux bundle, applies migrations, runs scanner tests and checks the HTTP responses and [generated client](../../packages/vnvault_client/lib/vnvault_client.dart) against the server. A second boot verifies that the preferred executable can change without duplicating the row or changing its ID. Temporary credentials are generated per run.

## Check the reviewed patch CLI

The [opt-in Wine check](../../tool/test-reviewed-patch.ps1) runs the actual [operator utility](bin/prepare_patch.dart) with a [small Win32 test program](../../tool/fixtures/reviewed_patch.c). Run it from the repository root after resolving the workspace packages. Use PowerShell 7.4 or later with `tar`, `x86_64-w64-mingw32-gcc` and Docker for Linux containers. Both `dart:3.14.0-sdk` and a trusted Linux x64 Wine image must already be local. The Wine image needs Bash, `tar`, `diff`, coreutils, `/usr/bin/wine`, `/usr/bin/wineserver`, `xvfb-run`, `xauth` and `xwininfo`.

```powershell
# Substitute the name of your local Wine image.
pwsh -File tool/test-reviewed-patch.ps1 -WineImage 'local-wine:latest'
```

The two disposable containers run without networking or host mounts. The test checks that a missing `--reviewed` flag or a wrong digest stops execution. It observes the dialog on a private Xvfb display and tests cancellation and approval. The x64 fixture answers only its own dialog. A child process waits for the parent to exit before writing two text files. The check compares the original tree, the full exported overlay and the exact executable-pinned recipe, then checks that the temporary prefix was removed. Synthetic save, startup and caller data must stay out of the fixture.

This checks the CLI workflow. Game-specific compatibility still needs a separately authorized [operator review](lib/src/builds/README.md).

## Configuration

| Setting | Meaning |
| --- | --- |
| `LIBRARY_ROOT` | Dedicated trusted directory mounted read-only. Use a separate database and root for each instance. |
| `DB_HOST`, `DB_PASSWORD` | PostgreSQL host and password. The development database and user are both named `vnvault`, on port 5432. |
| `API_KEY`, `API_KEY_SCOPES` | Optional machine credential with comma-separated scopes. Defaults to `library.read`. Prefer named, revocable user keys for devices. |
| `AUTH_MODE`, `PUBLIC_BASE_URL` | Use `local`, `oidc` or `external`. Supply the exact public origin for browser access. |
| `OIDC_PROVIDER_NAME` | Optional display label for the SSO sign-in button (max 64 characters; defaults to `SSO`). |
| `OIDC_SCOPES` | Optional space-separated OIDC scopes (`openid` is always included; defaults to `openid profile groups`). |
| `OIDC_ALLOW_LOCAL_FALLBACK` | Set to `true` to keep local username and password sign-in available alongside OIDC. |
| `ARTWORK_CACHE_DIR` | Optional absolute directory for the bounded artwork cache served under `/api/v1/artwork/*`. When unset, defaults to an `artwork` sibling directory beside `BUILD_DIGEST_CACHE`, or in-memory caching. |
| `ADMIN_ROOT` | Absolute directory containing the unified `apps/vnvault` Flutter Web build. |
| `VNV_HOSTS`, `HOST_AGENT_KEY` | Optional [dedicated display registration](../vnvault_host/README.md). |

For a development environment with these variables set, run `dart run bin/main.dart --apply-migrations` from this directory. Use the migration flag for initial setup and pending schema changes. Treat database access and the API as private to the development network. The smoke test uses unencrypted loopback HTTP and isolated database traffic.

## API

The generated `play.control(host, id, action)` RPC accepts `start` for an idle host, `resume` for a suspended session and `takeover` for a running or connecting session after player confirmation. Append `:webrtc` to select that transport. The broker checks the current state before issuing the command. A failed resume needs a fresh host list. Do not retry as takeover automatically. Keep the returned lease in memory, pass `detach:<lease>` to suspend and release control, or use `stop` to end the session.

- **GET** `/healthz` on port 8082 returns plain text `ok` when the web process is listening. It does not signal scan completion.
- **POST** `/library/list` on the internal RPC port 8080 returns up to 100 entries ordered by folder. The proxy publishes it as `/api/rpc/library/list`. Use `client.library.list(offset: 0)` with a `ClientAuthKeyProvider`. Browser sessions use same-origin cookies. Keep token requests separate from browser cookies and Origin headers.
- Authentication, file downloads (`/api/v1/files/*`), and cached artwork (`/api/v1/artwork/*`) use port 8082. File requests identify a build digest and ordinal. See the [documentation site](../../docs/site/) for HTTP and generated RPC references.

## Import rules and limits

A candidate is a subdirectory containing a Windows executable. Prefer a filename matching the folder, then use deterministic filename order. Keep nested episodes separate. Skip links, hidden folders, patch and save folders, redistributables and common installer or updater names. The scanner reads filenames only. It never launches an executable. Check candidates before using them for gameplay.

Rescans preserve existing IDs, matches and custom titles. Missing folders stay in the catalog so a transient mount failure cannot erase records. Rescans walk the directory tree. Content hashing happens on build requests.

To import existing matches, run [export_playnite.ps1](../../tool/export_playnite.ps1) in Playnite's PowerShell console with `-LibraryRoot` pointing at the local equivalent of the server library and `-OutputFile` pointing to a new private JSON file. The export uses VNDB links and relative install directories, skips ambiguous folders and never opens a live database. Review the file and import it in the console of the matching instance. An import fills empty matches only. Use the VNDB extension to fetch title details. Avoid sharing exports between instances.

## Development

Run `dart test` in this package. Use Serverpod CLI 4.2.0 from this directory to run `serverpod generate` after editing models or endpoints and `serverpod create-migration` for schema changes. Commit generated server and client sources together. Serverpod's dynamic generated protocol code is excluded from the workspace's strict analyzer rules and compiled as part of the isolated check.

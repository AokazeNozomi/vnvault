# Library service prototype

This is the first headless Serverpod service for VNVault. It reads one administrator-configured library root at startup, upserts candidate games in PostgreSQL and exposes one machine-authenticated RPC. Keep it on an isolated development network. Serverpod listeners can bind to all interfaces. Do not publish the ports.

## Run the isolated check

With Docker running, execute `dart tool/check_server.dart` from the repository root. It uses a temporary Docker network and an in-memory PostgreSQL data volume, with no published ports. The Dart container runs as UID 1000 and GID 10000. It resolves the two packages independently of Flutter, builds the native Linux bundle, applies migrations, runs scanner tests and checks the HTTP responses and [generated client](../../packages/vnvault_client/lib/vnvault_client.dart) against the server. A second boot verifies that the preferred executable can change without duplicating the row or changing its ID. Temporary credentials are generated per run.

## Configuration

| Setting | Meaning |
| --- | --- |
| `LIBRARY_ROOT` | Dedicated trusted directory mounted read-only. Use a separate database and root for each instance. |
| `DB_HOST`, `DB_PASSWORD` | PostgreSQL host and password. The development database and user are both named `vnvault`, on port 5432. |
| `API_KEY` | Random base64url credential of 32–128 characters giving the single machine reader scope `library.read`. |
| `AUTH_MODE` | Only the headless part of `local` is implemented. Other values prevent startup. |

For a development environment with these variables set, run `dart run bin/main.dart --apply-migrations` from this directory. Use the migration flag for initial setup and pending schema changes. Treat database access and the API as private to the development network. The smoke test uses unencrypted loopback HTTP and isolated database traffic.

## API

- **GET** `/healthz` on port 8082 returns plain text `ok` when the web process is listening. It does not signal scan completion.
- **POST** `/library/list` on port 8080 accepts a JSON body such as `{"offset":0}` and a Bearer credential. The RPC returns up to 100 entries sorted by relative folder path. Browser origins, cookies and non-JSON requests are rejected. On the generated Dart client use `client.library.list(offset: 0)` with a `ClientAuthKeyProvider`.

## Import rules and limits

A candidate is a subdirectory containing a Windows executable. Prefer a filename matching the folder, then use deterministic filename order. Keep nested episodes separate. Skip links, hidden folders, patch and save folders, redistributables and common installer or updater names. The scanner reads filenames only. It never launches an executable. Check candidates before using them for gameplay.

The import transaction updates executable choices while retaining existing IDs and titles. Missing folders stay in the catalog to prevent a transient mount failure from deleting records. Manual matching, true incremental reconciliation, metadata providers, downloads, account login, OIDC, trusted proxy authentication, rate limits and production security qualification remain open.

## Development

Run `dart test` in this package. Use Serverpod CLI 4.2.0 from this directory to run `serverpod generate` after editing models or endpoints and `serverpod create-migration` for schema changes. Commit generated server and client sources together. Serverpod's dynamic generated protocol code is excluded from the workspace's strict analyzer rules and compiled as part of the isolated check.

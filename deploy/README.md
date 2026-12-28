# Deploy one VNVault instance

The [Compose project](compose.yaml) targets Linux x86-64 and a recent Docker Compose plugin. It builds the Dart service, unified VNVault Flutter Web app, QuickJS worker and xdelta3 support into one application image. PostgreSQL runs separately on a private network. Both containers run as UID 1000 and GID 10000 with no published ports. The existing HTTPS reverse proxy is the only public entry point.

## First boot

1. Choose a unique Compose project name. Provision a dedicated Docker bridge for this instance and connect only Caddy to it at a fixed address. Use a different bridge, data directory, credentials, hostname and library for each deployment. A machine on the proxy network can bypass Caddy's setup protection.
2. Create a private PostgreSQL directory owned by `1000:10000` with mode `0700`. Verify the same UID and GID can read the unpacked library. See the [distribution guide](../apps/vnvault_server/lib/src/builds/README.md) for content and patch layout.
3. From this directory copy [.env.example](.env.example) to `.env` with mode `0600`. Set the paths and HTTPS origin. Put only Caddy's bridge IP with a /32 or /128 prefix in `TRUSTED_PROXIES`. Generate two independent passwords with `openssl rand -hex 32` and a separate `EXTENSION_SECRET_KEY` with `openssl rand -base64 32`. Keep all three in private backups. PostgreSQL uses the initialization passwords only for a new database.
4. Import the [Caddy site block](Caddyfile) into the existing Caddy configuration. Set its environment variables in Caddy's process. For the example use `VNV_SITE=vault.example.org` and `VNV_BACKEND=vnvault-api`. The backend alias is the Compose project name followed by `-api`. Set `VNV_SETUP_FROM` to the administrator's direct client address during first setup. If a shared gateway sits in front of Caddy, restrict first setup at that gateway as well.
5. Run `docker compose config --quiet`, then `docker compose up --build -d`. The app applies pending migrations before accepting requests. Check `docker compose ps`, inspect startup errors and confirm `/healthz` returns `ok` through Caddy. Open the HTTPS site to set the initial administrator password. Restore the default loopback-only setup restriction afterward. A health check tests the HTTP listener. Confirm library scanning separately.

## Access and runtime settings

- The proxy strips `/api/rpc` for Serverpod requests and passes auth, file downloads (`/api/v1/files/*`), cached artwork (`/api/v1/artwork/*`), health checks and Flutter assets through to the web listener. It removes incoming identity headers and allows locally served Flutter WebAssembly resources.
- Use the private optional `.env.server` file in this directory for additional application settings. Omit unused variables entirely. For OIDC set `AUTH_MODE=oidc` in `.env`. Configure `OIDC_ISSUER`, `OIDC_CLIENT_ID`, `OIDC_CLIENT_SECRET`, `OIDC_ALLOWED_GROUPS` and `OIDC_ADMIN_GROUPS` in `.env.server`. Optional OIDC settings include `OIDC_PROVIDER_NAME` (button label, defaults to `SSO`), `OIDC_SCOPES` (space-separated scopes, defaults to `openid profile groups`), and `OIDC_ALLOW_LOCAL_FALLBACK=true` to allow local password sign-in alongside SSO. Register the exact origin plus `/auth/oidc/callback`. External identity mode requires an authenticated gateway that verifies login and supplies `Remote-User` and `Remote-Groups` **after** client headers are stripped. The sample Caddy block intentionally supplies no identities.
- Set `ARTWORK_CACHE_DIR` in `.env.server` to customize the bounded server-side artwork cache served via `/api/v1/artwork/*` (defaults to `/data/artwork` in the container image, or an `artwork` sibling directory beside `BUILD_DIGEST_CACHE`).
- Keep `CONTENT_POLICY=standard_only` for standard catalogs. Use `unrestricted` only for a separate private instance. Review the mounted library independently. Provider filtering cannot classify or sanitize files on disk.
- For host integration set `VNV_HOSTS` and `HOST_AGENT_KEY` in `.env.server`. Generate scoped client credentials in the unified web/app Settings (**Server (Admin)** → **Devices & API Keys**). Reserve an optional `API_KEY` and `API_KEY_SCOPES` for automation. Environment files and container inspection are available to Docker administrators.
- The app stores extension configuration and acquired files in the private data volume. Files stay in `/data/inbox` pending operator review. Copy approved content into the source library and rescan. The service mounts the library read-only.
- Keep space available for temporary patch data in the scratch volume. Remove stale scratch data only while the server is stopped. Back up PostgreSQL, the data volume, configuration, original games and patches before upgrades. The service uses one in-memory build index per process. Run one application container per database.

The example excludes streaming host privileges. Configure GPU and input access on the separate game host.

## Test the image before promotion

From the repository root, use a recent Docker Compose plugin with `!override` support. The test uses temporary directories, internal bridges and new volumes on the selected Docker engine. It starts two HTTPS sites without publishing ports. It does not read your deployment's environment files or connect to a running library.

```sh
docker build -t vnvault:check .
dart tool/check_deployment.dart vnvault:check
```

The check resolves each local image to its immutable ID. It verifies the process identity, read-only application filesystem, proxy trust, browser sessions, scoped keys, range downloads, library import, storage, QuickJS store catalog and save history. It rejects credentials from the other site before and after restoring. Each instance gets its own private Caddy certificate authority, database and data volume. The test client trusts only its site's temporary CA.

To rehearse an upgrade and rollback, supply the previous local image as the second argument. Both images must support the same test API for the library, administration, saves and authentication. The harness creates the initial state with the older image. It stops writes, makes a PostgreSQL custom-format dump, copies the data volume, runs the candidate against the original state, and restores the backup into an empty database and fresh volume. It then checks the previous image against the restored state before starting the candidate again. The review-based extension checks run on the candidate. Run the single-image case as well to verify the encrypted store cache across a restore.

```sh
dart tool/check_deployment.dart vnvault:check vnvault:previous
```

For either command, optionally add `--matches=/absolute/path/to/export.json`. The harness reads only VNDB identifiers from a local Playnite export and projects them onto generated folders in the private test site. The test performs no real library scan or provider lookup. Keep exports outside the checkout. The harness removes both projects on normal completion or test failure.

## Restore a deployment

1. Stop writes and stop the application container. Record its immutable image ID and the deployed configuration. Keep each site's database dump, data volume backup and encryption key together in a protected recovery set. Back up the source library independently.
2. Restore to a **new isolated** Compose project with its own database, private proxy network and empty data volume. Keep the original deployment stopped and its storage intact. Restore the database as the original owner using `pg_restore --exit-on-error` and restore the data files with ownership `1000:10000`. Reuse the matching extension encryption key. Keep external polling and host agents disconnected until the restore is verified.
3. Start the image associated with the backup, confirm both web and RPC listeners, sign in and compare titles, manifests, a saved revision, store configuration and storage. Apply the candidate to the isolated copy and repeat. An older binary may require the matching pre-upgrade database and files.
4. If a check fails, stop the candidate, preserve the failed copy for diagnosis and recover with the prior image and matching backup. Reconcile any writes made after the backup before reopening access. Revoke disposable keys and review remaining sessions.

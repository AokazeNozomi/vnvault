# Server authentication

Use an independent database and unique secrets for each deployment. Serve the web app and APIs under one origin. Forward `/api/rpc/*` to Serverpod on port 8080 with that prefix stripped. Keep all other paths on port 8082. Terminate TLS at the reverse proxy. Block direct access to both ports and redact Authorization, cookies, X-Api-Key, auth request bodies and callback query strings from logs.

## Configuration

Set `PUBLIC_BASE_URL` to the exact HTTPS origin without credentials, query, fragment or subpath. Loopback HTTP is allowed for development. Use `AUTH_MODE` to choose one browser identity source per deployment.

| Mode | Setup |
|---|---|
| `local` (default) | Isolate the deployment until you claim the first administrator account in the web app. The first successful insert wins. Usernames accept 1–64 ASCII letters, digits, dots, underscores or hyphens. Passwords accept 12–256 characters. |
| `oidc` | Set `OIDC_ISSUER`, `OIDC_CLIENT_ID`, `OIDC_CLIENT_SECRET`, `OIDC_ALLOWED_GROUPS` and `OIDC_ADMIN_GROUPS`. Register the exact public origin followed by `/auth/oidc/callback` and register `/` on the same origin for post-logout redirects. |
| `external` | Set `TRUSTED_PROXIES` and configure the immediate proxy to remove any incoming `Remote-User` and `Remote-Groups` values and set them from its authenticated identity. Set `EXTERNAL_ALLOWED_GROUPS` and `EXTERNAL_ADMIN_GROUPS`. The proxy controls logout. |

Group lists use comma-separated, case-sensitive names. A nonempty allowlist requires membership in at least one allowed group, including for admins. An empty allowlist admits every authenticated identity. An empty admin list grants no administrator rights.

Database credentials and pending sign-ins are bound to the public origin, login mode, trusted proxies, group policies and, for OIDC, issuer, client ID and client authentication method. Changing these settings invalidates previous grants. Reverting to the previous settings can reactivate unexpired grants, so remove abandoned keys before rolling back. A secret rotation alone preserves the identity of the OIDC client. Keys do not refresh upstream membership. When removing an administrator from a provider group, revoke their keys and end their sessions.

`TRUSTED_PROXIES` accepts a comma-separated list of IPs and CIDRs. Set this in every proxied deployment for per-client limits. Trust only the immediate reverse proxy and its known upstream proxies. Each must append the actual peer to `X-Forwarded-For`. Invalid entries stop startup. In external mode every protected request must come through a trusted peer, including API key traffic.

For local headless operation, omit `PUBLIC_BASE_URL` and supply `API_KEY`. This disables browser sign-in and named credentials. Both `API_KEY` and the optional separate `HOST_AGENT_KEY` accept 32–128 URL-safe characters from a secure generator. Use at least 32 random bytes encoded as unpadded base64url. `API_KEY_SCOPES` defaults to `library.read`. Never reuse a host key for an end user. These environment credentials rotate on restart.

## Browser flow

Send JSON objects with `Content-Type: application/json` on POST. The browser must supply a matching Origin or, when absent, a same-origin Referer. Generated RPC calls use the same session cookie. Build the Flutter web app with `--no-web-resources-cdn` to keep scripts on the same origin.

| Request | Purpose |
|---|---|
| GET `/auth/status` | Returns mode, setupRequired, authenticated, user, admin, scopes and autoLogin. |
| POST `/auth/setup`, POST `/auth/login` | Local username and password. Issues a fresh 12-hour session. |
| POST `/auth/password` | Local currentPassword and password. Revokes all of the local account's sessions and named keys, then starts a fresh session. |
| GET `/auth/oidc/login` | Redirects the browser to the configured provider. |
| POST `/auth/logout` | Send an empty object. Ends the current session. If the response includes redirect, navigate to it for upstream logout. |
| GET `/auth/api-keys` | Lists all named keys for this deployment with owner and active-policy status. Requires a browser administrator. |
| POST `/auth/api-keys` | Supply name and a nonempty array of scopes. Save the returned token immediately. It is shown once. |
| POST `/auth/api-keys/revoke` | Supply the key id. Browser administrators can revoke other users' keys, including keys from inactive policies. |

OIDC uses the authorization code flow, PKCE S256, a single-use five-minute state with a browser binding cookie, and a nonce. Discovery, token, JWKS, authorization and logout URLs must stay on the issuer's HTTPS origin. The issuer must support RS256 and publish RSA signing keys marked `use=sig` with a unique key ID. If provided, `key_ops` must allow verification. Group claims must be arrays in the ID token. The client requests openid, profile and groups. `OIDC_CLIENT_AUTH_METHOD` accepts `client_secret_basic` (default) or `client_secret_post`. Set `OIDC_AUTO_LOGIN=true` for automatic sign-in in the web app.

## Machine clients

Supply exactly one `Authorization: Bearer …` or `X-Api-Key` header without cookies or Origin. Use the minimum scopes needed. The ordinary scopes are `library.read`, `library.download`, `saves.write` and `sessions.control`. The `admin` scope includes all four. `host.agent` must be issued alone and is reserved for the operator's host service. An API key cannot manage API keys. Named credentials belong to their issuing account.

Browser sessions and named tokens are random, stored by digest in PostgreSQL and separated by auth mode and credential type. The service creates `vv_local_admin`, `vv_access` and `vv_signin` at startup with browser login enabled. Include them in encrypted database backups. After restoring an old backup, revoke potentially restored credentials before reconnecting users.

## Verification

Run `dart test test/access_test.dart` from the server package. Run `dart test/access_smoke.dart` only inside an isolated server environment on the default loopback ports with matching environment variables. The local probe claims the first admin and changes its password to a random value. Use a disposable empty database. The external probe expects a trusted loopback peer and the operators admin group. The OIDC probe checks missing and invalid browser binding without contacting a provider. A live provider login, logout and key rotation still require validation against the chosen issuer.

For an end-to-end OIDC test, stop the test server first. In a disposable Linux container with OpenSSL, an empty library directory and a disposable PostgreSQL database, set the usual library and database environment variables. The following command runs a loopback HTTPS issuer and the application in one process, applies migrations and checks the authorization flow. Its temporary certificate is trusted only inside that test process.

```sh
AUTH_MODE=oidc PUBLIC_BASE_URL=http://localhost:8082 \
  OIDC_ISSUER=https://127.0.0.1:8443 \
  OIDC_CLIENT_ID=fixture OIDC_CLIENT_SECRET=fixture \
  OIDC_ADMIN_GROUPS=operators OIDC_ALLOWED_GROUPS=operators \
  dart test/access_oidc_smoke.dart
```

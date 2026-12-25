# VNVault administration

This Flutter Web app uses the server that served it. Deploy the contents of
`build/web` at the root of the public origin alongside `/auth/` and
`/api/rpc/`. Keep the bundled CanvasKit assets with the app.

Run these commands in this directory after resolving the workspace packages.

```sh
dart run slang
dart run build_runner build --build-filter='lib/features/console/console_controller.g.dart'
flutter test --no-pub
flutter build web --no-pub --no-web-resources-cdn
```

Browser authentication requires a server with `PUBLIC_BASE_URL` configured.
The console uses the browser's session cookie. It never saves a password,
store credential or API key to browser storage. New keys are shown once.
The server checks authorization for every operation.

- **Library** scans games and imports existing matches from a JSON array such
  as `[{"folder":"JP/Title","vndbId":"v42"}]`. Use the relative folder shown
  in the library. Manage a title to edit its name, match a VNDB identifier
  directly, search VNDB and review a result, or compose a patched build.
  Use **Choose SteamGridDB cover** to inspect a thumbnail and set both
  content ratings. A reviewed selection can be refreshed or removed.
- **Extensions** lists the repositories configured by the operator. Select
  one to install or update an extension. Review the source before approving.
  Confirm the exact package hash, network hosts and credential destination.
  If the repository, installation or credential changes while a confirmation
  is open, reload and review the current state. See the [administration
  API](../../docs/site/src/content/docs/administration.md) for payloads.
  The server's repository allowlist remains under operator control. Use
  **Look up** to inspect supported metadata providers without modifying any
  title. DLsite accepts product IDs. ErogameScape accepts a metadata export
  on unrestricted servers.
- **Stores** connects store credentials. Select Sync to refresh the server
  catalog or Browse to view cached purchases. Steam has catalog access only.
  Linked itch.io and GOG accounts can mirror purchases with reviewed download
  records. Use **View uploads** on supported itch.io accounts to inspect file
  names and upload IDs. See the [extension guide](../../docs/extensions/README.md)
  for supported credential formats. After an account change, sync again.
  **Mirror purchases** includes eligible items only. Review the selection
  before choosing either **Download selected** for a foreground batch that
  stops on failure, or **Queue on server** to continue after closing the tab.
- **Hosts & sessions** displays configured hosts. Detach a controller to
  leave the game running. Stopping a session may discard unsaved progress.
- **Jobs** displays recent operations in the current server process. Cancel a
  running or waiting download, or explicitly retry a failed or cancelled one.
  Retrying requires the same catalog snapshot. A changed catalog requires
  reviewing the selection again. The server stages one download at a time
  with up to 100 pending purchases. Restarting the server clears the queue
  and job history. Check Storage before resubmitting interrupted work.
- **Storage** lists completed downloads in a dedicated, private `STORE_INBOX`
  outside the library. Verify SHA-256 or confirm deletion of a single staged
  file. A file changed since it was displayed requires a refresh and review.
  The console leaves unrelated files, legacy staging folders, interrupted
  scratch directories and installed builds alone.
- **API keys** issues credentials for devices and integrations and revokes
  them. Select only the necessary permissions.

Widget tests drive the console through mocked HTTP and Serverpod responses.
Keep a separate deployment check for browser cookie policy, the identity
provider callback, backend authorization and actual downloads.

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
  in the library. Manage a title to edit its name, fetch metadata through
  VNDB or compose a build with a patch.
- **Extensions** lists the repositories configured by the operator. Select
  one to install or update an extension. Review the source before approving.
- **Stores** connects store credentials. Select Sync to refresh the server
  catalog or Browse to view cached purchases. Steam, itch.io and GOG have
  catalog access only. For a purchase export, choose **Mirror purchases**
  to select and review multiple files for sequential download into the
  server inbox. See the [extension guide](../../docs/extensions/README.md)
  for supported credential formats.
- **Hosts & sessions** displays configured hosts. Detach a controller to
  leave the game running. Stopping a session may discard unsaved progress.
- **Jobs** displays recent operations in the current server process.
- **API keys** issues credentials for devices and integrations and revokes
  them. Select only the necessary permissions.

Widget tests drive the console through mocked HTTP and Serverpod responses.
Keep a separate deployment check for browser cookie policy, the identity
provider callback, backend authorization and actual downloads.

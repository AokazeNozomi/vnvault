# VNVault launcher

Use Flutter 3.50.4 or compatible and the [native GStreamer requirements](../../packages/gstreamer_flutter/README.md). From this directory, run `flutter pub get` to refresh the desktop plugin registrants after workspace dependency changes. Run `flutter run -d windows` or `flutter run -d linux` on the corresponding platform. On Steam Deck, add the Linux executable as a single non-Steam shortcut. Map the directional pad to arrows, confirm to Enter and back to Escape using Steam Input. Keep the installed bundle together.

## Open a library

The launcher uses Japanese when the device language is Japanese and English otherwise. Profile names, including the default `Player`, identify local data and stay the same across languages. Game titles, descriptions, provider metadata and host names appear as supplied by the server.

Enter the HTTPS server origin, a local profile and an API token with `library.read` and scopes for the actions you use. The server needs a working reverse proxy for `/api/rpc/` and `/api/v1/files/`. For development only, `http://127.0.0.1:8080/` connects directly to RPC and uses port 8082 for file downloads. The last standard server and profile are remembered locally. Tokens last only for this session.

Each online login verifies the account through the server's `library.profile` RPC before opening local data. Settings, games, prefixes, saves and queued downloads are separated by server, local profile and authenticated owner. Replacing a token for the same owner keeps those files. Switching owners starts a separate library even under the same local name. Use distinct names if several players need offline access on one device.

**Open offline** selects the last verified owner for that server and local profile. Anyone with access to the OS account can open a Standard profile offline. Offline play skips cloud sync. Reconnect with the same account before playing again to reconcile changes. Conflicts require an explicit decision in Saves.

**Upgrading an older launcher** requires a server with `library.profile`. Back up older local profiles and the encrypted volume before the first online login. Earlier data carries no verified owner and stays in its original folder. It can be opened offline before the first new login. The launcher never assigns those files to an arbitrary account. Restore synced progress from the server.

To find unsynced progress in your backup after signing in, look for the old folder whose name matches the new `.owner` filename without its extension. The folder contains the old library database and any installed games. Keep the backup offline and verify the player and game before transferring any save files. Leave the new profile selector, databases and sync markers in place.

Use Ctrl+F for search. Combine words to narrow matches and prefix a term with a minus sign to exclude it. Search covers locally available metadata subject to the current spoiler and tag policy. A VNDB match adds provider details. The server can also supply a reviewed cover for an unmatched game. Refresh the library while online to update cached details and reviewed covers. Other artwork uses HTTPS URLs supplied by the provider, so the provider can see requests. Offline mode uses eligible cached covers or generated scenery.

## Playing

See [Linux and Steam Deck setup](../../docs/linux.md) for per-game prefixes, Japanese text and video troubleshooting.

On Windows and Linux, standalone launches listen for native controller buttons. Use the D-pad to move, A to select, B to go back, the shoulders to change sections, X to focus search and Y to switch layouts. Submitting a search moves focus to the first match. Open the device keyboard to type. During playback, Select (View) detaches and the other buttons go to the game when the picture has focus.

When Steam supplies `SteamAppId` or `SteamGameId`, the launcher expects the Steam Input keyboard layout described above. To use a standard controller layout from Steam, set `VNV_GAMEPAD_NAVIGATION=native` and remove duplicate keyboard mappings for those buttons. Set `VNV_GAMEPAD_NAVIGATION=keyboard` for other keyboard remappers. Native navigation uses the standard button layout provided by the gamepads plugin. Check the layout on each controller before using it to confirm changes.

- Install adds a resumable task. Downloads lists pending and paused tasks. Retry after resolving an error. Patches applies a server-provided overlay to a new revision. Roll back selects the previous installed revision.
- If a save restore was interrupted, keep the game closed and [recover the save files](../../docs/saves.md#interrupted-local-restore) before retrying. Downloads remembers this warning when you reopen the profile.
- Play runs the local game on desktop. Linux needs a working UMU and Proton or Wine environment. Adjust the runtime settings before launch. Closing a running local game by locking can lose unsaved progress.
- Save locations lets you add game-relative folders or choose a trusted Ludusavi manifest and enter the exact game name. Review the matched rules before saving. On Windows, registry sync requires explicit approval of named values. See [Save synchronization](../../docs/saves.md) for limitations and conflict recovery.
- In a standard profile, Installed offers a separate button for reading installed Steam games and opening them with Steam. VNVault does not edit the Steam library.
- Stream starts a game on an available host. Close the player, press Select or use Shift+Escape to detach, including while the decoder is starting. The library shows Resume for the first suspended game it can match. Open a title and select Stream to see other sessions or stop a game. Taking over a running or connecting session requires confirmation. If the session changes, refresh the library and try again.
- Choose WebRTC only if the host is configured for that transport. WebSocket playback uses native GStreamer. Use software decoding if the local hardware decoder is unavailable.
- Under **Settings → Remote play**, enable **Request 60 fps instead of 30** to try faster responses on a stable connection. It applies to the next stream or resume on either transport. Higher rates can increase network use and power draw. The host can limit the actual rate. Leave this off for the 30 fps default.

## Experimental iPhone and iPad build

Use a Mac with Xcode, Flutter and CocoaPods. Run `flutter pub get --no-example`, `bash ios/prepare_gstreamer.sh`, then `flutter build ios --simulator --debug --no-codesign --no-pub`. The script checks the [GStreamer 1.28.10 XCFramework](https://gstreamer.freedesktop.org/data/pkg/ios/1.28.10/) against its pinned SHA-256 before extracting the static library. CocoaPods links the selected SDK slice for the simulator or device. Signing and device tests are separate steps. Test iOS 17+ playback on physical hardware before relying on the decoder.

The touch layout supports browsing and remote play. To open the second connection, tap the upper-left corner six times in quick succession. Set up the HTTPS address once and enter a fresh token on each connection. The server address is saved under [device-only Keychain protection](https://developer.apple.com/documentation/security/ksecattraccessiblewhenpasscodesetthisdeviceonly) with user presence required to read it. The device must have a passcode. Clearing the passcode can remove access to that entry. Tokens and the second connection's databases stay in memory. The same gesture or backgrounding closes the connection.

The app covers the window during [scene transitions](https://developer.apple.com/documentation/uikit/preparing-your-ui-to-run-in-the-background). Returning from the background waits for a new [rendered frame](https://api.flutter.dev/flutter/scheduler/SchedulerBinding/addTimingsCallback.html) of the ordinary view before removing that cover. If the circular arrow appears, tap it to retry. A temporary system prompt can dismiss without closing the active connection. Verify these transitions, repeated interruptions, biometric cancellation and the app switcher on physical devices.

## Developer checks

Run `dart run build_runner build` for Riverpod, Drift and settings mappers. Run `dart run slang` for translation changes, then `dart analyze --fatal-infos` and `flutter test`. Verify native playback, controller input, save consistency, process tree termination, sleep and storage unmount on each target device separately.

To identify a CI build on a device, open **Settings** and compare the 12 characters beside VNVault with the beginning of the workflow commit. Hover or long-press for the full revision. To label a clean local build, add `--dart-define=VNV_REVISION="$(git rev-parse HEAD)"` to the Flutter build command. Unlabeled builds omit the revision. Check the archive digest separately before installation.

The [library tests](test/launcher_test.dart) render a synthetic catalog at 390 × 800 and 1280 × 800 with the bundled Material Icons font. Flutter uses its test font for text. Compare failures in `test/failures/` with the reference images for the same operating system in `test/goldens/`. Windows and Linux expose local games. The macOS runner shows only the two streaming tabs. Font rasterization differs between macOS 26 (`macos/`) and macOS 27 (`macos27/`), so each version has its own exact comparisons.

For an intentional layout change, use the Flutter version pinned in [desktop CI](../../.github/workflows/desktop.yml). From `apps/vnvault`, run `flutter test --no-pub --update-goldens test/launcher_test.dart` on each affected system, inspect both images, then rerun without `--update-goldens`. The desktop and iOS workflows retain mismatched library renders for three days.

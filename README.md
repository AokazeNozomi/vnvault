# VNVault

Self-hosted Visual Novel library server and cross-platform gamepad-first launcher for Steam Deck and desktop.

## Getting started

For a packaged Windows build, extract the whole ZIP and run `bin/vnvault.exe`. Keep the runtime, plugin and license directories alongside the executable. Linux packages use the system GStreamer installation.

Use the [deployment guide](deploy/README.md) for the server and browser console. For local development, run `flutter pub get` at the repository root, open [the launcher](apps/vnvault/) and run `flutter run -d windows` or `flutter run -d linux`. Desktop builds need [GStreamer](packages/gstreamer_flutter/README.md#native-prerequisites). The [packaging guide](tool/package-desktop.md) covers runtime dependencies.

The launcher supports local installs and remote play. Use a [dedicated host](apps/vnvault_host/README.md) to resume a running process from another client. Review [save conflicts](docs/saves.md), [private storage limits](docs/privacy.md) and [qualification status](docs/PLAN.md) before using personal files. This project is in development.

| Workspace member | Purpose |
| --- | --- |
| [selkies_dart](packages/selkies_dart/) | Dart WebSocket client, media parser and input forwarding |
| [gstreamer_flutter](packages/gstreamer_flutter/) | Native packet playback and Flutter texture registration |
| [stream_probe](apps/stream_probe/) | Desktop diagnostics and integration tests |
| [vnvault_host](apps/vnvault_host/) | Linux process suspension and controller handoff on a dedicated Selkies instance |
| [vnvault_server](apps/vnvault_server/) | Accounts, catalog, extensions, distribution, hosted sessions and saves |
| [vnvault_client](packages/vnvault_client/) | Generated Serverpod client, game installer and save synchronization |
| [vnvault](apps/vnvault/) | Flutter launcher |
| [vnvault_admin](apps/vnvault_admin/) | Flutter Web administration |

## Streaming diagnostics

Use Flutter 3.50.4 with Dart 3.14.4 and the [native GStreamer prerequisites](packages/gstreamer_flutter/README.md#native-prerequisites). Run from the repository root.

```sh
flutter pub get
dart analyze
cd apps/stream_probe
flutter run -d windows
```

On Linux, substitute `linux` for `windows`. Choose **Test hardware** or **Test software** to check decoding offline. A successful run displays color bars, the decoder name and a decoded frame count.

For remote playback choose **Connect to Selkies**, enter the full `wss://host/api/websockets` endpoint and sign in with Basic credentials or a session token. Use a dedicated test display. The client requests a 1280×800 H.264 stream and can control the remote desktop. Click the video to focus it. Choose **Disconnect** to release input and close playback. Enter fresh credentials to reconnect.

### Tests

Run these commands after resolving dependencies at the root. The Dart and Flutter unit tests run without a native GStreamer installation. With Docker available, run `dart tool/check_server.dart` at the root for an isolated PostgreSQL import and API smoke test.

```sh
cd packages/selkies_dart
dart test
cd ../gstreamer_flutter
flutter test
cd ../../apps/vnvault_host
dart test
cd ../stream_probe
flutter test integration_test/playback_test.dart -d windows
```

The integration suite requires both decoders and exercises silent Opus packet submission. It checks native frame counts and texture lifecycle. Inspect the color bars in the interactive probe to check presentation. These checks do not measure network latency or audio/video synchronization.

The optional `integration_test/host_test.dart` sends clicks and Space keystrokes to a disposable Selkies desktop. Set `VNVAULT_TEST_HOST` to its WebSocket URL and supply `SELKIES_USER` and `SELKIES_PASSWORD` in the process environment. Run `flutter test integration_test/host_test.dart -d windows` inside the probe. This checks two separate connections through the UI. Verify input delivery at the host.

## Planned Highlights

- **Full VNDB Metadata:** VNDB API v2 (Kana) + nightly tag & trait dumps — characters, portraits, traits, spoiler-filtered tags (`Content` / `Technical` / `Sexual`), per-image sexuality/violence filters, releases, patches, and relations.
- **Unpacked Library Native:** Indexes unpacked Visual Novel directories, multi-episode structures, and restoration/translation patches directly without requiring re-archiving.
- **On-Demand Delivery & Save Sync:** Resumable HTTP downloads with integrity checks and automatic cross-device save sync (Steam Deck & Windows).
- **Steam Deck Gaming Mode First:** Standalone gamepad-first Flutter desktop app launching Windows VNs via `umu-run` / GE-Proton with Japanese locale and per-engine presets.
- **Plausible-Deniability Vault Privacy:** Dual-tier SFW / Restricted server separation, hidden unlock trigger + PIN, SteamOS `gocryptfs` encrypted local storage, auto-lock on sleep/exit, and zero Steam `steamapps/` footprint for shared-device family privacy.

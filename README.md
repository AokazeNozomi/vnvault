# VNVault

Self-hosted Visual Novel library server and cross-platform gamepad-first launcher for Steam Deck and desktop.

## Run the streaming prototype

This Dart workspace currently builds a desktop playback probe. It replays a local 1280×800 H.264 test pattern through the Selkies packet parser and GStreamer into a Flutter texture. The library server, launcher, live WebSocket connection and optional WebRTC transport are still planned.

| Workspace member | Purpose |
| --- | --- |
| [selkies_dart](packages/selkies_dart/) | Pure Dart parser for binary Selkies media messages |
| [gstreamer_flutter](packages/gstreamer_flutter/) | Native packet playback and Flutter texture registration |
| [stream_probe](apps/stream_probe/) | Desktop diagnostics and integration tests |

Use Flutter 3.50 or later with Dart 3.14 and the [native GStreamer prerequisites](packages/gstreamer_flutter/README.md#native-prerequisites). Run from the repository root.

```sh
flutter pub get
dart analyze
cd apps/stream_probe
flutter run -d windows
```

On Linux, substitute `linux` for `windows`. Choose **Test hardware** or **Test software**. A successful run displays color bars, the decoder name and a decoded frame count. The probe needs no account or server.

### Tests

Run these commands after resolving dependencies at the root. The first two suites run without a native GStreamer installation.

```sh
cd packages/selkies_dart
dart test
cd ../gstreamer_flutter
flutter test
cd ../../apps/stream_probe
flutter test integration_test/playback_test.dart -d windows
```

The integration suite requires both decoders and exercises silent Opus packet submission. It checks native frame counts and texture lifecycle. Inspect the color bars in the interactive probe to check presentation. These checks do not measure network latency or audio/video synchronization.

## Planned Highlights

- **Full VNDB Metadata:** VNDB API v2 (Kana) + nightly tag & trait dumps — characters, portraits, traits, spoiler-filtered tags (`Content` / `Technical` / `Sexual`), per-image sexuality/violence filters, releases, patches, and relations.
- **Unpacked Library Native:** Indexes unpacked Visual Novel directories, multi-episode structures, and restoration/translation patches directly without requiring re-archiving.
- **On-Demand Delivery & Save Sync:** Resumable HTTP downloads with integrity checks and automatic cross-device save sync (Steam Deck & Windows).
- **Steam Deck Gaming Mode First:** Standalone gamepad-first Flutter desktop app launching Windows VNs via `umu-run` / GE-Proton with Japanese locale and per-engine presets.
- **Plausible-Deniability Vault Privacy:** Dual-tier SFW / Restricted server separation, hidden unlock trigger + PIN, SteamOS `gocryptfs` encrypted local storage, auto-lock on sleep/exit, and zero Steam `steamapps/` footprint for shared-device family privacy.

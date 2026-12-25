# VNVault product and implementation plan

Use the [completion runbook](COMPLETION.md) for execution order, prerequisites, verification and release decisions across phases 0–14.

VNVault is a self-hosted visual novel library and gamepad-first launcher. A player can install a game for offline use or stream it from a host. A hosted game can stay open when the player locks the client and reconnects from another device.

**Current milestone** — Verify the packaged clients and the end-to-end hosted session path on target devices. The [workspace](../pubspec.yaml) contains the launcher, web console, server, host agent, generated client and playback tools. The roadmap below defines acceptance checks. A component can be implemented before its hardware or service checks are complete.

## What works today

| Component | Evidence | Still to verify |
| --- | --- | --- |
| [selkies_dart](../packages/selkies_dart/README.md) | Selkies 2.3.1 Basic authentication, live H.264, frame acknowledgments, keyboard and pointer input, reconnects | Additional image modes, gamepads and network impairment |
| [gstreamer_flutter](../packages/gstreamer_flutter/README.md) | Windows Direct3D 11, Steam Deck VA-API and software H.264 decoding, Flutter texture lifecycle and silent Opus packet submission | Audible playback, physical A/V offset and Apple device decoding |
| [stream_probe](../apps/stream_probe/README.md) | The Deck requested 30 and 60 fps on both transports and the host applied both settings. Wi-Fi runs tracked synthetic input to a compositor pixel. Separate tests withheld keyframes and verified recovery. | Consistent response within the latency budget, physical controller and screen timing, Gaming Mode and real game playback |
| [vnvault_host](../apps/vnvault_host/README.md) | The packaged Windows and Deck launchers handed a disposable game back and forth. Tests covered the same game and helper processes across transport changes, timer suspension, loss of a viewer, old controller rejection, save reconciliation and agent failure. | An owned title, independent audio measurements and game-specific Wine and Proton trees |
| [Server](../apps/vnvault_server/README.md) and [client](../packages/vnvault_client/) | Separate TLS sites, PostgreSQL migration, scan, range requests, patches, save conflicts, credential isolation, backup restore and rollback in staging. Local, external and OIDC modes use isolated test identities. | Operator identity provider, actual deployment and production recovery |
| [Launcher](../apps/vnvault/README.md) | Desktop archives, English and Japanese navigation, native controller event tests, offline data and goldens. Deck gocryptfs checks covered busy mounts, interrupted mounts and replacement. Previously installed simulator clients exercised offline flows. Rotation and the foreground cover have widget tests. | Verification of the corrected revision on simulators, signed Apple hardware, Windows encrypted mounts, physical controls, SteamOS sleep and second-account checks |
| [Administration](../apps/vnvault_admin/README.md) | Staging browser tests with synthetic catalogs covered setup, metadata, downloads, retries, storage, API keys and session actions. The [administration reference](site/src/content/docs/administration.md) describes review tokens and mutations. | Operator proxy, real provider credentials and human artwork review |
| [Extensions](extensions/README.md) | Linux QuickJS, live VNDB title details and dictionaries, purchase export fixtures, policy checks and reviewed package revisions. ErogameScape uses an authorized metadata export. | Live account sync and entitled downloads. Steam supports catalog access. Other stores have different account and export requirements. |

Run the [workspace checks](../.github/workflows/checks.yml) and [server integration check](../tool/check_server.dart) for software regressions. The Linux integration test uses a managed process and simulated display API to check suspension, transport changes, saves and exit. The [desktop](../tool/package-desktop.md) and [iOS](../.github/workflows/ios.yml) workflows cover additional builds. The [documentation build](site/README.md) includes the HTTP, Dart and RPC references.

These checks describe individual components and test environments. Use the [completion runbook](COMPLETION.md) to qualify one exact revision. The [privacy checklist](privacy.md) remains a release gate. A separate Steam environment for DRM-dependent games remains disabled pending verification. Local lock closes local processes. Quick Resume uses a dedicated host and requires a running process. The launcher accepts reviewed Ludusavi rules and extra folders. Standard Windows profiles can opt into individual registry values. ZIP-compatible installers and xdelta3 patches are supported. Arbitrary installers require operator review.

## Player experience

- Open a single VNVault shortcut in Steam Gaming Mode or launch the desktop app. Browse with a controller at 1280×800, or use mouse and keyboard. Support touch layouts for later mobile clients.
- Browse artwork in a grid or carousel. Search by title, alias, character, tag, release, language, store or installation state. Apply spoiler and image filters before showing results.
- Open a title to choose an edition, build, patch set and launch profile. Show **Install**, **Play**, **Stream** or **Resume** according to what is available.
- During remote play, lock the client, unlock another authorized device and resume the same hosted process. When the game exits, retain versioned saves for later local or hosted play.

## Architecture

Keep one Dart Pub workspace with shared dependency resolution, strict analysis, standard Dart and Flutter lints, and package-level tests. Add packages when separate consumers need them. Keep the streaming libraries independent of VNVault accounts and library models.

| Application | Responsibility | Planned stack |
| --- | --- | --- |
| Server | Accounts, library, extension management, downloads, builds, saves and session authorization | AOT-compiled Dart, Serverpod 4, Relic, PostgreSQL |
| Host | Launch and supervise games, isolate graphical sessions, control who can attach and run upstream Selkies | Dart service, Linux game runtime, optional GPU acceleration |
| Client | Browse, install, launch, stream, sync and lock | Flutter, Riverpod generation, Drift, Slang, dart_mappable and generated Serverpod client |
| Admin | Manage server configuration and jobs through a browser | Flutter Web with a separate entrypoint, served by the server |

The host is optional. It can run alongside the server or on a separate machine. Give it separate credentials and access only to the game data needed for authorized sessions. Keep media traffic between the client and streaming host. Serverpod handles session authorization and coordination.

Use Serverpod RPC for structured application and admin operations. Limit custom Relic HTTP routes to authentication under `/auth/*`, resumable transfers under `/api/v1/files/*` and `/healthz`. Serve the web app and APIs under one public origin. Document streaming endpoints separately.

## Execution roadmap

The phase numbers give the proposed implementation order. Tests and documentation accompany each phase. Early streaming experiments use a controlled test host. Connect the production session service to server authentication before exposing it to users.

| Phase | Deliverable | Completion check |
| --- | --- | --- |
| 0 | Workspace foundation | Shared lockfile, strict analysis and repeatable package tests. Initial workspace exists. |
| 1 | Native playback prototype | Synthetic packets decode through the Flutter texture path. Windows prototype passes. |
| 2 | Live streaming client | Connect to upstream Selkies over secure WebSockets, display readable text, hear synchronized audio, forward input and reconnect on Windows and Steam Deck. Measure both transports over Wi-Fi. |
| 3 | Hosted Quick Resume | Start a game, detach, verify whether it pauses, reconnect from a second device, transfer exclusive control and end the session cleanly. |
| 4 | Server foundation | Migrate PostgreSQL, secure both API surfaces, register hosts, authorize sessions and pass security regression tests. |
| 5 | Extension runtime | Install, update, disable and remove a repository extension. Verify sandbox limits, permissions, account isolation and content policy. |
| 6 | Library and distribution | Scan existing folders, import Playnite matches, enrich titles, acquire an owned release, compose a patch and verify resumable install and rollback. |
| 7 | Web administration | Manage extension sources, store accounts, metadata matches, builds, jobs, API tokens, storage, hosts and sessions. |
| 8 | Flutter launcher | Navigate the library, details, downloads and remote play entirely by controller, with desktop keyboard and mouse support. |
| 9 | Local execution | Launch Windows games natively and through isolated Linux prefixes. Verify locale, fonts, video playback, patch installers and process cleanup. |
| 10 | Private Vault | Test locking during play, downloads, sleep and failure. Verify unmount and check the shared device from a second Steam account. |
| 11 | Saves and handoff | Restore, roll back and resolve conflicting saves across local and hosted play. Prove stale devices cannot silently overwrite progress. |
| 12 | Isolated Steam feasibility | Establish whether a separate Steam environment can support entitled DRM-dependent games without modifying the user's Steam installation. Ship only verified configurations. |
| 13 | Release qualification | Package the server, host and desktop clients. Build docs, run security reviews, retest fixes and verify clean installs on target hardware. |
| 14 | iOS and iPadOS | Qualify touch controls, hardware playback, secure storage, lifecycle locking and hosted session handoff on physical devices. |

## Streaming and Quick Resume

Use upstream Selkies without a maintained fork. Default to secure WebSockets. Let users select WebRTC per server and device. Keep automatic switching disabled. A transport change should reconnect to the same hosted game.

1. Authenticate the client, authorize a specific session and negotiate full-frame Annex B H.264 plus stereo Opus for the first WebSocket implementation.
2. Parse binary messages in Dart. Feed compressed packets over FFI into GStreamer appsrc elements. Render native frames in a Flutter Texture with Flutter controls above the video. Keep browsers, WebViews and remuxing out of the playback path.
3. Forward gamepad, keyboard, mouse and touch input. Release pressed buttons and keys on disconnect or loss of control.
4. Handle backpressure, clock alignment, reconnects and keyframe recovery. Start with Direct3D 11 on Windows, VA-API on Linux and later VideoToolbox on Apple devices. Keep software decoding an explicit choice. The current texture path copies decoded pixels in native memory.
5. Compare WebSockets and WebRTC on actual Wi-Fi. Record input-to-display delay, audio interruptions, audio/video drift, frame drops, queue depth, bandwidth and power use. Compare static dialogue, scrolling text, transitions and movies. Benchmark 5 ms and 10 ms Opus frames. Evaluate still-image tiles, changed regions and GPU texture sharing after the baseline works.

**Resume contract.** The host owns the running process. On client lock, immediately cover the picture, stop audio and input, disconnect, clear private client state and unmount local storage. Release control on the host even if the client disappears unexpectedly. Require fresh authorization to reattach.

Detachment alone can leave autoplay, timers and audio running. Confirm suspension of the full supervised game tree and distinguish detached sessions from confirmed suspended sessions in the UI. The [display watchdog](../apps/vnvault_host/README.md#managed-display-watchdog) ends play on lost broker contact. The idle limit for a healthy paused session is separate. Test suspension and resume with Wine, Proton, audio and GPU workloads. Verify the service manager can stop the display and game if the entire service fails.

The host must retain access to the running game's files and memory. Locking the client does not lock the host. A host crash, reboot or expired session can lose unsaved progress. Use normal saves for durable recovery. Avoid VMs and per-engine state capture. Treat local filesystem detachment while a game remains open as research.

## Library, stores and metadata

Model a title separately from its releases, store entitlements, builds, patch sets, launch profiles, save histories and running sessions. Group multiple editions under one title while keeping distinct episodes and incompatible saves separate.

- Scan unpacked directories directly, including nested episodes and local patch folders. Support incremental rescans, executable detection, manual matching and read-only import of existing Playnite VNDB matches. Preserve manual overrides when refreshing metadata.
- Put **all stores and metadata providers in extensions**, including VNDB. Accept extension repository URLs serving `index.json`. Show content-policy-compatible providers with install, update, disable and uninstall actions.
- Run portable JavaScript in sandboxed QuickJS with bounded memory, deadlines and four host operations for restricted HTTP, HTML parsing, scoped secrets and batch ingestion. Verify hashes and establish repository trust separately. Deny arbitrary file, process and socket access. The core validates and executes declarative download requests.
- Prioritize VNDB, including Kana data and streamed tag and trait dumps. Cover original and romanized titles, aliases, descriptions, playtime, ratings, developers, publishers, links, characters, portraits, roles, voice actors, traits, releases and owned relations. Support tag scores, category filters, spoiler levels 0–2 and independent sexual-content and violence filters for each image.
- Additional provider targets include Bangumi, ErogameScape, DLsite and SteamGridDB. Store targets are Steam, DLsite, JAST USA, GOG, MangaGamer, Denpasoft / Sekai Project and itch.io. Verify each store's supported authorization and download flows independently. Sync owned catalogs automatically and fetch games on demand, with optional batch mirroring.

### Builds, patching and saves

Keep patch processing in the Dart server. Stage and validate downloads and archives, then publish immutable manifests with relative file paths, sizes and SHA-256 hashes. Support overlays, archive and installer extraction, xdelta3 differences, compatibility checks and deterministic patch order. Use a controlled game prefix for installers that require interaction.

Clients resume interrupted downloads, verify files, reuse unchanged content, repair installations and switch builds atomically. Preserve the previous build for rollback. Keep mutable saves separate from replaceable build files.

Use Ludusavi-compatible discovery, including game directories, AppData, Documents, prefixes, supported registry entries and manual overrides. Check the latest compatible snapshot before launch. Upload versioned snapshots at safe points and after exit. Track the starting revision and session owner, preserve both sides of conflicts and offer explicit restore and rollback.

## Client and privacy

Organize Flutter code into core, features and app. Use six MVC features for work, settings, connections, vault, library and launcher. Use a persistent reconciler for downloads, installation, updates, metadata refresh and save sync. Keep two Drift schemas for work and library data. Keep private caches, work records, game files, prefixes and logs encrypted or in memory.

Use `liquid_glass_suite` and `adaptive_fold_kit` for artwork-tinted controls, responsive layouts, reduced transparency and accessible navigation. Test controller focus, contrast, scaling and representative screens with Flutter tests and goldens.

Share Linux compatibility profiles between local and hosted execution. Support UMU, selectable GE-Proton or Wine versions, isolated prefixes, Japanese locale and fonts, DXVK, media dependencies, Gamescope and selective Winetricks components. Launch natively on Windows and track process trees with Job Objects.

Run separate Standard and Private instances with independent databases, storage roots, credentials and content policies. While locked, show only Standard data and make no private connections. Use a hidden gesture and authentication to unlock. Keep private tokens in memory and prevent private titles from reaching ordinary launch hooks, notifications or recent activity.

Use gocryptfs on Linux. Evaluate cppcryptfs and Dokany on Windows before relying on them. For local private games, close the process tree before unmounting. Verify the result and handle failures explicitly. Panic or forced shutdown can lose unsaved local progress. Test caches, logs, screenshots, crash traces, sleep, exit and second-account visibility before claiming privacy guarantees.

Never modify the existing Steam library files, manifests or artwork cache. Allow read-only Standard discovery and ordinary Steam launches. Keep private DRM-free games inside VNVault. Investigate a separate, potentially hosted Steam environment for entitled DRM-dependent games. Account activity and concurrent-session limits remain open risks.

## Deployment, security and documentation

- Support local, OIDC and trusted external authentication. Apply PKCE S256 with browser binding for OIDC, scoped API tokens, fail-closed proxy trust, CSRF protections, rate limits and consistent authorization on RPC and HTTP routes.
- Test canonical path containment with uniform forbidden responses, archive traversal and expansion limits, download destinations and redirects, credential isolation, extension limits, session ownership and cross-instance leakage.
- Package a non-root server container with no published host ports in the reverse-proxy deployment. Document host GPU and input permissions separately. Package GStreamer dependencies and validate desktop bundles on clean systems.
- Publish guides with Astro Starlight, Scalar for the OpenAPI HTTP reference, generated Dart and RPC documentation, extension SDK examples and a repository index schema. Validate links, schemas and documentation builds in CI.
- Run adversarial reviews, fix confirmed findings and repeat verification. Track device and live-service evidence separately from mocks, parser tests and compilation checks.

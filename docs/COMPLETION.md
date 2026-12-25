# VNVault completion runbook

Use this with the [product plan](PLAN.md). The goal is one coordinated implementation and verification run. Start at step 01 and finish with a decision for every row. The baseline is f449cf9. Verify the current revision before using any prior result.

**Primary acceptance test.** Discover a real, owned game, match it, install and patch it, play offline, sync a save, start hosted play, lock Windows and resume the same process on the Deck. Reverse the handoff, exit and restore the new save locally. Repeat the hosted portion on Apple devices. A failed handoff must preserve the last confirmed save and prevent concurrent control.

## 01 · Collect dependencies once (phases 0, 13)

Check available resources before requesting anything. Consolidate missing access, operator decisions and physical actions into one list. Use a secure credential channel. Keep personal endpoints, account identifiers, real game names, tokens, saves and private captures outside the repository.

| Needed | Ready when | If missing |
| --- | --- | --- |
| Source and builds | Record branch, SHA, working changes and tool versions. Resolve the lockfile with the Flutter version in CI. Have Windows x64, Linux x64, Docker, Node 24, native SDKs and Mac build access. | Run compatible suites locally or in CI. Record the unavailable target. |
| Services | Two isolated test origins with TLS, PostgreSQL, reverse proxy, identity provider, test users with different privileges, and a dedicated Linux Selkies host with GPU, input and audio. | Use disposable Compose projects and synthetic data. Keep live integration open. |
| Library | Read-only source and Playnite export, separate writable staging and restore destinations, authorized DRM-free titles including Japanese text, a movie, nested episodes, a compatible patch and two save locations. | Use fixtures for regression tests. Keep real compatibility open. |
| Providers | Authorized test accounts, existing entitlements, API access and purchase exports for step 04. Confirm download destinations and free space. | Run public queries and fixture tests. Mark each unavailable account separately. Never purchase anything. |
| Devices | Windows with trusted cppcryptfsctl and running cppcryptfs, reachable Deck with controller and a second authorized Steam account, Mac with working simulator, signed iPhone and iPad test builds, shared Wi-Fi and independent audio/video measurement. | Prepare installable artifacts and continue other targets. Record which checks require physical input. |
| Operations | Confirm target environments, permitted deployment and publication actions, backup locations, existing release digests and rollback access. | Use staging and produce a candidate. Leave unauthorized external changes pending. |

Create a private evidence directory outside the checkout. Use one row per test case, device, provider and transport. Start every row as PENDING.

```text
step | case | SHA + artifact digest | device + OS | fixture | expected | observed | evidence path | status | blocker or fix
```

Use PASS, FAIL, BLOCKED or PENDING. Tag evidence as unit, integration, simulator, physical or live service. Record skipped tests and the platform that covers them. A skip cannot pass a row. Only the optional experiments explicitly identified below may close with a documented decision to defer.

## 02 · Establish the baseline and split the work (phases 0, 1, 4, 13)

Run from the repository root. Follow the pinned environments and full package matrix in [workspace CI](../.github/workflows/checks.yml), [desktop CI](../.github/workflows/desktop.yml), [iOS CI](../.github/workflows/ios.yml) and [docs CI](../.github/workflows/docs.yml).

```sh
git status --short --branch
git rev-parse HEAD
git diff --check
flutter pub get --enforce-lockfile
dart analyze --fatal-infos
dart tool/check_server.dart
docker build -t vnvault:check .
dart tool/check_deployment.dart vnvault:check
```

Run the server check with Docker available. Follow the [deployment rehearsal](../deploy/README.md#test-the-image-before-promotion) for the previous-image test and optional local match projection. Capture existing failures before edits. Preserve unrelated work. Use separate checkouts or build directories for simultaneous builds. Assign one owner to schema, generated client and dependency updates. Integrate shared contracts before parallel consumers change them.

- Run 03 and 04 in parallel with device preparation in 06 and 10. Start 05 once a test catalog exists. Start 07 with a host fixture, then repeat with 05's real title.
- Run 08 and 09 against the integrated candidate. Run 11 independently in isolation. Join all results in 12.
- For each failure, save a minimal reproduction, add a regression where practical, fix the underlying issue and rerun the failing case plus affected neighbors. Rebuild all affected artifacts. Repeat until green or a specific external dependency blocks progress. Continue independent rows. Revisit blocked rows before finalizing.
- If a fix changes contracts, authentication, storage or playback, rerun dependent end-to-end tests on the new candidate. Never combine a passing older executable with a newer source revision.

## 03 · Server, host and administration (phases 3, 4, 7)

1. Follow [deployment](../deploy/README.md) twice with independent databases, secrets, roots, host identities and policies. Use the same application image digest. Verify non-root 1000:10000, no published application/database ports, TLS, migrations and health. Seed distinct harmless marker titles. Recreate services and verify both libraries persist.
2. Exercise local, OIDC and trusted external modes separately. Verify browser binding, PKCE, logout, scoped tokens, expiry, revocation, rate limits and rejection of untrusted proxy headers. Test wrong-user and cross-instance access on RPC, files and host operations. Verify denied paths return uniform 403 responses and authorized byte ranges return correct 206 bodies.
3. Register the [host agent](../apps/vnvault_host/README.md) with a dedicated account, display, supervisor and operator-owned launch profiles. Verify the control endpoint is private, games cannot read service credentials and supervisor failure cleans up orphaned children. Confirm a second user cannot attach.
4. Use the deployed web UI to complete setup, configure extension sources and accounts, match and override metadata, compose a build, queue, cancel, retry and inspect jobs, manage storage, issue and revoke tokens, inspect hosts and end a session. Reload after mutations and check server state. Implement missing UI operations.

**Pass when** both installations survive restart, permitted requests succeed, negative tests disclose no private data and every admin action works through the browser.

## 04 · Extensions, ownership and metadata (phases 5, 6)

Exercise install, upgrade, disable, remove and reinstall from a trusted test repository. Verify malformed manifests, changed hashes, excessive resource use, out-of-scope network requests and cross-account secrets fail safely. Keep all metadata in JS extensions and patch processing in Dart. See the [extension contract](extensions/README.md).

| Provider | Required live evidence |
| --- | --- |
| VNDB | Compare a known title with original and romanized names, aliases, scores, length, links, staff, characters, voices, traits, releases, editions and owned relations. Refresh dictionaries and retain manual overrides. Check spoiler levels 0–2, tag categories and independent image filters before display. |
| Bangumi, ErogameScape, DLsite metadata | Search where supported, fetch an exact match and test missing records. Distinguish provider refusal from unavailable IDs. Test legacy and current DLsite IDs without padding. |
| SteamGridDB | Authorized lookup, art selection, caching, refresh and failure without credentials. |
| Steam, GOG, itch.io | Track each independently. Implement permitted account linking, owned-library refresh and authorized acquisition where supported. Verify catalog-only results never imply ownership. |
| DLsite, JAST USA, MangaGamer, Denpasoft / Sekai Project | Test authorized export import, replacement and deduplication separately for each. Implement supported direct account sync and downloads. Document export-only limitations per store. |

For each supported acquisition, sync twice, acquire an entitled item on demand, interrupt and resume it, retry a failed batch item, verify hashes, revoke access and confirm no additional acquisition succeeds. Use a small explicit selection for batch tests. Record unsupported provider capabilities and remaining scope. Export success alone cannot pass automatic sync.

## 05 · Real library, installs and saves (phases 6, 9, 11)

1. Run `pwsh -File tool/test_playnite.ps1`. Use [the exporter](../tool/export_playnite.ps1) from Playnite's console with absolute LibraryRoot and OutputFile paths. Import matches into staging. Scan the read-only library twice, then change one fixture. Compare counts, nested episodes, distinct editions, unmatched and ambiguous folders, patch exclusions and stable IDs. Preserve source files and manual corrections.
2. Exercise overlay, archive, xdelta3 and reviewed interactive installer paths in disposable prefixes. Verify deterministic ordering, incompatible patch rejection and safe handling of corrupt archives. Stop an install mid-file, resume, corrupt one installed file, repair, switch builds and roll back. Compare manifests and verify saves survive.
3. Follow [save rules](saves.md). Exercise embedded, AppData, Documents, prefix and opt-in registry data. Complete launcher controls for per-game rules, overrides and restore where absent. Save on Windows, restore on Deck, then host. Make conflicting offline saves from the same revision, reconnect in reverse order, retain both branches and restore each. Repeat with an interrupted upload and stale client.

**Pass when** the selected builds run offline, unchanged content is reused, failed updates leave a playable build and no save is silently lost or overwritten.

## 06 · Desktop packages and controller play (phases 1, 8, 9, 13)

Follow [packaging](../tool/package-desktop.md). Resolve locked dependencies inside `apps/vnvault` before preparing WebRTC. On Windows use the local MSVC GStreamer SDK described in the packaging guide. Reserve `tool/package-sdk.ps1` for CI. From the repository root in the same PowerShell 7 session run `./tool/package-webrtc.ps1`, `./tool/package-windows.ps1` and `./tool/test-windows-package.ps1` in PowerShell. On Linux prepare the WebRTC SDK as in CI, then run `bash tool/package-linux.sh`, `bash tool/test-linux-package.sh`, `bash tool/test-linux-mount.sh` and `bash tool/test-prefix.sh`. Verify checksums after transfer. Extract into clean directories and launch without development paths.

- Make the Deck setup reproducible. The f449cf9 test used a private gst-libav plugin and UMU wrapper. Detect missing dependencies, verify compatible packages and provide a repeatable user-local setup. Verify the actual launcher resolves UMU and its selected decoder after reboot. Test VA-API separately from explicit software decoding. Preserve the system image and Steam files.
- Test Windows keyboard and mouse, Linux desktop and Deck Gaming Mode via the single authorized shortcut. Use only the physical controller for a complete browse, search, details, edition, patch, download, launch, stream, lock and reconnect path. Check focus recovery, grid/carousel, English and Japanese text, readability, scaling, reduced transparency and accessibility goldens.
- Launch real titles natively and under UMU with GE-Proton and a Wine profile. Check Japanese fonts, locale, movie, audio, input, save and clean exit. Verify Windows Job Objects and Linux descendants after normal exit, crash and forced closure. Use isolated prefixes for compatibility changes.

**Pass when** a freshly installed candidate completes each supported path with no developer environment, stuck input, orphaned game or launcher crash.

For a repeatable service check, run `./tool/check-windows-launch.ps1 -Image vnvault:check` with the [Windows test prerequisites](../tool/package-desktop.md#windows). Use the [visible handoff fixture](saves.md#visible-handoff-on-the-steam-deck) to test step 08 with disposable content. Keep hardware and real-title results separate.

## 07 · Streaming and Wi-Fi (phases 1, 2)

Run the [probe matrix](../apps/stream_probe/README.md) for Playback, WebSocket and WebRTC. Then repeat inside the packaged launcher. Keep native textures, WebSockets by default and explicit WebRTC selection. Verify no browser or remuxing path. Confirm the negotiated decoder, visible frames and audible stereo output on each target.

- Repeat identical static dialogue, scrolling, transitions and movie scenes on the same host and access point. Compare both transports and supported 5 ms and 10 ms Opus frames. Record signal, resolution, refresh, decoder, bitrate, frame drops, queue depth, interruptions, power and median and p95 input-to-display latency. Measure audio offset and drift with a shared external reference.
- Verify mouse, keyboard, touch and gamepad press and release. Disconnect with an input held, interrupt Wi-Fi, reconnect and switch transports. Check fresh keyframe recovery, bounded queues and no stuck inputs or stale audio.
- Proposed initial targets for stable local Wi-Fi are p95 input-to-display at or below 100 ms and absolute audio/video offset at or below 50 ms, with no audible dropouts or growing drift during uninterrupted playback. Record raw results and conditions. Treat misses as optimization work. These are proposed budgets, not measured results.
- Evaluate changed-region updates, still-image tiles and GPU texture sharing only after collecting baseline measurements. Retain an optimization only if it improves measured results without reducing text quality or compatibility. Record the decision.

## 08 · Quick Resume and device handoff (phases 3, 11)

Run the primary acceptance test in both directions with the full server and launcher. Record a harmless session marker, process identity, in-game position and save revision. Never log tokens.

1. Start autoplay or a timer. Lock the first client. Confirm immediate picture cover, input release, silence, disconnect, credential revocation and local unmount.
2. Inspect the entire host process tree and verify the timer, audio and rendering have paused. Show detached status unless suspension is confirmed. A stopped group leader alone is insufficient.
3. Authenticate on the second device, acquire exclusive control, resume the same process and verify the position. Send a delayed disconnect from the old client and try its stale credential. Neither may affect the new controller.
4. Repeat with abrupt network loss, transport change, simultaneous attach, idle expiry, host failure and broker restart. On a disposable host, include a stopped agent, a stopped watchdog, a failed game supervisor and a competing replacement agent. Run the [Linux lifecycle tests](../apps/vnvault_server/test/host_lifecycle_test.dart) first and repeat the viewer checks against Selkies. Verify bounded cleanup, no unauthorized reattachment, accurate status and recovery from the last durable save after process loss.
5. Exit normally, confirm the uploaded revision, reopen locally and compare progress. Local locking closes local processes. Only hosted play promises live resume while the host remains available.

## 09 · Private Vault release gate (phase 10)

Run the full [privacy checklist](privacy.md) with unique synthetic markers and disposable profiles. Test real gocryptfs and Windows cppcryptfs mounts. Exercise wrong credentials, busy unmount and retry, removable storage loss, lock during install and play, panic, sleep, wake, exit and crash recovery.

Verify no private requests while locked. Check both accounts on the shared Deck for library entries, recently played items, screenshots, artwork, notifications, caches, temporary files, logs and crash traces. Check the locked UI and local storage after restart. Verify failure to unmount is surfaced and cannot be mistaken for a completed lock. Record OS-level exposure limits.

**Stop release** on cross-instance disclosure, successful stale control, data loss, false lock confirmation or private Steam activity. Preserve sanitized evidence and continue only isolated remediation and unrelated tests.

## 10 · iOS and iPadOS (phase 14)

Follow the [launcher build instructions](../apps/vnvault/README.md). Build the exact candidate with the checked GStreamer framework. Check simulator health and available storage first. Install, launch and identify the new build on both phone and tablet simulators. Capture sanitized evidence for a valid HTTPS offline connection, settings persistence, reconnect, search, rotation and touch. Record installation timeouts separately from application crashes. A compile, a previous app screen or a widget test cannot establish runtime success.

On signed physical devices verify VideoToolbox, audio, touch and controller input, passcode-protected Keychain access, background cover, lock, reauthentication, memory-only private data and step 08 handoff. Test denied authentication and missing passcode. Open the app switcher from a private test screen, then interrupt and resume repeatedly. Check the snapshot, the first visible frame and the retry path after an interrupted resume. Confirm an authentication prompt alone can return to its original form. Keep desktop-only local execution and mounts unavailable.

## 11 · Isolated Steam decision (phase 12)

Use a separate hosted account, home, display, Steam installation and authorized test entitlement. Never edit the existing Steam installation, manifests, library folders or artwork. Verify ownership, concurrent-session behavior, cloud saves, achievements, account activity, cleanup and shared-device visibility. Compare against the risks in [privacy](privacy.md). Enable only a verified configuration. A documented unsafe outcome closes feasibility with the feature disabled. Missing access leaves feasibility BLOCKED.

## 12 · Final verification, rollback and delivery (phase 13)

1. Freeze a candidate SHA. Run all four workflows on that SHA, including the manually dispatched iOS workflow. Verify the downloaded artifacts again. Build the [documentation](site/README.md), check links, HTTP and RPC references, extension examples, deployment and recovery instructions.
2. Independently review authentication, path containment, archive limits, extension boundaries, save ownership, session isolation and privacy. Reproduce confirmed issues in disposable tests, repair and repeat review until resolved. Rebuild and retest affected targets.
3. Back up each instance separately. Restore to clean isolated destinations and compare counts, manifests, settings and save revisions. Rehearse rollback using the prior image and a schema-compatible database backup. Verify login, scan, play and save after restoration.
4. For authorized rollout, deploy the verified digest to Standard first, smoke-test, then repeat on Private. Stop promotion on failure and restore the affected instance. Verify isolation again. Publish only authorized artifacts with checksums, notices, documentation and known limits.
5. Deliver the revision, clean/dirty status, workflow links, artifact digests, per-platform and per-provider results, sanitized evidence, deferred experiments, disabled capabilities and any explicit blockers. Separate staging, deployment and publication status.

**Done** means every required row has current PASS evidence, the primary journey succeeds, privacy and recovery gates pass, and all remaining optional decisions are documented. Otherwise report the verified subset and exact remaining rows. Resume from those rows with their dependencies rechecked.

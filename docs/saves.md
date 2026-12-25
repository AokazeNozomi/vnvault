# Save synchronization

Save history lets a player continue from a game save after the running process exits. Quick Resume requires a separate live host session. Save synchronization alone cannot preserve unsaved scenes.

## Calling the client

Import `package:vnvault_client/saves.dart`. Use one `SaveSync` instance per play session. Give each player and server separate local storage. Select a state directory that survives updates and keep private saves and their state inside encrypted storage. For a managed install, pass the active receipt's file list from `GameInstaller`. For an unmanaged game, restrict discovery to dedicated save locations and reserve any packaged files in mixed folders.

```dart
final saves = SaveSync(
  client,
  entryId,
  installation.path,
  stateDirectory: saveState.path,
  profile: accountId,
  packagedFiles: await installer.packagedFiles(entryId),
);
await saves.beforeLaunch();
// Start the configured game, then wait until all writers have exited.
await saves.afterExit();
```

- `beforeLaunch` compares local save bytes with the last successful sync and the server's current snapshot. A fresh device with no saves receives the current snapshot. Existing local progress is uploaded if the starting revision still matches. Identical content needs no upload.
- `afterExit` uploads changes against the exact revision recorded at launch. An empty save set never erases server history. Only call it after a successful `beforeLaunch`.
- `SaveConflict` means another device or an independent local installation already has progress. The server retains the incoming bytes on a separate branch and leaves the current version unchanged. Keep the files on the device until the player chooses how to resolve the difference.
- `history()` shows the newest snapshots first. Show which snapshot is current, its creation time, file count and byte count. Use `restore(id)` to select a version or `keepLocal()` to deliberately publish local progress. Selecting an older snapshot creates a new version. The previous version remains available.
- Pass the history shown to the player as `reviewedHistory` to `restore` or `keepLocal`. The launcher does this when confirming a choice. If another device publishes a new current version during review, reopen **Saves** and compare the versions again.
- If the network fails, leave local files alone and retry before playing. An interrupted upload is invisible to readers. A subsequent sync begins a new upload. A snapshot already committed before a network interruption is recognized by its content hash.

## Interrupted local restore

If you see `SaveRecoveryRequired`, keep the game closed. Pause updates and sync on this device until you have checked the saved files. A restore may have replaced only some slots. Uploading that set could make incomplete progress the current version.

1. Reconnect and unlock the **same volume and account** used for the restore. An unmounted drive can leave an empty directory at the same path. A replacement drive can also have the same path. Writing to either could expose a private save or overwrite unrelated files. If you cannot verify the original volume, stop here.
2. Make a separate protected copy of the save folders and sync state, including hidden files. Keep private backups encrypted. Check the install directory, game-specific Windows profile or Wine prefix, and any extra folders listed in **Save locations**.
3. Look for a `<hash>.json.restore` marker beside the game's `<hash>.json` state file. The launcher keeps these in `sync/<entry ID>/` under the account profile. The default client location is `.vnvault-sync/` in the game directory. A complete marker contains a 16-character identifier that connects files from one attempted restore, including files in different folders.
4. Inspect **all** affected folders, even if the marker is missing or empty. A file such as `.vnvault-restore-<identifier>.slot01.dat.previous` can block an update without a matching marker. Cleanup can use a separate identifier to protect a concurrent edit. After an interrupted build rollback, check both release directories and the game's `prior-saves-*` and `restore-*` directories for other copies. A `.part` file can be incomplete.
5. Keep each distinct version of a slot, including the current file and any unidentified scratch files. Compare their contents, sizes and modification times with your protected copy and the last known good version. A filename or timestamp alone cannot establish which copy has the latest progress. Verify a consistent set in an isolated copy before restoring files to their original names. If you cannot identify a complete set, keep the marker and backups intact and seek help from the operator.
6. Move the verified restore artifacts into your protected backup and move any `.json.restore` marker there **last**. Leave the normal `.json` state file in place. Do not remove other files merely because their names end in `.previous` or `.part`. Reopen **Saves** and review any conflicts before choosing a revision.

Close the game and pause other file sync tools before changing builds or restoring saves. The client checks for concurrent edits, but a separate process can still replace a file between a path check and a rename.

Clients can call `checkRecovery()` before offline launch or migration to check the marker without reading game files or contacting the server. Supply the same profile, game ID and state directory as for synchronization. For private storage, use `verifyStorage` to authorize operations and `verifyCleanup` to allow an interrupted operation to restore its own files while the same session locks. Both checks must verify that the original volume remains attached. Cleanup defaults to `verifyStorage` when no separate callback is provided.

## Save discovery

The default locations are game-relative `Saves`, `Save` and `savedata`, ignoring case. `extraDirectories` accepts additional relative directory names. `locations` maps stable labels to trusted absolute directories on the client. Review those locations before enabling them. They must contain only files that the player intends to synchronize. A restore replaces the files inside the selected save directories, including removal of files absent in the selected version.

A trusted `title` can select matching directories under roaming or local AppData, LocalLow and Documents. For Wine, supply `prefix` and the appropriate `wineUser`, which defaults to `steamuser`. On native Windows, review AppData and Documents paths before enabling them. Never use unchecked server-provided names to select arbitrary local folders. Links, including Wine profile symlinks to host directories, are rejected.

### Choose locations in the launcher

1. Open an installed game and choose **Save locations**. Enter extra save folders relative to the game executable, one per line. For example, `UserData/Slots` adds that folder alongside automatic discovery. Use matching names on each device. Avoid parent directories, symlinks, overlapping folders and directories containing unrelated files.
2. To replace automatic discovery, enter the absolute path of a trusted local [Ludusavi manifest](https://github.com/mtkennerly/ludusavi-manifest) and the exact game name from that file. Additional folders still apply.
3. Select **Review locations**. Check the recognized patterns, extra folders and any named registry values. Choose **Back** to edit, or **Save locations for this game** to approve. The rules stay with the local profile and game. To remove them, select **Use automatic discovery** and confirm.

The launcher records a SHA-256 digest of the approved file. Any edit to the manifest requires a fresh review before that game's next sync, including changes for other titles in the same file. Existing mappings from older launcher versions also need a one-time review. The review checks locations without uploading files or reading registry values.

Updates and rollback use the same approved patterns to carry additional game-relative files between builds. Packaged assets stay separate. A changed manifest can pause an update. Confirm the new rules before retrying. Profile and registry saves remain in their original locations.

Before sync and restore, the launcher verifies the active install receipt. If a folder contains both a shipped script and a player save, only the save is eligible for upload and replacement. A snapshot that would overwrite a packaged file or its directory is rejected, even when the file is missing or the name differs only in case. Repair the installation if its receipt is missing or invalid.

`ludusaviRules` supports entries tagged `save` with the `<base>`, `<winAppData>`, `<winLocalAppData>`, `<winLocalAppDataLow>` and `<winDocuments>` anchors. Use exact file names, extensionless directory names, or case-sensitive file globs with `*`, `?` and `**`. For example, `<base>/Saves/slot?.sav` includes `slot1.sav` and excludes `slot10.sav`. Windows profile globs require a literal first directory. Matching OS conditions are supported. Store conditions, parent traversal, character classes and brace expansions are skipped. If no compatible rules remain, the client stops. The older `ludusaviSaveDirectories` helper resolves literal directories only.

### Windows registry

Registry access is off by default. The Dart API requires a separate list of approved value names under a matching manifest key. For example, to include two reviewed values for a game whose exact manifest title is `Example`, pass these rules to `SaveSync(..., rules: rules)`.

```dart
final rules = ludusaviRules(
  manifest,
  'Example',
  installation.path,
  registryValues: const {
    'HKEY_CURRENT_USER/Software/TestStudio/Example': ['Progress', 'Score'],
  },
);
```

The native Windows adapter invokes Windows PowerShell without loading a profile. It accepts keys under `HKEY_CURRENT_USER/Software` ending in the exact game title, with at most one publisher component. The game must create the key first. Only named string, binary and DWORD values up to 64 KiB are supported, with at most 16 values per game. A restore cannot change a value's type. Missing values in a snapshot leave existing settings alone. Do not approve credentials or application settings outside the game. Never import arbitrary registry exports.

In a Standard session on native Windows, select **Include named Windows registry values** in **Save locations**. Enter the full key and value name on each line. For the example above, enter `HKEY_CURRENT_USER/Software/TestStudio/Example/Progress` and `HKEY_CURRENT_USER/Software/TestStudio/Example/Score` on separate lines. To revoke access, uncheck the option and confirm the updated locations. This does not delete earlier snapshots.

Registry access is unavailable for Wine prefixes and private sessions. On Windows, private sessions resolve AppData and Documents rules inside the game's redirected profile on the mounted volume. These use the same save names as the matching folders in a Wine prefix. The launcher rejects paths outside the mount. A device without matching approved rules cannot restore a snapshot containing registry values. For handoff to a non-Windows device, choose compatible file-only locations on both devices before publishing a new file-only snapshot.

## Protocol and storage

The generated Serverpod client exposes `client.save.sync(entryId, jsonRequest)` for players. This endpoint requires `saves.write`. The server derives the owner namespace from the authenticated identity and library entry. A local profile only separates client state. It cannot change server ownership. Use separate authenticated identities for different players.

The dedicated host calls `client.hostAgent.sync(host, secret, entryId, jsonRequest)` using a separate `host.agent` credential. The broker checks the host secret and game assignment and chooses the player identity. Both endpoints use the same revision history and conflict checks. Keep host credentials off player devices. If a retained host branch prevents a new launch, follow the [host conflict recovery procedure](../apps/vnvault_host/README.md#recover-a-hosted-save-conflict).

| Operation | Input | Result |
| --- | --- | --- |
| `history` | No additional fields | Completed revisions |
| `begin` | Starting `parent` revision or null, SHA-256 `digest`, `files` and `bytes` | Random pending revision ID |
| `write` | Revision `id`, zero-based `part`, Base64 `payload` | Acknowledgment |
| `commit` | Revision `id` | Verified snapshot, either current or a conflict |
| `read` | Completed revision `id` and `part` | Base64 block |

PostgreSQL stores both the version records and their 8 KiB blocks. No game-supplied path is opened by the server. An owner-specific transaction lock serializes promotion and chunk writes. The client verifies the downloaded hash, rejects unknown roots and unsafe names, stages files in the destination tree and attempts rollback on an I/O error. Interrupting the client during filesystem replacement can leave temporary files. Close the game and keep a separate backup before restoring.

A snapshot contains up to 4,096 files and 32 MiB of encoded data. Each player and game has a 1 GiB and 1,024-record cap including pending uploads. Eight simultaneous pending uploads are permitted. New uploads prune pending data older than one day. Completed history is retained until an operator intervenes. Back up PostgreSQL and protect database files, backups and transport as sensitive player data.

## Tests

Run `flutter test test/save_locations_test.dart` in `apps/vnvault` for migration, location review and privacy checks. For the opt-in Windows round trip, run `dart run tool/check_windows_saves.dart` in `packages/vnvault_client`. It redirects Documents and AppData into a temporary profile, restores all four supported Windows locations into a disposable Wine prefix and checks native registry values. The registry test creates a new key under the current user's Software branch and removes it afterward.

Run `dart test test/saves_test.dart` in `packages/vnvault_client` for isolated temporary-file tests. The optional `test/saves_live_test.dart` expects a disposable fresh PostgreSQL library with entry 1, loopback RPC on port 8080, `VNVAULT_TEST_SAVES=1` and an `API_KEY` granting `saves.write`. It submits two simultaneous saves, restores both histories and rejects stale mutation. Never run this test against a player's real library.

### Cross-device verification

From the repository root on Windows, use a freshly built server image, Docker Desktop with Linux containers and an SSH alias for an authorized x86-64 Steam Deck. The alias must already have a trusted host key and support non-interactive authentication and loopback remote forwarding. Replace `deck` below with that alias.

```powershell
docker build -t vnvault:save-test .
dart run packages/vnvault_client/tool/check_save_handoff.dart vnvault:save-test deck
```

The optional third argument is a numeric address for the same SSH alias. The probe creates a temporary PostgreSQL database and server, exposes only a random loopback port, and sends a checksum-verified Linux participant over SSH. It exchanges synthetic multi-block saves between Windows, the Deck and a Linux container using the host agent's save endpoint. It checks simultaneous edits, stale confirmation, interrupted upload, retry and restoration of both versions. The default run simulates host acknowledgments.

For a live process handoff, run the same probe with `--live-host`. This requires a current server image with session generation support and Docker BuildKit's local output exporter.

```powershell
dart run packages/vnvault_client/tool/check_save_handoff.dart vnvault:save-test deck --live-host
```

Live mode builds the dedicated host agent and runs it in a disposable Linux container. A timer process reads the Deck's save, pauses when Windows detaches, resumes on the Deck and pauses again during takeover by Windows. The probe checks the process ID, Linux start time and timer progress. It tests stale leases and an outdated stop request, then verifies that the timer's final save reaches Windows only after stop. The two checks above simulate the display and send no video.

### Visible handoff on the Steam Deck

Add `--selkies` and two absolute Linux paths without spaces. The first points to a Selkies 2.3.1 executable inside the Ubuntu WSL distribution. The second points to the [prepared observer on the Deck](../tool/package-desktop.md#steam-deck-handoff-observer). Use paths for trusted executables only.

```powershell
dart run packages/vnvault_client/tool/check_save_handoff.dart vnvault:save-test deck --live-host --selkies /path/to/selkies /path/to/observe-steamdeck.sh
```

This check requires WSL interoperability, localhost forwarding, a private mount namespace, Python 3, GCC, X11 development headers, Xvfb, xauth, xdpyinfo and socat. Run it from a normal Windows terminal. The helper starts a private X display and secure Selkies in WSL and runs the same compiled host agent there. An ephemeral relay carries the agent's RPC traffic over standard I/O to the server on Windows loopback. The Deck connects through loopback SSH forwards. Controller grants travel through private pipes.

Windows receives H.264 packets and clicks a moving test scene. After Windows detaches, the native Deck probe must display the changed marker, send a Space keypress and display a second change. The host checks both pairs of input events, process continuity, pauses and the final save. The observer samples the rendered window on an isolated KWin desktop without recording screenshots. This muted WebSocket check covers a synthetic game. It does not qualify audio, latency, the physical panel, Steam Gaming Mode or a player's own titles.

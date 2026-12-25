# VNVault Host

A Linux process supervisor for one trusted foreground application on **one dedicated Selkies display**. It controls the entire Selkies token table. Running it against a shared server will disconnect other users.

## Managed sessions

Build the Linux agent with `dart compile exe bin/agent.dart -o build/vnvault-agent` after workspace dependency resolution. Alternatively, run `docker build -f apps/vnvault_host/Dockerfile --output type=local,dest=build/host .` at the workspace root. Copy the binary to the isolated Linux display environment. It needs Linux x86-64 with process descriptors, readable procfs task listings and child lists, a compatible libc, CA certificates, util-linux, an existing Selkies display and the game runtime. The export is a binary artifact.

Configure a separate host per account and instance. Keep credentials in protected service configuration. The server accepts `VNV_HOSTS` as a JSON array. Each host requires a unique `id`, display `name`, `owner`, Selkies `endpoint` and a random `secret` of at least 32 characters. Use a TLS endpoint such as `wss://play.example.org/api/websockets`. Owners include `local:username` for a named local account and `local-reader` for the environment API key. The server and agent also share a separate `HOST_AGENT_KEY`. Never give either host credential to a player.

| Agent setting | Value |
| --- | --- |
| `RPC_BASE` | HTTPS origin with the trailing RPC path, such as `https://library.example.org/api/rpc/`. Plain HTTP is limited to loopback for testing. |
| `HOST_ID`, `HOST_SECRET` | Host identifier and the corresponding per-host secret |
| `HOST_TITLES` | Path of an operator-owned JSON file mapping library IDs to argument lists. For example, `{"1":["/usr/bin/xclock","-update","1"]}`. Always use an absolute executable and a foreground process. |
| `HOST_SAVE_PATHS` | Optional JSON map of IDs to private writable game directories, for example `{"1":"/games/one"}`. The agent syncs the mapped saves before launch and after exit. |
| `HOST_SAVE_RECOVERY_DIR` | Optional absolute, canonical path to a private directory for one-use save decisions. Keep it outside game data and inaccessible to games. |
| `HOST_IDLE_MINUTES` | Expire unattended processes after this interval. Defaults to 120. Only a confirmed controller connection resets the timer. |
| `SELKIES_MASTER_TOKEN`, `SELKIES_PORT` | Control-plane secret and local port. The default port is 8080. |

Run the agent under a supervisor that tears down the entire process tree and display on failure. Keep the master endpoint on loopback. Use a separate account, home directory and game storage for every host. Give the game no access to service credentials, other displays or the original library. Keep a trusted launcher profile under operator control. Games that can read the agent's environment or alter its title file are outside the isolation boundary.

The agent advertises availability by authenticated polling. While a command is busy restoring saves, changing transport or stopping a process tree, it repeats the last stable state every two seconds and checks that the broker still owns the same command. It acknowledges only after completion. The server forwards only a registered ID and an operation. The agent suspends the game, revokes the previous viewer, selects the requested transport and returns a fresh controller credential. A late disconnect carries the old lease and cannot interrupt a newer connection.

### Managed display watchdog

Run the agent as a child of an init process or a service manager. Inside a container, use an init process such as Docker's `--init`. The watchdog needs the same PID and network namespaces as the agent, readable `/proc/uptime`, Linux process descriptors and abstract Unix sockets. A display reservation is scoped to its local Selkies port. A second agent using that port must wait for the first agent and its watchdog to exit.

The watchdog runs as a separate process. It receives its configuration through a private pipe. Boot and a rejected request for an unconfigured game leave Selkies untouched. An authorized launch arms the watchdog and clears any residual controller before starting the game. Each accepted broker poll has an eight-second deadline measured from the start of the request, including time spent waiting for the response. A healthy suspended session continues polling. Its idle limit still comes from `HOST_IDLE_MINUTES`.

If the pipe closes unexpectedly or the armed deadline expires, the watchdog stops its own agent through a pinned process descriptor and revokes the display controller. The game supervisor handles the closed agent pipe and terminates the game and detached helpers. Normal shutdown clears the watchdog only after confirmed display and game cleanup. Retain external supervision of the whole service. A frozen machine or process group can also stop the watchdog, and an unavailable Selkies control API prevents confirmation of revocation.

The agent also waits for acknowledgements from the watchdog. If the watchdog stops responding, the agent revokes the controller and stops the game. A confirmed game exit still triggers save sync. An unconfirmed worker shutdown leaves the watchdog armed and skips the upload. Inspect the service after either failure before resuming play.

Sessions are in memory. Losing the broker, host or display can lose unsaved progress. A fresh server rejects orphaned sessions. The agent terminates the orphan without uploading through an expired grant. Keep local game data available for reconciliation on the next authorized launch. A paused game still requires the host filesystem.

### Recover a hosted save conflict

The host preserves simultaneous progress as a separate revision. If the player chooses the host revision on another device, a matching host save can start normally. To deliberately restore a different current version on the host, use an operator approval.

1. Configure `HOST_SAVE_RECOVERY_DIR` once for the agent. Use a dedicated directory with mode `0700` owned by the service account. Keep it off all game mounts and out of the game sandbox. Only use this option where games cannot write there. Each host needs its own directory.
2. Close the game. Confirm the desired current revision in **Saves**. Attempt to start on the host. A conflict blocks launch and writes a review file, for example `1.review.json` for library entry 1. It contains the host and entry, the retained branch (`preserved`) and the exact current revision (`restore`), including dates, counts and digests. Keep this information private.
3. Verify both revisions. To approve replacing the host files with the reviewed current revision, rename the unmodified file in this directory. For entry 1 use `mv -n -- 1.review.json 1.approved.json`. Do not overwrite another approval.
4. Retry the hosted launch. The agent consumes the decision once, verifies both IDs against live history and checks the remote head again during restore. A changed head or branch requires a new review. A failed transfer also needs fresh approval. The old host revision stays recoverable from **Saves**.

When approvals are disabled the host keeps the conflicting files unchanged. To withdraw pending consent before the next attempt, move the approved file outside the directory.

### Linux compatibility profiles

An entry in `HOST_TITLES` can also use the launcher's Linux profile format. Assign each title its own prefix. A profile launches the executable from its containing directory and passes arguments directly. The `bin` directory defaults to `/usr/bin`. Choose a trusted directory containing your runner and any Gamescope executable. Set `runner` to `wine` or `umu`. A custom `protonPath` applies to UMU. If the game ID is in `HOST_SAVE_PATHS`, the optional title also enables matching Windows user directories under the prefix.

```json
{
  "1": {
    "title": "Example",
    "executable": "/games/example/reader.exe",
    "prefix": "/prefixes/example",
    "runner": "umu",
    "protonPath": "/opt/proton/GE-Proton",
    "japanese": true,
    "dxvk": true,
    "gamescope": false,
    "arguments": []
  }
}
```

See [Linux setup](../../docs/linux.md) for prefix checks. Verify the process tree before relying on suspension.

## Standalone verification setup

On Linux, run `dart test test/host_lifecycle_test.dart` from `apps/vnvault_server` in the resolved workspace. The test launches the agent and a disposable process tree. It drops the viewer, resumes the same game, then restarts the broker or expires its lease. It checks credential revocation, process cleanup, offline save preservation and restoration from a durable revision. The display and RPC routes use loopback fixtures and the save ledger is in memory. No running service or library is required.

The separate `bin/local_game.dart` entrypoint is for the Linux desktop launcher. It inherits the launcher's approved environment, takes executable and arguments separately, and reports `ready` after spawning. A bootstrapper may exit before its game. The worker stays alive until all descendants finish, the launcher closes its private pipe or it requests `stop`. Only a verified cleanup emits `stopped` with exit code zero. The `failed` response means process creation itself failed. Any unexplained worker death leaves cleanup unconfirmed.

To exercise Wine without a game or streaming service, run `xvfb-run -a dart run tool/check_wine.dart` from this directory on a disposable Linux desktop with Wine, Xvfb, Xauth and xwininfo. The check creates a temporary Wine prefix, opens Wine's editor, inspects the editor and its helpers independently through procfs, resumes and closes it, then checks for surviving processes. Verify each game's audio and graphics separately.

1. Use a disposable Linux environment with its own display, Selkies 2.3.1 in secure WebSocket mode, Dart 3.14, /proc, /bin/sh and /usr/bin/setsid. Run the game as an unprivileged user. Keep the server and supervisor control plane on loopback. Keep unrelated windows and private data off this display.
2. In the workspace run `flutter pub get`. In this package on Linux run `dart compile exe bin/vnvault_host.dart -o build/vnvault_host` after creating `build/`.
3. Supply the same private `SELKIES_MASTER_TOKEN` to Selkies and the supervisor through the process environment, plus `SELKIES_PORT` if the HTTP port differs from 8080. Set `DISPLAY` for the test app. Never put the master token in a client, shell history or build artifact.
4. From a trusted launcher, start `build/vnvault_host /usr/bin/xclock -update 1` with private stdin and stdout pipes. Substitute an absolute path and separate arguments for another foreground process. Do not send these arguments from a network request. Keep the supervisor's working directory appropriate for the application.
5. The supervisor emits newline-delimited JSON with a state and PID. Write one command per line. Treat stdout as sensitive because the response to `attach` contains the controller credential. Do not log it.

| Command | Result |
| --- | --- |
| `attach` | Pause the game tree, revoke previous access and issue a fresh controller token. A connection must arrive within 30 seconds. |
| `status` | Return current state and PID without the token. |
| `detach` | Verify that the game and its descendants have stopped and revoke the token. |
| `stop` or input EOF | Revoke tokens and terminate the managed application. Unsaved progress may be lost. |

In the Flutter probe choose **Connect to Selkies** and **Use session token**. Enter the dedicated host's WebSocket endpoint and the current controller token. A new attachment requires a fresh token.

The standalone supervisor polls Selkies every 200 ms. It resumes the game after observing a single controller. A missing, additional or replaced controller triggers suspension and revocation. An unhandled control-plane error ends the supervisor and triggers cleanup. The display and Selkies service remain the external launcher's responsibility.

## Limits

The standalone stdin harness has no user authentication, durable saves or crash recovery. A token is a bearer credential. Polling cannot prevent a brief overlap before an unexpected connection is detected. The launcher must isolate the entire environment, keep the control plane private and tear down the display and remaining processes if the supervisor dies. The game inherits a small environment allowlist, but same-user processes are not a security boundary.

A dedicated Linux child subreaper runs from the same binary for each game. It starts the foreground command stopped, follows descendants across process groups and adopts orphaned helpers. The worker signals by PID descriptor, verifies stopped threads on repeated scans and terminates remaining helpers when the foreground command exits or the agent's pipe closes. The agent waits for confirmed cleanup before recording saves. Use a dedicated prefix and launch a foreground command that stays alive for the game. An already running shared Wine service or a process started externally through a system service is outside this tree.

The service sandbox must allow `prctl(PR_SET_CHILD_SUBREAPER)`, `pidfd_open`, `pidfd_send_signal` and reading `/proc/<pid>/task/<tid>/children`. Test these on the deployed kernel. Killing the worker itself or losing the entire machine still requires outer process and display supervision. Removing the host's access to game files while paused can lose progress.

## Verification

Run `dart test` here for state transitions. Linux also exercises a separate-session helper, a foreground process that exits first and abrupt agent death. The optional streaming integration test needs two process environment variables.

- `VNVAULT_TEST_HOST` holds the full controller WebSocket URL, for example `ws://127.0.0.1:8080/api/websockets`.
- `VNVAULT_TEST_SUPERVISOR` holds a JSON argument array for a fresh supervisor, for example `["./build/vnvault_host","/usr/bin/xclock","-update","1"]`. A container wrapper can run it with an interactive stdin pipe and no TTY.

The integration test claims the dedicated server's token table. It checks two attachments to the same PID, receipt of H.264 frames, client disconnect, forced detach and rejection of both stale tokens.

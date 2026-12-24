# VNVault Host

A Linux process supervisor for one trusted foreground application on **one dedicated Selkies display**. It controls the entire Selkies token table. Running it against a shared server will disconnect other users.

## Managed sessions

Build the Linux agent with `dart compile exe bin/agent.dart -o build/vnvault-agent` after workspace dependency resolution. Alternatively, run `docker build -f apps/vnvault_host/Dockerfile --output type=local,dest=build/host .` at the workspace root. Copy the binary to the isolated Linux display environment. It needs a compatible libc, CA certificates, procfs, util-linux, an existing Selkies display, and the game runtime. The export is a binary artifact, not a runnable container image.

Configure a separate host per account and instance. Keep credentials in protected service configuration. The server accepts `VNV_HOSTS` as a JSON array. Each host requires a unique `id`, display `name`, `owner`, Selkies `endpoint` and a random `secret` of at least 32 characters. Use a TLS endpoint such as `wss://play.example.org/api/websockets`. Owners include `local:username` for a named local account and `local-reader` for the environment API key. The server and agent also share a separate `HOST_AGENT_KEY`. Never give either host credential to a player.

| Agent setting | Value |
| --- | --- |
| `RPC_BASE` | HTTPS origin with the trailing RPC path, such as `https://library.example.org/api/rpc/`. Plain HTTP is limited to loopback for testing. |
| `HOST_ID`, `HOST_SECRET` | Host identifier and the corresponding per-host secret |
| `HOST_TITLES` | Path of an operator-owned JSON file mapping library IDs to argument lists. For example, `{"1":["/usr/bin/xclock","-update","1"]}`. Always use an absolute executable and a foreground process. |
| `HOST_SAVE_PATHS` | Optional JSON map of IDs to private writable game directories, for example `{"1":"/games/one"}`. The agent syncs the mapped saves before launch and after exit. |
| `HOST_IDLE_MINUTES` | Expire suspended processes after this interval. Defaults to 120. |
| `SELKIES_MASTER_TOKEN`, `SELKIES_PORT` | Control-plane secret and local port. The default port is 8080. |

Run the agent under a supervisor that tears down the entire process tree and display on failure. Keep the master endpoint on loopback. Use a separate account, home directory and game storage for every host. Give the game no access to service credentials, other displays or the original library. Keep a trusted launcher profile under operator control. Games that can read the agent's environment or alter its title file are outside the isolation boundary.

The agent advertises availability by authenticated polling. The server forwards only a registered ID and an operation. The agent suspends the game, revokes the previous viewer, selects the requested transport and returns a fresh controller credential. A late disconnect carries the old lease and cannot interrupt a newer connection. Sessions are in memory. Losing the broker, host or display can lose unsaved progress. A fresh server rejects orphaned sessions. A paused game still requires the host filesystem.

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

To exercise Wine without a game or streaming service, run `xvfb-run -a dart run tool/check_wine.dart` from this directory on a disposable Linux desktop with Wine, Xvfb, Xauth and xwininfo. The check creates a temporary Wine prefix, opens Wine's editor, verifies its stopped process state, resumes and closes it. This tests the foreground process. Verify each game's child processes, audio and graphics separately.

1. Use a disposable Linux environment with its own display, Selkies 2.3.1 in secure WebSocket mode, Dart 3.14, /proc, /bin/sh and /usr/bin/setsid. Run the game as an unprivileged user. Keep the server and supervisor control plane on loopback. Keep unrelated windows and private data off this display.
2. In the workspace run `flutter pub get`. In this package on Linux run `dart compile exe bin/vnvault_host.dart -o build/vnvault_host` after creating `build/`.
3. Supply the same private `SELKIES_MASTER_TOKEN` to Selkies and the supervisor through the process environment, plus `SELKIES_PORT` if the HTTP port differs from 8080. Set `DISPLAY` for the test app. Never put the master token in a client, shell history or build artifact.
4. From a trusted launcher, start `build/vnvault_host /usr/bin/xclock -update 1` with private stdin and stdout pipes. Substitute an absolute path and separate arguments for another foreground process. Do not send these arguments from a network request. Keep the supervisor's working directory appropriate for the application.
5. The supervisor emits newline-delimited JSON with a state and PID. Write one command per line. Treat stdout as sensitive because the response to `attach` contains the controller credential. Do not log it.

| Command | Result |
| --- | --- |
| `attach` | Pause the group, revoke previous access and issue a fresh controller token. A connection must arrive within 30 seconds. |
| `status` | Return current state and PID without the token. |
| `detach` | Stop the process group, verify the leader stopped and revoke the token. |
| `stop` or input EOF | Revoke tokens and terminate the managed application. Unsaved progress may be lost. |

In the Flutter probe choose **Connect to Selkies** and **Use session token**. Enter the dedicated host's WebSocket endpoint and the current controller token. A new attachment requires a fresh token.

The supervisor polls Selkies every 200 ms. It resumes the group after observing a single controller. A missing, additional or replaced controller triggers suspension and revocation. An unhandled control-plane error ends the supervisor and triggers cleanup. The display and Selkies service remain the external launcher's responsibility.

## Limits

The standalone stdin harness has no user authentication, durable saves or crash recovery. A token is a bearer credential. Polling cannot prevent a brief overlap before an unexpected connection is detected. The launcher must isolate the entire environment, keep the control plane private and tear down the display and remaining processes if the supervisor dies. The game inherits a small environment allowlist, but same-user processes are not a security boundary.

The process group leader starts stopped before executing the game. Linux SIGSTOP and SIGCONT apply to its process group. Only the leader's state is verified. Processes that daemonize, start a separate group, or exit after spawning another process are outside this prototype's guarantees. Test Wine, Proton, GPU resources, audio and timers independently before relying on resume for a game. The host must remain alive with access to the game files.

## Verification

Run `dart test` here for state transitions. The optional integration test also needs two process environment variables.

- `VNVAULT_TEST_HOST` holds the full controller WebSocket URL, for example `ws://127.0.0.1:8080/api/websockets`.
- `VNVAULT_TEST_SUPERVISOR` holds a JSON argument array for a fresh supervisor, for example `["./build/vnvault_host","/usr/bin/xclock","-update","1"]`. A container wrapper can run it with an interactive stdin pipe and no TTY.

The integration test claims the dedicated server's token table. It checks two attachments to the same PID, receipt of H.264 frames, client disconnect, forced detach and rejection of both stale tokens.

# VNVault Host prototype

A Linux process supervisor for one trusted foreground application on **one dedicated Selkies display**. It controls the entire Selkies token table. Running it against a shared server will disconnect other users.

## Isolated setup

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

This is a local test harness. It has no public API, user authentication, durable saves, or crash recovery. A token is a bearer credential. Polling cannot prevent a brief overlap before an unexpected connection is detected. The launcher must isolate the entire environment, keep the control plane private and tear down the display and remaining processes if the supervisor dies. The game inherits a small environment allowlist, but same-user processes are not a security boundary.

The process group leader starts stopped before executing the game. Linux SIGSTOP and SIGCONT apply to its process group. Only the leader's state is verified. Processes that daemonize, start a separate group, or exit after spawning another process are outside this prototype's guarantees. Test Wine, Proton, GPU resources, audio and timers independently before relying on resume for a game. The host must remain alive with access to the game files.

## Verification

Run `dart test` here for state transitions. The optional integration test also needs two process environment variables.

- `VNVAULT_TEST_HOST` holds the full controller WebSocket URL, for example `ws://127.0.0.1:8080/api/websockets`.
- `VNVAULT_TEST_SUPERVISOR` holds a JSON argument array for a fresh supervisor, for example `["./build/vnvault_host","/usr/bin/xclock","-update","1"]`. A container wrapper can run it with an interactive stdin pipe and no TTY.

The integration test claims the dedicated server's token table. It checks two attachments to the same PID, receipt of H.264 frames, client disconnect, forced detach and rejection of both stale tokens.

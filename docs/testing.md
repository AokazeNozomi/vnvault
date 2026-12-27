# Testing Philosophy

VNVault favors a **vertical-slice, integration-first ("Testing Trophy")** approach across `apps/vnvault`, `apps/vnvault_admin`, `apps/vnvault_server`, `apps/vnvault_host`, `apps/stream_probe`, `packages/vnvault_client`, `packages/selkies_dart`, `packages/gstreamer_flutter`, and `extensions/dlsite_worker`.

The goal is high-signal tests that catch real regressions at subsystem seams without slowing down refactors or feature work.

## Core principles

1. **Test whole journeys across real subsystems.**
   Default to multi-subsystem vertical slices using tiny synthetic fixtures inside package-local temp folders (`testFolder()`). Exercise real wire schemas, Serverpod RPC handlers, `Extensions`, QuickJS workers, `StoreAuthClient`, `ExtensionSecretStore`, `BuildCatalog`, `GameInstaller`, `SaveSync`, and Riverpod controllers together.

2. **Never write 1:1 unit tests for internal functions or helpers.**
   Splitting oversized modules, renaming internal classes, or reshaping helper code should break zero tests. Assert on observable contracts, persisted outputs, typed error codes, security boundaries, and user-visible behavior—not private call choreography or internal prose.

3. **Do not mock sibling subsystems we own.**
   Substitute only true external boundaries (OS processes, remote HTTP stores, `depotdownloader`, Python `dlsite-async` workers, native WebRTC/GStreamer handles, or host binaries when absent). Run our own manifest validators, secret stores, SQLite/Drift databases, caches, and Riverpod controllers for real.

4. **Zero wall-clock flakes and zero ambient host coupling.**
   Never wait on fixed sleeps (`Future.delayed`) or blind `pumpEventQueue()` calls for asynchronous work; wait on explicit conditions (`until(...)` / `Completer`) or fake clocks. Never read real user libraries, credentials, or ambient system temp directories inside everyday test runs. Keep every test temp folder under the package-local helper enforced by [test_policy_test.dart](../apps/vnvault_server/test/test_policy_test.dart).

5. **Prove each invariant once at the cheapest layer that owns it.**
   Fix or update contract tests cleanly whenever intentional behavior changes, and delete brittle tests that duplicate stronger vertical-slice coverage.

## Where each kind of test belongs

| Kind | Location | What belongs here |
| --- | --- | --- |
| **Multi-subsystem vertical slices (default)** | `apps/vnvault_server/test/`<br>`apps/vnvault_host/test/`<br>`apps/vnvault/test/`<br>`apps/vnvault_admin/test/` | End-to-end backend flows (extension install/review → QuickJS sandbox → transport → cache → store sync → secret `.session` rotation), host supervision flows, and launcher/admin feature flows over real Riverpod controllers and in-memory Drift databases. |
| **Targeted narrow unit tests (exceptions only)** | `apps/vnvault_server/test/extension_security_test.dart`<br>`packages/vnvault_client/test/`<br>`packages/selkies_dart/test/`<br>`packages/gstreamer_flutter/test/`<br>`extensions/dlsite_worker/test_vnvault_dlsite.py` | Reserved strictly for: (a) adversarial security, SSRF, archive traversal, symlink, AAD binding, and content-policy checks, (b) low-level protocol/codec/binding invariants (WebRTC negotiation teardown, Selkies signaling, save ledger math, multi-part DLsite grouping), and (c) wire schema round-trips. |
| **Static architecture & policy gates** | `apps/vnvault_server/test/test_policy_test.dart`<br>`tool/check_server.dart`<br>`docs/site/scripts/prepare.mjs` | Temp-folder containment, no hard-coded drive roots, no brittle full-screen feature goldens in app tests, OpenAPI/route parity, and extension index schema + digest validation. |
| **Live & platform qualification** | `*_live_test.dart`, `tool/check_deployment.dart`, `tool/test-windows-package.ps1`, `tool/test-linux-package.sh`, `tool/test-linux-mount.sh`, `tool/test_playnite.ps1`, `tool/test-prefix.sh` | Opt-in or CI-specific checks for real TLS deployments, packaged desktop bundles, encrypted storage mounts, GStreamer hardware/software decoding, and live store credentials. |

## Guardrails against friction

- **No full-screen feature goldens:** App tests in `apps/vnvault/test/` and `apps/vnvault_admin/test/` assert behavior, layout overflow freedom, localization, keyboard/controller navigation, and contrast—never OS- and font-version-dependent full-screen PNG snapshots.
- **Package-local temp folders with LIFO teardown:** Call `testFolder()` (or `suiteFolder()`) before registering database or process `addTearDown` hooks so open handles close before folders are deleted. On Windows, deletion retries briefly on sharing violations.
- **Parameterized synthetic builders:** Fixture builders (such as `fakeExtensionPackage` and `approvedPurchase` in `apps/vnvault_server/test/support/extension_fixtures.dart`) accept optional overrides with valid defaults so new optional fields never break unrelated tests.
- **Typed assertions over prose:** Assert on typed failures, HTTP status codes, structured fields, digests, revision stability, and semantic labels rather than exact wording of informational messages.
- **Two-speed verification loop:** Run only the touched package or test file during active iteration, then run `dart analyze --fatal-infos`, all affected Dart/Flutter test suites, Linux QuickJS/`setsid` checks (when server, host, or extensions change), and `node scripts/prepare.mjs` in `docs/site` before pushing.

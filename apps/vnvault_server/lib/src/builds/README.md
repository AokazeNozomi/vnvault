# Distribution

Place only redistributable game content in each unpacked game directory. The server skips links or rejects the build, ignores dotfiles, known save directories and some diagnostic or credential extensions, and serves the remaining files to every identity with `library.download`. Treat source files as trusted inputs. Keep live games, personal files, writable shares and credentials outside this tree. The file checks assume an administrator controls the mount and no untrusted process can replace a path while a transfer starts.

## Patch layout

For a game at `Series/One/game.exe` place patches under `Patches/Series/One/`. A patch can be a directory of replacement files, a ZIP archive or a ZIP-backed self-extracting installer. Archives must use stored or deflated entries with valid sizes, checksums and ZIP offsets. The service reads installer payloads as ZIP data without executing installer code. Other installer formats and interactive prompts require a separate controlled prefix. A file named `Data/script.xdelta` is decoded against `Data/script` from the preceding layer with `xdelta3`.

Use an operator-authored `english.vvpatch` file for ordered layers. Supply SHA-256 digests of original files for compatibility checks. This example uses the digest of the ASCII bytes `123456`.

```json
{
  "requires": {"game.exe": "8d969eef6ecad3c29a3a629280e686cf0c3f5d5a86aff3ca12020c923adc6c92"},
  "layers": ["update.zip", "translation"]
}
```

Each layer name must be an individual patch alongside the recipe. Nested recipes and duplicate layers are rejected. Later layers replace earlier files with matching paths. Individual patches remain selectable independently. A compatibility check in a recipe applies only to that recipe. The original library stays unchanged.

## Transfer contract

1. Call `build.patches(id)` and `build.manifest(id, patch)` with a generated client. An empty patch name requests the base game. The returned JSON string lists the entry ID, root executable, ordered relative paths, sizes and SHA-256 hashes. The build ID hashes the compact ordered JSON before adding its own `build` field.
2. Use `GET /api/v1/files/<build>/<zero-based-index>` over HTTPS with the same server credentials. Send `If-Match` with the quoted SHA-256 and optionally one byte `Range`. A stale source, unavailable manifest or invalid ordinal returns 403. A stale validator returns 412 and an unsatisfiable range returns 416. Re-fetch the manifest after a source change, cache eviction or restart. The bounded manifest cache lives in one server process.
3. Use a different private `GameInstaller` root for every server and vault. The installer verifies downloaded and reused files before switching its local state pointer. A failed download leaves verified or partial cache entries for the next attempt. Calling install again repairs the selected build. Rollback checks the previous release against its saved manifest offline. It refuses to switch if the game's original files changed.

Keep games stopped when updating. The installer copies embedded top-level `Saves`, `save` and `savedata` directories. Other save locations require separate save tracking. Older release directories are retained to avoid silently deleting user files.

One build permits 100,000 files and 1 TiB of data. A patch set permits 16 layers and up to 8 GiB of materialized ZIP and delta output. Staging, previous releases and scratch files require additional space. SHA-256 detects corruption. Only install executables and patches from a trusted publisher and server.

# Private sessions and local play

The default launcher can use its standard server without opening a private
connection. The desktop unlock gesture opens a separate session. Anyone with
access to the same OS account while the volume is mounted can read the
decrypted files. Treat the account, game executables, filesystem tools, and
host as trusted. A hidden gesture only reduces accidental discovery.

## Set up a desktop volume

1. Use a dedicated empty directory. Set `VNV_STORAGE_ROOT` to an absolute,
   direct path to put encrypted data on another volume. Mount removable media
   before opening the launcher. Keep a backup of the entire encrypted
   directory including `gocryptfs.conf`. The launcher discards command output,
   including any recovery key printed by a filesystem tool.
2. Choose the matching platform setup below. Use a long unique passphrase
   of at least 12 characters and at most 128 UTF-8 bytes. Avoid line breaks
   and NUL. Windows currently accepts printable ASCII only.
3. With VNVault focused, use **Ctrl+Shift+F9**. Alternatively map the D-pad
   to arrow keys and a button to Enter in Steam Input. Press **↑ ↑ ↓ ↓ ← → ← → Enter**
   with less than two seconds between presses. Supply an HTTPS server URL
   at setup and a scoped API token on each unlock. Plain HTTP is accepted
   only for loopback development addresses. Avoid clipboard history.
4. Save before locking. Press **Ctrl+Shift+F12** in the launcher or repeat
   the D-pad sequence to lock. A local game can lose unsaved progress.
   Use hosted play for a live game that should outlast the client connection.
   A local process cannot be restored from the encrypted files alone.

### Linux and SteamOS

Use [gocryptfs](https://github.com/rfjakob/gocryptfs/blob/master/Documentation/MANPAGE.md)
at `/usr/bin/gocryptfs` and `/usr/bin/fusermount3`. The session needs
FUSE access, a private `XDG_RUNTIME_DIR` and access to the system login1
bus. The default ciphertext path is `$XDG_DATA_HOME/vnvault/data`
or `$HOME/.local/share/vnvault/data`. The mount point is
`$XDG_RUNTIME_DIR/vnvault/run`. The launcher checks the exact mount point
in `/proc/self/mountinfo` before writing settings. Unmount is normal,
without lazy detachment.

For local Windows games, install [umu-run](https://github.com/Open-Wine-Components/umu-launcher)
and a compatible GE-Proton build, or select Wine in the launch profile.
Use a separate prefix per install. Ensure the requested Japanese locale,
fonts and optional Gamescope executable are available. The DXVK switch
selects WineD3D for Proton when disabled. Tests with an individual game
are still required for codecs, runtime dependencies and save locations.
The launcher uses `setsid` and tracks the process group across ordinary
bootstrapper exits. A helper that starts a separate session can escape
that group and keep a mount busy.

### Windows

Windows mounting is opt-in. Install a compatible
[cppcryptfs and Dokany](https://github.com/bailey27/cppcryptfs) pair,
start cppcryptfs under your account and set `VNV_CRYPT_CTL` to the absolute
path of the trusted `cppcryptfsctl.exe`. Use an NTFS mount point. The
default ciphertext and mount paths are respectively
`%LOCALAPPDATA%\vnvault\data` and `%LOCALAPPDATA%\vnvault\run`.
The launcher checks for a directory reparse point after mounting. A driver
without that signal cannot be used. Disable driver options that remember
passwords or auto-mount volumes.

Local Windows games launch suspended and enter a kill-on-close
[Job Object](https://learn.microsoft.com/en-us/windows/win32/procthread/job-objects)
before their first thread resumes. The launcher waits for the job to
empty, including children left behind by the original process.
Always test a game's save paths before using sensitive data. Windows
applications can persist data in known folders or registry keys outside
the volume.

## Lock and recovery

On Linux, run `bash tool/test-linux-mount.sh` from the repository root after resolving dependencies. It requires a working FUSE device, gocryptfs, fusermount3 and mountpoint. The check creates a disposable encrypted directory, holds a file open during an unmount attempt, retries after closing it, rejects an incorrect password and verifies the original contents after remount. It leaves the test directory in place if the mount is still active.

The passphrase is sent over standard input. The server address is in
`connection.json` inside the mounted volume. The session token is held
in memory. The controller removes its session and drops the token reference
immediately on lock. It stops tracked games, requests application cleanup,
clears Flutter's image cache, and verifies unmount. If cleanup fails, the
UI can be hidden while the volume remains readable. Close other programs
using it and retry lock before handing off the machine. If the launcher
crashes, check for a stale mount and close it using the filesystem tool.
The launcher refuses to adopt a pre-existing mount.

Sleep handling uses Linux login1 signals plus a fallback that locks on
a long scheduling gap. Desktop lifecycle events also trigger cleanup.
There is no guarantee of a completed unmount before sleep, a forced exit,
or a crash. Keyboard shortcuts require launcher focus. Confirm a successful
lock before sleeping a shared device. File encryption cannot conceal the
existence or size of a volume, erase immutable Dart strings on demand,
or control OS history, screenshots, paging, hibernation, network logs,
external tools or a game's own telemetry.

Mobile clients cannot launch local games or mount these desktop filesystems.
An additional platform would need its own `VaultStorage` implementation
and lifecycle tests before enabling private storage.

## Isolated Steam feasibility and qualification

Standard discovery reads Steam's library paths and installed app manifests.
It can show every installed title on a shared OS account, including games
hidden in Steam. Launching a selected title sends Steam its numeric app ID
using `-applaunch`. Steam controls that game's lifetime and records normal
activity. Private sessions disable both operations.

Private local play uses direct executables. VNVault creates no per-game Steam
shortcuts and performs no edits to Steam libraries, user data or artwork.
Games requiring a Steam client remain outside the supported private
configuration. A game executable that independently starts Steam can
expose activity. Use only verified standalone builds for private local play.

The candidate for a future entitled Steam session is a separate hosted OS
account with its own home, display, Steam installation and game library.
Before enabling it, validate licensing and interactive login, simultaneous
session restrictions, cloud-save conflicts, offline behavior, family
visibility, achievement and activity reporting, and teardown after host
failure. Verify the ordinary client sees no library or artwork changes.
Separate local files alone cannot prevent account-side activity reporting.

The automated tests use temporary storage doubles and a Windows loopback
process. They do not qualify a real driver, a game, Steam, or hardware.
For each supported device, test a disposable volume with incorrect and
correct passphrases, an interrupted unlock, normal and busy unmount,
sleep and resume, exit, controller focus changes, and a launcher that
spawns a child. Inspect mount state, running processes, application data,
and network requests while locked. Check save recovery after relaunch.
Record the OS, driver, runtime, and game versions with the results.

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
   at setup and a scoped API token on each online unlock. Plain HTTP is accepted
   only for loopback development addresses. Avoid clipboard history.
   With [native controller navigation](../apps/vnvault/README.md#playing),
   use the same D-pad sequence and finish with A. The gesture can move focus
   or send presses to a running game. Save before testing it.
4. Save before locking. Press **Ctrl+Shift+F12** in the launcher or repeat
   the D-pad sequence to lock. A local game can lose unsaved progress.
   Use hosted play for a live game that should outlast the client connection.
   A local process cannot be restored from the encrypted files alone.

Each online login opens files for the account verified by the server. A
replacement token for the same account keeps its library. A different
account gets separate files. The last successful selection is remembered
inside the encrypted volume. Back up older offline profiles before
[upgrading the launcher](../apps/vnvault/README.md#open-a-library).

After a successful connection, enter the passphrase and choose **Open offline**
on the desktop unlock screen to play an installed game. The launcher ignores
the token field, reads the local catalog and skips network requests, including
artwork, downloads, hosted sessions and save sync. Lock and reconnect online
to sync on the next launch. A game's own network behavior remains independent.

To correct a mistyped address or recover from an interrupted setup, select
**Change server address** on the desktop unlock screen. Enter the new HTTPS
address, a token for that server and the volume passphrase. The address is
saved inside the mounted volume only after a successful login. Existing
installs and saves stay separate by server address. To return to them, switch
back to the original address.

### Linux and SteamOS

Use [gocryptfs](https://github.com/rfjakob/gocryptfs/blob/master/Documentation/MANPAGE.md)
at `/usr/bin/gocryptfs` and `/usr/bin/fusermount3`. The session needs
FUSE access, a private `XDG_RUNTIME_DIR` and access to the system login1
bus. The default ciphertext path is `$XDG_DATA_HOME/vnvault/data`
or `$HOME/.local/share/vnvault/data`. The mount point is
`$XDG_RUNTIME_DIR/vnvault/run`. The launcher checks the exact mount point
in `/proc/self/mountinfo` before writing settings. Linux can
[reuse a mount ID](https://man7.org/linux/man-pages/man5/proc_pid_mountinfo.5.html)
after an unmount. VNVault gives each gocryptfs invocation a fresh opaque
[`-fsname` label](https://github.com/rfjakob/gocryptfs/blob/master/Documentation/MANPAGE.md#-fsname-string)
and checks it alongside the mount ID, device, root and filesystem type.
Each label starts with a letter so a random leading dash cannot be parsed
as a mount option. A failed mount command can leave a FUSE entry behind.
The launcher checks its identity before attempting normal cleanup.
The label is visible to the OS. It distinguishes a new mount from the
original one, but cannot authenticate a process running as the same user.
If the mount disappears, changes identity or cannot be verified, the launcher
starts locking. Unmount is normal, without lazy detachment.

For local Windows games, install [umu-run](https://github.com/Open-Wine-Components/umu-launcher)
and a compatible GE-Proton build, or select Wine in the launch profile.
Use a separate prefix per install. Ensure the requested Japanese locale,
fonts and optional Gamescope executable are available. The DXVK switch
selects WineD3D for Proton when disabled. Tests with an individual game
are still required for codecs, runtime dependencies and save locations.
For private play the game receives a home directory, temporary directory,
XDG data, configuration, caches and state inside the selected player's
encrypted profile. Choose
an absolute Proton path if the runtime cannot find an existing installation
from that home directory. Allow storage space for additional runtime data.
On Linux x86-64 the launcher requires the bundled `vnvault-supervisor`
beside its executable, a working procfs and kernel process descriptor support.
This supervisor adopts orphaned helpers, including games that detach into a
separate session. It stops them when the launcher closes its control pipe
or exits. If the supervisor itself crashes, VNVault blocks normal release.
Check for surviving game processes and release the mount manually before
restarting. For a local Flutter debug build, run the following command from
`apps/vnvault` after building the Linux bundle.

```sh
dart compile exe ../vnvault_host/bin/local_game.dart \
  -o build/linux/x64/debug/bundle/vnvault-supervisor
```

### Windows

Windows mounting is opt-in. Install a compatible
[cppcryptfs and Dokany](https://github.com/bailey27/cppcryptfs) pair,
start cppcryptfs under your account and set `VNV_CRYPT_CTL` to the absolute
path of the trusted `cppcryptfsctl.exe`. Use an NTFS mount point. The
default ciphertext and mount paths are respectively
`%LOCALAPPDATA%\vnvault\data` and `%LOCALAPPDATA%\vnvault\run`.
Disable driver options that remember passwords or auto-mount volumes.

VNVault records the empty mount directory's [volume serial number and file
ID](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/ns-fileapi-by_handle_file_information)
before calling the configured tool. After the tool succeeds, the same
directory must contain a [Dokany mount-point redirect](https://github.com/dokan-dev/dokany/blob/master/dokan/mount.c#L501-L545)
to a device root. The launcher
checks the directory identity and a fingerprint of the [reparse data](https://learn.microsoft.com/en-us/windows/win32/api/winioctl/ni-winioctl-fsctl_get_reparse_point)
during use and before unmounting. A changed or unreadable redirect blocks
automatic unmount. Check the volume manually before retrying.

These checks detect changes to the mount point. They cannot authenticate
cppcryptfs or prove encryption. The automated Windows tests use disposable
directory junctions. Verification with a real cppcryptfs and Dokany pair
is still required.

With that setup, run `dart run tool/check_windows_mount.dart` from
`apps/vnvault` on an NTFS temporary volume. The check runs with a
disposable profile and verifies a real mount, busy unmount refusal, retry,
wrong password rejection and successful reopen. Exit code 2 indicates a
missing prerequisite. The test leaves its disposable directory for inspection
after a failure. Verify release before removing it.

Local Windows games launch suspended and enter a kill-on-close
[Job Object](https://learn.microsoft.com/en-us/windows/win32/procthread/job-objects)
before their first thread resumes. The launcher waits for the job to
empty, including children left behind by the original process. Private
launches redirect the profile, AppData and temporary environment variables
into a per-game directory on the mounted volume.
Always test a game's save paths before using sensitive data. Windows
applications can persist data in known folders or registry keys outside
the volume.

## Lock and recovery

At desktop startup, VNVault checks its local mount point and tries a shared
read lock on the existing session file. It does this even if the mount tools
are missing, without reading game data, opening the encrypted configuration
or contacting a server. The launcher shows a neutral retry screen if the
point is mounted, a session holds the lease or the check cannot finish.
Close the other session and choose **Retry**. If an earlier crash left a
mount, check for running games and use the filesystem tool to release it
before retrying. VNVault never takes ownership of that mount or forces it closed.

The check covers the current desktop account's runtime path and mount
namespace. Linux needs `XDG_RUNTIME_DIR` to locate that path. An earlier
session in a different runtime directory or namespace may remain undetected.

On Linux, run `bash tool/test-linux-mount.sh` from the repository root after
resolving dependencies. It requires a working FUSE device, gocryptfs,
fusermount3, mountpoint and dbus-daemon. The check starts a private bus
to exercise sleep, wake, absent and disconnected login managers, and
socket loss without suspending the computer. It creates a disposable encrypted
directory, holds a file open during an unmount attempt, retries after closing
it, rejects an incorrect password and verifies the contents after remount.
It also removes and remounts the same volume under a different process
and checks that the launcher refuses to use or release that mount. A new
launcher must also refuse a leftover mount. The check leaves the test
directory in place if the mount is still active.

The passphrase is sent over standard input. The server address is in
`connection.json` inside the mounted volume. The session token is held
in memory. The controller removes its session and drops the token reference
immediately on lock. It cancels pending authentication, stops tracked games,
rejects new transfers, drains writes, clears Flutter's image cache and verifies
unmount. The closing screen replaces the library until cleanup succeeds.

An interrupted restore or install can finish its rollback while locking
only on the original, verified mount. A missing or substituted volume
blocks cleanup. If a restore could not finish, follow the
[save recovery procedure](saves.md#interrupted-local-restore) before playing,
updating or syncing that game.

**If the closing screen offers Retry, files may still be accessible.** Close
other programs using the volume and choose Retry. Wait for the standard
launcher to return before handing off the machine. A normal exit request
is cancelled if cleanup fails. After a crash, inspect the mount directly
and release a leftover volume with the filesystem tool. VNVault refuses
to adopt or release a pre-existing mount. Retry after removing it.

On Linux, losing sleep notifications starts the same lock procedure as
sleep itself. VNVault verifies the login1 service owner before mounting
and watches it until lock. One second after each successful check it asks
the same system bus connection to verify the owner again. A missing or
replaced owner, a broken connection or a query without a reply for two
seconds triggers cleanup. If the session
closes immediately, check that login1 is running and the launcher can
reach the system bus.

Desktop lifecycle events and a long scheduling gap also trigger cleanup.
The mount check runs periodically during use. It cannot prevent a write
between manual removal and detection. Never unmount a live volume externally
or remove its storage media. There is no guarantee of a completed unmount
before sleep, a forced exit or a crash. Keyboard shortcuts require launcher
focus. Confirm a successful
lock before sleeping a shared device. File encryption cannot conceal the
existence or size of a volume, erase immutable Dart strings on demand,
or control OS history, screenshots, paging, hibernation, network logs,
external tools or a game's own telemetry.

The iOS client covers the screen when its scene becomes inactive. After
backgrounding it waits for Flutter to report a fresh frame of the ordinary
view. A delayed response from an earlier activation cannot remove the
current cover. Tap the circular arrow to retry if rendering was interrupted.
Check the app switcher and the first visible frame on the device.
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

The Flutter tests use temporary storage doubles, a Windows loopback process
and a detached Linux helper. They do not qualify a real driver, a game,
Steam or hardware.
For each supported device, test a disposable volume with incorrect and
correct passphrases, an interrupted unlock, normal and busy unmount,
sleep and resume, exit, controller focus changes, and a launcher that
spawns a child. Inspect mount state, running processes, application data,
and network requests while locked. Check save recovery after relaunch.
Record the OS, driver, runtime, and game versions with the results.

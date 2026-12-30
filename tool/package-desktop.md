# Desktop release bundles

Build from a clean checkout with Flutter 3.50.4 and the checked-in Pub lockfile.
Resolve dependencies **inside** `apps/vnvault` to generate the platform plugin
registrants. The scripts do this by default. The
[desktop workflow](../.github/workflows/desktop.yml) builds both x64 targets,
runs the launcher test suite and stores unsigned archives with SHA-256 files.
Windows includes a relocatable GStreamer runtime. Linux uses the target
system's GStreamer installation. The optional SteamOS helper adds matching
plugins inside the extracted bundle.

If several Flutter builds share a Pub cache, run `flutter pub get` in
`apps/vnvault`, then run `./tool/package-webrtc.ps1` from the repository root
in PowerShell 7 before packaging. It downloads and checks the
[libwebrtc release](https://github.com/webrtc-sdk/webrtc-build/releases/tag/m150.7871.10)
in an isolated temporary directory and sets `FLUTTER_WEBRTC_LIBWEBRTC_DIR`
in the current shell. The workflow always uses this step.

## Windows

Use PowerShell 7 and Visual Studio's Desktop development with C++ workload.
Install the matching 1.26.11
[GStreamer MSVC x64 runtime and development SDK](https://gstreamer.freedesktop.org/data/pkg/windows/1.26.11/msvc/).
Set `GSTREAMER_1_0_ROOT_MSVC_X86_64` to the SDK root and put the runtime's
`bin` directory on `PATH`. The hosted runner extracts digest-checked MSIs
into temporary storage. Run this from the repository root in PowerShell.

```powershell
./tool/package-windows.ps1
./tool/test-windows-package.ps1
```

The Windows smoke test checks the archive digest, launches the extracted
application hidden, posts a normal close request to its own Flutter window
and verifies a clean exit. It also checks startup logs for shader and runtime
failures. Visual rendering and interactive input need separate checks.

For a local test of the launcher services, run the following from the
workspace root on Windows after resolving the workspace and running the
launcher tests. Use PowerShell 7, MinGW-w64 with `gcc.exe` on PATH, Docker
Desktop in Linux mode and existing local images for VNVault, PostgreSQL
17.6 (bookworm) and Caddy 2.10.2 (alpine).

```powershell
./tool/check-windows-launch.ps1 -Image vnvault:check
```

This check builds its own Win32 program and verifies its digest before each
launch. It drives the transfer queue, game runtime, overlay patch, offline
restart, rollback, save sync and second-profile restore through a temporary
loopback gateway. It uses an isolated test project and no personal library.
It also drives the Flutter screens with synthetic input, including search,
install, play, patch selection, save restore, rollback and offline reopen.
An interrupted restore blocks repair and patching. The check verifies that
both saves survive, the recovery warning persists across restart and Retry
works once the fixture resolves the interrupted restore.
The ZIP startup check covers the packaged window separately.

Check `apps/vnvault/build/packages/vnvault-<version>-windows-x64.zip` and its
`.sha256` file. Extract the entire archive, install the x64 Visual C++
runtime if needed, and launch `bin/vnvault.exe`. Preserve `lib` and `libexec`
next to `bin`. The target needs no separate GStreamer installation.

`package-runtime.ps1` stages the DLLs, plugins, scanner and upstream notices
listed in `package-runtime.json`. Before publishing the ZIP to the build
directory it extracts the archive and loads its native plugins from an
isolated process with a fresh registry and only Windows directories on
`PATH`. It checks the origin of each GStreamer element, loads the D3D11
plugin and decodes the probe's H.264 test frame to 1280×800 RGBA using
software decoding. Verifying GPU decoding requires a device playback test.
Keep the notices and [corresponding source archive](https://gstreamer.freedesktop.org/data/pkg/src/1.26.11/)
available with any redistributed build. Review the selected plugins,
transitive DLLs, source digest and license pins when upgrading the SDK.

## Linux

The [workflow](../.github/workflows/desktop.yml) lists Ubuntu 24.04 packages.
The build needs Clang, GTK 3 headers, CMake, Ninja, pkg-config, GStreamer
1.22 or newer with the base and codec parser development headers
(`libgstreamer-plugins-bad1.0-dev` on Ubuntu), the GStreamer tools, base,
good, bad and libav plugins. Run the script from the repository root.

```sh
bash tool/package-linux.sh
bash tool/test-linux-package.sh
cd apps/vnvault/build/packages
sha256sum -c vnvault-<version>-linux-x64.tar.gz.sha256
```

The startup check uses Xvfb, Xauth, D-Bus, xwininfo and software OpenGL.
It checks the archive digest and waits for the first Flutter frame in an
isolated home directory. It does not need a library or account. The workflow
also runs the separate [encrypted storage check](../docs/privacy.md#lock-and-recovery).

The native test checks H.264 range metadata and black and white levels in
the decoded texture. Run from the repository root after building. CI uses
`--software-only`. Omit the flag to exercise both software and VA-API.

```sh
build=apps/vnvault/build/linux/x64/release
cmake --build "$build" --target gstreamer_color_test
"$build/native-tests/gstreamer_color_test" apps/stream_probe/assets/bars.h264 --software-only
```

Extract the archive in an empty directory, preserving permissions, and run
`./vnvault` on a configured Linux desktop. Keep the AOT-compiled
`vnvault-supervisor` beside that executable for local process supervision.
The target system needs compatible GTK and GStreamer libraries and plugins.

### Steam Deck

Use [SteamOS setup](../docs/linux.md#prepare-a-steam-deck) on the device.
The archive includes `vnvault-deck` and the probe's small H.264 test frame.
The helper stages a private UMU launcher and both decoders, records package
versions and digests in `.deck-runtime/packages.txt` and activates them only
after verification. Keep this device-local directory out of distributed builds.

Run the following from a trusted checkout on the Deck, or transfer the test
script alongside the archive and its checksum. The test needs SteamOS, an
internet connection, KWin, Xwayland, D-Bus, xdotool, xwininfo and a working
render node. It uses a temporary home, prefix and virtual desktop under
`/tmp`. Close other resource-intensive workloads first.

```sh
bash tool/test-steamdeck.sh /path/to/vnvault-<version>-linux-x64.tar.gz
```

The test checks a linked runtime rejection and an interrupted setup, then
performs a real installation, moves the test bundle, verifies offline reuse
and checks the launcher's inherited paths. It opens the offline library with
simulated keyboard input, verifies both databases and closes cleanly. To also
verify a Windows command writes a file through UMU, pass two more arguments,
the path to a trusted GE-Proton build and an existing UMU Steam Runtime 3
directory. The test copies the runtime into its temporary home.

```sh
bash tool/test-steamdeck.sh /path/to/vnvault-<version>-linux-x64.tar.gz \
  /path/to/GE-Proton "$HOME/.local/share/umu/steamrt3"
```

These checks leave Steam unchanged. Test the physical controller and
Gaming Mode separately with the configured launcher.

### Linux streaming probe

The desktop workflow uploads a separate `vnvault-stream-probe-Linux-x64`
artifact. It includes the probe's own Linux archive and digest. To build
and check the same artifact locally, reuse the Linux build environment above.

```sh
bash tool/package-linux.sh --stream-probe
bash tool/test-linux-package.sh --stream-probe
```

Extract the workflow artifact or copy both output files from
`apps/stream_probe/build/packages` to the Deck. In the directory containing
the tarball, set `launcher` to the absolute path of the verified VNVault
bundle where you already ran `./vnvault-deck --setup`. Run the following
from Desktop Mode with a fresh destination.

```sh
launcher="$HOME/Applications/VNVault"
"$launcher/vnvault-deck" --check
sha256sum -c stream_probe-<version>-linux-x64.tar.gz.sha256
mkdir -m 700 probe
tar -xzf stream_probe-<version>-linux-x64.tar.gz -C probe
GST_PLUGIN_PATH_1_0="$launcher/.deck-runtime/plugins" ./probe/stream_probe
```

Select **Test hardware**, then **Test software**. Expect a colored test
pattern and at least three decoded frames for `vah264dec` and `avdec_h264`
respectively. Choose **Connect to Selkies** for the
[live checks](../apps/stream_probe/README.md). In Linux CI, `--check-software`
starts the software test automatically with a delay before the first packet
so Flutter paints the empty texture. It cannot certify hardware playback.

### Steam Deck handoff observer

For the isolated Windows to Deck fixture, put both Linux archives, their
checksums, `tool/observe-steamdeck.sh` and `tool/observe-markers.py` together in
one fresh user-owned directory on the Deck. Use the same prerequisites as
`test-steamdeck.sh` plus Python 3 and libX11. Prepare this directory once.

```sh
sha256sum -c vnvault-<version>-linux-x64.tar.gz.sha256
sha256sum -c stream_probe-<version>-linux-x64.tar.gz.sha256
mkdir -m 700 launcher probe
tar -xzf vnvault-<version>-linux-x64.tar.gz -C launcher
tar -xzf stream_probe-<version>-linux-x64.tar.gz -C probe
./launcher/vnvault-deck --setup
```

The handoff runner invokes `bash /absolute/path/observe-steamdeck.sh PORT`
over SSH with the dedicated Selkies port forwarded to Deck loopback. It
waits for `ready`, sends one short-lived grant over stdin, waits for
`observed` and sends `stop`. Keep this pipe private. Never pass a grant on
the command line. The helper uses an isolated virtual desktop with the
packaged probe at its default window size. It samples two pixels in the
synthetic fixture, checks the marker left by Windows, sends one Space
keypress and verifies the changed marker. It records no screenshots.
This check uses muted WebSocket playback and simulated keyboard input.

## Qualification

Check that GStreamer resolves hardware decoders on the target as described
in [gstreamer_flutter](../packages/gstreamer_flutter/README.md). A software
decoder check at build time provides no evidence of GPU acceleration.
Verify both transports, audio and controller input on the device. Follow
[private session checks](../docs/privacy.md) on disposable data before
relying on lock behavior. An archive and checksum alone do not demonstrate
that a device is supported.

# Desktop release bundles

Build from a clean checkout with Flutter 3.50.4 and the checked-in Pub lockfile.
Resolve dependencies **inside** `apps/vnvault` to generate the platform plugin
registrants. The scripts do this by default. The
[desktop workflow](../.github/workflows/desktop.yml) builds both x64 targets,
runs the launcher test suite and stores unsigned archives with SHA-256 files.
Only the app and the native dependencies copied by Flutter are packaged.

If several Flutter builds share a Pub cache, run `flutter pub get` in
`apps/vnvault`, then run `./tool/package-webrtc.ps1` from the repository root
in PowerShell 7 before packaging. It downloads and checks the
[libwebrtc release](https://github.com/webrtc-sdk/webrtc-build/releases/tag/m150.7871.10)
in an isolated temporary directory and sets `FLUTTER_WEBRTC_LIBWEBRTC_DIR`
in the current shell. The workflow always uses this step.

## Windows

Use Visual Studio's Desktop development with C++ workload. Install the matching
[GStreamer MSVC x64 runtime and development SDK](https://gstreamer.freedesktop.org/data/pkg/windows/1.26.11/msvc/).
Set `GSTREAMER_1_0_ROOT_MSVC_X86_64` to the SDK root and put the runtime's
`bin` directory on `PATH`. The hosted runner extracts digest-checked MSIs
into temporary storage. Run this from the repository root in PowerShell.

```powershell
./tool/package-windows.ps1
```

Check `apps/vnvault/build/packages/vnvault-windows-x64.zip` and its
`.sha256` file. Extract the entire archive, install the x64 Visual C++
runtime and GStreamer runtime on the target, and launch `vnvault.exe`.

## Linux

The [workflow](../.github/workflows/desktop.yml) lists Ubuntu 24.04 packages.
The build needs Clang, GTK 3 headers, CMake, Ninja, pkg-config, GStreamer
1.22 or newer with the base developer headers, the GStreamer tools, base,
good, bad and libav plugins. Run the script from the repository root.

```sh
bash tool/package-linux.sh
cd apps/vnvault/build/packages
sha256sum -c vnvault-linux-x64.tar.gz.sha256
```

Extract the archive in an empty directory, preserving permissions, and run
`./vnvault`. The target system needs compatible GTK and GStreamer shared
libraries and plugins. For SteamOS, test in Gaming Mode as well as desktop
mode. The package does not install host software or add a Steam shortcut.

## Qualification

Check that GStreamer resolves hardware decoders on the target as described
in [gstreamer_flutter](../packages/gstreamer_flutter/README.md). A software
decoder check at build time provides no evidence of GPU acceleration.
Verify both transports, audio and controller input on the device. Follow
[private session checks](../docs/privacy.md) on disposable data before
relying on lock behavior. An archive and checksum alone do not demonstrate
that a device is supported.

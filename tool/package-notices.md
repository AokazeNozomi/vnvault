# VNVault for Windows x64

Extract the complete ZIP. Run `bin/vnvault.exe`. Keep the adjacent `lib`
and `libexec` folders in the extraction directory. Windows may require the
Microsoft Visual C++ x64 Redistributable. GStreamer is bundled.

## Third-party software

This package uses dynamically linked, unmodified GStreamer 1.26.11 components
from the [MSVC x64 release](https://gstreamer.freedesktop.org/data/pkg/windows/1.26.11/msvc/).
The corresponding [Cerbero source and build recipes](https://gstreamer.freedesktop.org/data/pkg/src/1.26.11/cerbero-1.26.11.tar.gz)
have SHA-256 `0aaba7b31fc40db84f6a732efabd6084519e4ba9146b940ab7fed6ebc8191c35`.
See `licenses/package-runtime.json` for the included DLL and plugin list,
license text URLs and checksums. The accompanying license files retain
the terms of each component. You can replace the shared libraries with
compatible builds and debug those modifications under the applicable licenses.

| Components | License files under `licenses/` |
| --- | --- |
| GStreamer and its plugins | gstreamer.txt |
| FFmpeg 7.1 libraries used by the libav plugin | ffmpeg.txt, ffmpeg-notes.txt |
| GLib 2.80.5 and proxy-libintl 0.4 | glib.txt, proxy-libintl.txt |
| libffi 3.2.9999.3 and PCRE2 10.42 | libffi.txt, pcre2.txt |
| bzip2 1.0.8 and zlib 1.3.1 | bzip2.txt, zlib.txt |
| Opus 1.5.2 and Orc 0.4.41 | opus.txt, orc.txt |
| [libwebrtc m150.7871.10](https://github.com/webrtc-sdk/webrtc-build/releases/tag/m150.7871.10) | libwebrtc.txt, webrtc.txt, webrtc-source.txt, webrtc-patents.txt |

Flutter's aggregated notices are in `bin/data/flutter_assets/NOTICES.Z`.

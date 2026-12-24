#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../apps/vnvault"
if [[ $(uname -sm) != 'Linux x86_64' ]]; then
  echo 'Packaging requires Linux x86_64.' >&2
  exit 1
fi
pkg-config --exists gtk+-3.0 'gstreamer-1.0 >= 1.22' gstreamer-app-1.0 gstreamer-video-1.0
for element in appsrc appsink h264parse avdec_h264 opusdec videoconvert audioconvert audioresample; do
  gst-inspect-1.0 "$element" >/dev/null
done
flutter pub get --enforce-lockfile
flutter build linux --release --no-pub
bundle=build/linux/x64/release/bundle
for file in vnvault lib/libapp.so lib/libflutter_linux_gtk.so lib/libgstreamer_flutter_plugin.so lib/libflutter_webrtc_plugin.so lib/libwebrtc.so lib/libgamepads_linux_plugin.so data/icudtl.dat data/flutter_assets/AssetManifest.bin; do
  if [[ ! -s "$bundle/$file" ]]; then
    echo "Incomplete Linux bundle. Missing $file" >&2
    exit 1
  fi
done
test -x "$bundle/vnvault"
install -m 0755 ../../tool/prepare-prefix.sh "$bundle/prepare-prefix.sh"
# Resolve the complete dependency graph from the executable. Flutter's
# engine is already loaded by the time its plugins request it.
deps=$(env -u LD_LIBRARY_PATH ldd "$bundle/vnvault")
if grep -q 'not found' <<<"$deps"; then
  echo "$deps" >&2
  exit 1
fi
mkdir -p build/packages
tar -C "$bundle" -czf build/packages/vnvault-linux-x64.tar.gz .
cd build/packages
sha256sum vnvault-linux-x64.tar.gz | tee vnvault-linux-x64.tar.gz.sha256

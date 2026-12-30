#!/usr/bin/env bash
set -euo pipefail
case "$*" in
  '') app=vnvault ;;
  --stream-probe) app=stream_probe ;;
  *) echo "Usage: $0 [--stream-probe]" >&2; exit 2 ;;
esac
script_dir="$(cd "$(dirname "$0")" && pwd)"
ver="$(bash "$script_dir/release-version.sh")"
archive="$app-$ver-linux-x64.tar.gz"
cd "$script_dir/../apps/$app"
if [[ $(uname -sm) != 'Linux x86_64' ]]; then
  echo 'Packaging requires Linux x86_64.' >&2
  exit 1
fi
pkg-config --exists gtk+-3.0 'gstreamer-1.0 >= 1.22' gstreamer-app-1.0 \
  gstreamer-video-1.0 'gstreamer-codecparsers-1.0 >= 1.22'
for element in appsrc appsink h264parse avdec_h264 opusdec videoconvert audioconvert audioresample; do
  gst-inspect-1.0 "$element" >/dev/null
done
flutter pub get --enforce-lockfile
build_flags=()
if [[ $app == vnvault && ${GITHUB_SHA:-} =~ ^[0-9a-f]{40}$ ]]; then
  build_flags+=("--dart-define=VNV_REVISION=$GITHUB_SHA")
fi
flutter build linux --release --no-pub "${build_flags[@]}"
bundle=build/linux/x64/release/bundle
for file in "$app" lib/libapp.so lib/libflutter_linux_gtk.so lib/libgstreamer_flutter_plugin.so lib/libflutter_webrtc_plugin.so lib/libwebrtc.so lib/libgamepads_linux_plugin.so data/icudtl.dat data/flutter_assets/AssetManifest.bin; do
  if [[ ! -s "$bundle/$file" ]]; then
    echo "Incomplete Linux bundle. Missing $file" >&2
    exit 1
  fi
done
test -x "$bundle/$app"
if [[ $app == vnvault ]]; then
  supervisor="$PWD/$bundle/vnvault-supervisor"
  (cd ../vnvault_host && dart compile exe bin/local_game.dart -o "$supervisor")
  test -x "$supervisor"
  install -m 0755 ../../tool/prepare-prefix.sh "$bundle/prepare-prefix.sh"
  install -m 0755 ../../tool/vnvault-deck.sh "$bundle/vnvault-deck"
  install -m 0644 ../stream_probe/assets/bars.h264 "$bundle/deck-probe.h264"
  bash -n "$bundle/vnvault-deck"
else
  cmp assets/bars.h264 "$bundle/data/flutter_assets/assets/bars.h264"
fi
# Never redistribute a Deck's user-local installation or setup scratch space.
if compgen -G "$bundle/.deck-*" >/dev/null; then
  echo 'Package a fresh Linux bundle without local Deck files.' >&2
  exit 1
fi
# Resolve the complete dependency graph from the executable. Flutter's
# engine is already loaded by the time its plugins request it.
deps=$(env -u LD_LIBRARY_PATH ldd "$bundle/$app")
if grep -q 'not found' <<<"$deps"; then
  echo "$deps" >&2
  exit 1
fi
mkdir -p build/packages
tar -C "$bundle" -czf "build/packages/$archive" .
cd build/packages
sha256sum "$archive" | tee "$archive.sha256"

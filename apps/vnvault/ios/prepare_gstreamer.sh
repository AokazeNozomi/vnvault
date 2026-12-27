#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
file=gstreamer-1.28.10-xcframework.tar.xz
expected=2b6a37d8923712a549e029ed376438fc5bfd5a4ff929d365cc68c00ebdb59a36
work=$(mktemp -d)
trap 'rm -f "$work/$file"; rmdir "$work"' EXIT
fetch() {
  curl "$@" --fail --silent --show-error --location --retry 3 --retry-all-errors \
    "https://gstreamer.freedesktop.org/data/pkg/ios/1.28.10/$file" -o "$work/$file"
}
fetch -4 || fetch
echo "$expected  $work/$file" | shasum -a 256 --check
tar -xJf "$work/$file" -C Vendor 'GStreamer.xcframework'
test -f Vendor/GStreamer.xcframework/ios-arm64_x86_64-simulator/libGStreamer.a
test -f Vendor/GStreamer.xcframework/ios-arm64/libGStreamer.a

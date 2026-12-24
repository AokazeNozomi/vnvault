#!/bin/sh
# Build a single Linux worker from the pinned, unmodified QuickJS core.
set -eu
out=${1:?pass an absolute worker output path}
case "$out" in /*) ;; *) exit 2 ;; esac
root=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
release=quickjs-2026-06-04
curl --fail --silent --show-error --max-time 90 --proto '=https' \
  https://bellard.org/quickjs/$release.tar.xz -o src.tar.xz
echo 'b376e839b322978313d929fd20663b11ba58b75df5a46c126dd19ea2fa70ad2a  src.tar.xz' | sha256sum -c -
tar -xf src.tar.xz
cd "$release"
cc -O2 -fstack-protector-strong -fPIE -pie -Wl,-z,relro,-z,now -D_GNU_SOURCE \
  '-DCONFIG_VERSION="2026-06-04"' -I. "$root/worker.c" \
  quickjs.c dtoa.c libregexp.c libunicode.c cutils.c -lm -lpthread -o "$out"

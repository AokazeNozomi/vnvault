#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/../apps/vnvault"
root=$(mktemp -d /tmp/vnvault-mount-XXXXXXXX)
export XDG_RUNTIME_DIR="$root/runtime dir" VNV_STORAGE_ROOT="$root/encrypted"
mkdir -m 700 "$XDG_RUNTIME_DIR"
cleanup() {
  if mountpoint -q "$XDG_RUNTIME_DIR/vnvault/run"; then
    echo "Mount still active under $root. Inspect before cleanup." >&2
    exit 1
  fi
  rm -rf -- "$root"
}
trap cleanup EXIT
dart run tool/check_linux_sleep.dart
dart run tool/check_linux_mount.dart

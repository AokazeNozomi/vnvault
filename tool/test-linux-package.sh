#!/usr/bin/env bash
# GTK shows the launcher window only once Flutter has delivered its first frame.
set -euo pipefail
cd "$(dirname "$0")/../apps/vnvault/build/packages"
sha256sum -c vnvault-linux-x64.tar.gz.sha256
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
tar xzf vnvault-linux-x64.tar.gz -C "$root"
cd "$root"
mkdir -m 700 home
export HOME="$root/home" LIBGL_ALWAYS_SOFTWARE=1 GDK_BACKEND=x11
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME
xvfb-run -a -s '-screen 0 1280x800x24' dbus-run-session -- bash -euo pipefail <<'PROBE'
./vnvault >startup.log 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; cat startup.log' EXIT
for _ in {1..80}; do
  kill -0 "$pid" || exit 1
  if xwininfo -name VNVault 2>/dev/null | grep -F 'Map State: IsViewable'; then
    sleep 1
    kill -0 "$pid"
    if grep -E 'Unhandled Exception|Failed to initialize ShaderLibrary|FATAL:' startup.log; then
      exit 1
    fi
    exit 0
  fi
  sleep 0.25
done
echo 'The launcher never showed its first frame.' >&2
exit 1
PROBE

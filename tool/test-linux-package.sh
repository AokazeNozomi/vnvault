#!/usr/bin/env bash
# GTK shows the window only once Flutter has delivered its first frame.
set -euo pipefail
case "$*" in
  '') app=vnvault; title=VNVault ;;
  --stream-probe) app=stream_probe; title=stream_probe ;;
  *) echo "Usage: $0 [--stream-probe]" >&2; exit 2 ;;
esac
script_dir="$(cd "$(dirname "$0")" && pwd)"
ver="$(bash "$script_dir/release-version.sh")"
archive="$app-$ver-linux-x64.tar.gz"
cd "$script_dir/../apps/$app/build/packages"
sha256sum -c "$archive.sha256"
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
tar xzf "$archive" -C "$root"
cd "$root"
if [[ $app == vnvault ]]; then
  test -x ./vnvault-supervisor
  test -x ./vnvault-deck
  test -s ./deck-probe.h264
fi
mkdir -m 700 home
export HOME="$root/home" LIBGL_ALWAYS_SOFTWARE=1 GDK_BACKEND=x11
unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME
xvfb-run -a -s '-screen 0 1280x800x24' dbus-run-session -- bash -euo pipefail -s -- "$app" "$title" <<'PROBE'
args=()
if [[ $1 == stream_probe ]]; then args+=(--check-software); fi
"./$1" "${args[@]}" >startup.log 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true; wait "$pid" 2>/dev/null || true; cat startup.log' EXIT
for _ in {1..80}; do
  kill -0 "$pid" || exit 1
  if xwininfo -name "$2" 2>/dev/null | grep -F 'Map State: IsViewable'; then
    if [[ $1 == stream_probe ]] && ! grep -q 'avdec_h264 .* frames decoded' startup.log; then
      sleep 0.25
      continue
    fi
    sleep 1
    kill -0 "$pid"
    if grep -E 'Unhandled Exception|Failed to initialize ShaderLibrary|FATAL:' startup.log; then
      exit 1
    fi
    exit 0
  fi
  sleep 0.25
done
echo "$2 failed the first-frame or software playback check." >&2
exit 1
PROBE

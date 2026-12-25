#!/usr/bin/bash
# Private pipe protocol for the controlled Windows to Deck handoff fixture.
set +x
set -euo pipefail
umask 077
ulimit -c 0
if [[ $# != 1 || ! $1 =~ ^[1-9][0-9]{3,4}$ || $1 -lt 1024 || $1 -gt 65535 ]]; then
  echo 'Usage: observe-steamdeck.sh LOOPBACK_PORT' >&2
  exit 2
fi
export PORT="$1" OBSERVER PROBE
base=$(dirname -- "$(realpath -e -- "$0")")
OBSERVER="$base/observe-markers.py"
PROBE="$base/probe/stream_probe"
plugins="$base/launcher/.deck-runtime/plugins"
test -s "$OBSERVER"
test -x "$PROBE"
test -s "$plugins/libgstva.so"
test -s "$plugins/libgstlibav.so"

unset DISPLAY WAYLAND_DISPLAY XAUTHORITY DBUS_SESSION_BUS_ADDRESS XDG_STATE_HOME \
  XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME VNVAULT_PROBE_DIRECTORY
export BOX
BOX=$(mktemp -d /tmp/vnvault-observe.XXXXXXXX)
pid=''
cleanup() {
  set +e
  if [[ $pid ]]; then
    touch "$BOX/stop"
    # Release the session if the SSH pipe closed before a token arrived.
    printf '\n' >&4
    for _ in {1..20}; do
      kill -0 "$pid" 2>/dev/null || break
      sleep .1
    done
    kill "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null
  fi
  rm -rf -- "$BOX"
}
trap cleanup EXIT
cd "$BOX"
export HOME="$BOX/home" XDG_RUNTIME_DIR="$BOX/run" GDK_BACKEND=x11
export GST_PLUGIN_PATH_1_0="$plugins" GST_REGISTRY="$BOX/registry.bin"
mkdir -m700 "$HOME" "$XDG_RUNTIME_DIR"
mkfifo -m600 grant
exec 4<>grant

cat > session <<'SESSION'
#!/usr/bin/bash
set +x
set -euo pipefail
: "${DISPLAY:?Missing the private Xwayland display}"
"$PROBE" </dev/null >/dev/null 2>&1 &
app=$!
trap 'kill "$app" 2>/dev/null || true; wait "$app" || true' EXIT
for _ in {1..100}; do
  kill -0 "$app"
  if xwininfo -name stream_probe 2>/dev/null | grep -Fq 'Map State: IsViewable' &&
      [[ $(xdotool getactivewindow getwindowpid) == "$app" ]]; then break; fi
  sleep .2
done
id=$(xdotool getactivewindow)
[[ $(xdotool getwindowpid "$id") == "$app" ]]
click() {
  xdotool mousemove --window "$id" "$1" "$2" click 1
  sleep .35
}
# Only the local probe receives mouse events. Enable session-token mode and
# mute before connecting, then wait for the single-use grant over a FIFO.
sleep 1
click 642 335
click 470 680
sleep 1
click 555 216
xdotool type --delay 20 "ws://127.0.0.1:$PORT/api/websockets"
click 828 414
click 821 264
click 540 334
[[ $(xdotool getactivewindow getwindowpid) == "$app" ]]
touch "$BOX/ready"
IFS= read -r -t 600 token < "$BOX/grant"
[[ $token =~ ^[a-zA-Z0-9_-]{43}$ && $(xdotool getactivewindow) == "$id" ]]
printf '%s' "$token" | xdotool type --delay 10 --file /dev/stdin
unset token
xdotool key Return
python3 -I "$OBSERVER" "$id"
touch "$BOX/observed"
while [[ ! -f "$BOX/stop" ]]; do
  kill -0 "$app"
  sleep .1
done
[[ $(xdotool getactivewindow getwindowpid) == "$app" ]]
xdotool key alt+F4
wait "$app"
trap - EXIT
touch "$BOX/done"
SESSION
chmod 700 session
timeout 950 dbus-run-session -- kwin_wayland --virtual --width 1280 --height 800 \
  --xwayland --exit-with-session "$BOX/session" </dev/null 4>&- >/dev/null 2>&1 &
pid=$!
await_status() {
  for ((i=0; i<$2; i++)); do
    [[ ! -e "$BOX/$1" ]] || return 0
    kill -0 "$pid" 2>/dev/null || break
    sleep .1
  done
  echo "Deck observer did not reach $1" >&2
  exit 1
}

await_status ready 300
echo ready
IFS= read -r -t 560 grant
grant=${grant%$'\r'}
[[ $grant =~ ^[a-zA-Z0-9_-]{43}$ ]]
printf '%s\n' "$grant" >&4
unset grant
await_status observed 310
echo observed
IFS= read -r -t 275 end
[[ ${end%$'\r'} == stop ]]
touch stop
await_status 'done' 100
wait "$pid"
pid=''

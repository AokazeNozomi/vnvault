#!/usr/bin/bash
# Run on a Steam Deck against a trusted archive and its .sha256 sidecar.
set -euo pipefail
umask 077
[[ $# == 1 || $# == 3 ]] || {
  echo 'Usage: test-steamdeck.sh ARCHIVE [GE_PROTON_DIR STEAMRT3_DIR]' >&2
  exit 2
}
archive=$(realpath -e -- "$1")
read -r expected _ < "$archive.sha256"
[[ $expected =~ ^[0-9a-f]{64}$ && $(sha256sum < "$archive") == "$expected  -" ]] ||
  { echo 'Bad archive checksum' >&2; exit 1; }

root=$(mktemp -d /tmp/vnvault-check.XXXXXXXX)
trap 'rm -rf -- "$root"' EXIT
if [[ $# == 3 ]]; then
  export PROTONPATH
  PROTONPATH=$(realpath -e -- "$2")
  test -s "$PROTONPATH/files/share/default_pfx/drive_c/windows/system32/cmd.exe"
  test -x "$3/run"
  mkdir -p "$root/home/.local/share/umu"
  cp -a -- "$3/." "$root/home/.local/share/umu/steamrt3"
fi
unset DISPLAY WAYLAND_DISPLAY XAUTHORITY DBUS_SESSION_BUS_ADDRESS XDG_STATE_HOME \
  XDG_CONFIG_HOME XDG_DATA_HOME XDG_CACHE_HOME VNV_STORAGE_ROOT VNV_CRYPT_CTL
export HOME="$root/home" XDG_RUNTIME_DIR="$root/run" GDK_BACKEND=x11
mkdir -p "$HOME" "$XDG_RUNTIME_DIR" "$root/Deck test"
cd "$root/Deck test"
bsdtar -xf "$archive"
test -x ./vnvault-supervisor
# Refuse a redirect outside the bundle and do not publish incomplete runtime files.
ln -s "$root" .deck-runtime
if ./vnvault-deck --setup; then exit 1; fi
unlink .deck-runtime
if HTTPS_PROXY=http://127.0.0.1:1 NO_PROXY='' no_proxy='' https_proxy=http://127.0.0.1:1 \
    ./vnvault-deck --setup; then exit 1; fi
test ! -e .deck-runtime
./vnvault-deck --setup
./vnvault-deck --check
test -s .deck-runtime/packages.txt
# A second setup must run offline, even after the bundle moves.
mv -- "$root/Deck test" "$root/Relocated test"
cd "$root/Relocated test"
HTTPS_PROXY=http://127.0.0.1:1 NO_PROXY='' no_proxy='' https_proxy=http://127.0.0.1:1 \
  ./vnvault-deck --setup

cat > "$root/session" <<'TEST'
#!/usr/bin/bash
set -euo pipefail
: "${DISPLAY:?Missing isolated Xwayland display}"
./vnvault-deck > "$HOME/app.log" 2>&1 &
pid=$!
trap 'kill "$pid" 2>/dev/null || true' EXIT
for _ in {1..80}; do
  kill -0 "$pid"
  if xwininfo -name VNVault 2>/dev/null | grep -Fq 'Map State: IsViewable' &&
      [[ $(xdotool getactivewindow getwindowpid) == "$pid" ]]; then break; fi
  sleep .25
done
xwininfo -name VNVault | grep -F 'Map State: IsViewable'
[[ $(xdotool getactivewindow getwindowpid) == "$pid" ]]
grep -zFxq "GST_PLUGIN_PATH_1_0=$PWD/.deck-runtime/plugins" "/proc/$pid/environ"
runner_path=$(tr '\0' '\n' < "/proc/$pid/environ" | sed -n 's/^PATH=//p')
[[ $runner_path == "$PWD/.deck-runtime/bin:"* ]]
# Open offline from the initially focused address field. No token or server.
xdotool type --delay 35 'https://deck-probe.invalid'
xdotool key --delay 150 Tab Tab Tab Tab Return
data="$HOME/.local/share/dev.vnvault.vnvault"
for _ in {1..40}; do
  if [[ -s "$data/last-server" ]]; then break; fi
  sleep .25
done
grep -Fxq 'https://deck-probe.invalid/' "$data/last-server"
test -s "$data"/*/library.sqlite
test -s "$data"/*/work.sqlite
xdotool key alt+F4
wait "$pid"
trap - EXIT
if grep -E 'Unhandled Exception|Failed to initialize ShaderLibrary|FATAL:' "$HOME/app.log"; then exit 1; fi
if [[ -d $HOME/.local/share/umu/steamrt3 ]]; then
  export PATH="$runner_path" WINEPREFIX="$HOME/prefix" GAMEID=umu-default UMU_RUNTIME_UPDATE=0
  # Follow the launcher's pipe protocol. Leave stdin open while UMU runs.
  export LANG=ja_JP.UTF-8 LC_ALL=ja_JP.UTF-8
  coproc GAME {
    exec timeout 90 ./vnvault-supervisor umu-run \
      "$PROTONPATH/files/share/default_pfx/drive_c/windows/system32/cmd.exe" \
      /c 'echo VNVPROBE>C:\vnvtest.txt'
  }
  supervisor=$GAME_PID
  IFS= read -r ready <&"${GAME[0]}"
  [[ $ready == ready ]]
  IFS= read -r stopped <&"${GAME[0]}"
  [[ $stopped == stopped ]]
  wait "$supervisor"
  ./prepare-prefix.sh "$WINEPREFIX" --check
  grep -qx 'VNVPROBE' < <(tr -d '\r' < "$WINEPREFIX/drive_c/vnvtest.txt")
  echo 'Verified GE-Proton file write in disposable prefix'
fi
touch "$HOME/passed"
TEST
chmod 700 "$root/session"
timeout 150 dbus-run-session -- kwin_wayland --virtual --width 1280 --height 800 \
  --xwayland --exit-with-session "$root/session" > "$root/session.log" 2>&1 || {
    tail -30 "$root/session.log" >&2
    exit 1
  }
if [[ ! -f "$HOME/passed" ]]; then
  tail -30 "$root/session.log" >&2
  exit 1
fi
if [[ $# == 3 ]]; then grep -F 'Verified GE-Proton' "$root/session.log"; fi
echo 'Steam Deck setup, decoder probes, offline library and clean exit passed.'

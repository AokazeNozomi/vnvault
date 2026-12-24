#!/usr/bin/bash
# Install codecs and UMU beside an extracted launcher. Never install OS packages.
set -euo pipefail
umask 077
fail() { echo "VNVault: $*" >&2; exit 1; }
bundle=$(dirname -- "$(realpath -e -- "$0")")
runtime="$bundle/.deck-runtime"
if [[ $EUID == 0 || $(uname -sm) != "Linux x86_64" ]] || ! grep -qx 'ID=steamos' /etc/os-release; then
  fail "Run on SteamOS x64 as your normal user."
fi
[[ -O $bundle && -x $bundle/vnvault && -s $bundle/deck-probe.h264 && $bundle != *:* ]] ||
  fail "Use a complete, user-owned VNVault bundle without colons in its path."
case "${bundle,,}/" in
  */steamapps/*|*/.steam/*|*/steam/*|*/compatdata/*) fail "Extract outside Steam's directories." ;;
esac
[[ ! -L $runtime ]] || fail "Refusing a linked runtime directory."

use_runtime() {
  [[ -x $1/bin/umu-run && -s $1/plugins/libgstva.so && -s $1/plugins/libgstlibav.so ]] ||
    fail "Missing runtime. Run ./vnvault-deck --setup in a fresh bundle."
  export PATH="$1/bin:$PATH"
  # Keep local plugin resolution in this process tree. Leave the system scan enabled.
  unset GST_PLUGIN_PATH GST_PLUGIN_SYSTEM_PATH GST_PLUGIN_SYSTEM_PATH_1_0
  export GST_PLUGIN_PATH_1_0="$1/plugins"
}

case "${1:-}" in
  --check|--setup) [[ $# == 1 ]] || fail "Expected exactly one option." ;;
  *)
    use_runtime "$runtime"
    exec "$bundle/vnvault" "$@"
    ;;
esac

# Setup and diagnostics use OS tools, never an executable from the game's directory.
export PATH=/usr/bin
work=$(mktemp -d "$bundle/.deck-setup.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
export GST_REGISTRY_1_0="$work/registry.bin" GST_REGISTRY="$work/registry.bin"
cd "$work"

install_runtime() {
  # Trust the installed SteamOS keyring and read the local repository metadata.
  # -Sp prints a transaction, without refreshing a database or installing files.
  mkdir -m 700 signing stage stage/bin stage/plugins
  gpg --batch --no-options --homedir "$work/signing" --dearmor \
    < /usr/share/pacman/keyrings/holo.gpg > signing/holo.gpg
  pacman -Sp --print-format '%n %v %s %l %h %g' gst-plugin-va gst-libav umu-launcher > packages
  local name version size url hash signature plugin python gst
  python=$(python3 -I -c 'import sys; print("python%d.%d" % sys.version_info[:2])')
  gst=$(pacman -Q gstreamer)
  while read -r name version size url hash signature; do
    case "$name" in
      gst-plugin-va) plugin=libgstva.so ;;
      gst-libav) plugin=libgstlibav.so ;;
      umu-launcher|python-six|python-xlib|python-xxhash|python-pyzstd|python-cbor2) plugin='' ;;
      *) fail "Unexpected dependency $name. Review the SteamOS package set." ;;
    esac
    [[ ! $plugin || $gst == "gstreamer $version" ]] || fail "GStreamer package version mismatch."
    [[ $url == https://steamdeck-packages.steamos.cloud/archlinux-mirror/*/"$name"-*.pkg.tar.zst &&
       $size =~ ^[1-9][0-9]{0,7}$ && $hash =~ ^[[:xdigit:]]{64}$ ]] ||
      fail "Unexpected package metadata for $name."
    echo "Checking $name $version"
    curl --disable --proto '=https' --fail --show-error --silent --location \
      --max-time 90 --max-filesize "$size" --output package.zst "$url"
    printf '%s  package.zst\n' "$hash" | sha256sum --check --status || fail "$name checksum mismatch."
    printf '%s' "$signature" | base64 -d > package.sig
    gpgv --homedir "$work/signing" --keyring "$work/signing/holo.gpg" \
      package.sig package.zst || fail "Invalid SteamOS signature for $name."
    if [[ $plugin ]]; then
      bsdtar -xOf package.zst "usr/lib/gstreamer-1.0/$plugin" > "stage/plugins/$plugin"
    else
      bsdtar -xf package.zst -C stage "usr/lib/$python/site-packages/"
    fi
    printf '%s %s %s\n' "$name" "$version" "$hash" >> stage/packages.txt
  done < packages

  # Only UMU receives the private Python import path. GameRuntime passes PATH
  # through to setsid but intentionally drops the parent's Python environment.
  cat > stage/bin/umu-run <<'RUNNER'
#!/usr/bin/bash
set -eu
root=$(dirname -- "$(dirname -- "$(realpath -e -- "$0")")")
sites=("$root"/usr/lib/python*/site-packages)
export PYTHONPATH="${sites[0]}"
exec /usr/bin/python3 -BsP -m umu "$@"
RUNNER
  chmod 700 stage/bin/umu-run
}

verify_runtime() {
  use_runtime "$1"
  umu-run --version
  local element details bytes
  for element in appsrc appsink h264parse videoconvert opusdec audioconvert audioresample autoaudiosink; do
    gst-inspect-1.0 "$element" >/dev/null || fail "Missing GStreamer element $element."
  done
  for element in avdec_h264 vah264dec; do
    details=$(gst-inspect-1.0 "$element") || fail "Missing decoder $element."
    [[ $details == *"$1/plugins/"* ]] || fail "$element did not resolve from this bundle."
    bytes=$(timeout 20 gst-launch-1.0 -q fdsrc fd=0 '!' h264parse '!' "$element" \
      '!' videoconvert '!' video/x-raw,format=RGBA '!' fdsink fd=1 \
      < "$bundle/deck-probe.h264" | wc -c)
    [[ $bytes == 4096000 ]] || fail "$element did not decode a 1280x800 RGBA frame."
    echo "Verified $element at 1280x800"
  done
}

if [[ $1 == --setup && ! -e $runtime ]]; then
  install_runtime
  verify_runtime "$work/stage"
  mv -nT -- "$work/stage" "$runtime"
  [[ ! -e $work/stage ]] || fail "Another setup already created the runtime."
  echo "Setup complete. Launch ./vnvault-deck"
else
  verify_runtime "$runtime"
fi

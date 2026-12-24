#!/usr/bin/env bash
set -euo pipefail
setup="$(dirname "$0")/prepare-prefix.sh"
root=$(mktemp -d)
trap 'rm -rf -- "$root"' EXIT
prefix="$root/game"
mkdir -p "$prefix/drive_c/windows/Fonts"
touch "$prefix/system.reg" "$root/fixture.ttf"
bash "$setup" "$prefix" --check
bash "$setup" "$prefix" --font "$root/fixture.ttf"
test -f "$prefix/drive_c/windows/Fonts/fixture.ttf"
if bash "$setup" "$prefix" --font "$root/fixture.ttf"; then exit 1; fi
if bash "$setup" "$prefix" --wine-verb unknown; then exit 1; fi
mkdir -p "$root/steamapps"
ln -s "$prefix" "$root/linked"
if bash "$setup" "$root/linked" --check; then exit 1; fi
if bash "$setup" "$root/steamapps" --check; then exit 1; fi
echo "Prefix tests passed"

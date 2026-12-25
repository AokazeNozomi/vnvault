#!/usr/bin/env bash
# Run only through test-reviewed-patch.ps1 in its isolated Wine container.
set -euo pipefail
[[ -e /.dockerenv && $PWD == /tmp/check && $DISPLAY == :* && $HOME == "$PWD/home" ]]
export TMPDIR="$PWD/work" WINEPREFIX="$PWD/unused" VNV_TEST_CALLER=not-inherited
mkdir -p work review base/{Data,Saves,userdata/Startup}
printf vnvault-test-only >base/game.exe
printf before >base/Data/story.txt
printf unchanged >base/Data/keep.txt
for file in Saves/slot.txt userdata/Startup/test.txt slot.sav .private; do
  printf excluded >"base/$file"
done
cp -r base original
chmod -R a-w base
digest=$(sha256sum fixture.exe | cut -d' ' -f1)
game=$(sha256sum base/game.exe | cut -d' ' -f1)
# Some Wine packages report missing 32-bit support on stderr. The fixture
# targets x64. Preserve full Wine diagnostics in result.log on failure.
version=$(wine --version 2>/dev/null)
echo "$version, x64 fixture SHA-256 $digest"

prepare() {
  ./prepare_patch --reviewed "$PWD/base/game.exe" "$PWD/fixture.exe" "$1" "$PWD/review/english"
}

clean() {
  diff -r original base
  [[ ! -e $WINEPREFIX && -z $(find work home -mindepth 1 -print -quit) ]]
  [[ -z $(find review -name '.vnvault-review-*' -print -quit) ]]
}

trap 'cat result.log >&2' ERR
status=0
./prepare_patch "$PWD/base/game.exe" "$PWD/fixture.exe" "$digest" "$PWD/review/english" \
  >result.log 2>&1 || status=$?
[[ $status == 64 && -z $(ls -A review) ]]
clean
echo 'Declined to run without explicit review.'

if prepare "$(printf '%064d' 0)" >result.log 2>&1; then exit 1; fi
grep -F 'Installer digest mismatch' result.log >/dev/null
[[ -z $(ls -A review) ]]
clean
echo 'Rejected a mismatched digest without publishing or retaining a prefix.'

for reply in cancel yes; do
  prepare "$digest" >result.log 2>&1 &
  cli=$!
  visible=false
  for _ in {1..600}; do
    if ! kill -0 "$cli" 2>/dev/null; then break; fi
    if xwininfo -name 'VNVault patch test fixture' 2>/dev/null |
        grep -F 'Map State: IsViewable' >/dev/null; then
      visible=true
      break
    fi
    sleep 0.1
  done
  if [[ $visible != true ]]; then
    cat result.log >&2
    echo 'The fixture dialog did not appear on the private display.' >&2
    exit 1
  fi
  targets=(work/vnvault-review-*/prefix/drive_c/VNVault)
  [[ ${#targets[@]} == 1 && -d ${targets[0]} ]]
  printf %s "$reply" >"${targets[0]}/answer.txt"
  status=0
  wait "$cli" || status=$?
  clean
  if [[ $reply == cancel ]]; then
    [[ $status != 0 && -z $(ls -A review) ]]
    grep -F 'Installer did not finish successfully' result.log >/dev/null
    echo 'Cancelled the visible test dialog. Source unchanged and scratch removed.'
  else
    [[ $status == 0 ]]
  fi
done

mkdir -p expected/english/english-overlay/Data
printf approved >expected/english/english-overlay/Data/story.txt
printf after-parent-exit >expected/english/english-overlay/Data/child.txt
printf '{"requires":{"game.exe":"%s"},"layers":["english-overlay"]}' "$game" \
  >expected/english/english.vvpatch
diff -r expected review
echo "Confirmed the visible test dialog. Verified the child writes and exact recipe for $game."
echo 'Source unchanged. No save, startup file, caller environment or prefix was carried over.'

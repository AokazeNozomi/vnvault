#!/usr/bin/env bash
set -euo pipefail

no_pub=false
if (( $# == 0 )); then
  :
elif (( $# == 1 )) && [[ $1 == '--no-pub' ]]; then
  no_pub=true
else
  echo "Usage: $0 [--no-pub]" >&2
  exit 2
fi

if [[ $(uname -s) != 'Darwin' ]]; then
  echo 'Packaging requires macOS.' >&2
  exit 1
fi

script_dir="$(cd "$(dirname "$0")" && pwd)"
ver="$(bash "$script_dir/release-version.sh")"
cd "$script_dir/../apps/vnvault"

if [[ $no_pub == false ]]; then
  flutter pub get --enforce-lockfile --no-example
fi

if [[ ! -f ios/Vendor/GStreamer.xcframework/ios-arm64/libGStreamer.a ]]; then
  bash ios/prepare_gstreamer.sh
fi

build_flags=(--release --no-codesign --no-pub)
if [[ ${GITHUB_SHA:-} =~ ^[0-9a-f]{40}$ ]]; then
  build_flags+=("--dart-define=VNV_REVISION=$GITHUB_SHA")
fi

flutter build ios "${build_flags[@]}"

app=build/ios/iphoneos/Runner.app
for file in \
  "$app/Runner" \
  "$app/Info.plist" \
  "$app/Frameworks/App.framework/App" \
  "$app/Frameworks/Flutter.framework/Flutter"; do
  if [[ ! -s "$file" ]]; then
    echo "Incomplete iOS bundle. Missing $file" >&2
    exit 1
  fi
done
test -x "$app/Runner"

archs="$(lipo -archs "$app/Runner")"
if [[ "$archs" != 'arm64' ]]; then
  echo "Unexpected iOS architecture(s): $archs (expected arm64)" >&2
  exit 1
fi

binary_info="$(file "$app/Runner")"
if [[ "$binary_info" != *'Mach-O 64-bit executable arm64'* ]]; then
  echo "Unexpected iOS binary format: $binary_info" >&2
  exit 1
fi

build_platform="$(xcrun vtool -show-build "$app/Runner")"
if ! grep -Eq 'platform[[:space:]]+(IOS|2)([[:space:]]|$)' <<<"$build_platform"; then
  echo "Expected device PLATFORM_IOS binary, got:" >&2
  echo "$build_platform" >&2
  exit 1
fi

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

mkdir -p "$work/Payload"
ditto "$app" "$work/Payload/Runner.app"
find "$work/Payload" -name '.DS_Store' -delete

ipa_name="vnvault-$ver-ios-arm64-unsigned.ipa"
(cd "$work" && zip -qry "$ipa_name" Payload)

unzip -tq "$work/$ipa_name"
entries="$(unzip -Z1 "$work/$ipa_name")"
for required in \
  'Payload/Runner.app/Info.plist' \
  'Payload/Runner.app/Runner' \
  'Payload/Runner.app/Frameworks/App.framework/App' \
  'Payload/Runner.app/Frameworks/Flutter.framework/Flutter'; do
  if ! grep -Fxq "$required" <<<"$entries"; then
    echo "IPA archive missing required entry: $required" >&2
    exit 1
  fi
done

mkdir -p build/packages
mv -f "$work/$ipa_name" "build/packages/$ipa_name"
cd build/packages
shasum -a 256 "$ipa_name" | tee "$ipa_name.sha256"
shasum -a 256 -c "$ipa_name.sha256"

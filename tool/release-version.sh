#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
pubspec="$repo_root/apps/vnvault/pubspec.yaml"

if [[ ! -f "$pubspec" ]]; then
  echo "Missing pubspec: $pubspec" >&2
  exit 1
fi

raw="$(awk '
  {
    sub(/\r$/, "")
    if ($0 ~ /^[[:space:]]*version[[:space:]]*:/) {
      sub(/^[[:space:]]*version[[:space:]]*:[[:space:]]*/, "")
      sub(/[[:space:]]*#.*$/, "")
      sub(/[[:space:]]+$/, "")
      print
      exit
    }
  }
' "$pubspec")"

ver="${raw%%+*}"
semver_re='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$'
if [[ -z "$ver" || ! "$ver" =~ $semver_re ]]; then
  echo "Invalid or missing version in $pubspec: ${raw:-<empty>}" >&2
  exit 1
fi

printf '%s\n' "$ver"

#!/usr/bin/env bash
# Explicit, operator-run setup for a dedicated, initialized game prefix.
set -euo pipefail
usage() {
  echo 'Usage: prepare-prefix.sh /absolute/prefix [--check] [--font /absolute/file.ttf] [--wine-verb quartz|lavfilters|wmp9]' >&2
  exit 2
}
[[ $# -gt 0 && $1 == /* && $1 != / ]] || usage
prefix=$(realpath -e -- "$1")
case "${prefix,,}/" in */steamapps/*|*/.steam/*|*/compatdata/*) usage ;; esac
[[ "$prefix" == "$1" && -f "$prefix/system.reg" && -d "$prefix/drive_c" ]] || {
  echo "Use the canonical path of an existing game prefix." >&2
  exit 1
}
shift
export WINEPREFIX="$prefix"
umask 077
if [[ $# -eq 0 ]]; then set -- --check; fi
while [[ $# -gt 0 ]]; do
  case "$1" in
    --check)
      for cmd in wine umu-run gamescope winetricks; do
        if command -v "$cmd" >/dev/null; then echo "$cmd available"; else echo "$cmd unavailable"; fi
      done
      if locale -a | grep -Eix 'ja_JP\.(utf8|utf-8)' >/dev/null; then
        echo "Japanese UTF-8 locale available"
      else
        echo "Japanese UTF-8 locale unavailable in this environment"
      fi
      if command -v fc-list >/dev/null && [[ -n "$(fc-list :lang=ja family)" ]]; then
        echo "Japanese fonts available to fontconfig"
      else
        echo "Check Japanese font coverage in this prefix"
      fi
      shift
      ;;
    --font)
      [[ $# -ge 2 && $2 == /* && -f $2 && ! -L $2 ]] || usage
      case "${2,,}" in *.ttf|*.otf|*.ttc) ;; *) usage ;; esac
      fonts="$prefix/drive_c/windows/Fonts"
      [[ "$(realpath -e -- "$fonts")" == "$fonts" && -d "$fonts" ]] || exit 1
      destination="$fonts/$(basename -- "$2")"
      [[ ! -e $destination && ! -L $destination ]] || {
        echo "Refusing to replace an installed font" >&2
        exit 1
      }
      cp --no-clobber -- "$2" "$destination"
      shift 2
      ;;
    --wine-verb)
      [[ $# -ge 2 ]] || usage
      case "$2" in quartz|lavfilters|wmp9) ;; *) usage ;; esac
      [[ ! -f "$prefix/../compatibilitytool.vdf" && ! -f "$prefix/../version" ]] || {
        echo "Use the matching Proton tooling for Proton-managed prefixes" >&2
        exit 1
      }
      winetricks "$2"
      shift 2
      ;;
    *) usage ;;
  esac
done

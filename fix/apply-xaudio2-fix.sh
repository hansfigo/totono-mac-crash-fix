#!/usr/bin/env bash
# apply-xaudio2-fix.sh
#
# The actual fix for the Totono "Call God" scene crash on Apple Silicon.
#
# Wine's bundled FAudio (its open-source XAudio2 reimplementation, shipped as
# xaudio2_7.dll) overflows a decode buffer during that scene and page-faults.
# Instead of patching FAudio, this replaces it with GENUINE Microsoft XAudio2 /
# XACT in the game's BridgePlay/Wine prefix and tells the loader to prefer the
# native DLLs. FAudio is no longer on the audio path, so the bug can't fire.
# This is the macOS/BridgePlay equivalent of Linux's `winetricks xact`.
#
# See ../README.md and ../JOURNEY.md (Act 8) for the full story.
#
# Usage:
#   ./apply-xaudio2-fix.sh [--redist PATH] [--prefix PATH]
#   ./apply-xaudio2-fix.sh --revert [--prefix PATH]
#
# You must supply Microsoft's DirectX End-User Runtime redist yourself — this
# project does not and cannot redistribute Microsoft's DLLs. Download
# "directx_Jun2010_redist.exe" from Microsoft, then either drop it in ~/Downloads
# or pass it with --redist. Official URL (subject to change):
#   https://www.microsoft.com/en-us/download/details.aspx?id=8109
#
# Requires: cabextract  (brew install cabextract)
set -euo pipefail

APPID=1293820
STEAM="$HOME/Library/Application Support/Steam"
PREFIX="$STEAM/steamapps/compatdata/$APPID/pfx"
REDIST=""
MODE=install

# The four DLLs that make up the native XACT/XAudio2 runtime. The first is the
# one that matters for this crash; the rest are installed so XAudio2 can actually
# initialize (a lone native xaudio2_7 fails to init — see JOURNEY Act 5 vs 8).
DLLS=(xaudio2_7 xactengine3_7 x3daudio1_7 xapofx1_5)

while [ $# -gt 0 ]; do
  case "$1" in
    --redist) REDIST="$2"; shift 2 ;;
    --prefix) PREFIX="$2"; shift 2 ;;
    --revert|-r) MODE=revert; shift ;;
    -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

SW="$PREFIX/drive_c/windows/syswow64"
[ -d "$SW" ] || { echo "!! prefix syswow64 not found: $SW" >&2
                  echo "   launch Totono via BridgePlay once to create the prefix, or pass --prefix" >&2
                  exit 1; }

# Find BridgePlay's CrossOver wine (used only to write the registry overrides).
find_wine() {
  local e
  for e in "$HOME/Library/Application Support/bridgeplay/engines/"WineCX*.app; do
    [ -x "$e/Contents/SharedSupport/CrossOver/bin/wine" ] && {
      echo "$e/Contents/SharedSupport/CrossOver"; return 0; }
  done
  return 1
}

revert() {
  echo "== revert: restore FAudio builtin =="
  if [ -f "$SW/xaudio2_7.dll.faudio-builtin" ]; then
    cp -p "$SW/xaudio2_7.dll.faudio-builtin" "$SW/xaudio2_7.dll"
    echo "   restored builtin xaudio2_7.dll from backup"
  else
    echo "   (no backup found; leaving xaudio2_7.dll as-is)"
  fi
  local CX; if CX="$(find_wine)"; then
    export WINEPREFIX="$PREFIX" WINEDEBUG=-all
    for d in "${DLLS[@]}"; do
      "$CX/bin/wine" reg delete 'HKEY_CURRENT_USER\Software\Wine\DllOverrides' \
        /v "$d" /f >/dev/null 2>&1 || true
    done
    "$CX/bin/wineserver" -w 2>/dev/null || true
    echo "   removed DllOverrides for: ${DLLS[*]}"
  else
    echo "   (CrossOver wine not found; remove the DllOverrides manually)"
  fi
  echo "== done. Builtin FAudio is active again. =="
}

install() {
  command -v cabextract >/dev/null 2>&1 || {
    echo "!! cabextract not found — brew install cabextract" >&2; exit 1; }

  # Locate the Microsoft redist.
  if [ -z "$REDIST" ]; then
    for c in "$HOME/Downloads/directx_Jun2010_redist.exe" \
             "$HOME/Downloads/directx_jun2010_redist.exe"; do
      [ -f "$c" ] && { REDIST="$c"; break; }
    done
  fi
  [ -n "$REDIST" ] && [ -f "$REDIST" ] || {
    echo "!! DirectX redist not found." >&2
    echo "   Download directx_Jun2010_redist.exe from Microsoft and pass --redist PATH" >&2
    echo "   https://www.microsoft.com/en-us/download/details.aspx?id=8109" >&2
    exit 1; }
  echo "== install native XAudio2/XACT =="
  echo "   prefix: $PREFIX"
  echo "   redist: $REDIST"

  # Extract the native 32-bit DLLs into a scratch dir.
  WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
  cabextract -q -d "$WORK" "$REDIST" >/dev/null
  for cab in Jun2010_XACT_x86.cab Jun2010_XAudio_x86.cab Feb2010_X3DAudio_x86.cab; do
    [ -f "$WORK/$cab" ] || { echo "!! missing $cab in redist (wrong file?)" >&2; exit 1; }
    cabextract -q -d "$WORK/dlls" "$WORK/$cab" >/dev/null
  done

  # Map extracted (mixed-case) names -> lowercase loader names.
  declare -A SRC=(
    [xaudio2_7]=XAudio2_7.dll
    [xactengine3_7]=xactengine3_7.dll
    [x3daudio1_7]=X3DAudio1_7.dll
    [xapofx1_5]=XAPOFX1_5.dll
  )

  # Back up the builtin FAudio xaudio2_7 once, then install natives.
  [ -f "$SW/xaudio2_7.dll" ] && cp -n "$SW/xaudio2_7.dll" "$SW/xaudio2_7.dll.faudio-builtin" \
    && echo "   backed up builtin FAudio -> xaudio2_7.dll.faudio-builtin"
  for d in "${DLLS[@]}"; do
    src="$WORK/dlls/${SRC[$d]}"
    [ -f "$src" ] || { echo "!! extracted DLL missing: ${SRC[$d]}" >&2; exit 1; }
    cp "$src" "$SW/$d.dll"
    echo "   installed $d.dll ($(stat -f%z "$SW/$d.dll") bytes)"
  done

  # Prefer the native DLLs over the builtin ones.
  CX="$(find_wine)" || { echo "!! CrossOver wine not found; set the overrides manually" >&2; exit 1; }
  export WINEPREFIX="$PREFIX" WINEDEBUG=-all
  for d in "${DLLS[@]}"; do
    "$CX/bin/wine" reg add 'HKEY_CURRENT_USER\Software\Wine\DllOverrides' \
      /v "$d" /d "native,builtin" /f >/dev/null 2>&1
  done
  "$CX/bin/wineserver" -w 2>/dev/null || true
  echo "   set DllOverrides = native,builtin for: ${DLLS[*]}"
  echo "== done. Launch Totono via BridgePlay and play through the Call God scene. =="
  echo "   If audio is totally silent instead, run with --revert and see JOURNEY Act 5/8."
}

case "$MODE" in
  revert) revert ;;
  *)      install ;;
esac

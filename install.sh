#!/usr/bin/env bash
# Install the patched DXVK DLLs into BridgePlay and point Totono at the dxvk backend.
#   ./install.sh           install patched DLLs + set gamefix BACKEND=dxvk
#   ./install.sh --revert   restore the original DLLs from backup
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD="$ROOT/build-win32"
BK="$ROOT/backups"

# BridgePlay's shared DXVK backend (32-bit). NOTE: shared across all DXVK games;
# our patch only changes behaviour when transform feedback is missing, so other
# games are unaffected. (TODO: per-game install.)
BACKEND_DIR="$HOME/Library/Application Support/bridgeplay/engines/WineCX 11.17.app/Contents/SharedSupport/CrossOver/lib/notproton-backends/dxvk/i386-windows"
GAMEFIX="$HOME/Library/Application Support/bridgeplay/gamefixes/1293820.conf"
APPID=1293820

DLLS=(d3d11.dll d3d10core.dll)

revert() {
  echo "== revert =="
  local n=0
  for d in "${DLLS[@]}"; do
    if [ -f "$BK/$d" ]; then
      cp -p "$BK/$d" "$BACKEND_DIR/$d"
      codesign --remove-signature "$BACKEND_DIR/$d" 2>/dev/null || true
      codesign -s - -f "$BACKEND_DIR/$d" 2>/dev/null || true
      echo "   restored $d"
      n=$((n+1))
    fi
  done
  [ "$n" = 0 ] && echo "   (no backups found in $BK)"
  echo "   gamefix left as-is: $GAMEFIX"
  echo "== done =="
}

install() {
  echo "== install patched DXVK =="
  [ -d "$BACKEND_DIR" ] || { echo "!! BridgePlay DXVK backend not found:"; echo "   $BACKEND_DIR"; exit 1; }
  [ -f "$BUILD/src/d3d11/d3d11.dll" ] || { echo "!! build output missing — run ./build.sh first"; exit 1; }

  mkdir -p "$BK"
  # 1. back up originals once (never overwrite an existing backup)
  for d in "${DLLS[@]}"; do
    if [ -f "$BACKEND_DIR/$d" ] && [ ! -f "$BK/$d" ]; then
      cp -p "$BACKEND_DIR/$d" "$BK/$d"; echo "   backed up $d -> backups/"
    fi
  done

  # 2. copy patched DLLs in, re-sign ad-hoc (Wine on macOS needs a valid sig)
  cp -p "$BUILD/src/d3d11/d3d11.dll"      "$BACKEND_DIR/d3d11.dll";      echo "   installed d3d11.dll"
  if [ -f "$BUILD/src/d3d10/d3d10core.dll" ]; then
    cp -p "$BUILD/src/d3d10/d3d10core.dll" "$BACKEND_DIR/d3d10core.dll"; echo "   installed d3d10core.dll"
  fi
  for d in "${DLLS[@]}"; do
    [ -f "$BACKEND_DIR/$d" ] || continue
    codesign --remove-signature "$BACKEND_DIR/$d" 2>/dev/null || true
    codesign -s - -f "$BACKEND_DIR/$d" 2>/dev/null || true
  done

  # 3. point Totono at dxvk
  mkdir -p "$(dirname "$GAMEFIX")"
  cat > "$GAMEFIX" <<EOF
# YOU and ME and HER - A Love Story / Totono ($APPID)
# Patched DXVK 1.10.3 (Totono Apple Silicon fix): CreateGeometryShaderWithStreamOutput
# degrades gracefully instead of returning null when transform feedback is absent.
BACKEND=dxvk
EOF
  echo "   gamefix set: BACKEND=dxvk  ($GAMEFIX)"
  echo "== done. Launch Totono via BridgePlay and load the Aoi \"God\" scene to test. =="
}

case "${1:-}" in
  --revert|-r) revert ;;
  *)           install ;;
esac

#!/usr/bin/env bash
# Install the patched DXVK DLLs into BridgePlay and point Totono at the dxvk backend.
#   ./install.sh           install patched DLLs + set gamefix BACKEND=dxvk
#   ./install.sh --revert   restore the original DLLs from backup
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD="$ROOT/build-win32"
BK="$ROOT/backups"

# BridgePlay keeps TWO copies of the 32-bit DXVK backend — the downloaded
# "engine" bundle and the active "runner". The runner is what actually loads at
# launch, so both must be patched. NOTE: shared across all DXVK games; our patch
# only changes behaviour when transform feedback is missing, so other games are
# unaffected. (TODO: per-game install.)
BP="$HOME/Library/Application Support/bridgeplay"
BACKEND_DIRS=(
  "$BP/runners/crossover-winecx-11.17/CrossOver/lib/notproton-backends/dxvk/i386-windows"
  "$BP/engines/WineCX 11.17.app/Contents/SharedSupport/CrossOver/lib/notproton-backends/dxvk/i386-windows"
)
GAMEFIX="$BP/gamefixes/1293820.conf"
APPID=1293820

DLLS=(d3d11.dll d3d10core.dll)

STOCK="$BK/stock"   # canonical pristine DLLs

resign() {
  codesign --remove-signature "$1" 2>/dev/null || true
  codesign -s - -f "$1" 2>/dev/null || true
}

# Heuristic: a pristine BridgePlay DXVK d3d11.dll carries the "-async" version
# string; our build does not. Used so we never back up an already-patched DLL.
is_stock() { strings -a "$1" 2>/dev/null | grep -q "async"; }

revert() {
  echo "== revert =="
  [ -f "$STOCK/d3d11.dll" ] || { echo "!! no stock backup at $STOCK — cannot revert"; exit 1; }
  for dir in "${BACKEND_DIRS[@]}"; do
    [ -d "$dir" ] || continue
    for d in "${DLLS[@]}"; do
      [ -f "$STOCK/$d" ] || continue
      cp -p "$STOCK/$d" "$dir/$d"; resign "$dir/$d"
      echo "   restored $d -> ${dir##*/notproton-backends/}"
    done
  done
  echo "   gamefix left as-is: $GAMEFIX"
  echo "== done =="
}

install() {
  echo "== install patched DXVK =="
  [ -f "$BUILD/src/d3d11/d3d11.dll" ] || { echo "!! build output missing — run ./build.sh first"; exit 1; }

  # 1. capture canonical stock DLLs once, from whichever dir still holds them
  mkdir -p "$STOCK"
  for d in "${DLLS[@]}"; do
    [ -f "$STOCK/$d" ] && continue
    for dir in "${BACKEND_DIRS[@]}"; do
      if [ -f "$dir/$d" ] && is_stock "$dir/$d"; then
        cp -p "$dir/$d" "$STOCK/$d"; echo "   saved stock $d -> backups/stock/"; break
      fi
    done
    # fall back to any legacy top-level backup
    [ -f "$STOCK/$d" ] || { [ -f "$BK/$d" ] && cp -p "$BK/$d" "$STOCK/$d" && echo "   stock $d from legacy backup"; }
  done

  # 2. copy patched DLLs into EVERY backend dir, re-sign ad-hoc
  for dir in "${BACKEND_DIRS[@]}"; do
    [ -d "$dir" ] || { echo "   (skip missing $dir)"; continue; }
    cp -p "$BUILD/src/d3d11/d3d11.dll" "$dir/d3d11.dll"; resign "$dir/d3d11.dll"
    [ -f "$BUILD/src/d3d10/d3d10core.dll" ] && { cp -p "$BUILD/src/d3d10/d3d10core.dll" "$dir/d3d10core.dll"; resign "$dir/d3d10core.dll"; }
    echo "   installed -> ${dir##*/notproton-backends/}"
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

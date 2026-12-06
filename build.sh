#!/usr/bin/env bash
# Build patched DXVK 1.10.3 (32-bit / i686) DLLs for the Totono Apple Silicon fix.
#
# Requires (Homebrew):  brew install meson ninja glslang mingw-w64
# Output:  build-win32/src/d3d11/d3d11.dll  (+ d3d10core.dll)
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DXVK="$ROOT/dxvk"
DXVK_TAG="v1.10.3"          # match the version BridgePlay ships (v1.10.3-async)
BUILD="$ROOT/build-win32"
# Our own cross file (force-includes <cstdint> for modern mingw GCC). Falls back
# to DXVK's bundled one if ours is missing.
CROSSFILE="$ROOT/build-win32.txt"
[ -f "$CROSSFILE" ] || CROSSFILE="$DXVK/build-win32.txt"

echo "== Totono Apple Silicon fix — DXVK build =="

# 0. Toolchain check
missing=0
for t in meson ninja glslangValidator i686-w64-mingw32-g++; do
  command -v "$t" >/dev/null 2>&1 || { echo "   MISSING: $t"; missing=1; }
done
if [ "$missing" = 1 ]; then
  echo "!! Install deps first:  brew install meson ninja glslang mingw-w64"
  exit 1
fi

# 1. Source (clone at the right tag if not already present)
if [ ! -d "$DXVK/.git" ]; then
  echo "-- cloning DXVK $DXVK_TAG"
  git clone --depth 1 --branch "$DXVK_TAG" --recurse-submodules \
    https://github.com/doitsujin/dxvk.git "$DXVK"
fi

# 2. Reset to pristine upstream, then apply our patch(es)
echo "-- resetting DXVK source to pristine $DXVK_TAG"
git -C "$DXVK" checkout -- . 2>/dev/null || true
for p in "$ROOT"/patches/*.patch; do
  [ -e "$p" ] || continue
  if git -C "$DXVK" apply --check "$p" 2>/dev/null; then
    git -C "$DXVK" apply "$p"
    echo "   applied $(basename "$p")"
  elif git -C "$DXVK" apply --reverse --check "$p" 2>/dev/null; then
    echo "   already applied $(basename "$p")"
  else
    echo "!! patch does not apply: $(basename "$p")"; exit 1
  fi
done

# 3. Configure + build (32-bit cross)
echo "-- meson configure (i686 cross)"
rm -rf "$BUILD"
meson setup "$BUILD" "$DXVK" \
  --cross-file "$CROSSFILE" \
  --buildtype release \
  -Denable_dxgi=false -Denable_d3d9=false -Denable_d3d10=true -Denable_d3d11=true

echo "-- ninja build (d3d11 + d3d10core)"
ninja -C "$BUILD" src/d3d11/d3d11.dll src/d3d10/d3d10core.dll

echo
echo "== BUILD DONE =="
ls -la "$BUILD"/src/d3d11/d3d11.dll "$BUILD"/src/d3d10/d3d10core.dll 2>/dev/null || true
echo "Next:  ./install.sh"

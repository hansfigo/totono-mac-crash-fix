# Totono Apple Silicon Fix

Running **YOU and ME and HER: A Love Story** (Totono / 君と彼女と彼女の恋。) on
Apple Silicon Macs — a graceful-degradation patch for a GPU-feature gap that
hard-crashes the game under every available translation backend.

> Status: **work in progress.** Root cause confirmed from runtime logs; patch
> under test. See [Status](#status).

## The problem

The game runs fine for hours under [BridgePlay](https://www.bridgeplay.app/)
(a CrossOver/Wine-based runner), but **hard-crashes at a specific scene** — the
meta "God" sequence where the sky warps and resolves. The crash is a page fault
inside a system DLL:

```
wine: Unhandled page fault on write access to 0F8D5D14 at address 761BC94E
```

It crashes identically on **wined3d (OpenGL)**, **DXVK (MoltenVK/Metal)** and
**DXMT** — so it is not a backend bug.

## Root cause

The scene uses a **D3D11 geometry shader with stream output** (a.k.a. transform
feedback) for a particle/warp effect. The DXVK log is explicit:

```
err: D3D11: CreateGeometryShaderWithStreamOutput: Transform feedback not supported by device
[mvk-warn] VK_ERROR_FEATURE_NOT_PRESENT: Metal does not support disabling primitive restart
```

**Apple's Metal GPU API has no geometry-shader stage and no transform-feedback
API — by design.** Every Mac translation path bottoms out on Metal (or on
deprecated macOS OpenGL), so none can provide this feature:

| Backend | Path | Transform feedback? |
|---|---|---|
| wined3d | → macOS OpenGL 4.1 (deprecated) | present in spec, but path is broken here |
| DXVK | → MoltenVK → Metal | ❌ [MoltenVK #1588](https://github.com/KhronosGroup/MoltenVK/issues/1588) (open since 2022) |
| DXMT | → Metal directly | ❌ Metal has no GS; mesh shaders ≠ geometry shaders |
| D3DMetal | → Metal | ❌ 64-bit only (game is 32-bit) + same gap |

When `CreateGeometryShaderWithStreamOutput` fails, DXVK returns an error and a
null shader. **The game does not null-check it**, then dereferences the null
pointer → crash.

## The fix

Rather than emulate transform feedback (a months-long graphics project), this
patch makes DXVK **fail gracefully**: when the device lacks transform feedback,
`CreateGeometryShaderWithStreamOutput` returns a **valid stub geometry-shader
object** instead of an error. The game gets a non-null pointer, so it doesn't
crash; the stream-output effect simply doesn't render (the sky warp is skipped),
and the scene proceeds.

Trade-off: **no crash, at the cost of one missing visual effect.** For a
feature Metal fundamentally cannot provide, graceful degradation is the
pragmatic answer. (For the full effect, run the game in a Windows VM with 3D
acceleration off / WARP software rendering.)

This is built against **DXVK 1.10.3** to match the version BridgePlay ships
(`v1.10.3-async`), keeping the d3d11/d3d10core ABI identical.

## Build

```bash
# deps: Homebrew
brew install meson ninja glslang mingw-w64
./build.sh          # clones DXVK 1.10.3, applies patches/, builds i686 DLLs
```

## Install

```bash
./install.sh        # backs up BridgePlay's DXVK, installs patched DLLs,
                    # sets the Totono gamefix to BACKEND=dxvk
./install.sh --revert   # restore the originals
```

## Status

- [x] Root cause confirmed from runtime logs
- [x] DXVK 1.10.3 source + build toolchain
- [ ] Graceful-degradation patch verified in-game (under test)
- [ ] Confirm no secondary hang after the stub shader
- [ ] Per-game install (avoid touching the shared backend)

## Credits / references

- [DXVK](https://github.com/doitsujin/dxvk) by Philip Rebohle
- [MoltenVK transform-feedback request #1588](https://github.com/KhronosGroup/MoltenVK/issues/1588)
- [Metal has no transform feedback — Apple Dev Forums](https://developer.apple.com/forums/thread/21104)

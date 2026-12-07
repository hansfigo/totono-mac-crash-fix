# DXVK geometry-shader graceful degradation (superseded — a wrong turn)

**This is not the fix.** It is kept for reference and because the binary-patching
work was interesting on its own.

For days the Call God crash was assumed to be a GPU problem: the scene logs
`CreateGeometryShaderWithStreamOutput: Transform feedback not supported by device`,
and Apple's Metal has no geometry-shader stage or transform feedback. So this
directory built a "graceful degradation" patch for DXVK 1.10.3 — make
`CreateGeometryShaderWithStreamOutput` return a valid stub shader instead of a
null, so the game wouldn't null-deref.

It worked mechanically (the patched DLL loaded, the device was created, the game
rendered) **but the scene still crashed at the exact same address.** That was the
clue: the crash was never in graphics. It is a FAudio audio-buffer overflow. The
real fix is in [`../fix/`](../fix/). Full story in [`../JOURNEY.md`](../JOURNEY.md)
(Acts 2–4 are this detour).

## What's here
- `build.sh` — clone DXVK 1.10.3, apply `patches/`, cross-build i686 DLLs (meson + mingw-w64).
- `patch-dll.py` — binary-patch BridgePlay's **stock** DXVK `d3d11.dll` instead
  (a vanilla rebuild can't create a device on BridgePlay's private MoltenVK).
- `install.sh` — install the patched DLLs into BridgePlay, set `BACKEND=dxvk`; `--revert` to undo.
- `patches/0001-graceful-gs-stream-output.patch` — the DXVK source patch.
- `build-win32.txt` — meson cross file (force-includes `<cstdint>` for modern mingw GCC).

The "transform feedback not supported" log line is a non-fatal warning DXVK
handles itself. It was a red herring.

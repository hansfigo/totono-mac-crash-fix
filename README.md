<div align="center">

# Totono on an Apple Silicon Mac — the BridgePlay crash fix

**Fixing the hard crash at the "Call God" scene** when running **YOU and ME and HER: A Love Story** (君と彼女と彼女の恋 / "Totono", Nitroplus) on an Apple Silicon Mac.

<img src="assets/trap-caught-a-mouse.gif" width="470" alt="Aoi: my trap caught a mouse!... wat the... — Miyuki: squeak, squeaks">

<sub><i>the trap caught a mouse. the mouse was a FAudio buffer overflow.</i></sub>

</div>

> **This is not a native port.** The game is a 32-bit **Windows** binary. It runs
> under **[BridgePlay](https://www.bridgeplay.app/)** (CrossOver / WineCX 11.17)
> on top of **Rosetta 2** — nothing here is native Apple Silicon code. This repo
> only fixes the one scene that crashes. The fix is Wine-specific (it applies to
> any CrossOver / Wine / Proton setup that hits this FAudio crash), not Mac-magic.

The game runs through several layers of translation:

```
totono_Steam.exe (x86 Windows PE)
        │  Win32 API
        ▼
Wine  (via BridgePlay — CrossOver/WineCX 11.17, itself x86-64)
        │  x86 → arm64
        ▼
Rosetta 2
        ▼
Apple M5
```

It runs fine for hours like that — **except** one scene would crash every time.

## The crash

The "Call God" scene (Aoi raises her phone to call God and rewrite reality so
you can never be taken from her; you pick *Stop her*, the red sky fades back to
normal) dies with a page fault:

```
wine: Unhandled page fault on write access to 0EB04F4C at address 761BCA29
```

It crashed identically on every BridgePlay backend (wined3d, DXVK, DXMT,
D3DMetal), so it was not a graphics-backend bug — even though it looked like one
for days (see [the detour](#the-long-way-round)).

## Root cause

The faulting address is inside **`xaudio2_7.dll`**, in
`FAudio_INTERNAL_Convert_S16_To_F32_SSE2` — the routine that converts 16-bit PCM
audio samples to float32. On Wine, XAudio2 is implemented by **FAudio** (an
open-source reimplementation). During this scene the engine plays two voice
tracks at once plus SE, BGM and a VC1 video, and under that mix FAudio sizes a
decode buffer wrong and writes past the end of it → write page fault.

It is a **playback-side** bug: it depends on *how* the audio is mixed, not on the
contents of any one audio file. (Confirmed by fully decrypting the game archives
and re-encoding / muting the suspect clips — the crash didn't move. See
[`JOURNEY.md`](JOURNEY.md).)

## The fix

Don't patch FAudio — **take it off the audio path.** Install genuine Microsoft
XAudio2 / XACT into the game's Wine prefix and tell the loader to prefer it.
FAudio is no longer called, so the overflow can't happen. This is the
macOS/BridgePlay equivalent of Linux's `winetricks xact`, which the Wine bug
tracker documents as the workaround for the same family of FAudio/XACT crashes.

```bash
brew install cabextract
# Download Microsoft's "directx_Jun2010_redist.exe" (June 2010 DirectX redist)
# and drop it in ~/Downloads (this repo can't redistribute Microsoft's DLLs):
#   https://www.microsoft.com/en-us/download/details.aspx?id=8109
./fix/apply-xaudio2-fix.sh
```

The script extracts the 32-bit native DLLs (`xaudio2_7`, `xactengine3_7`,
`x3daudio1_7`, `xapofx1_5`) from that redist, installs them into the prefix's
`syswow64`, backs up the builtin FAudio, and sets `native,builtin` DLL overrides.
To undo:

```bash
./fix/apply-xaudio2-fix.sh --revert
```

> Installing **all four** XACT DLLs matters. A lone native `xaudio2_7` fails to
> initialize under Wine; the full XACT set initializes and outputs through Wine's
> mmdevapi → CoreAudio, the same path that already carries the game's BGM.

If after the fix the game is **completely silent** instead of crashing, native
XAudio2 failed to initialize on your setup — revert and try a newer Wine/CrossOver
engine (newer FAudio builds fix the overflow too). Details in `JOURNEY.md`.

## Repo layout

| Path | What |
|---|---|
| [`fix/apply-xaudio2-fix.sh`](fix/apply-xaudio2-fix.sh) | **The fix.** Native XAudio2/XACT install + revert. |
| [`tools/`](tools/) | Clean-room **NPK3** archive extractor + repacker (used to prove the crash was file-agnostic). Reusable on any Totono `.npk`. |
| [`dxvk-gs-degradation/`](dxvk-gs-degradation/) | The earlier GPU theory (geometry-shader / transform-feedback). A wrong turn — kept for reference. |
| [`JOURNEY.md`](JOURNEY.md) | The full debugging log, start to finish. |
| [`writeup.md`](writeup.md) | The story — less about the bug, more about what fixing it with an AI agent actually took. |

## How it was found

Most of the reverse engineering here was done with an AI agent (Claude, Opus 4.8)
driving the disassembly, archive reverse-engineering and patching; the human part
was mostly refusing to go to bed. The turning point was cheap: one
`WINEDEBUG=+loaddll` run mapped the fault address to `xaudio2_7.dll` and ended
days of GPU theorizing in minutes. Measure before you patch.

## The long way round

Before the audio cause was found, days went into a DXVK geometry-shader theory
(the scene logs `transform feedback not supported`, and Metal genuinely has no
geometry shaders). A whole graceful-degradation DXVK patch was built for it. It
worked mechanically and the scene **still** crashed at the same address — which
is exactly what pointed at audio. That work lives in
[`dxvk-gs-degradation/`](dxvk-gs-degradation/).

## Notes

- You need to **own the game** (Steam). This repo ships no game data and no
  Microsoft DLLs; you supply both.
- The NPK3 tools need the game's AES key, which comes from the public
  [`marcussacana/MwareStuff`](https://github.com/marcussacana/MwareStuff) project.
- Not affiliated with Nitroplus, JAST, or BridgePlay. The game contains adult content.

## References

- [BridgePlay](https://www.bridgeplay.app/)
- [FAudio](https://github.com/FNA-XNA/FAudio) — Wine's XAudio2 implementation
- [WineHQ bug #50416](https://bugs.winehq.org/show_bug.cgi?id=50416) — "need native xactengine3_7" (same `winetricks xact` workaround)
- [marcussacana/MwareStuff](https://github.com/marcussacana/MwareStuff) — Mware/NPK format + keys

# Totono on Apple Silicon — debugging journey

This document records the whole journey of getting **YOU and ME and HER: A Love
Story** (君と彼女と彼女の恋 / "Totono", Nitroplus) running on a MacBook Pro M5
(macOS 27, Apple Silicon) through **BridgePlay** — from applying the 18+ restore
patch, through several theories that turned out to be wrong, to finally finding
the real cause of the crash.

Written as an engineering log and as a labor of love for this VN.

---

## TL;DR

- The game runs smoothly for hours on the Mac via BridgePlay, **except** for a
  consistent crash at one scene (the Aoi "Call God" scene, right as the sky
  returns to normal after you pick *stop her*).
- For days the crash was **assumed** to be a GPU problem: *geometry shader stream
  output / transform feedback*, which Metal doesn't have. A full DXVK patch was
  built for it. **That was a red herring.**
- **Breakthrough:** take Wine's *module map* (`WINEDEBUG=+loaddll`) → map the
  crash address → the crash is **not in graphics at all**, it's in
  **`xaudio2_7.dll`**, specifically **`FAudio_INTERNAL_Convert_S16_To_F32_SSE2`**
  (16-bit → float32 audio sample conversion). Its conversion loop writes past the
  end of the destination buffer → write page fault.
- So this is an **AUDIO subsystem (FAudio) bug**, not a Metal limitation — far
  more fixable in principle.
- **Resolution:** replace Wine's builtin FAudio with genuine Microsoft XAudio2 /
  XACT (the macOS equivalent of `winetricks xact`). FAudio leaves the audio path,
  the bug can't fire, the scene plays. See [Act 8](#act-8--solved).

---

## Act 1 — Apply the 18+ (restore/uncut) patch

Initial goal: apply the 18+/DLC restore patch to the Steam (all-ages) version on
the Mac.

- The patch is an `.exe` installer (Visual Patch, self-locating).
- VMware Fusion on Apple Silicon **doesn't support Shared Folders** (HGFS) for a
  Windows-on-ARM guest — there's no "Sharing" panel.
- Workaround: transfer via **SMB / File Sharing over NAT** (Mac at
  `192.168.141.1`), run the installer in the Windows VM, copy the patched files
  back to the Mac.
- Made a **reusable backup zip** (not the .exe) for easy reproduction: contains
  `patch/_base.npk` (uncut, 624 MB), `script.npk`, `system.npk`,
  `Totono_Manual.pdf`, SHA-256 checksums, plus `apply-to-steam.command`.
- Applied to the real Steam folder, hashes verified. ✅

Lesson: the game files in the Mac Steam library are **Windows binaries** (run
Proton-style by BridgePlay), so the `.npk` patch is cross-platform data.

## Act 2 — The "Call God" crash: the guessing era

The game runs, but crashes at one specific scene:

```
wine: Unhandled page fault on write access to 0F8D5D14 at address 761BC94E
```

- Swapped BridgePlay backends (`BACKEND=dxvk` / `dxmt` / `wined3d` / `d3dmetal`)
  in `gamefixes/1293820.conf`. All crash at the same point.
- The DXVK log shows:
  `CreateGeometryShaderWithStreamOutput: Transform feedback not supported by device`
  and `Metal does not support disabling primitive restart`.
- **Hypothesis (later proven wrong):** the scene uses a *geometry shader with
  stream output* (transform feedback) for the sky-warp effect. Metal indeed has
  neither a geometry-shader stage nor transform feedback (by design) — so this
  was assumed to be the crash's root cause.

## Act 3 — Building a DXVK patch (a big effort down the wrong path)

Chasing the transform-feedback hypothesis, a "graceful degradation" DXVK patch
was built:

1. **Patch DXVK 1.10.3 source** — make `CreateGeometryShaderWithStreamOutput`
   return a valid stub geometry shader (no stream output) instead of
   `DXGI_ERROR_INVALID_CALL` + null, so the game doesn't null-deref.
2. **Cross-build i686** (meson + mingw-w64 GCC 16). Hit a GCC 16 issue (implicit
   `<cstdint>` dropped) → worked around with a cross file that force-includes
   `<cstdint>`.
3. Build succeeded, but **vanilla DXVK couldn't create a D3D11 device** on
   BridgePlay's MoltenVK (every feature level failed) — because it lacks
   BridgePlay's private macOS patches. Launch crashed.
4. **Pivot to binary patching**: dissect BridgePlay's stock `d3d11.dll` (it still
   has a COFF symbol table!), find the target function via disassembly, patch two
   byte-sites:
   - NOP the transform-feedback error branch.
   - Force `moduleInfo.xfb = null`.
   This was clean and **mechanically worked** (patched DLL loaded, device created,
   game rendered).

**But the game still crashed at the same scene.** The crash address was nearly
identical (`761BC94E` / `761BCA29`). That was a big clue that got missed at the
time: if a graphics patch doesn't move the crash at all, maybe the crash isn't in
graphics.

## Act 4 — Breakthrough: take the module map

Instead of continuing to guess from the first suspicious log line, finally take
an actual **backtrace** via Wine's module map:

- Inject `WINEDEBUG=+loaddll` — through **Steam Launch Options**
  (`WINEDEBUG=+loaddll %command%`), because BridgePlay regenerates its launcher on
  every launch, so editing the launcher file gets overwritten.
- From the log, map the fault address `0x761BC94E` to the loaded module:

  | Module | Base |
  |---|---|
  | `Mware.dll` (game engine) | `0x10000000` |
  | `d3d11.dll` (DXVK) | `0x7A6C0000` |
  | **`xaudio2_7.dll`** | **`0x761b0000`** ← covers `0x761BC94E` |

- Disassemble `xaudio2_7.dll` at RVA `0xC94E` / `0xCA29`:
  ```
  1000c94e:  fstp DWORD PTR [ebx+0x4]      ; store float sample
  1000ca29:  fstp DWORD PTR [ebx+eax*4]    ; store float sample
  ```
  Both are **float-sample writes** into a buffer `[ebx+...]`.
- The function symbol: **`FAudio_INTERNAL_Convert_S16_To_F32_SSE2`**.

**The real root cause:** XAudio2 on Wine is implemented by **FAudio** (an
open-source reimplementation). Its 16-bit→float32 sample-conversion routine writes
out `count` floats; when `count` exceeds the destination buffer's capacity, the
very first write is already past the end → **write page fault**. The "Call God"
scene triggers audio playback with a buffer-size mismatch.

> "Transform feedback" was only a non-fatal warning DXVK handles itself — the
> game never crashed because of it. All of Act 3 was aimed at the wrong thing.

## Act 5 — Try genuine Microsoft XAudio2 (first attempt)

Logic: if the bug is in FAudio, use Microsoft's real XAudio2.

- Download the **DirectX End-User Runtime June 2010** (official MS redist),
  extract the original 32-bit `xaudio2_7.dll`, put it in the game folder.
- Override: `WINEDLLOVERRIDES="xaudio2_7=n"` (native) via Steam Launch Options.
- Result: the override **worked** (native loaded instead of builtin), but:
  ```
  XAudio2 failed to initialize.
  ```
  A lone native XAudio2 needs a real Windows audio stack; under Wine, on its own,
  it couldn't initialize an audio endpoint. So native traded "crash" for "no audio
  at all" — not a win yet. Override reverted.

  (This is the part Act 8 gets right: installing the **full XACT set** — not just
  xaudio2_7 — is what lets it initialize.)

## Act 6 — Obsession, tearing the game data open, and two suspects that died (2026-12-07)

What kicked off this act: the question "people port all kinds of things with AI
(Bun Zig→Rust, White Album 2 Mobile with Codex), surely Totono is doable?" The
research corrected a few assumptions, then led to actually tearing the game data
open.

### Research lesson: why "porting with AI" projects actually work
- Bloodborne PC ports & game decomps (Ocarina of Time ~2 years) are **human work**,
  reverse engineering — **not AI magic**.
- The ones that succeeded with AI (Bun, Google's 500M-line migration, Microsoft)
  all share **one thing: an automated oracle** (a test suite / compiler) that can
  say "right/wrong" thousands of times. AI is powerful because it can guess
  10,000× **and have something check it**.
- **White Album 2 Mobile** (the repo that triggered this) turned out to **rewrite
  the engine in Godot** (not patch Wine), standing **on top of an existing Godot
  port** (dorakyuraduang) + ~40 tests. Codex is one line in the credits. It did
  **not** reverse-engineer the Leaf engine from scratch.
- For Totono: the engine is **Mware (Nitroplus)**, and there is **no**
  reimplementation foundation like that. A "WA2-style port" = reverse-engineer the
  VM + renderer + audio from zero = a multi-person, multi-year project. Not a skill
  gap; **the starting point is a different canyon.**

### A real breakthrough: the game data is now 100% open on the Mac
- Archive format = **NPK3** (confirmed from each `.npk` header).
- From a community tool's source (`marcussacana/MwareStuff`) came the **full format
  spec + AES-256 key** for Totono Steam.
- Wrote a **clean-room NPK3 extractor + repacker** in Python (per-blob
  AES-256-CBC + per-segment zstd) — **without running any Windows tool.**
- Proven correct via a **round-trip oracle**: repack → re-extract → **6349/6350
  files byte-identical** when one file is replaced. The repacker is surgical (other
  files copied as ciphertext verbatim).
- Result: `sound.npk` (379 files: bgm + se) & `voice.npk` (6350 voices) fully open,
  zero decode errors. A **permanent capability** — Totono data can be unpacked /
  repacked at any time.

### Suspect #1 (DEAD): the single stereo clip
- Probe every audio file's format: of **6350 voices, all mono except ONE stereo** —
  `media/voice/a22/1100010a01se.ogg` (also the only one with an `se` suffix). A
  double anomaly.
- Hypothesis: a stereo clip on a normally-mono path → channel mismatch → conversion
  overflow.
- Action: re-encode to mono (oggenc), repack `voice.npk`, deploy.
- **Result: still crashes, same address `761BCA29`.** → The bug is **not in the
  audio file's content/format.**

### Suspect #2 (DEAD): decode buffer lacks headroom
- Read FAudio source: `FAudio_INTERNAL_Convert_S16_To_F32_SSE2(src, dst, len)`
  writes **exactly `len` floats with no capacity check**. `dst =
  audio->decoded_audio`, allocated `decodeSamples × 4` bytes in
  `resize_decoded_audio_buffer`.
- Guessed overflow cause: `toDecode` grows because of **resample / frequency-ratio
  > 1** (pitched SE) and/or a **+2-frame tail decode** — either could write past
  the end.
- `xaudio2_7.dll` turned out to **have full symbols** → **1-byte binary patch**:
  `shl $0x2` → `shl $0x4` in `resize_decoded_audio_buffer` (allocate the decode
  buffer **4×**, clip-agnostic, zero artifacts). Installed into 3 copies of the
  32-bit DLL (runner, engine, prefix `syswow64`).
- **Result: still crashes.** → A 4× buffer doesn't help.

### Status after Act 6
- All patches **reverted**, system clean (md5 of `voice.npk`, `Mware.dll`,
  `xaudio2_7.dll` back to original). No regressions.
- **Certain:** the crash is still `FAudio_INTERNAL_Convert_S16_To_F32_SSE2` @
  `761BCA29` — a write overflow during S16→F32 conversion. Not graphics, not CG,
  not the engine, not clip content.
- **Unsolved:** the exact *sizing* cause. The fact that **4× buffer still failed**
  weakens the "just a little short" theory — it smells like the requested `len` is
  **badly wrong** (not just a few frames over), or the loaded DLL isn't the patched
  one (not yet confirmed via `+loaddll` which of the 3 copies loads), or `dst` is
  on a different conversion path.

### Act 6 lesson
> **Tests kill hypotheses, and that's progress.** Two very plausible guesses (the
> stereo clip, the under-sized buffer) both died in-game — but each failure narrows
> the space. Building the **oracle first** (NPK3 round-trip) before trusting the
> tool is the same pattern that makes large-scale AI projects work. What's still
> missing here is an oracle for the bug itself: without a runtime log, we're still
> half-guessing.

---

## Act 7 — Cheap diagnosis: read logs + scripts, don't open the game (2026-12-07)

After the 4× buffer patch failed, change strategy: **measure without guessing**,
and **without opening the game at all** (save test cycles). Every finding below is
purely from Wine logs, archive extraction, and reading scripts.

### Tools built & kept (`tools/`)
So they don't get lost (the session scratchpad is non-persistent), the clean-room
tools live in the repo:
- **`tools/npk3.py`** — NPK3 extractor (AES-256-CBC/PKCS7 + zstd). Steam key verified.
- **`tools/npk3_repack.py`** — surgical repacker (replace 1 file, rest copied as
  ciphertext verbatim). Proven via round-trip (re-extracts byte-identical).
- **`tools/README.md`** — venv setup, NPK3 format, keys, and the full **archive map**.

### Step A — the `+loaddll` log: the right DLL + the real trigger
From `.../bridgeplay/launchers/1293820/bridgeplay-wine.log`:
- Loaded DLL: `C:\windows\system32\xaudio2_7.dll @ 761B0000: **builtin**` — i.e.
  from the wine `i386-windows` lib (the one **we did patch**). So the patch
  location was right.
- **Big finding:** right before the crash, another thread **hammers the media
  pipeline**: `winegstreamer`, `quartz` (DirectShow), `msdmo`, `mfplat`,
  `winedmo`, and repeated `dmo:video_processor_Get{Output,Input}Status`. → there's
  **VIDEO playback** during this scene. A clue missed in earlier acts.

### Output of extraction — there ARE movies (an earlier claim was wrong)
`dx.npk` (411 MB) = **14 `.wmv` files** (see the map in `tools/README.md`). Two of
them are **WMA Pro @ 440 kbps** (`mv_bl`, `mv_bs`) — but by frame identification +
script references, both are **TITLE-screen** movies ("debug console" meta), **not**
the God scene. `mv_36ek60l`/`mv_n8gk60l` are the per-heroine ED-song movies.

### Pin the God scene via SCRIPT (not a walkthrough)
Extract `script.npk` (1459 Squirrel `.nut` files). `grep -a` (binary files) finds
the **"Call God" scene script = `media/script/nut/z9101.nut`** (matches Phase 8 in
the community walkthrough, the *Stop her / Let her do it* choice). Its
audio-visual sequence, straight from the script strings:
- `CreateSE SE01` + `MusicStart` (bgm)
- `cg/data/noize_01_00_0.png` + `Scale` + **`Shake`** (distortion effect)
- `CreateOPMovieSPvol dx/mv_z01.wmv` — **VC1 video, NO audio track**
- **`CreateVOICESE`** plays **two voices at once**: a `z90/…` + `z91/…` pair
  (Aoi's voice doubled), many sequential clips (`0100010a02`, `1100010a02`, …).

### Probe the God-scene clips
120 `z90/`+`z91/` clips → **all mono 44100, normal, zero format outliers**. No
"evil" file. The 18+ patch (`_base.npk`) also **doesn't** add any movie or `se` clip.

### Act 7 verdict (data-driven)
The crash is **not** caused by a specific file. What happens: the God scene plays
**two voices simultaneously + SE + BGM + effects**, while **decoding heavy VC1
video** — and under that playback load/config, FAudio sizes a buffer wrong. **This
is a PLAYBACK-time, file-agnostic bug.**

Important consequence (answering "can't we just mute/skip the file?"):
> **No.** The overflow happens during per-quantum decode, determined by the
> *playback parameters* (ratio/pitch + mixing many voices), not by file
> content/length. Even a silent/short clip is decoded the same way → still overflows
> on the first quantum. Swapping ogg/wmv bytes doesn't touch the cause. The only
> real "data-side" lever is the **SCRIPT** (`z9101.nut`) that decides *how* the
> audio is played — but that's Squirrel bytecode editing (heavier & riskier).

### Options left (honest, with odds)
| Option | Effort | Odds |
|---|---|---|
| Edit script `z9101.nut` (neuter/skip the doubled VOICESE) | medium–high | ~35% |
| Binary-patch a clamp in `FAudio_INTERNAL_DecodeBuffers` (prevent the over-write) | medium | ~40% |
| Fall back to a VM (finish via real Windows XAudio2) | zero | 100% playable |

### Technical numbers for reference (xaudio2_7.dll, i386 builtin, base 0x10000000)
- `FAudio_INTERNAL_Convert_S16_To_F32_SSE2` @ RVA `0xC900` (fault site
  `761BC94E`/`761BCA29`)
- `resize_decoded_audio_buffer` @ RVA `0x1F840`; allocation = `decodeSamples<<2`
  bytes (pattern `89 43 68 c1 e0 02 …` at file-offset `0x1F873`; failed patch:
  `02`→`04` at `0x1F878`)
- `FAudio_INTERNAL_DecodeBuffers`, `FAudio_INTERNAL_DecodePCM16` — the conversion
  call path

### Act 7 lesson
> **Logs + scripts = a cheap oracle.** Without opening the game once, we: confirmed
> the right DLL, found the missed video pipeline, tore every archive open, and
> pinned the crash scene down to the audio-call level. The result wasn't what we
> hoped (the file-swap route is dead), but the verdict is solid and evidence-based,
> not a guess. "Cheap" here means measuring from existing artifacts before spending
> effort (game tests / builds).

---

## Act 8 — SOLVED ✅ (genuine Microsoft XAudio2 replaces FAudio)

**The Call God scene PASSES. The crash is gone entirely.** After every patch
failed in Acts 6–7, the answer wasn't to *patch* FAudio — it was to **take it off
the audio path** and use real Microsoft XAudio2 (exactly what the Linux community
does: `winetricks xact`).

### Why every earlier patch failed but this worked
The stereo→mono, 4× buffer-alloc, and DecodeBuffers-clamp patches **all still went
through FAudio** — they only patched the buggy code. The Act 7 verdict was right
(the crash is FAudio, playback-side, file-agnostic), so replacing the **XAudio2
implementation** nullifies the bug directly: FAudio is no longer called, native MS
XAudio2 does its mixing in-process and outputs through mmdevapi/WASAPI → CoreAudio
(the same path that already makes BGM audible).

This is also why Act 5 failed and this didn't: Act 5 overrode a lone `xaudio2_7`.
Act 8 installs the **full XACT set**, which actually initializes.

### `winetricks xact` hangs → install manually
`winetricks --unattended xact` **hangs** on CrossOver's wine (idle at 0% CPU, no
wine process, output stuck before "Executing"; CrossOver's wineboot/socket isn't
compatible). So it was done manually — exactly what winetricks does, but
controlled:

1. Installer source: `~/Downloads/directx_Jun2010_redist.exe` (100275120 B; the
   full file, not the 25.7 MB partial that was in the winetricks cache). SHA-256
   `053f76dc…c73b`.
2. `cabextract` the exe → inner cabs; then extract the **x86** cabs:
   - `Jun2010_XACT_x86.cab`  → `xactengine3_7.dll` (239960 B)
   - `Jun2010_XAudio_x86.cab` → `XAudio2_7.dll` (527192 B, Jun 2 2010), `XAPOFX1_5.dll` (74072 B)
   - `Feb2010_X3DAudio_x86.cab` → `X3DAudio1_7.dll` (22360 B, Feb 4 2010)
3. Copy all four into `…/compatdata/1293820/pfx/drive_c/windows/syswow64/`
   (lowercase names). The old builtin FAudio (`xaudio2_7.dll`, 619008 B) is backed
   up → `xaudio2_7.dll.faudio-builtin`.
4. Set overrides via `wine reg add HKCU\Software\Wine\DllOverrides` for
   `xaudio2_7`, `xactengine3_7`, `x3daudio1_7`, `xapofx1_5` = `native,builtin`
   (verified). (Note: `timeout` doesn't exist on macOS — run `wine` directly; it
   doesn't hang standalone.)

This is what [`fix/apply-xaudio2-fix.sh`](fix/apply-xaudio2-fix.sh) automates.

### The fix in short (reproducible)
```
PFX=".../Steam/steamapps/compatdata/1293820/pfx"
SW="$PFX/drive_c/windows/syswow64"
# 1. cabextract directx_Jun2010_redist.exe; extract Jun2010_X{ACT,Audio}_x86 + Feb2010_X3DAudio_x86
# 2. cp native xaudio2_7/xactengine3_7/x3daudio1_7/xapofx1_5 -> $SW  (back up FAudio first)
# 3. wine reg add: all four DLLs = native,builtin
```
The overrides are stored in the prefix's `user.reg` → read automatically on launch
via BridgePlay/Steam.

### Rollback (if needed)
`cp $SW/xaudio2_7.dll.faudio-builtin $SW/xaudio2_7.dll` + remove the 4 DllOverrides
(or just `fix/apply-xaudio2-fix.sh --revert`).

### Act 8 lesson
> **The right diagnosis ≠ the right patch.** The "FAudio playback-side" verdict
> (Act 7) was correct, but 3 patches tried to fix code in the wrong place. Once the
> problem was accepted as being in the *implementation* — not in the data, not in
> one instruction — the solution became "swap the implementation," not "fix its
> internals." Genuine MS XAudio2 was the way out.

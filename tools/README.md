# Totono NPK3 tools (clean-room)

Tools written while debugging the "Call God" scene crash (see `../JOURNEY.md`,
Babak 6–7). They let you fully **extract** and surgically **repack** the game's
`.npk` archives on macOS without running any Windows tool.

## Setup (isolated venv — archives are untrusted data)

```bash
python3 -m venv npkenv
./npkenv/bin/pip install pycryptodome zstandard
```

Always run with `-I` (isolated) so nothing imports from the archive dir:

```bash
GAME="$HOME/Library/Application Support/Steam/steamapps/common/YOU and ME and HER - A Love Story"
./npkenv/bin/python -I npk3.py "$GAME/sound.npk" --key steam --list
./npkenv/bin/python -I npk3.py "$GAME/voice.npk" --key steam --out voice_out
```

## Repack (replace ONE file, keep the rest byte-identical)

```bash
./npkenv/bin/python -I npk3_repack.py "$GAME/voice.npk" \
    "media/voice/a22/1100010a01se.ogg" my_new_clip.ogg voice_new.npk --key steam
```

Verify by round-trip before deploying: extract `voice_new.npk` and diff against
the original extraction — only the replaced file should differ.

## NPK3 format (summary)

Little-endian. Header: `NPK3`(4) · minorVer(u32) · IV(16) · count(u32) ·
tableSize(u32) · AES-256-CBC/PKCS7 entry table · segment blobs.
Entry: segMode(u8) · nameLen(u16)+name(utf-8) · fileSize(u32) · sha256(32) ·
segCount(u32) · segs[ off(i64) alignedEnc(u32) realComp(u32) decompressed(u32) ].
`compressed := realComp < decompressed` → zstd (NPK3) / DEFLATE (NPK2).
Every blob and the table is its own AES-256-CBC/PKCS7 stream, IV = header IV.

**Totono Steam AES-256 key:** `F8370F24CA4E844C6EEBF8B860195B6D7226B07D201F40319CBC111D96E1C131`
(JAST key also in the scripts). Source of keys/format:
`github.com/marcussacana/MwareStuff` (Program.cs, NPK3Tool/NPK.cs).

## Archive map (Totono, Steam + 18+ patch)

| Archive | Size | Entries | Contents |
|---|---|---|---|
| `cg.npk` | 1.97 GB | — | images (png) |
| `dx.npk` | 411 MB | 14 | movies (`.wmv`): see below |
| `sound.npk` | 135 MB | 379 | `media/sound/bgm/*` (ttb*, tts_*) + `se/*`, 44100 Hz |
| `voice.npk` | 257 MB | 6350 | `media/voice/<rt>/*.ogg`, mono 44100 (1 stereo: `a22/1100010a01se.ogg`) |
| `script.npk` | 4 MB | 1459 | Squirrel bytecode `media/script/**/*.nut` |
| `system.npk` | 268 KB | 342 | shaders `*.cso`, `setting.ini` |
| `font.npk` | 7 MB | — | fonts |
| `patch/_base.npk` | 624 MB | 1821 | 18+ restore: voice/cg/script (no movies) |

### Movies in `dx.npk`
| file | audio codec | video | note |
|---|---|---|---|
| `mv_bl`, `mv_bs` | **wmapro** 440k | wmv3 | title-screen "debug console" meta movies |
| `mv_36ek60l`, `mv_n8gk60l` | wmav2 48k | wmv2 | ED song movies (per-heroine) |
| `mv_op` | wmav2 48k | wmv3 | opening |
| `mv_logo1/2_*` | wmapro 440k | wmv3 | studio logos |
| `mv_t01..t04`, `mv_z01` | — (none) | vc1 | `mv_z01` = the "Call God" scene video (silent) |

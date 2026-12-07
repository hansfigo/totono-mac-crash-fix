#!/usr/bin/env python3
"""
Binary patch BridgePlay's stock DXVK d3d11.dll so Totono's geometry-shader
stream-output path degrades gracefully on Apple Silicon instead of crashing.

Why binary-patch instead of rebuild: BridgePlay ships a DXVK 1.10.3 build with
private macOS/MoltenVK patches. A vanilla rebuild cannot create a D3D11 device
on that MoltenVK, so we surgically edit the proven-working stock DLL instead.

The two edits, both inside D3D11Device::CreateGeometryShaderWithStreamOutput:

  (A) The feature check
          mov ebx,[eax+0x334]      ; features.extTransformFeedback.transformFeedback
          test ebx,ebx
          je   <error path>        ; 0F 84 96 01 00 00  -> returns null GS -> game crashes
      The `je` is NOP'd so, when transform feedback is absent (always true on
      Metal), execution falls through and still builds a shader instead of
      bailing out with DXGI_ERROR_INVALID_CALL.

  (B) moduleInfo.xfb = &xfb
          lea eax,[ebp-0x1c48]     ; 8D 85 B8 E3 FF FF  (&xfb)
          mov [ebp-0x1c4c],eax     ; store into moduleInfo.xfb
      The `lea` is replaced by `xor eax,eax` (+NOPs) so moduleInfo.xfb becomes
      null. CreateShaderModule then compiles a plain geometry shader with no
      transform-feedback SPIR-V capability, which MoltenVK accepts -> a valid,
      non-null shader is returned. The stream-output effect is dropped; the
      scene proceeds without crashing.

Each edit is applied at a fixed file offset only after its surrounding bytes are
verified, so the script refuses to touch an unexpected binary.

Usage:  python3 patch-dll.py <stock d3d11.dll> <output d3d11.dll>
"""
import sys

# offset, context-to-verify (hex), replacement-at-offset (hex)
# file offset = VMA - 0x6a540000  (.text VMA 0x6a541000 maps to file 0x1000)
PATCHES = [
    dict(
        name="(A) skip transform-feedback error branch",
        verify_off=0x4f542,
        verify="85 db 0f 84 96 01 00 00",      # test ebx,ebx ; je <error>
        patch_off=0x4f544,
        find="0f 84 96 01 00 00",              # je rel32
        repl="90 90 90 90 90 90",              # 6x nop
    ),
    dict(
        name="(B) force moduleInfo.xfb = null",
        verify_off=0x4fa5f,
        verify="8d 85 b8 e3 ff ff 89 85 b4 e3 ff ff",  # lea eax,[&xfb] ; mov [moduleInfo.xfb],eax
        patch_off=0x4fa5f,
        find="8d 85 b8 e3 ff ff",              # lea eax,[ebp-0x1c48]
        repl="31 c0 90 90 90 90",              # xor eax,eax ; 4x nop
    ),
]

def h(s): return bytes.fromhex(s.replace(" ", ""))

def main():
    if len(sys.argv) != 3:
        print(__doc__); sys.exit(2)
    src, dst = sys.argv[1], sys.argv[2]
    data = bytearray(open(src, "rb").read())

    for p in PATCHES:
        v_off, v = p["verify_off"], h(p["verify"])
        f_off, f, r = p["patch_off"], h(p["find"]), h(p["repl"])
        assert len(f) == len(r), f"{p['name']}: find/repl length mismatch"
        got = bytes(data[v_off:v_off+len(v)])
        if got == v:
            pass  # pristine, apply
        elif bytes(data[f_off:f_off+len(r)]) == r:
            print(f"  {p['name']}: already patched, skipping")
            continue
        else:
            print(f"!! {p['name']}: context mismatch at 0x{v_off:x}")
            print(f"   expected {v.hex(' ')}")
            print(f"   found    {got.hex(' ')}")
            sys.exit(1)
        assert bytes(data[f_off:f_off+len(f)]) == f, f"{p['name']}: find bytes moved"
        data[f_off:f_off+len(r)] = r
        print(f"  {p['name']}: patched at 0x{f_off:x}  {f.hex(' ')} -> {r.hex(' ')}")

    open(dst, "wb").write(data)
    print(f"wrote {dst} ({len(data)} bytes)")

if __name__ == "__main__":
    main()

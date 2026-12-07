#!/usr/bin/env python3
"""
Clean-room NPK3 extractor for the Mware engine (Nitroplus), from the public
format spec (ref: github.com/marcussacana/MwareStuff).

Format (little-endian):
  0x00  u32   magic 'NPK3' (0x334B504E)   | 'NPK2' = 0x324B504E (DEFLATE instead of zstd)
  0x04  u32   minor version
  0x08  16B   AES IV (per archive)
  0x18  u32   entry count
  0x1C  u32   encrypted table size (bytes)
  0x20  ...   AES-256-CBC/PKCS7 entry table (IV = header IV)
  then  ...   segment blobs (absolute offsets)

Per entry (declaration order): u8 segMode, u16 nameLen + name(utf-8),
u32 fileSize, 32B sha256, u32 segCount, segCount*(i64 off,u32 alignedEnc,
u32 realComp,u32 decompressed). IsCompressed := realComp < decompressed.
Each blob & the table: own AES-256-CBC stream, PKCS7, same header IV.
Compressed segments: zstd (NPK3) frame, decompress to 'decompressed' bytes.

Usage:
  python3 -I npk3.py <file.npk> [--key steam|jast|<64hex>] [--out DIR] [--list]

Requires: pycryptodome, zstandard  (pip install in an isolated venv).
"""
import sys, os, struct, io, argparse
from Crypto.Cipher import AES
import zstandard

# Per-game AES-256 keys (from MwareStuff Program.cs). Totono:
KEYS = {
    "steam": "F8370F24CA4E844C6EEBF8B860195B6D7226B07D201F40319CBC111D96E1C131",
    "jast":  "E7E8A5F99BAF7C73AE6BDF3D8C90262FF25025A12DB539F9CFD6E8E57975B798",
}

def _unpad(b):
    if not b:
        return b
    n = b[-1]
    return b[:-n] if 1 <= n <= 16 and b[-n:] == bytes([n]) * n else b

def parse_table(data, key):
    assert data[:4] == b"NPK3", f"bad magic {data[:4]!r}"
    iv = data[8:24]
    tsize = struct.unpack("<I", data[0x1C:0x20])[0]
    tab = _unpad(AES.new(key, AES.MODE_CBC, iv).decrypt(data[0x20:0x20 + tsize]))
    s = io.BytesIO(tab); L = len(tab); ents = []
    while s.tell() + 1 < L:
        sm = s.read(1)
        if not sm:
            break
        nlen = struct.unpack("<H", s.read(2))[0]
        path = s.read(nlen).decode("utf-8", "replace")
        fs = struct.unpack("<I", s.read(4))[0]
        s.read(32)  # sha256
        nseg = struct.unpack("<I", s.read(4))[0]
        segs = [struct.unpack("<qIII", s.read(20)) for _ in range(nseg)]
        ents.append((path, fs, segs))
    return iv, ents

def run(npk, keyhex, out, list_only):
    key = bytes.fromhex(keyhex)
    data = open(npk, "rb").read()
    iv, ents = parse_table(data, key)
    print(f"[{os.path.basename(npk)}] entries={len(ents)} iv={iv.hex()}")
    d = zstandard.ZstdDecompressor()
    for path, fs, segs in ents:
        if list_only:
            comp = any(real < dec for (_, _, real, dec) in segs)
            print(f"  {path}  size={fs}  segs={len(segs)}  {'zstd' if comp else 'raw'}")
            continue
        o = bytearray()
        for off, al, real, dec in segs:
            p = _unpad(AES.new(key, AES.MODE_CBC, iv).decrypt(data[off:off + al]))[:real]
            o += d.decompress(p, max_output_size=dec) if real < dec else p
        dst = os.path.join(out, path)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        open(dst, "wb").write(o)

if __name__ == "__main__":
    a = argparse.ArgumentParser()
    a.add_argument("npk")
    a.add_argument("--key", default="steam")
    a.add_argument("--out", default=None)
    a.add_argument("--list", action="store_true")
    x = a.parse_args()
    run(x.npk, KEYS.get(x.key, x.key), x.out or x.npk + "~", x.list)

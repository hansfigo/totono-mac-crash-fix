#!/usr/bin/env python3
"""
Surgical NPK3 repacker: rebuild an archive replacing exactly ONE entry's data,
copying every other entry's encrypted blobs verbatim (ciphertext unchanged).
Verified correct by round-trip: repack(identity) -> extract -> byte-identical.

Usage:
  python3 -I npk3_repack.py <src.npk> <target/path/in/archive> <new_file> <out.npk> [--key steam]

New entry is segmented into 64KiB raw chunks (ogg/png/jpg/mpg are not compressed
in NPK3 anyway), each AES-256-CBC/PKCS7 encrypted with the game key + header IV.
Table size is independent of offset VALUES, so a two-pass write places blobs.
"""
import sys, os, struct, io, hashlib, argparse
from Crypto.Cipher import AES

KEYS = {
    "steam": "F8370F24CA4E844C6EEBF8B860195B6D7226B07D201F40319CBC111D96E1C131",
    "jast":  "E7E8A5F99BAF7C73AE6BDF3D8C90262FF25025A12DB539F9CFD6E8E57975B798",
}
MAXSEC = 0x10000  # Mware MaxSectionSize

def _pad(b):   n = 16 - (len(b) % 16); return b + bytes([n]) * n
def _unpad(b):
    if not b: return b
    n = b[-1]
    return b[:-n] if 1 <= n <= 16 and b[-n:] == bytes([n]) * n else b

def parse(data, key):
    assert data[:4] == b"NPK3"
    minor = struct.unpack("<I", data[4:8])[0]
    iv = data[8:24]
    tsize = struct.unpack("<I", data[0x1C:0x20])[0]
    tab = _unpad(AES.new(key, AES.MODE_CBC, iv).decrypt(data[0x20:0x20 + tsize]))
    s = io.BytesIO(tab); L = len(tab); ents = []
    while s.tell() + 1 < L:
        sm = s.read(1)
        if not sm: break
        nlen = struct.unpack("<H", s.read(2))[0]
        path_b = s.read(nlen)
        fs = struct.unpack("<I", s.read(4))[0]
        sha = s.read(32)
        nseg = struct.unpack("<I", s.read(4))[0]
        segs = [list(struct.unpack("<qIII", s.read(20))) for _ in range(nseg)]
        ents.append(dict(segmode=sm[0], path_b=path_b, filesize=fs, sha=sha, segs=segs))
    return minor, iv, ents

def ser_entry(e):
    o = bytearray([e["segmode"]])
    o += struct.pack("<H", len(e["path_b"])) + e["path_b"]
    o += struct.pack("<I", e["filesize"]) + e["sha"]
    o += struct.pack("<I", len(e["segs"]))
    for off, al, real, dec in e["segs"]:
        o += struct.pack("<qIII", off, al, real, dec)
    return bytes(o)

def repack(src, keyhex, target, newfile, out):
    key = bytes.fromhex(keyhex)
    data = open(src, "rb").read()
    minor, iv, ents = parse(data, key)
    nb = open(newfile, "rb").read()
    tb = target.encode("utf-8")
    found = False; blobs_per = []
    for e in ents:
        if e["path_b"] == tb:
            found = True
            chunks = []; segs = []
            n = 1 + len(nb) // MAXSEC
            pos = 0
            for _ in range(n):
                c = nb[pos:pos + MAXSEC]; pos += len(c)
                enc = AES.new(key, AES.MODE_CBC, iv).encrypt(_pad(c))
                chunks.append(enc); segs.append([0, len(enc), len(c), len(c)])
            e["filesize"] = len(nb); e["sha"] = hashlib.sha256(nb).digest()
            e["segmode"] = 0; e["segs"] = segs
            blobs_per.append(chunks)
        else:
            blobs_per.append([data[off:off + al] for off, al, real, dec in e["segs"]])
    if not found:
        raise SystemExit(f"target not found: {target}")
    # pass 1: table length (offset values don't affect size) -> tsize
    enc_tab = AES.new(key, AES.MODE_CBC, iv).encrypt(_pad(b"".join(ser_entry(e) for e in ents)))
    tsize = len(enc_tab); cur = 0x20 + tsize
    # pass 2: assign absolute offsets
    for e, chunks in zip(ents, blobs_per):
        for i, b in enumerate(chunks):
            e["segs"][i][0] = cur; e["segs"][i][1] = len(b); cur += len(b)
    enc_tab = AES.new(key, AES.MODE_CBC, iv).encrypt(_pad(b"".join(ser_entry(e) for e in ents)))
    assert len(enc_tab) == tsize
    with open(out, "wb") as f:
        f.write(b"NPK3"); f.write(struct.pack("<I", minor)); f.write(iv)
        f.write(struct.pack("<I", len(ents))); f.write(struct.pack("<I", tsize)); f.write(enc_tab)
        for chunks in blobs_per:
            for b in chunks:
                f.write(b)
    print(f"wrote {out}  entries={len(ents)}  tsize={tsize}  total={cur}")

if __name__ == "__main__":
    a = argparse.ArgumentParser()
    a.add_argument("src"); a.add_argument("target"); a.add_argument("newfile"); a.add_argument("out")
    a.add_argument("--key", default="steam")
    x = a.parse_args()
    repack(x.src, KEYS.get(x.key, x.key), x.target, x.newfile, x.out)

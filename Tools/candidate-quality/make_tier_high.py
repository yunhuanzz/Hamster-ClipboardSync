#!/usr/bin/env python3
"""Generate tier_high_hashes.txt (常用句保底高频档).

Words with best weight >=10000 across base/ext/tencent, len>=2,
all-Han. FNV-1a32 sorted hashes, delta unsigned-LEB128 varint,
base64 text -- same format as tier_a/c/d hash files.
A 档二值分不开谢谢你 wt286443 与血症 wt1761, 高频档给梯度。

Usage (repo root): python3 Tools/candidate-quality/make_tier_high.py
Writes Packages/HamsterKeyboardKit/Sources/Resources/tier_high_hashes.txt
"""
import base64, os, sys

THRESHOLD = 10000
ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))

def fnv1a32(word):
    h = 2166136261
    for b in word.encode("utf-8"):
        h ^= b
        h = (h * 16777619) & 0xFFFFFFFF
    return h

def main():
    best = {}
    for src in ["base", "ext", "tencent"]:
        path = os.path.join(ROOT, f"Resources/SharedSupport/{src}.dict.yaml")
        for line in open(path, encoding="utf-8"):
            if "\t" not in line or line.startswith("#"):
                continue
            p = line.rstrip("\n").split("\t")
            if len(p) < 3 or len(p[0]) < 2:
                continue
            if not all("\u4e00" <= c <= "\u9fff" for c in p[0]):
                continue
            try:
                w = int(p[2])
            except ValueError:
                continue
            if w > best.get(p[0], 0):
                best[p[0]] = w
    words = sorted(w for w, wt in best.items() if wt >= THRESHOLD)
    hashes = sorted({fnv1a32(w) for w in words})
    out = bytearray(); prev = 0
    for h in hashes:
        delta = h - prev; prev = h
        while True:
            byte = delta & 0x7F; delta >>= 7
            if delta:
                out.append(byte | 0x80)
            else:
                out.append(byte); break
    b64 = base64.b64encode(bytes(out)).decode()
    lines = [f"# tier_high: wt>={THRESHOLD} len>=2 words={len(words)} "
             f"hashes={len(hashes)} fnv1a32 delta-varint base64"]
    lines += [b64[i:i + 76] for i in range(0, len(b64), 76)]
    out_path = os.path.join(
        ROOT, "Packages/HamsterKeyboardKit/Sources/Resources/tier_high_hashes.txt")
    open(out_path, "w", encoding="utf-8").write("\n".join(lines) + "\n")
    print(f"words={len(words)} hashes={len(hashes)} -> {out_path}")

if __name__ == "__main__":
    main()

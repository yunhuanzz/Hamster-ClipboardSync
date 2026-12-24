# Qizi tier runtime format

Files: `tier_b_hashes.txt`, `tier_c_hashes.txt`, `tier_d_hashes.txt`,
`tier_exceptions.txt`. C+D+exceptions = 2,763,149 bytes;
B set adds 1,402,399 bytes and is optional (drop it and B words
simply rank at full weight).

## Encoding

- Hash: FNV-1a 32 over the word's UTF-8 bytes
  (offset basis 2166136261, prime 16777619, xor-then-multiply, mod 2^32).
- Each hash file: comment lines starting with `#`, then base64 (76-col wrap)
  of: sorted unique hashes encoded as delta unsigned-LEB128 varints
  (first delta is from 0).
- `tier_exceptions.txt`: `word<TAB>tier` lines for the 247 words whose
  hash collides with a different tier's set and would be misclassified.
  Check exceptions FIRST; they are exact.

## Lookup semantics

```
tier(word):
  if word in exceptions: return exceptions[word]
  h = fnv1a32(word.utf8)
  if h in D: return .d   // suppressed by default
  if h in C: return .c   // exact full-pinyin match only, sunk below A/B
  if h in B: return .b   // weight x0.1
  return .a              // normal (absence = A; unknown/user words are A)
```

Important: apply C sinking only within the same exactness class
(exact candidates vs exact candidates). A C word that exactly matches the
full input must not sink below shorter prefix/partial candidates.
D policy suggestion: exclude from generation and partial input; allow on
exact full input when the user explicitly expands the candidate list.

## Swift decoder

```swift
enum WordTier { case a, b, c, d }

struct TierIndex {
    private let b: [UInt32], c: [UInt32], d: [UInt32]
    private let exceptions: [String: WordTier]

    init(bFile: String, cFile: String, dFile: String, exceptionsFile: String) {
        b = Self.decode(bFile); c = Self.decode(cFile); d = Self.decode(dFile)
        var exc: [String: WordTier] = [:]
        for line in exceptionsFile.split(separator: "\n") where !line.hasPrefix("#") {
            let p = line.split(separator: "\t")
            if p.count == 2 {
                exc[String(p[0])] = ["A": .a, "B": .b, "C": .c, "D": .d][String(p[1])] ?? .a
            }
        }
        exceptions = exc
    }

    private static func decode(_ text: String) -> [UInt32] {
        let b64 = text.split(separator: "\n").filter { !$0.hasPrefix("#") }.joined()
        guard let data = Data(base64Encoded: b64) else { return [] }
        var hashes: [UInt32] = []; hashes.reserveCapacity(data.count / 2)
        var cur: UInt32 = 0, acc: UInt32 = 0, shift: UInt32 = 0
        for byte in data {
            acc |= UInt32(byte & 0x7F) << shift
            if byte & 0x80 != 0 { shift += 7 } else {
                cur &+= acc; hashes.append(cur); acc = 0; shift = 0
            }
        }
        return hashes
    }

    private static func fnv1a32(_ word: String) -> UInt32 {
        var h: UInt32 = 2166136261
        for byte in word.utf8 { h ^= UInt32(byte); h &*= 16777619 }
        return h
    }

    private func contains(_ sorted: [UInt32], _ h: UInt32) -> Bool {
        var lo = 0, hi = sorted.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if sorted[mid] < h { lo = mid + 1 } else { hi = mid }
        }
        return lo < sorted.count && sorted[lo] == h
    }

    func tier(of word: String) -> WordTier {
        if let t = exceptions[word] { return t }
        let h = Self.fnv1a32(word)
        if contains(d, h) { return .d }
        if contains(c, h) { return .c }
        if contains(b, h) { return .b }
        return .a
    }
}
```

Decode cost: one pass over ~2.8 MB base64 at startup (or lazily on first
candidate query); lookup is 3 binary searches over sorted arrays
(C array 1,019,094 entries). Memory: decoded UInt32 arrays
≈ 6,031,768 bytes for B+C+D,
4,094,536 bytes for C+D only.
Regenerate with `tier_dicts.py`; never hand-edit hash files (exceptions are
computed against the exact word set).

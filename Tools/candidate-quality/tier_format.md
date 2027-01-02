# Qizi tier runtime format

Files: `tier_a_hashes.txt`, `tier_c_hashes.txt`, `tier_d_hashes.txt`,
`tier_exceptions.txt`. No B file is shipped: B entries and words with
no dictionary entry at all (composed拼凑) share the runtime "low"
tier, defined by absence from the A/C/D sets. Shipping A instead of B
is smaller and makes composed words visible to the display layer.

Word tiers come from `tier_dicts.py::classify` (word-level tier =
best entry tier). Since candidate-quality batch 1 (2026-12-26), base
two-char entries with weight below `BASE_TWO_CHAR_LOW_WEIGHT` (500)
are B, not A: base is the only two-char source and its low-weight
tail is dense with person/place names and cold words. Professional
protection still lifts exact professional terms back to A.

## Encoding

- Hash: FNV-1a 32 over the word's UTF-8 bytes
  (offset basis 2166136261, prime 16777619, xor-then-multiply, mod 2^32).
- Each hash file: comment lines starting with `#`, then base64 (76-col wrap)
  of: sorted unique hashes encoded as delta unsigned-LEB128 varints
  (first delta is from 0).
- `tier_exceptions.txt`: `word<TAB>true_tier` lines for the words whose
  hash collides with a different tier's set and would be misclassified.
  Check exceptions FIRST; they are exact.

## Lookup semantics

```
tier(word):
  if A set is missing (old bundle):   # fail-open, pre-batch-1 behaviour
    if word in exceptions and exceptions[word] in (C, D): return it
    h = fnv1a32(word.utf8)
    if h in D: return .d
    if h in C: return .c
    return .a                         # no low tier
  if word in exceptions: return exceptions[word]   # B means low
  h = fnv1a32(word.utf8)
  if h in D: return .d   // suppressed by default
  if h in C: return .c   // exact full-pinyin match only, sunk below A
  if h in A: return .a   // normal
  return .low            // B entry or composed/absent word
```

Display policy (RareCharFilter.applyDictTierGate +
PartialWordCandidates final partition):

- low 2-3 char candidates with exact aligned full coverage sink
  below all A exact candidates, before A prefix candidates. With no
  A exact candidate they keep their relative order (fallback
  reachability on codes with no good word). Words of 4+ chars are
  not judged: legitimate composed sentences are mostly absent from
  the dictionary.
- Same-code alternate readings keep the front bucket only when A
  tier (or learned/pinned); non-A 2-3 char alternate readings go to
  the tolerance tail (relative sinking, never deletion).
- C sinking applies only within the same exactness class. D is
  dropped on the main bar unless exact, sunk in the expanded list.
- Learned/pinned words are exempt from all of the above.

## Swift decoder

The decoder lives in `RareCharFilter.swift` (`DictTierIndex`):
delta-varint decode for `.txt`/`.bin`, Rice decode for the slimmed
`.rice` form (C and A sets; shift truncation there can only
misclassify a low word as A/C at the sub-0.4% level, never sink an
A word, and learned words are exempt). D is always full precision.

Regenerate with `tier_dicts.py` (see its `--help`); never hand-edit
hash files (exceptions are computed against the exact word set).
Copy `tier_a_hashes.txt`, `tier_c_hashes.txt`, `tier_d_hashes.txt`
and `tier_exceptions.txt` into
`Packages/HamsterKeyboardKit/Sources/Resources/`.

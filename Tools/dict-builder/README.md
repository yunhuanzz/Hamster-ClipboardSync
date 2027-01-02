# Qizi Offline Dual-Layer Dictionary Builder (`Tools/dict-builder/`)

`build_qizi_dicts.py` compiles Qizi's **Core + Fallback** dual-layer dictionaries from the curated source tables in `Resources/SharedSupport/`, completely removing the unverified 982k-entry `tencent.dict.yaml`.

## Sources & Exclusion Policy

- **Included**:
  - `Resources/SharedSupport/8105.dict.yaml` (General Standard Chinese Character Table)
  - `Resources/SharedSupport/base.dict.yaml` (curated core vocabulary, corpus-recalibrated weights)
  - `Resources/SharedSupport/ext.dict.yaml` (extended 3+ char vocabulary, heavily filtered)
  - `Resources/SharedSupport/others.dict.yaml` (curated `容错词` and high-weight `错音错字提示` `wt >= 200`; `叠字` spam and 0-weight entries are excluded)
  - `whitelists/professional_terms.txt` (domain vocabulary whitelist: CNC, machining, materials, software, IME, hardware, automation, etc.)
  - `whitelists/colloquial_backfill.tsv` (explicit, auditable everyday colloquial terms backfilled with manual pinyin if missing after removing `tencent.dict.yaml`)
- **Strictly Excluded**:
  - `Resources/SharedSupport/tencent.dict.yaml` (981,543 unverified auto-pronounced fragments — never loaded).

## Dual-Layer Partitioning Specification (`qizi-dict-v1`)

1. **`Core Dict` (`qizi_core`, ~150k–250k entries)**:
   - Top 3,500 BMP Level-1 common single characters from `8105.dict.yaml` (plus whitelisted domain single chars `铣`, `镗`).
   - Curated 2–8 char words from `base` / `ext` / `others(容错词)` passing strict length-by-weight, common-char, particle-tail, and anti-spam gates, plus `professional_terms.txt` and `colloquial_backfill.tsv`.
   - Preserves corpus-recalibrated weights for free sentence composition.
2. **`Fallback Dict` (`qizi_fallback`, ~30k–55k entries)**:
   - All remaining Level-2 / Level-3 / outside / non-BMP single characters from `8105.dict.yaml` (preserving 100% single-character reachability) + rare secondary readings of Level-1 chars.
   - Curated low-frequency 2–4 char proper nouns / rare-char words.
   - **Wave 1 (`librime`) weight isolation**: `qizi_fallback.dict.yaml` compresses weights to `1..20` (non-BMP `1`) so Fallback entries never steal Poet beam or Top-5 slots during free sentence decoding, while staying reachable on exact lookup.
   - **Wave 2 (`QiziT9Core`) structural isolation**: `intermediate/qizi_fallback.tsv` preserves true calibrated weights, `log10_prob`, `t9_code`, and `FALLBACK_ONLY` flags so Wave 2's C++ compiler builds `qizi_core.dict` and `qizi_fallback.dict` as separate read-only mmap assets where Fallback is forbidden from multi-segment free composition.

## Intermediate TSV Schema (Wave 2 `QiziT9Core` Input)

Both `intermediate/qizi_core.tsv` and `intermediate/qizi_fallback.tsv` are sorted deterministically by `(t9_code, -weight, word, pinyin)` with 7 tab-separated columns:

```text
word	pinyin	t9_code	weight	log10_prob	flags	source
```

## Usage & Rollback (`--legacy-dict`)

```bash
# Build dual-layer dicts into a target directory
python3 Tools/dict-builder/build_qizi_dicts.py --out-dir .tmp/qizi-dicts

# Build PrebuiltUserData.zip (macOS CI / local) with Core+Fallback (default)
bash ./InputSchemaBuild.sh

# Rollback to legacy 5-table dictionary (8105+base+ext+others+tencent)
bash ./InputSchemaBuild.sh --legacy-dict
# or: QIZI_LEGACY_DICT=1 bash ./InputSchemaBuild.sh

# Linux qizi-eval build (Core+Fallback default vs legacy rollback)
bash Tools/qizi-eval/build_librime_linux.sh
bash Tools/qizi-eval/build_librime_linux.sh --legacy-dict
```

#!/usr/bin/env python3
"""Offline dual-layer dictionary compiler for Qizi Input Method (Wave 1 / PR-5).

Compiles curated Core Dict + Fallback Dict from repository source dictionaries:
  - Resources/SharedSupport/8105.dict.yaml
  - Resources/SharedSupport/base.dict.yaml
  - Resources/SharedSupport/ext.dict.yaml
  - Resources/SharedSupport/others.dict.yaml (tolerant readings section only)
  - Tools/dict-builder/whitelists/professional_terms.txt
  - Tools/dict-builder/whitelists/colloquial_backfill.tsv

Explicitly EXCLUDES Resources/SharedSupport/tencent.dict.yaml (982k unverified
auto-pronounced entries) so uncurated fragments never enter the T9 lexicon.

Outputs (under --out-dir):
  1. Wave 1 librime-compatible YAML files:
     - cn_dicts/qizi_core.dict.yaml
     - cn_dicts/qizi_fallback.dict.yaml
     - rime_ice.dict.yaml (imports ONLY cn_dicts/qizi_core + cn_dicts/qizi_fallback)
  2. Wave 2 QiziT9Core-ready structured intermediate TSVs & manifest:
     - intermediate/qizi_core.tsv
     - intermediate/qizi_fallback.tsv
     - intermediate/manifest.json
"""

from __future__ import annotations

import argparse
import collections
import datetime as dt
import hashlib
import json
import math
import pathlib
import re
import sys
from dataclasses import dataclass
from typing import Dict, Iterable, List, Optional, Sequence, Set, Tuple

SCRIPT_DIR = pathlib.Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent.parent
DEFAULT_SOURCE_DIR = REPO_ROOT / "Resources" / "SharedSupport"
DEFAULT_WHITELIST_DIR = SCRIPT_DIR / "whitelists"

SCHEMA_SPEC_VERSION = "qizi-dict-v1"
DICT_VERSION = "2027-01-02-pr9c"

# T9 digit mapping (matches Qizi / librime t9.schema.yaml)
T9_MAP: Dict[str, str] = {
    "a": "2", "b": "2", "c": "2",
    "d": "3", "e": "3", "f": "3",
    "g": "4", "h": "4", "i": "4",
    "j": "5", "k": "5", "l": "5",
    "m": "6", "n": "6", "o": "6",
    "p": "7", "q": "7", "r": "7", "s": "7",
    "t": "8", "u": "8", "v": "8",
    "w": "9", "x": "9", "y": "9", "z": "9",
}

PARTICLES: Set[str] = set("啊呢吧吗呀哦嗯啦哇嘛")
NUM_CHARS: Set[str] = set("〇零一二三四五六七八九十百千万亿点")
VALID_PY_RE = re.compile(r"^[a-z]+( [a-z]+)*$")

# Ultra-high-frequency characters whose bound/literary secondary readings are ONLY isolated
# as SINGLE-CHAR entries into qizi_fallback (all multi-char words such as 了解/目的/说服/
# 首都/着陆/会计/大夫/暖和/没收 remain untouched in qizi_core).
# Because KenLM scores surface text without pronunciation, keeping these single-char entries
# in Core lets secondary readings inherit massive main-reading LM/static probabilities and
# pollute multi-word T9 Lattice decoding (e.g. 了(liao) stealing 5426 from 见/件/聊).
POLYPHONIC_FALLBACK_SINGLE_READINGS: Set[Tuple[str, str]] = {
    # Primary bound/literary secondary readings of ultra-high-frequency characters
    ("了", "liao"),
    ("的", "di"),
    ("说", "shui"),
    ("说", "yue"),
    ("都", "du"),
    ("着", "zhuo"),
    ("什", "shi"),
    ("给", "ji"),
    ("会", "kuai"),
    ("呢", "ni"),
    ("大", "dai"),
    ("和", "huo"),
    ("和", "hu"),
    ("见", "xian"),
    ("没", "mo"),
    # Cold literary/archaic readings of high-frequency function chars (if present in 8105)
    ("么", "ma"),
    ("么", "yao"),
    ("不", "fou"),
    ("哪", "nuo"),
    ("那", "nuo"),
    ("将", "qiang"),
    ("阿", "e"),
    ("无", "mo"),
}

# Red-line guard: spoken standalone secondary readings that MUST stay in Core Dict.
POLYPHONIC_CORE_REDLINE_READINGS: Set[Tuple[str, str]] = {
    ("得", "dei"),
    ("地", "di"),
    ("着", "zhao"),
    ("还", "huan"),
    ("重", "chong"),
    ("长", "zhang"),
    ("行", "hang"),
}
assert POLYPHONIC_FALLBACK_SINGLE_READINGS.isdisjoint(POLYPHONIC_CORE_REDLINE_READINGS), (
    "Red-line spoken standalone readings must never be sunk to Fallback!"
)

# High-frequency standalone function-word primary readings protected from downward
# scaling when calibrating shared-weight polyphonic characters via multi-char word shares
# (e.g. standalone adverbial 地/de has a small multi-char share vs 地/di).
PROTECTED_FUNCTION_PRIMARY_READINGS: Set[Tuple[str, str]] = {
    ("了", "le"),
    ("的", "de"),
    ("得", "de"),
    ("地", "de"),
    ("着", "zhe"),
    ("还", "hai"),
    ("这", "zhe"),
    ("那", "na"),
    ("哪", "na"),
    ("么", "me"),
    ("呢", "ne"),
    ("啊", "a"),
    ("哦", "o"),
    ("嗯", "en"),
    ("不", "bu"),
    ("没", "mei"),
    ("和", "he"),
    ("都", "dou"),
    ("会", "hui"),
    ("给", "gei"),
    ("大", "da"),
    ("说", "shuo"),
    ("见", "jian"),
    ("无", "wu"),
    ("什", "shen"),
    ("为", "wei"),
    ("只", "zhi"),
    ("过", "guo"),
    ("把", "ba"),
    ("被", "bei"),
    ("要", "yao"),
    ("在", "zai"),
    ("是", "shi"),
    ("有", "you"),
}

# Footer preserved from upstream rime_ice.dict.yaml (A-Z, 0-9, 3G-5G, 3D打印)
RIME_ICE_FOOTER = """\
# 大写字母与数字造词（与上游 rime_ice.dict.yaml 保持一致）
A\tA
B\tB
C\tC
D\tD
E\tE
F\tF
G\tG
H\tH
I\tI
J\tJ
K\tK
L\tL
M\tM
N\tN
O\tO
P\tP
Q\tQ
R\tR
S\tS
T\tT
U\tU
V\tV
W\tW
X\tX
Y\tY
Z\tZ

0\tling
1\tyi
1\tyao
2\ter
3\tsan
4\tsi
5\twu
6\tliu
7\tqi
8\tba
9\tjiu

M1
M2
M3
M4
3G
4G
5G
2D
3D
4D
3D打印
"""


@dataclass(frozen=True)
class RawEntry:
    word: str
    pinyin: str
    weight: int
    source: str
    section: str = ""


@dataclass
class CompiledEntry:
    word: str
    pinyin: str
    t9_code: str
    weight: int            # true calibrated weight (for Wave 2 & Core librime)
    librime_weight: int    # isolated weight written to Wave 1 librime YAML
    source: str
    flags: List[str]


def is_cjk_char(ch: str) -> bool:
    code = ord(ch)
    return (
        0x4E00 <= code <= 0x9FFF
        or 0x3400 <= code <= 0x4DBF
        or 0xF900 <= code <= 0xFAFF
    )


def pinyin_to_t9(pinyin: str) -> str:
    out: List[str] = []
    for ch in pinyin:
        if ch in T9_MAP:
            out.append(T9_MAP[ch])
    return "".join(out)


def sha256_file(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while True:
            chunk = f.read(1 << 20)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def load_rime_dict_yaml(path: pathlib.Path, source: str) -> List[RawEntry]:
    if not path.is_file():
        raise FileNotFoundError(f"Missing required source dictionary: {path}")
    entries: List[RawEntry] = []
    in_body = False
    section = ""
    with path.open("r", encoding="utf-8") as f:
        for line in f:
            if not in_body:
                if line.startswith("..."):
                    in_body = True
                continue
            s = line.strip()
            if not s:
                continue
            if s.startswith("#"):
                if s.startswith("#####"):
                    section = s.lstrip("#").strip()
                continue
            parts = s.split("\t")
            word = parts[0].strip()
            if not word:
                continue
            pinyin = " ".join(parts[1].strip().lower().split()) if len(parts) >= 2 else ""
            wt = 0
            if len(parts) >= 3:
                wt_s = parts[2].strip().rstrip("%")
                try:
                    wt = int(wt_s)
                except ValueError:
                    wt = 0
            entries.append(RawEntry(word=word, pinyin=pinyin, weight=wt, source=source, section=section))
    return entries


def load_professional_terms(path: pathlib.Path) -> Set[str]:
    terms: Set[str] = set()
    if not path.is_file():
        return terms
    with path.open("r", encoding="utf-8") as f:
        for line in f:
            s = line.strip()
            if not s or s.startswith("#"):
                continue
            terms.add(s)
    return terms


def load_colloquial_backfill(path: pathlib.Path) -> List[RawEntry]:
    entries: List[RawEntry] = []
    if not path.is_file():
        return entries
    with path.open("r", encoding="utf-8") as f:
        for lineno, line in enumerate(f, 1):
            s = line.strip()
            if not s or s.startswith("#"):
                continue
            parts = s.split("\t")
            if len(parts) < 3:
                raise ValueError(f"{path}:{lineno}: expected word<TAB>pinyin<TAB>weight[<TAB>reason]")
            word = parts[0].strip()
            pinyin = " ".join(parts[1].strip().lower().split())
            if not VALID_PY_RE.match(pinyin):
                raise ValueError(f"{path}:{lineno}: invalid pinyin {pinyin!r} for {word!r}")
            if len(pinyin.split()) != len(word):
                raise ValueError(
                    f"{path}:{lineno}: syllable count ({len(pinyin.split())}) != word len ({len(word)}) for {word!r}"
                )
            weight = int(parts[2].strip())
            reason = parts[3].strip() if len(parts) >= 4 else "colloquial_backfill"
            entries.append(RawEntry(word=word, pinyin=pinyin, weight=weight, source="whitelist", section=reason))
    return entries


def build_dual_layer_dicts(
    source_dir: pathlib.Path,
    whitelist_dir: pathlib.Path,
    level1_count: int = 3500,
) -> Tuple[List[CompiledEntry], List[CompiledEntry], Dict[str, object]]:
    # Explicitly load ONLY curated sources (NEVER tencent.dict.yaml)
    d8105 = load_rime_dict_yaml(source_dir / "8105.dict.yaml", "8105")
    dbase = load_rime_dict_yaml(source_dir / "base.dict.yaml", "base")
    dext = load_rime_dict_yaml(source_dir / "ext.dict.yaml", "ext")
    dothers = load_rime_dict_yaml(source_dir / "others.dict.yaml", "others")

    pro_terms = load_professional_terms(whitelist_dir / "professional_terms.txt")
    pro_multi = sorted((t for t in pro_terms if len(t) >= 2), key=len, reverse=True)
    pro_re = re.compile("|".join(re.escape(t) for t in pro_multi)) if pro_multi else None
    colloquial = load_colloquial_backfill(whitelist_dir / "colloquial_backfill.tsv")

    # 1. Determine Level-1 common characters (top 3,500 BMP chars from 8105 + pro single chars)
    char_max_wt: Dict[str, int] = {}
    for r in d8105:
        if len(r.word) == 1 and ord(r.word) <= 0xFFFF and VALID_PY_RE.match(r.pinyin):
            if r.weight > char_max_wt.get(r.word, -1):
                char_max_wt[r.word] = r.weight

    ranked_chars = sorted(char_max_wt.items(), key=lambda kv: (-kv[1], kv[0]))
    level1_chars: Set[str] = {ch for ch, _ in ranked_chars[:level1_count]}
    for t in pro_terms:
        if len(t) == 1 and ord(t) <= 0xFFFF and t in char_max_wt:
            level1_chars.add(t)

    # Common BMP CJK set for multi-char word quality gating (Level-1 + chars in high-freq base words)
    common_chars: Set[str] = set(level1_chars)
    for r in dbase:
        if r.weight >= 500:
            for ch in r.word:
                if is_cjk_char(ch) and ord(ch) <= 0xFFFF:
                    common_chars.add(ch)

    # Track best entry per (word, pinyin) for Core and Fallback separately
    core_map: Dict[Tuple[str, str], CompiledEntry] = {}
    fallback_map: Dict[Tuple[str, str], CompiledEntry] = {}
    drop_reasons: collections.Counter = collections.Counter()

    def put_entry(
        target_map: Dict[Tuple[str, str], CompiledEntry],
        word: str,
        pinyin: str,
        weight: int,
        librime_weight: int,
        source: str,
        flags: List[str],
    ) -> None:
        key = (word, pinyin)
        t9 = pinyin_to_t9(pinyin)
        if not t9:
            drop_reasons["empty_t9"] += 1
            return
        existing = target_map.get(key)
        if existing is None:
            target_map[key] = CompiledEntry(
                word=word,
                pinyin=pinyin,
                t9_code=t9,
                weight=weight,
                librime_weight=librime_weight,
                source=source,
                flags=list(dict.fromkeys(flags)),
            )
        else:
            if weight > existing.weight:
                existing.weight = weight
                existing.source = source
            if librime_weight > existing.librime_weight:
                existing.librime_weight = librime_weight
            for fl in flags:
                if fl not in existing.flags:
                    existing.flags.append(fl)

    # 2. Partition 8105 single characters
    sunk_polyphonic_singles: List[Dict[str, object]] = []
    for r in d8105:
        if len(r.word) != 1 or not VALID_PY_RE.match(r.pinyin):
            drop_reasons["8105_invalid"] += 1
            continue
        is_nonbmp = ord(r.word) > 0xFFFF
        if (not is_nonbmp) and (r.word, r.pinyin) in POLYPHONIC_FALLBACK_SINGLE_READINGS:
            # Physical isolation: bound/literary secondary reading of ultra-high-frequency char
            # goes ONLY to Fallback as a single char (multi-char compounds stay in Core).
            fb_wt = max(1, min(5000, r.weight // 100)) if r.weight >= 100 else max(1, r.weight)
            put_entry(
                fallback_map,
                r.word,
                r.pinyin,
                fb_wt,
                1,
                "8105",
                ["POLYPHONIC_BOUND_FALLBACK", "FALLBACK_ONLY"],
            )
            sunk_polyphonic_singles.append(
                {
                    "word": r.word,
                    "pinyin": r.pinyin,
                    "t9_code": pinyin_to_t9(r.pinyin),
                    "raw_weight": r.weight,
                    "fallback_weight": fb_wt,
                }
            )
            continue
        if (not is_nonbmp) and r.word in level1_chars and (
            r.weight >= 50 or r.weight == char_max_wt.get(r.word, 0)
        ):
            fl = ["SINGLE_L1"]
            if r.word in pro_terms:
                fl.append("PRO_WHITELIST")
            put_entry(core_map, r.word, r.pinyin, max(1, r.weight), max(1, r.weight), "8105", fl)
        else:
            # Wave 1 librime weight isolation: keep all L2/L3/outside chars strictly below Core
            if is_nonbmp:
                lb_wt = 1
                fl = ["SINGLE_NONBMP", "FALLBACK_ONLY"]
            elif r.word in level1_chars:
                lb_wt = max(1, min(15, r.weight))
                fl = ["SINGLE_L1_RARE_READING", "FALLBACK_ONLY"]
            else:
                # Compress L2/L3 single-char weights to 1..20 so they stay reachable on exact
                # single-syllable lookup without competing against Core L1 chars in Poet beam.
                lb_wt = max(1, min(20, int(r.weight // 50) + 1))
                fl = ["SINGLE_L2", "FALLBACK_ONLY"]
            put_entry(fallback_map, r.word, r.pinyin, max(1, r.weight), lb_wt, "8105", fl)

    # 3. Partition base and ext multi-character entries
    for src, rows in (("base", dbase), ("ext", dext)):
        for r in rows:
            w, py, wt = r.word, r.pinyin, r.weight
            L = len(w)
            if L < 2 or not VALID_PY_RE.match(py):
                drop_reasons[f"{src}_invalid_py"] += 1
                continue
            if any(ord(c) > 0xFFFF for c in w):
                drop_reasons[f"{src}_nonbmp"] += 1
                continue
            # Reject repeated-character spam (len >= 4 of same char, e.g. 啊啊啊啊)
            if L >= 4 and len(set(w)) == 1:
                drop_reasons[f"{src}_repeated_spam"] += 1
                continue
            # Reject overly long phrases (len > 8)
            if L > 8:
                drop_reasons[f"{src}_too_long"] += 1
                continue
            # Reject low-weight pure number strings
            if L >= 4 and all(c in NUM_CHARS for c in w) and wt < 2000:
                drop_reasons[f"{src}_digit_string"] += 1
                continue

            is_pro_exact = w in pro_terms
            is_pro_match = is_pro_exact or (L <= 6 and pro_re is not None and bool(pro_re.search(w)))
            is_particle = L >= 3 and w[-1] in PARTICLES
            has_rare_char = any(is_cjk_char(c) and c not in common_chars for c in w)

            # Reject low-weight particle-tail fragments (e.g. 购物啊)
            if is_particle and not is_pro_exact and (L >= 5 or wt < 1000):
                drop_reasons[f"{src}_particle_fragment"] += 1
                continue

            # Professional / curated domain whitelist promotion into Core
            if is_pro_exact:
                core_wt = max(wt, 200)
                put_entry(core_map, w, py, core_wt, core_wt, src, ["CORE_WORD", "PRO_WHITELIST"])
                continue
            if is_pro_match and not is_particle and not has_rare_char and wt >= 50:
                # Preserve calibrated weight without artificial inflation so domain
                # compounds stay reachable without displacing high-frequency prefixes.
                put_entry(core_map, w, py, wt, wt, src, ["CORE_WORD", "PRO_MATCH"])
                continue

            if src == "base":
                core_min = {2: 180, 3: 150, 4: 420, 5: 700}.get(L, 1500)
                fb_min = {2: 110, 3: 115, 4: 250}.get(L, 10**9)
            else:
                core_min = {3: 250, 4: 600, 5: 1000}.get(L, 2500)
                fb_min = {3: 150, 4: 380}.get(L, 10**9)

            if (not has_rare_char) and wt >= core_min:
                put_entry(core_map, w, py, wt, wt, src, ["CORE_WORD"])
            elif (not is_particle) and L <= 4 and wt >= fb_min:
                # Fallback low-freq proper nouns / cold words (compressed weight 1..15 for Wave 1 librime)
                lb_wt = max(1, min(15, int(wt // 50) + 1))
                fl = ["FALLBACK_WORD", "FALLBACK_ONLY"]
                if has_rare_char:
                    fl.append("HAS_RARE_CHAR")
                put_entry(fallback_map, w, py, wt, lb_wt, src, fl)
            elif (not is_particle) and has_rare_char and L <= 4 and wt >= 200:
                lb_wt = max(1, min(15, int(wt // 100) + 1))
                put_entry(
                    fallback_map,
                    w,
                    py,
                    wt,
                    lb_wt,
                    src,
                    ["FALLBACK_WORD", "HAS_RARE_CHAR", "FALLBACK_ONLY"],
                )
            else:
                drop_reasons[f"{src}_below_threshold"] += 1

    # 4. Partition others.dict.yaml: keep curated tolerant readings ('容错词' & high-weight '错音错字提示'),
    #    strictly exclude '叠字' spam and 0-weight lines.
    for r in dothers:
        if r.section == "叠字":
            drop_reasons["others_diezi"] += 1
            continue
        if len(r.word) < 2 or not VALID_PY_RE.match(r.pinyin):
            drop_reasons["others_invalid"] += 1
            continue
        if r.weight >= 200:
            put_entry(core_map, r.word, r.pinyin, r.weight, r.weight, "others", ["CORE_WORD", "TOLERANT_READING"])
        elif r.section == "容错词" and r.weight >= 1:
            lb_wt = max(1, min(10, int(r.weight // 50) + 1))
            put_entry(
                fallback_map,
                r.word,
                r.pinyin,
                max(1, r.weight),
                lb_wt,
                "others",
                ["FALLBACK_WORD", "TOLERANT_READING", "FALLBACK_ONLY"],
            )
        else:
            drop_reasons["others_low_weight"] += 1

    # 5. Apply explicit colloquial backfill whitelist into Core
    for r in colloquial:
        put_entry(
            core_map,
            r.word,
            r.pinyin,
            r.weight,
            r.weight,
            "whitelist",
            ["CORE_WORD", "COLLOQUIAL_BACKFILL"],
        )

    # 5b. Calibrate retained Core polyphonic single characters whose 8105.dict.yaml weights
    #     are equal or near-equal across readings (shared total count). Allocate per-reading
    #     weights using smoothed reading shares from Core multi-char words, while skipping
    #     protected standalone function-word primary readings (e.g. 了/le, 的/de, 得/de, 地/de).
    word_reading_wt: Dict[Tuple[str, str], int] = collections.defaultdict(int)
    for e in core_map.values():
        if len(e.word) >= 2:
            syls = e.pinyin.split()
            if len(syls) == len(e.word):
                for ch, syl in zip(e.word, syls):
                    word_reading_wt[(ch, syl)] += e.weight

    core_singles_by_char: Dict[str, List[CompiledEntry]] = collections.defaultdict(list)
    for e in core_map.values():
        if len(e.word) == 1:
            core_singles_by_char[e.word].append(e)

    calibrated_polyphonic_chars = 0
    calibrated_polyphonic_entries = 0
    calibrated_samples: List[Dict[str, object]] = []
    alpha_smooth = 50.0
    for ch, entries_for_ch in sorted(core_singles_by_char.items()):
        if len(entries_for_ch) < 2:
            continue
        wts = [e.weight for e in entries_for_ch]
        max_w = max(wts)
        min_w = min(wts)
        if max_w < 50 or min_w < 0.85 * max_w:
            continue
        tot_word_wt = sum(word_reading_wt[(ch, e.pinyin)] for e in entries_for_ch)
        if tot_word_wt <= 0:
            continue
        denom = float(tot_word_wt) + alpha_smooth * float(len(entries_for_ch))
        changed = False
        per_reading_log: Dict[str, str] = {}
        for e in entries_for_ch:
            if (ch, e.pinyin) in PROTECTED_FUNCTION_PRIMARY_READINGS:
                per_reading_log[e.pinyin] = f"{e.weight}(protected)"
                continue
            share = (float(word_reading_wt[(ch, e.pinyin)]) + alpha_smooth) / denom
            new_wt = max(50, int(round(float(max_w) * share)))
            if new_wt != e.weight:
                old_wt = e.weight
                e.weight = new_wt
                e.librime_weight = new_wt
                if "POLYPHONIC_CALIBRATED" not in e.flags:
                    e.flags.append("POLYPHONIC_CALIBRATED")
                changed = True
                calibrated_polyphonic_entries += 1
                per_reading_log[e.pinyin] = f"{old_wt}->{new_wt}({share * 100:.1f}%)"
            else:
                per_reading_log[e.pinyin] = f"{e.weight}(unchanged)"
        if changed:
            calibrated_polyphonic_chars += 1
            if max_w >= 180000:
                calibrated_samples.append({"char": ch, "raw_weight": max_w, "readings": per_reading_log})

    # Ensure strict disjointness: if (word, pinyin) is in Core, remove from Fallback
    for key in list(core_map.keys()):
        if key in fallback_map:
            del fallback_map[key]

    core_entries = sorted(core_map.values(), key=lambda e: (-e.weight, e.word, e.pinyin))
    fallback_entries = sorted(fallback_map.values(), key=lambda e: (-e.weight, e.word, e.pinyin))

    sunk_polyphonic_singles.sort(key=lambda x: (-int(x["raw_weight"]), str(x["word"]), str(x["pinyin"])))
    calibrated_samples.sort(key=lambda x: (-int(x["raw_weight"]), str(x["char"])))

    stats: Dict[str, object] = {
        "level1_char_count": len(level1_chars),
        "common_char_count": len(common_chars),
        "pro_terms_count": len(pro_terms),
        "colloquial_backfill_count": len(colloquial),
        "polyphonic_sunk_single_count": len(sunk_polyphonic_singles),
        "polyphonic_sunk_singles": sunk_polyphonic_singles,
        "polyphonic_calibrated_char_count": calibrated_polyphonic_chars,
        "polyphonic_calibrated_entry_count": calibrated_polyphonic_entries,
        "polyphonic_calibrated_top_samples": calibrated_samples[:20],
        "source_counts": {
            "8105": len(d8105),
            "base": len(dbase),
            "ext": len(dext),
            "others": len(dothers),
            "tencent_excluded": True,
        },
        "drop_reasons": dict(sorted(drop_reasons.items())),
    }
    return core_entries, fallback_entries, stats


def write_rime_dict_yaml(
    path: pathlib.Path,
    name: str,
    description: str,
    entries: Sequence[CompiledEntry],
) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    header = (
        f"# Rime dictionary\n"
        f"# encoding: utf-8\n"
        f"#\n"
        f"# Generated by Tools/dict-builder/build_qizi_dicts.py ({SCHEMA_SPEC_VERSION})\n"
        f"# {description}\n"
        f"# Entries: {len(entries)}\n"
        f"---\n"
        f"name: {name}\n"
        f"version: \"{DICT_VERSION}\"\n"
        f"sort: by_weight\n"
        f"...\n"
    )
    with path.open("w", encoding="utf-8", newline="\n") as f:
        f.write(header)
        for e in entries:
            f.write(f"{e.word}\t{e.pinyin}\t{e.librime_weight}\n")


def write_rime_ice_master_yaml(path: pathlib.Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    content = (
        f"# Rime dictionary\n"
        f"# encoding: utf-8\n"
        f"#\n"
        f"# Generated by Tools/dict-builder/build_qizi_dicts.py ({SCHEMA_SPEC_VERSION})\n"
        f"# Dual-layer Core + Fallback dictionary (tencent.dict.yaml completely excluded)\n"
        f"\n"
        f"---\n"
        f"name: rime_ice\n"
        f"version: \"{DICT_VERSION}\"\n"
        f"import_tables:\n"
        f"  - cn_dicts/qizi_core      # 核心精校词库（3,500 一级字 + 高频常用词 + 专业词白名单）\n"
        f"  - cn_dicts/qizi_fallback  # 隔离兜底词库（二级/集外单字 + 低频专名，低权重不污染主句）\n"
        f"...\n"
        f"\n"
        f"{RIME_ICE_FOOTER}"
    )
    path.write_text(content, encoding="utf-8")


def write_wave2_tsv(
    path: pathlib.Path,
    tier_name: str,
    entries: Sequence[CompiledEntry],
    total_weight: float,
) -> None:
    """Write deterministic Wave 2 QiziT9Core intermediate TSV sorted by (t9_code, -weight, word)."""
    path.parent.mkdir(parents=True, exist_ok=True)
    ordered = sorted(entries, key=lambda e: (e.t9_code, -e.weight, e.word, e.pinyin))
    denom = max(total_weight, 1.0)
    with path.open("w", encoding="utf-8", newline="\n") as f:
        f.write(f"# QiziT9Core intermediate dictionary ({SCHEMA_SPEC_VERSION}, tier={tier_name})\n")
        f.write("# word\tpinyin\tt9_code\tweight\tlog10_prob\tflags\tsource\n")
        for e in ordered:
            prob = max(e.weight, 1) / denom
            log10_p = math.log10(prob)
            flags_s = ",".join(e.flags)
            f.write(f"{e.word}\t{e.pinyin}\t{e.t9_code}\t{e.weight}\t{log10_p:.6f}\t{flags_s}\t{e.source}\n")


def summarize_entries(entries: Sequence[CompiledEntry]) -> Dict[str, object]:
    by_src = collections.Counter(e.source for e in entries)
    by_len = collections.Counter(min(len(e.word), 6) for e in entries)
    len_dist = {("6+" if k == 6 else str(k)): v for k, v in sorted(by_len.items())}
    return {
        "entries": len(entries),
        "unique_words": len({e.word for e in entries}),
        "single_chars": len({e.word for e in entries if len(e.word) == 1}),
        "by_source": dict(sorted(by_src.items())),
        "by_length": len_dist,
    }


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--source-dir",
        type=pathlib.Path,
        default=DEFAULT_SOURCE_DIR,
        help="Directory containing source Rime *.dict.yaml files (default: Resources/SharedSupport)",
    )
    parser.add_argument(
        "--whitelist-dir",
        type=pathlib.Path,
        default=DEFAULT_WHITELIST_DIR,
        help="Directory containing professional_terms.txt and colloquial_backfill.tsv",
    )
    parser.add_argument(
        "--out-dir",
        type=pathlib.Path,
        required=True,
        help="Output directory for generated YAML dicts and Wave 2 intermediate TSVs",
    )
    parser.add_argument(
        "--level1-count",
        type=int,
        default=3500,
        help="Number of top single characters from 8105 to include in Core Dict (default: 3500)",
    )
    parser.add_argument(
        "--skip-intermediate",
        action="store_true",
        help="Only emit librime YAML artifacts (skip intermediate/*.tsv for faster CI builds if desired)",
    )
    args = parser.parse_args(argv)

    core_entries, fallback_entries, build_stats = build_dual_layer_dicts(
        source_dir=args.source_dir,
        whitelist_dir=args.whitelist_dir,
        level1_count=args.level1_count,
    )

    out_dir = args.out_dir
    core_yaml = out_dir / "cn_dicts" / "qizi_core.dict.yaml"
    fallback_yaml = out_dir / "cn_dicts" / "qizi_fallback.dict.yaml"
    master_yaml = out_dir / "rime_ice.dict.yaml"

    write_rime_dict_yaml(
        core_yaml,
        name="qizi_core",
        description="Core Dict: 3,500 Level-1 chars + curated high-frequency vocabulary + professional whitelist",
        entries=core_entries,
    )
    write_rime_dict_yaml(
        fallback_yaml,
        name="qizi_fallback",
        description="Fallback Dict: Level-2/3/outside single chars + low-frequency proper nouns (isolated low weights)",
        entries=fallback_entries,
    )
    write_rime_ice_master_yaml(master_yaml)

    total_wt = float(sum(e.weight for e in core_entries) + sum(e.weight for e in fallback_entries))
    inter_dir = out_dir / "intermediate"
    inter_dir.mkdir(parents=True, exist_ok=True)
    artifacts: Dict[str, Dict[str, object]] = {
        "rime_ice.dict.yaml": {"bytes": master_yaml.stat().st_size, "sha256": sha256_file(master_yaml)},
        "cn_dicts/qizi_core.dict.yaml": {"bytes": core_yaml.stat().st_size, "sha256": sha256_file(core_yaml)},
        "cn_dicts/qizi_fallback.dict.yaml": {"bytes": fallback_yaml.stat().st_size, "sha256": sha256_file(fallback_yaml)},
    }

    if not args.skip_intermediate:
        core_tsv = inter_dir / "qizi_core.tsv"
        fallback_tsv = inter_dir / "qizi_fallback.tsv"
        write_wave2_tsv(core_tsv, "core", core_entries, total_wt)
        write_wave2_tsv(fallback_tsv, "fallback", fallback_entries, total_wt)
        artifacts["intermediate/qizi_core.tsv"] = {"bytes": core_tsv.stat().st_size, "sha256": sha256_file(core_tsv)}
        artifacts["intermediate/qizi_fallback.tsv"] = {"bytes": fallback_tsv.stat().st_size, "sha256": sha256_file(fallback_tsv)}

    manifest = {
        "schema_spec_version": SCHEMA_SPEC_VERSION,
        "dict_version": DICT_VERSION,
        "generated_utc": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
        "tencent_excluded": True,
        "build_stats": build_stats,
        "core": summarize_entries(core_entries),
        "fallback": summarize_entries(fallback_entries),
        "total_entries": len(core_entries) + len(fallback_entries),
        "artifacts": artifacts,
    }
    manifest_path = inter_dir / "manifest.json"
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")

    sunk_list = build_stats.get("polyphonic_sunk_singles", [])
    sunk_summary = ", ".join(
        f"{item['word']}/{item['pinyin']}(t9={item['t9_code']},raw={item['raw_weight']}->fb={item['fallback_weight']})"
        for item in sunk_list
    )
    print(
        f"[build_qizi_dicts] Core={len(core_entries)} ({core_yaml.stat().st_size / 1e6:.2f} MB), "
        f"Fallback={len(fallback_entries)} ({fallback_yaml.stat().st_size / 1e6:.2f} MB), "
        f"Total={len(core_entries) + len(fallback_entries)} (tencent excluded)"
    )
    print(
        f"[build_qizi_dicts] Polyphonic isolation: sunk {len(sunk_list)} bound single-char readings -> Fallback: "
        f"{sunk_summary}"
    )
    print(
        f"[build_qizi_dicts] Polyphonic calibration: calibrated {build_stats.get('polyphonic_calibrated_entry_count', 0)} "
        f"entries across {build_stats.get('polyphonic_calibrated_char_count', 0)} retained Core polyphonic chars"
    )
    print(f"[build_qizi_dicts] Manifest written to {manifest_path}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

"""Metrics, Junk+Dup@5 evaluation, 5-way root-cause attribution, and baseline diffing."""

from __future__ import annotations

import math
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional, Sequence, Set, Tuple

T9_MAP = {
    "a": "2", "b": "2", "c": "2",
    "d": "3", "e": "3", "f": "3",
    "g": "4", "h": "4", "i": "4",
    "j": "5", "k": "5", "l": "5",
    "m": "6", "n": "6", "o": "6",
    "p": "7", "q": "7", "r": "7", "s": "7",
    "t": "8", "u": "8", "v": "8",
    "w": "9", "x": "9", "y": "9", "z": "9",
}

ROOT_CAUSES = (
    "RECALL_MISS_DICT",
    "RECALL_MISS_BEAM",
    "RANK_INVERSION_LM",
    "DUPLICATE_FLOOD",
    "STATE_MACHINE_BUG",
)


def pinyin_to_t9(pinyin: str) -> str:
    """Convert space/apostrophe-separated pinyin to T9 digits ('2'..'9')."""
    out: List[str] = []
    for ch in pinyin.lower():
        if ch in T9_MAP:
            out.append(T9_MAP[ch])
    return "".join(out)


def is_cjk_char(ch: str) -> bool:
    code = ord(ch)
    return (
        0x4E00 <= code <= 0x9FFF
        or 0x3400 <= code <= 0x4DBF
        or 0xF900 <= code <= 0xFAFF
    )


def has_cjk(text: str) -> bool:
    return any(is_cjk_char(c) for c in text)


def common_prefix_len(a: str, b: str) -> int:
    n = min(len(a), len(b))
    i = 0
    while i < n and a[i] == b[i]:
        i += 1
    return i


def levenshtein(a: str, b: str) -> int:
    if a == b:
        return 0
    la, lb = len(a), len(b)
    if abs(la - lb) > 2:
        # Fast path when caller only checks <= 1
        pass
    if la == 0:
        return lb
    if lb == 0:
        return la
    prev = list(range(lb + 1))
    for i, ca in enumerate(a, 1):
        curr = [i] + [0] * lb
        for j, cb in enumerate(b, 1):
            cost = 0 if ca == cb else 1
            curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
        prev = curr
    return prev[lb]


def is_near_duplicate(a: str, b: str) -> bool:
    """True if exact duplicate, or >=60% shared prefix and Levenshtein distance <= 1."""
    if a == b:
        return True
    if len(a) < 2 or len(b) < 2:
        return False
    max_len = max(len(a), len(b))
    if common_prefix_len(a, b) / max_len < 0.6:
        return False
    return levenshtein(a, b) <= 1


class DictReference:
    """Lightweight read-only index over repo Rime dicts for objective Junk & Dict-Miss attribution."""

    def __init__(self, shared_support_dir: Path) -> None:
        self.common_chars: Set[str] = set()
        self.all_chars: Set[str] = set()
        self.core_words: Set[str] = set()       # 8105 + base + ext + supplemental
        self.all_words: Set[str] = set()        # includes others + tencent
        self.word_pinyins: Dict[str, Set[str]] = {}
        self._load(shared_support_dir)

    def _load(self, d: Path) -> None:
        char_weights: Dict[str, int] = {}

        def parse_yaml_dict(path: Path, is_core: bool, collect_8105: bool = False) -> None:
            if not path.is_file():
                return
            in_body = False
            with path.open("r", encoding="utf-8", errors="ignore") as f:
                for line in f:
                    if not in_body:
                        if line.startswith("..."):
                            in_body = True
                        continue
                    s = line.strip()
                    if not s or s.startswith("#"):
                        continue
                    parts = s.split("\t")
                    word = parts[0]
                    if not word:
                        continue
                    py = parts[1].strip() if len(parts) >= 2 else ""
                    wt = 0
                    if len(parts) >= 3:
                        try:
                            wt = int(parts[2].strip().rstrip("%"))
                        except ValueError:
                            wt = 0
                    self.all_words.add(word)
                    if is_core:
                        self.core_words.add(word)
                    if len(word) == 1:
                        self.all_chars.add(word)
                        if collect_8105:
                            char_weights[word] = max(char_weights.get(word, 0), wt)
                    elif is_core and wt >= 500:
                        for ch in word:
                            if is_cjk_char(ch):
                                self.common_chars.add(ch)
                    if py:
                        norm_py = " ".join(py.split())
                        self.word_pinyins.setdefault(word, set()).add(norm_py)

        parse_yaml_dict(d / "8105.dict.yaml", is_core=True, collect_8105=True)
        parse_yaml_dict(d / "base.dict.yaml", is_core=True)
        parse_yaml_dict(d / "ext.dict.yaml", is_core=True)
        parse_yaml_dict(d / "hamster_supplemental.dict.yaml", is_core=True)
        parse_yaml_dict(d / "others.dict.yaml", is_core=False)
        parse_yaml_dict(d / "tencent.dict.yaml", is_core=False)

        # Top 3,500 common characters from 8105
        top_chars = sorted(char_weights.items(), key=lambda kv: (-kv[1], kv[0]))[:3500]
        for ch, _ in top_chars:
            self.common_chars.add(ch)

    def target_in_dict(self, target: str) -> bool:
        """Check whether target (or all constituent CJK chars/subwords) exists in dictionary."""
        if target in self.all_words:
            return True
        cjk = [c for c in target if is_cjk_char(c)]
        if not cjk:
            return True
        # For single words of length <= 3, require exact dictionary presence;
        # for sentences of length >= 4, check that every character is in the char table
        # (multi-word sentences are composed by the decoder, not stored verbatim).
        if len(cjk) <= 3:
            return target in self.all_words
        return all(c in self.all_chars for c in cjk)

    def is_junk_candidate(self, cand_text: str, target: str, has_valid_cjk_peer: bool) -> bool:
        """Objective, Wave-invariant junk signal for a candidate slot in Top-5."""
        if not cand_text or cand_text == target:
            return False
        # 1. Non-BMP / exotic extension characters not present in target
        if any(ord(c) > 0xFFFF and c not in target for c in cand_text):
            return True
        # 2. Non-CJK ASCII/symbol noise when target is pure CJK and valid CJK candidates exist
        target_is_pure_cjk = all(is_cjk_char(c) for c in target) if target else False
        if target_is_pure_cjk and has_valid_cjk_peer and not has_cjk(cand_text):
            return True
        # 3. Repeated identical character gibberish (e.g. '啊啊啊啊')
        if len(cand_text) >= 4 and len(set(cand_text)) == 1 and cand_text != target:
            return True
        # 4. Contains rare character outside common_chars (and not in target)
        if self.common_chars:
            if any(is_cjk_char(c) and c not in self.common_chars and c not in target for c in cand_text):
                return True
        # 5. Short 2-3 char non-core word (e.g. tencent/others garbage fragment)
        if (
            self.core_words
            and 2 <= len(cand_text) <= 3
            and all(is_cjk_char(c) for c in cand_text)
            and cand_text not in self.core_words
            and cand_text in self.all_words
        ):
            return True
        return False


def evaluate_top5_quality(
    top5_texts: Sequence[str],
    target: str,
    dict_ref: Optional[DictReference] = None,
) -> Dict[str, Any]:
    """Compute Junk@5, Dup@5, and combined Junk+Dup@5 on top-5 candidates."""
    slots = list(top5_texts[:5])
    denom = len(slots)
    if denom == 0:
        return {
            "denom": 0,
            "junk_slots": 0,
            "dup_slots": 0,
            "junk_or_dup_slots": 0,
            "junk_rate": 0.0,
            "dup_rate": 0.0,
            "junk_dup_rate": 0.0,
        }

    has_cjk_peer = any(has_cjk(t) for t in slots)
    junk_flags: List[bool] = []
    dup_flags: List[bool] = []

    for i, text in enumerate(slots):
        is_junk = (
            dict_ref.is_junk_candidate(text, target, has_cjk_peer)
            if dict_ref is not None
            else False
        )
        is_dup = any(is_near_duplicate(slots[j], text) for j in range(i))
        junk_flags.append(is_junk)
        dup_flags.append(is_dup)

    junk_slots = sum(junk_flags)
    dup_slots = sum(dup_flags)
    combined = sum(1 for j, d in zip(junk_flags, dup_flags) if j or d)
    return {
        "denom": denom,
        "junk_slots": junk_slots,
        "dup_slots": dup_slots,
        "junk_or_dup_slots": combined,
        "junk_rate": junk_slots / denom,
        "dup_rate": dup_slots / denom,
        "junk_dup_rate": combined / denom,
    }


def attribute_failure(
    group: str,
    target: str,
    rank: Optional[int],
    top5_quality: Dict[str, Any],
    passed_sm: Optional[bool],
    dict_ref: Optional[DictReference],
) -> Optional[str]:
    """Classify a non-Top-1 / failed case into one of 5 canonical root causes."""
    if group == "F":
        return None if passed_sm else "STATE_MACHINE_BUG"
    if rank == 1:
        return None
    if rank is None:
        if dict_ref is not None and not dict_ref.target_in_dict(target):
            return "RECALL_MISS_DICT"
        return "RECALL_MISS_BEAM"
    # Target was recalled (rank in 2..20)
    if top5_quality.get("dup_slots", 0) >= 2 or (rank > 5 and top5_quality.get("dup_slots", 0) >= 1):
        return "DUPLICATE_FLOOD"
    return "RANK_INVERSION_LM"


def percentile(values: Sequence[int | float], p: float) -> float:
    if not values:
        return 0.0
    xs = sorted(values)
    idx = (len(xs) - 1) * p
    lo = int(math.floor(idx))
    hi = int(math.ceil(idx))
    if lo == hi:
        return float(xs[lo])
    return float(xs[lo] + (xs[hi] - xs[lo]) * (idx - lo))


def aggregate_metrics(
    case_results: Sequence[Dict[str, Any]],
    all_keystroke_latencies_us: Sequence[int],
) -> Dict[str, Any]:
    """Aggregate all 10 core metrics + Group F pass rate + root-cause counts."""
    decode_cases = [r for r in case_results if r["group"] != "F"]
    f_cases = [r for r in case_results if r["group"] == "F"]

    def summarize_decode(items: Sequence[Dict[str, Any]]) -> Dict[str, Any]:
        n = len(items)
        if n == 0:
            return {
                "count": 0,
                "top1": 0.0,
                "top3": 0.0,
                "top5": 0.0,
                "mrr": 0.0,
                "first_full_sentence_hit": 0.0,
                "full_sentence_count": 0,
                "recall20": 0.0,
                "junk_at5": 0.0,
                "dup_at5": 0.0,
                "junk_dup_at5": 0.0,
                "avg_selections": 0.0,
                "avg_pages": 0.0,
                "avg_modifications": 0.0,
                "avg_pages_and_mods": 0.0,
                "strategy2_completion": 0.0,
                "root_causes": {k: 0 for k in ROOT_CAUSES},
            }

        top1 = sum(1 for x in items if x["rank"] == 1) / n
        top3 = sum(1 for x in items if x["rank"] is not None and x["rank"] <= 3) / n
        top5 = sum(1 for x in items if x["rank"] is not None and x["rank"] <= 5) / n
        recall20 = sum(1 for x in items if x["rank"] is not None and x["rank"] <= 20) / n
        mrr = sum((1.0 / x["rank"]) if x["rank"] else 0.0 for x in items) / n

        full_sents = [x for x in items if x.get("is_full_sentence")]
        full_hit = (
            sum(1 for x in full_sents if x["rank"] == 1) / len(full_sents)
            if full_sents
            else 0.0
        )

        total_slots = sum(x["top5_quality"]["denom"] for x in items)
        junk_at5 = (
            sum(x["top5_quality"]["junk_slots"] for x in items) / total_slots
            if total_slots
            else 0.0
        )
        dup_at5 = (
            sum(x["top5_quality"]["dup_slots"] for x in items) / total_slots
            if total_slots
            else 0.0
        )
        junk_dup_at5 = (
            sum(x["top5_quality"]["junk_or_dup_slots"] for x in items) / total_slots
            if total_slots
            else 0.0
        )

        avg_sel = sum(x["strategy2"]["selections"] for x in items) / n
        avg_pages = sum(x["strategy2"]["pages"] for x in items) / n
        avg_mods = sum(x["strategy2"]["modifications"] for x in items) / n
        comp_rate = sum(1 for x in items if x["strategy2"]["completed"]) / n

        rc_counts = {k: 0 for k in ROOT_CAUSES}
        for x in items:
            rc = x.get("root_cause")
            if rc in rc_counts:
                rc_counts[rc] += 1

        lat_list = [u for x in items for u in x.get("keystroke_latencies_us", [])]
        lat_stats = {
            "count": len(lat_list),
            "p50": round(percentile(lat_list, 0.50), 1),
            "p95": round(percentile(lat_list, 0.95), 1),
            "p99": round(percentile(lat_list, 0.99), 1),
            "max": float(max(lat_list)) if lat_list else 0.0,
            "mean": round(sum(lat_list) / len(lat_list), 1) if lat_list else 0.0,
        }

        return {
            "count": n,
            "top1": round(top1, 6),
            "top3": round(top3, 6),
            "top5": round(top5, 6),
            "mrr": round(mrr, 6),
            "first_full_sentence_hit": round(full_hit, 6),
            "full_sentence_count": len(full_sents),
            "recall20": round(recall20, 6),
            "junk_at5": round(junk_at5, 6),
            "dup_at5": round(dup_at5, 6),
            "junk_dup_at5": round(junk_dup_at5, 6),
            "avg_selections": round(avg_sel, 4),
            "avg_pages": round(avg_pages, 4),
            "avg_modifications": round(avg_mods, 4),
            "avg_pages_and_mods": round(avg_pages + avg_mods, 4),
            "strategy2_completion": round(comp_rate, 6),
            "latency_us": lat_stats,
            "root_causes": rc_counts,
        }

    by_group: Dict[str, Any] = {}
    for g in ("A", "B", "C", "D", "E"):
        by_group[g] = summarize_decode([r for r in decode_cases if r["group"] == g])

    # Group F summary
    f_total = len(f_cases)
    f_passed = sum(1 for r in f_cases if r.get("passed"))
    f_by_scenario: Dict[str, Dict[str, Any]] = {}
    for r in f_cases:
        sc = r.get("scenario", "unknown")
        bucket = f_by_scenario.setdefault(sc, {"count": 0, "passed": 0, "pass_rate": 0.0})
        bucket["count"] += 1
        if r.get("passed"):
            bucket["passed"] += 1
    for sc, b in f_by_scenario.items():
        b["pass_rate"] = round(b["passed"] / b["count"], 6) if b["count"] else 0.0

    by_group["F"] = {
        "count": f_total,
        "passed": f_passed,
        "failed": f_total - f_passed,
        "pass_rate": round(f_passed / f_total, 6) if f_total else 0.0,
        "by_scenario": f_by_scenario,
        "root_causes": {
            "STATE_MACHINE_BUG": f_total - f_passed,
        },
    }

    overall = summarize_decode(decode_cases)
    overall["latency_us"] = {
        "count": len(all_keystroke_latencies_us),
        "p50": round(percentile(all_keystroke_latencies_us, 0.50), 1),
        "p95": round(percentile(all_keystroke_latencies_us, 0.95), 1),
        "p99": round(percentile(all_keystroke_latencies_us, 0.99), 1),
        "max": float(max(all_keystroke_latencies_us)) if all_keystroke_latencies_us else 0.0,
        "mean": (
            round(sum(all_keystroke_latencies_us) / len(all_keystroke_latencies_us), 1)
            if all_keystroke_latencies_us
            else 0.0
        ),
    }
    overall["total_cases"] = len(case_results)
    overall["decode_cases"] = len(decode_cases)
    overall["group_f_cases"] = f_total
    overall["group_f_pass_rate"] = by_group["F"]["pass_rate"]
    overall["root_causes"]["STATE_MACHINE_BUG"] = f_total - f_passed

    return {
        "overall": overall,
        "by_group": by_group,
    }


def compare_reports(
    baseline: Dict[str, Any],
    current: Dict[str, Any],
) -> Dict[str, Any]:
    """Compare current eval report against baseline and evaluate CI regression gate."""
    base_cases = {c["id"]: c for c in baseline.get("cases", [])}
    curr_cases = {c["id"]: c for c in current.get("cases", [])}

    severe_broke: List[Dict[str, Any]] = []
    broke: List[Dict[str, Any]] = []
    fixed: List[Dict[str, Any]] = []
    regressions: List[Dict[str, Any]] = []

    for cid, base_c in base_cases.items():
        curr_c = curr_cases.get(cid)
        if curr_c is None:
            continue
        group = base_c["group"]
        if group == "F":
            bp = bool(base_c.get("passed"))
            cp = bool(curr_c.get("passed"))
            if bp and not cp:
                entry = {
                    "id": cid,
                    "group": "F",
                    "scenario": curr_c.get("scenario", ""),
                    "target": curr_c.get("target", ""),
                    "digits": curr_c.get("digits", ""),
                    "base_rank": "PASS",
                    "curr_rank": "FAIL",
                    "mrr_drop": 1.0,
                    "severe": True,
                    "root_cause": "STATE_MACHINE_BUG",
                    "detail": curr_c.get("failure_reason", ""),
                    "curr_top5": [],
                }
                severe_broke.append(entry)
                broke.append(entry)
                regressions.append(entry)
            elif not bp and cp:
                fixed.append({"id": cid, "group": "F", "target": curr_c.get("target", "")})
            continue

        br = base_c.get("rank")
        cr = curr_c.get("rank")
        b_mrr = (1.0 / br) if br else 0.0
        c_mrr = (1.0 / cr) if cr else 0.0
        mrr_drop = b_mrr - c_mrr

        if br == 1 and (cr is None or cr > 5):
            entry = {
                "id": cid,
                "group": group,
                "target": curr_c.get("target", ""),
                "digits": curr_c.get("digits", ""),
                "base_rank": br,
                "curr_rank": cr,
                "mrr_drop": round(mrr_drop, 4),
                "severe": True,
                "root_cause": curr_c.get("root_cause", "UNKNOWN"),
                "curr_top5": curr_c.get("final_top5", []),
            }
            severe_broke.append(entry)
            broke.append(entry)
            regressions.append(entry)
        elif br == 1 and cr != 1:
            entry = {
                "id": cid,
                "group": group,
                "target": curr_c.get("target", ""),
                "digits": curr_c.get("digits", ""),
                "base_rank": br,
                "curr_rank": cr,
                "mrr_drop": round(mrr_drop, 4),
                "severe": False,
                "root_cause": curr_c.get("root_cause", "UNKNOWN"),
                "curr_top5": curr_c.get("final_top5", []),
            }
            broke.append(entry)
            regressions.append(entry)
        elif mrr_drop > 1e-9:
            regressions.append({
                "id": cid,
                "group": group,
                "target": curr_c.get("target", ""),
                "digits": curr_c.get("digits", ""),
                "base_rank": br,
                "curr_rank": cr,
                "mrr_drop": round(mrr_drop, 4),
                "severe": False,
                "root_cause": curr_c.get("root_cause", "UNKNOWN"),
                "curr_top5": curr_c.get("final_top5", []),
            })
        elif br != 1 and cr == 1:
            fixed.append({
                "id": cid,
                "group": group,
                "target": curr_c.get("target", ""),
                "base_rank": br,
                "curr_rank": cr,
            })

    regressions.sort(key=lambda r: (not r["severe"], -r["mrr_drop"], r["id"]))

    base_ov = baseline["summary"]["overall"]
    curr_ov = current["summary"]["overall"]
    delta_mrr = round(curr_ov["mrr"] - base_ov["mrr"], 6)
    gate_passed = (len(severe_broke) == 0) and (delta_mrr >= -1e-9)

    reasons: List[str] = []
    if len(severe_broke) > 0:
        reasons.append(f"SevereBroke = {len(severe_broke)} (> 0)")
    if delta_mrr < -1e-9:
        reasons.append(f"Net MRR delta = {delta_mrr:+.6f} (< 0)")

    return {
        "gate_passed": gate_passed,
        "gate_reasons": reasons,
        "severe_broke_count": len(severe_broke),
        "broke_count": len(broke),
        "fixed_count": len(fixed),
        "delta_mrr": delta_mrr,
        "baseline_overall": base_ov,
        "current_overall": curr_ov,
        "baseline_by_group": baseline["summary"]["by_group"],
        "current_by_group": current["summary"]["by_group"],
        "top30_regressions": regressions[:30],
    }

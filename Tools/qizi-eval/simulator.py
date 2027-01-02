"""Keystroke-by-keystroke T9 simulator (Strategy 1, Strategy 2, and Group F state machine)."""

from __future__ import annotations

from typing import Any, Dict, List, Optional, Sequence, Tuple

from adapters.base import Candidate, EngineAdapter, StepResult
from metrics import (
    DictReference,
    attribute_failure,
    evaluate_top5_quality,
    is_cjk_char,
    pinyin_to_t9,
)

PAGE_SIZE = 5


def _cjk_len(text: str) -> int:
    return sum(1 for c in text if is_cjk_char(c))


def _find_exact_rank(candidates: Sequence[Candidate], target: str) -> Optional[int]:
    for i, c in enumerate(candidates, 1):
        if c.text == target:
            return i
    return None


def run_strategy1_direct(
    adapter: EngineAdapter,
    case: Dict[str, Any],
    dict_ref: Optional[DictReference] = None,
    candidate_limit: int = 20,
    reset_after: bool = True,
) -> Tuple[Dict[str, Any], Optional[StepResult]]:
    """Strategy 1: feed digits one by one, track per-keystroke Top-20 & native latency."""
    adapter.reset()
    digits: str = case["digits"]
    target: str = case["target"]
    group: str = case["group"]

    latencies_us: List[int] = []
    first_hit_key: Optional[int] = None
    last_step: Optional[StepResult] = None

    for idx, ch in enumerate(digits, 1):
        if ch in "23456789":
            step = adapter.push_digit(ch, limit=candidate_limit)
        else:
            step = adapter.push_key(ch, limit=candidate_limit)
        latencies_us.append(step.latency_us)
        last_step = step
        if first_hit_key is None and _find_exact_rank(step.candidates, target) == 1:
            first_hit_key = idx

    final_cands = last_step.candidates if last_step else []
    final_texts = [c.text for c in final_cands]
    rank = _find_exact_rank(final_cands, target)
    top5_q = evaluate_top5_quality(final_texts[:5], target, dict_ref)
    root_cause = attribute_failure(
        group=group,
        target=target,
        rank=rank,
        top5_quality=top5_q,
        passed_sm=None,
        dict_ref=dict_ref,
    )

    if reset_after:
        adapter.reset()
    res = {
        "rank": rank,
        "final_top5": final_texts[:5],
        "final_top20_count": len(final_texts),
        "final_preedit": last_step.preedit if last_step else "",
        "first_hit_key": first_hit_key,
        "keystroke_latencies_us": latencies_us,
        "top5_quality": top5_q,
        "root_cause": root_cause,
        "is_full_sentence": _cjk_len(target) >= 4,
    }
    return res, last_step


def _split_char_digit_spans(case: Dict[str, Any]) -> List[Tuple[str, str]]:
    """Map each target character to its clean T9 digit span for fallback single-char typing."""
    target: str = case["target"]
    py_src: str = case.get("clean_pinyin") or case.get("pinyin") or ""
    syllables = [s for s in py_src.replace("'", " ").split() if s]
    cjk_chars = [c for c in target if is_cjk_char(c)]
    if len(syllables) == len(target):
        return [(ch, pinyin_to_t9(sy)) for ch, sy in zip(target, syllables)]
    if len(syllables) == len(cjk_chars):
        out: List[Tuple[str, str]] = []
        si = 0
        for ch in target:
            if is_cjk_char(ch):
                out.append((ch, pinyin_to_t9(syllables[si])))
                si += 1
            else:
                out.append((ch, ch))
        return out
    return [(ch, "") for ch in target]


def _reenter_digits(adapter: EngineAdapter, rem_digits: str, limit: int) -> Optional[StepResult]:
    """Re-enter remaining clean digits in Strategy 2 via single-shot replace_input (identical candidates)."""
    if not rem_digits:
        adapter.reset()
        return None
    if all(ch in "23456789" for ch in rem_digits):
        return adapter.replace_input(rem_digits, limit=limit)
    adapter.reset()
    last: Optional[StepResult] = None
    for ch in rem_digits:
        if ch in "23456789":
            last = adapter.push_digit(ch, limit=limit)
        elif ch:
            last = adapter.push_key(ch, limit=limit)
    return last


def run_strategy2_greedy(
    adapter: EngineAdapter,
    case: Dict[str, Any],
    candidate_limit: int = 20,
    initial_step: Optional[StepResult] = None,
) -> Dict[str, Any]:
    """Strategy 2: human-like greedy segmented selection (Top-5 -> prefix -> paging -> modify).

    Important: resets composition without committing final sentence to keep userdb clean
    and order-independent across Groups A-E.
    """
    target: str = case["target"]
    digits: str = case["digits"]
    char_spans = _split_char_digit_spans(case)

    selections = 0
    pages = 0
    modifications = 0
    produced = ""

    if initial_step is not None:
        last_step: Optional[StepResult] = initial_step
    else:
        last_step = _reenter_digits(adapter, digits, candidate_limit)

    max_steps = max(len(target) * 2 + 4, 12)
    step_count = 0

    while produced != target and step_count < max_steps:
        step_count += 1
        rem = target[len(produced):]
        cands = last_step.candidates if last_step else []

        # 1. Exact match in Top-5 (first screen, 0 page flips)
        exact_top5 = next((c for c in cands[:PAGE_SIZE] if c.text == rem), None)
        if exact_top5 is not None:
            selections += 1
            produced += exact_top5.text
            break

        # 2. Longest prefix match of `rem` in Top-5 (page 0, 0 page flips)
        best_top5: Optional[Candidate] = None
        for c in cands[:PAGE_SIZE]:
            if c.text and rem.startswith(c.text):
                if best_top5 is None or len(c.text) > len(best_top5.text):
                    best_top5 = c

        if best_top5 is not None:
            selections += 1
            produced += best_top5.text
            if produced == target:
                break
            sel_res = adapter.select_candidate(best_top5.index, limit=candidate_limit)
            # If the engine prematurely committed or emptied composition while tail remains,
            # human must re-type remaining clean digits (recorded as a modification).
            if sel_res.commit_text or not sel_res.input_keys:
                modifications += 1
                rem_digits = "".join(d for _, d in char_spans[len(produced):])
                last_step = _reenter_digits(adapter, rem_digits, candidate_limit)
            else:
                last_step = sel_res
            continue

        # 3. Search deeper pages (indices 5..19) for exact match or longest prefix
        best_deep: Optional[Candidate] = None
        for c in cands[PAGE_SIZE:]:
            if c.text and rem.startswith(c.text):
                if best_deep is None or len(c.text) > len(best_deep.text):
                    best_deep = c
                elif len(c.text) == len(best_deep.text) and c.index < best_deep.index:
                    best_deep = c

        if best_deep is not None:
            pages += best_deep.index // PAGE_SIZE
            selections += 1
            produced += best_deep.text
            if produced == target:
                break
            sel_res = adapter.select_candidate(best_deep.index, limit=candidate_limit)
            if sel_res.commit_text or not sel_res.input_keys:
                modifications += 1
                rem_digits = "".join(d for _, d in char_spans[len(produced):])
                last_step = _reenter_digits(adapter, rem_digits, candidate_limit)
            else:
                last_step = sel_res
            continue

        # 4. Neither exact nor prefix found in Top-20: human modifies / re-types next char cleanly
        modifications += 1
        next_ch, next_digits = char_spans[len(produced)]
        if not next_digits:
            break
        char_step = _reenter_digits(adapter, next_digits, candidate_limit)
        char_cands = char_step.candidates if char_step else []
        match_c = next((c for c in char_cands if c.text == next_ch), None)
        if match_c is not None:
            pages += match_c.index // PAGE_SIZE
            selections += 1
            produced += next_ch
        else:
            # Even isolated char not in Top-20: count extra deep page flip + selection
            pages += 4
            selections += 1
            produced += next_ch

        if produced == target:
            break
        rem_digits = "".join(d for _, d in char_spans[len(produced):])
        last_step = _reenter_digits(adapter, rem_digits, candidate_limit)

    adapter.reset()
    return {
        "selections": selections,
        "pages": pages,
        "modifications": modifications,
        "completed": produced == target,
        "produced": produced,
    }


def _type_digits(adapter: EngineAdapter, keys: str, limit: int = 20) -> Tuple[Optional[StepResult], List[int]]:
    lats: List[int] = []
    step: Optional[StepResult] = None
    for ch in keys:
        if ch in "23456789":
            step = adapter.push_digit(ch, limit=limit)
        else:
            step = adapter.push_key(ch, limit=limit)
        lats.append(step.latency_us)
    return step, lats


def run_group_f_script(
    adapter: EngineAdapter,
    case: Dict[str, Any],
    candidate_limit: int = 20,
) -> Dict[str, Any]:
    """Execute Group F interactive state-machine script honestly against the real engine.

    Never fakes passes: records exact observed engine behavior vs target UX invariant.
    """
    scenario: str = case["scenario"]
    params: Dict[str, Any] = case["params"]
    latencies: List[int] = []

    adapter.reset()

    if scenario == "partial_select_keep_tail":
        # Type 4+ char digits, select a prefix candidate (2-3 chars), verify:
        # 1) NOT prematurely committed to host
        # 2) remaining tail digits/preedit preserved
        # 3) selecting tail candidate produces full target sentence
        digits = params["digits"]
        prefix_word = params["prefix_word"]
        tail_word = params["tail_word"]
        full_target = case["target"]

        step, lats = _type_digits(adapter, digits, candidate_limit)
        latencies.extend(lats)
        cands = step.candidates if step else []
        pref_cand = next((c for c in cands if c.text == prefix_word), None)
        if pref_cand is None:
            # Even if librime doesn't emit prefix word in full-sentence Top-20, record honestly!
            adapter.reset()
            return _f_result(
                case,
                passed=False,
                reason=f"prefix_candidate_not_emitted:{prefix_word} (top5={[c.text for c in cands[:5]]})",
                latencies=latencies,
            )

        sel1 = adapter.select_candidate(pref_cand.index, limit=candidate_limit)
        latencies.append(sel1.latency_us)
        if sel1.commit_text:
            adapter.reset()
            return _f_result(
                case,
                passed=False,
                reason=f"premature_commit_on_prefix:{sel1.commit_text}",
                latencies=latencies,
            )
        if not sel1.input_keys or not sel1.preedit:
            adapter.reset()
            return _f_result(
                case,
                passed=False,
                reason=f"tail_lost_after_prefix_select:input={sel1.input_keys!r},preedit={sel1.preedit!r}",
                latencies=latencies,
            )

        tail_cand = next((c for c in sel1.candidates if c.text == tail_word), None)
        if tail_cand is None:
            adapter.reset()
            return _f_result(
                case,
                passed=False,
                reason=f"tail_candidate_missing:{tail_word} (top5={[c.text for c in sel1.candidates[:5]]})",
                latencies=latencies,
            )

        sel2 = adapter.select_candidate(tail_cand.index, limit=candidate_limit)
        latencies.append(sel2.latency_us)
        committed = sel2.commit_text
        if not committed:
            c_step = adapter.commit(limit=candidate_limit)
            latencies.append(c_step.latency_us)
            committed = c_step.commit_text
        adapter.reset()
        passed = committed == full_target
        return _f_result(
            case,
            passed=passed,
            reason="" if passed else f"final_commit_mismatch:got={committed!r},want={full_target!r}",
            latencies=latencies,
        )

    if scenario == "partial_select_backspace_undo":
        # Type 4+ char digits -> select 2-char prefix -> press BackSpace ->
        # verify composition reverts prefix selection back to raw pinyin/digits
        # (and was not prematurely committed).
        digits = params["digits"]
        prefix_word = params["prefix_word"]

        step, lats = _type_digits(adapter, digits, candidate_limit)
        latencies.extend(lats)
        cands = step.candidates if step else []
        pref_cand = next((c for c in cands if c.text == prefix_word), None)
        if pref_cand is None:
            adapter.reset()
            return _f_result(
                case,
                passed=False,
                reason=f"prefix_candidate_not_emitted:{prefix_word} (top5={[c.text for c in cands[:5]]})",
                latencies=latencies,
            )

        sel1 = adapter.select_candidate(pref_cand.index, limit=candidate_limit)
        latencies.append(sel1.latency_us)
        if sel1.commit_text:
            adapter.reset()
            return _f_result(
                case,
                passed=False,
                reason=f"premature_commit_prevents_undo:{sel1.commit_text}",
                latencies=latencies,
            )

        # Backspace until tail digits are gone or undo happens; test single backspace semantics:
        # Target UX: when remaining digits are still present, backspace deletes last digit;
        # when remaining digits are cleared, backspace pops committed segment back to pinyin.
        # Here we first select prefix, verify preedit contains prefix_word, then backspace
        # len(tail_digits) + 1 times (or check immediate undo if librime reverts selection on 1st BS).
        tail_digits = params["tail_digits"]
        bs_res = adapter.backspace(limit=candidate_limit)
        latencies.append(bs_res.latency_us)
        # In Rime, pressing BackSpace right after selecting a prefix pops the selection OR deletes a digit.
        # Either way:
        # Case A (Rime native): 1st BS un-selects the prefix segment -> prefix_word disappears from preedit & input_keys == digits
        # Case B (QiziT9Core stack): BS deletes tail digits, then next BS pops committed prefix back to digits.
        reverted_cleanly = (
            prefix_word not in bs_res.preedit
            and bs_res.input_keys == digits
        )
        if not reverted_cleanly:
            # Try deleting remaining tail digits then 1 more BS to pop prefix
            cur = bs_res
            for _ in range(len(tail_digits)):
                if prefix_word not in cur.preedit:
                    break
                cur = adapter.backspace(limit=candidate_limit)
                latencies.append(cur.latency_us)
            reverted_cleanly = (
                prefix_word not in cur.preedit
                and len(cur.input_keys) >= len(params["prefix_digits"])
                and cur.input_keys.startswith(params["prefix_digits"])
            )
            bs_res = cur

        adapter.reset()
        return _f_result(
            case,
            passed=reverted_cleanly,
            reason="" if reverted_cleanly else f"undo_failed:input={bs_res.input_keys!r},preedit={bs_res.preedit!r}",
            latencies=latencies,
        )

    if scenario == "multi_lock_then_backspace":
        # Type multi-syllable digits -> lock span 1 -> lock span 2 -> backspace across span 2 ->
        # verify lock 1 survives, lock 2 is invalidated cleanly, and composition stays consistent.
        digits = params["digits"]
        lock1_pos = int(params["lock1_pos"])
        lock1_len = int(params["lock1_len"])
        lock1_syl = params["lock1_syl"]
        lock2_pos = int(params["lock2_pos"])
        lock2_len = int(params["lock2_len"])
        lock2_syl = params["lock2_syl"]

        step, lats = _type_digits(adapter, digits, candidate_limit)
        latencies.extend(lats)

        l1 = adapter.lock_syllable(lock1_pos, lock1_len, lock1_syl, limit=candidate_limit)
        latencies.append(l1.latency_us)
        if not l1.handled or lock1_syl not in l1.input_keys:
            adapter.reset()
            return _f_result(
                case,
                passed=False,
                reason=f"lock1_failed:handled={l1.handled},input={l1.input_keys!r}",
                latencies=latencies,
            )

        l2 = adapter.lock_syllable(lock2_pos, lock2_len, lock2_syl, limit=candidate_limit)
        latencies.append(l2.latency_us)
        if not l2.handled or (lock1_syl + lock2_syl) not in l2.input_keys:
            adapter.reset()
            return _f_result(
                case,
                passed=False,
                reason=f"lock2_failed:handled={l2.handled},input={l2.input_keys!r}",
                latencies=latencies,
            )

        # Backspace tail digits + 1 char of lock2, then check lock1 still intact & lock2 invalidated
        tail_len = len(digits) - (lock2_pos + lock2_len)
        cur = l2
        for _ in range(tail_len + 1):
            cur = adapter.backspace(limit=candidate_limit)
            latencies.append(cur.latency_us)

        lock1_intact = cur.input_keys.startswith(lock1_syl)
        lock2_broken = not cur.input_keys.startswith(lock1_syl + lock2_syl)
        # Re-push the last digit of lock2's original code: lock2 must NOT zombie-resurrect!
        re_digit = digits[lock2_pos + lock2_len - 1]
        after_repush = adapter.push_digit(re_digit, limit=candidate_limit)
        latencies.append(after_repush.latency_us)
        no_zombie_lock = lock1_syl in after_repush.input_keys and (
            (lock1_syl + lock2_syl) not in after_repush.input_keys
        )

        adapter.reset()
        passed = lock1_intact and lock2_broken and no_zombie_lock and len(after_repush.candidates) > 0
        return _f_result(
            case,
            passed=passed,
            reason=""
            if passed
            else (
                f"multi_lock_bs_mismatch:lock1_intact={lock1_intact},lock2_broken={lock2_broken},"
                f"no_zombie={no_zombie_lock},after_input={after_repush.input_keys!r}"
            ),
            latencies=latencies,
        )

    if scenario == "mixed_alnum_prefix_select":
        # Mixed Chinese + ASCII/number prefix selection:
        # Type prefix digits -> select Chinese prefix -> push ASCII/digits -> type tail Chinese digits ->
        # verify prefix not corrupted and tail composes cleanly.
        prefix_digits = params["prefix_digits"]
        prefix_word = params["prefix_word"]
        mid_ascii = params["mid_ascii"]
        tail_digits = params["tail_digits"]
        tail_word = params["tail_word"]

        step1, lats1 = _type_digits(adapter, prefix_digits, candidate_limit)
        latencies.extend(lats1)
        c1 = next((c for c in (step1.candidates if step1 else []) if c.text == prefix_word), None)
        if c1 is None:
            adapter.reset()
            return _f_result(
                case,
                passed=False,
                reason=f"mixed_prefix_missing:{prefix_word}",
                latencies=latencies,
            )

        sel1 = adapter.select_candidate(c1.index, limit=candidate_limit)
        latencies.append(sel1.latency_us)
        committed_parts: List[str] = []
        if sel1.commit_text:
            committed_parts.append(sel1.commit_text)
        else:
            cm = adapter.commit(limit=candidate_limit)
            latencies.append(cm.latency_us)
            if cm.commit_text:
                committed_parts.append(cm.commit_text)

        # Feed ASCII/digit token directly (in T9 schema digits '2'..'9' are T9 keys,
        # so mixed ASCII letters/0/1 test whether engine leaks/corrupts composition!)
        for ch in mid_ascii:
            res = adapter.push_key(ch, limit=candidate_limit)
            latencies.append(res.latency_us)
            if res.commit_text:
                committed_parts.append(res.commit_text)
            elif not res.handled:
                committed_parts.append(ch)
            # If engine swallowed ASCII letter into composition, fail when tail composes wrong!

        step2, lats2 = _type_digits(adapter, tail_digits, candidate_limit)
        latencies.extend(lats2)
        c2 = next((c for c in (step2.candidates if step2 else []) if c.text == tail_word), None)
        if c2 is None:
            adapter.reset()
            return _f_result(
                case,
                passed=False,
                reason=f"mixed_tail_corrupted:want={tail_word!r},input={step2.input_keys if step2 else ''!r},"
                f"top5={[c.text for c in (step2.candidates[:5] if step2 else [])]}",
                latencies=latencies,
            )
        sel2 = adapter.select_candidate(c2.index, limit=candidate_limit)
        latencies.append(sel2.latency_us)
        if sel2.commit_text:
            committed_parts.append(sel2.commit_text)
        else:
            cm2 = adapter.commit(limit=candidate_limit)
            latencies.append(cm2.latency_us)
            if cm2.commit_text:
                committed_parts.append(cm2.commit_text)

        adapter.reset()
        assembled = "".join(committed_parts)
        expected = f"{prefix_word}{mid_ascii}{tail_word}"
        passed = assembled == expected
        return _f_result(
            case,
            passed=passed,
            reason="" if passed else f"mixed_output_mismatch:got={assembled!r},want={expected!r}",
            latencies=latencies,
        )

    if scenario == "post_commit_backspace_undo_learn":
        # Type digits -> pick a non-Top-1 candidate -> commit (triggers learning) ->
        # immediately invoke undo_last_commit() -> re-type same digits ->
        # verify the engine supports atomic learning rollback AND candidate order was restored.
        digits = params["digits"]
        step0, lats0 = _type_digits(adapter, digits, candidate_limit)
        latencies.extend(lats0)
        cands0 = step0.candidates if step0 else []
        if len(cands0) < 3:
            adapter.reset()
            return _f_result(
                case,
                passed=False,
                reason=f"insufficient_candidates_for_undo_test:{len(cands0)}",
                latencies=latencies,
            )
        orig_top1 = cands0[0].text
        chosen = cands0[2]  # pick rank #3 candidate to commit

        sel = adapter.select_candidate(chosen.index, limit=candidate_limit)
        latencies.append(sel.latency_us)
        if not sel.commit_text:
            cm = adapter.commit(limit=candidate_limit)
            latencies.append(cm.latency_us)

        undo_res = adapter.undo_last_commit(limit=candidate_limit)
        latencies.append(undo_res.latency_us)
        atomic_supported = bool(undo_res.extra.get("atomic_undo_supported", False))

        # Re-type same digits and inspect whether top-1 was polluted by the undone commit
        adapter.reset()
        step1, lats1 = _type_digits(adapter, digits, candidate_limit)
        latencies.extend(lats1)
        new_top1 = step1.candidates[0].text if (step1 and step1.candidates) else ""
        adapter.reset()

        # Pass ONLY if engine natively supports atomic post-commit learning rollback AND top-1 is preserved
        passed = atomic_supported and (new_top1 == orig_top1)
        reason = ""
        if not passed:
            reason = (
                f"no_atomic_undo_learning:supported={atomic_supported},"
                f"orig_top1={orig_top1!r},chosen={chosen.text!r},after_top1={new_top1!r}"
            )
        return _f_result(case, passed=passed, reason=reason, latencies=latencies)

    if scenario == "reset_clears_all_state":
        # Type digits (+ optional lock) -> reset -> verify empty input/preedit/candidates ->
        # type fresh probe digits -> verify clean decoding with zero leftover state.
        digits = params["digits"]
        probe_digits = params["probe_digits"]
        probe_target = params["probe_target"]

        step, lats = _type_digits(adapter, digits, candidate_limit)
        latencies.extend(lats)
        if params.get("lock_syl"):
            lres = adapter.lock_syllable(0, int(params["lock_len"]), params["lock_syl"], limit=candidate_limit)
            latencies.append(lres.latency_us)

        adapter.reset()
        st = adapter.get_state(limit=candidate_limit)
        if st.input_keys or st.preedit or st.candidates:
            return _f_result(
                case,
                passed=False,
                reason=f"stale_state_after_reset:input={st.input_keys!r},preedit={st.preedit!r},cands={len(st.candidates)}",
                latencies=latencies,
            )

        p_step, p_lats = _type_digits(adapter, probe_digits, candidate_limit)
        latencies.extend(p_lats)
        p_cands = [c.text for c in (p_step.candidates[:5] if p_step else [])]
        adapter.reset()
        passed = probe_target in p_cands
        return _f_result(
            case,
            passed=passed,
            reason="" if passed else f"probe_polluted_after_reset:want={probe_target!r},got={p_cands}",
            latencies=latencies,
        )

    adapter.reset()
    return _f_result(case, passed=False, reason=f"unknown_scenario:{scenario}", latencies=latencies)


def _f_result(
    case: Dict[str, Any],
    passed: bool,
    reason: str,
    latencies: List[int],
) -> Dict[str, Any]:
    return {
        "id": case["id"],
        "group": "F",
        "scenario": case["scenario"],
        "target": case.get("target", ""),
        "digits": case.get("digits", ""),
        "passed": passed,
        "failure_reason": reason,
        "root_cause": None if passed else "STATE_MACHINE_BUG",
        "keystroke_latencies_us": latencies,
    }

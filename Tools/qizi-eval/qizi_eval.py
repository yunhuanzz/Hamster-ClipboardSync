#!/usr/bin/env python3
"""qizi-eval: Automated keystroke-by-keystroke T9 evaluation, attribution, and CI regression gate."""

from __future__ import annotations

import argparse
import datetime as dt
import json
import sys
import time
from pathlib import Path
from typing import Any, Dict, List

SCRIPT_DIR = Path(__file__).resolve().parent
REPO_ROOT = SCRIPT_DIR.parent.parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))

from adapters import create_adapter
from metrics import (
    ROOT_CAUSES,
    DictReference,
    aggregate_metrics,
    compare_reports,
)
from simulator import (
    run_group_f_script,
    run_strategy1_direct,
    run_strategy2_greedy,
)

GROUP_LABELS = {
    "A": "A. 短码高频 (1–2 键)",
    "B": "B. 日常双字/三字词",
    "C": "C. 日常中短整句 (4–8 字)",
    "D": "D. 长对话整句 (9–18 字 + 锚点)",
    "E": "E. 容错与模糊音",
    "F": "F. 交互状态机脚本",
}


def load_corpus(path: Path) -> List[Dict[str, Any]]:
    cases: List[Dict[str, Any]] = []
    with path.open("r", encoding="utf-8") as f:
        for line in f:
            s = line.strip()
            if not s:
                continue
            cases.append(json.loads(s))
    return cases


def fmt_pct(v: float) -> str:
    return f"{v * 100:.2f}%"


def render_baseline_markdown(report: Dict[str, Any]) -> str:
    meta = report["metadata"]
    ov = report["summary"]["overall"]
    by_g = report["summary"]["by_group"]
    lat = ov["latency_us"]

    lines: List[str] = [
        f"# qizi-eval 基线评测报告（{meta['engine']} {meta['version']}）",
        "",
        f"- **评测时间 (UTC)**：{meta['timestamp_utc']}",
        f"- **引擎适配器**：`{meta['engine']}` (`{meta['version']}`)",
        f"- **语料库**：`{meta['corpus_file']}`（共 **{ov['total_cases']}** 例：解码评测 {ov['decode_cases']} 例 + 状态机脚本 {ov['group_f_cases']} 例）",
        f"- **评测耗时**：{meta['elapsed_seconds']:.1f} s（总计采集逐键解码样本 {lat['count']} 键）",
        "",
        "---",
        "",
        "## 1. 综合核心指标汇总（10 项指标 + F 组状态机）",
        "",
        "| 指标 | 当前基线值 | 说明 |",
        "|---|---:|---|",
        f"| **Top-1 准确率** | **{fmt_pct(ov['top1'])}** | A–E 组共 {ov['decode_cases']} 例整句直打首候选命中率 |",
        f"| **Top-3 命中率** | {fmt_pct(ov['top3'])} | 目标落入首屏前 3 位占比 |",
        f"| **Top-5 命中率** | {fmt_pct(ov['top5'])} | 目标落入首屏前 5 位占比 |",
        f"| **MRR（平均倒数排名）** | **{ov['mrr']:.4f}** | Top-20 平均倒数排名（未命中计 0） |",
        f"| **首选完整句命中率** | {fmt_pct(ov['first_full_sentence_hit'])} | ≥4 字目标句（共 {ov['full_sentence_count']} 例）首位即目标完整句 |",
        f"| **候选覆盖率 (Recall@20)** | {fmt_pct(ov['recall20'])} | 目标出现在前 20 位候选中占比 |",
        f"| **无效/重复候选率 (Junk+Dup@5)** | {fmt_pct(ov['junk_dup_at5'])} | 垃圾率 {fmt_pct(ov['junk_at5'])} + 近似重复率 {fmt_pct(ov['dup_at5'])} |",
        f"| **平均选词次数 (策略 2)** | {ov['avg_selections']:.3f} | 贪心分段选词仿真平均点选次数（理想=1.000） |",
        f"| **平均翻页与修改次数 (策略 2)** | {ov['avg_pages_and_mods']:.3f} | 翻页 {ov['avg_pages']:.3f} + 修改/重输 {ov['avg_modifications']:.3f} |",
        f"| **单键解码延迟 (P50 / P95 / P99 / Max)** | {lat['p50']:.0f} / {lat['p95']:.0f} / {lat['p99']:.0f} / {lat['max']:.0f} μs | 原生 C++ `{'QiziT9Core::PushDigit' if meta['engine'].startswith('qizi') else 'RimeProcessKey'}` + Top-20 读取（均值 {lat['mean']:.0f} μs） |",
        f"| **F 组交互状态机通过率** | **{fmt_pct(ov['group_f_pass_rate'])}** | {by_g['F']['passed']} / {by_g['F']['count']} 通过（如实反映当前引擎状态机现状） |",
        "",
        "---",
        "",
        "## 2. 分组指标明细（A–E 解码组）",
        "",
        "| 分组 | 例数 | Top-1 | Top-3 | Top-5 | MRR | 首选整句 | Recall@20 | Junk+Dup@5 | 均选词 | 均翻页+修改 | P95延迟(μs) |",
        "|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|",
    ]

    for g in ("A", "B", "C", "D", "E"):
        gm = by_g[g]
        full_str = fmt_pct(gm["first_full_sentence_hit"]) if gm["full_sentence_count"] > 0 else "—"
        lines.append(
            f"| {GROUP_LABELS[g]} | {gm['count']} | {fmt_pct(gm['top1'])} | {fmt_pct(gm['top3'])} | "
            f"{fmt_pct(gm['top5'])} | {gm['mrr']:.4f} | {full_str} | {fmt_pct(gm['recall20'])} | "
            f"{fmt_pct(gm['junk_dup_at5'])} | {gm['avg_selections']:.2f} | {gm['avg_pages_and_mods']:.2f} | "
            f"{gm['latency_us']['p95']:.0f} |"
        )

    lines += [
        "",
        "### F 组交互状态机子场景明细",
        "",
        "| 子场景 | 通过 / 总数 | 通过率 |",
        "|---|---:|---:|",
    ]
    for sc, info in sorted(by_g["F"]["by_scenario"].items()):
        lines.append(f"| `{sc}` | {info['passed']} / {info['count']} | {fmt_pct(info['pass_rate'])} |")

    # Historical anchors check
    anchors = [c for c in report["cases"] if "anchor" in c.get("tags", [])]
    if anchors:
        lines += [
            "",
            "---",
            "",
            "## 3. 历史回归锚点表现",
            "",
            "| ID | 目标句 | T9 码 | 排名 | 策略 2 选词/翻页/修改 | 归因 | 最终 Top-5 |",
            "|---|---|---|---:|---|---|---|",
        ]
        for a in anchors:
            rk = str(a["rank"]) if a["rank"] else "MISS"
            s2 = a["strategy2"]
            rc = a.get("root_cause") or "PASS"
            t5 = " / ".join(a.get("final_top5", []))
            lines.append(
                f"| `{a['id']}` | {a['target']} | `{a['digits']}` | {rk} | "
                f"{s2['selections']} / {s2['pages']} / {s2['modifications']} | `{rc}` | {t5} |"
            )

    # 5-way root cause distribution
    rc_all = ov["root_causes"]
    lines += [
        "",
        "---",
        "",
        "## 4. 失败样例 5 类根因自动归因统计",
        "",
        "| 根因分类 | 数量 | 含义 |",
        "|---|---:|---|",
        f"| `RECALL_MISS_DICT` | {rc_all['RECALL_MISS_DICT']} | 目标词不在现有词典表内 |",
        f"| `RECALL_MISS_BEAM` | {rc_all['RECALL_MISS_BEAM']} | 词在词典内但未进入 Top-20（Beam 剪枝 / 噪声无容错） |",
        f"| `RANK_INVERSION_LM` | {rc_all['RANK_INVERSION_LM']} | 目标已召回（Top-2..20）但被 LM / 词频排序压制 |",
        f"| `DUPLICATE_FLOOD` | {rc_all['DUPLICATE_FLOOD']} | 首屏被近似重复变体占槽导致目标被挤出 |",
        f"| `STATE_MACHINE_BUG` | {rc_all['STATE_MACHINE_BUG']} | F 组交互状态机脚本未通过（如提前上屏/缺原子撤销学习等） |",
        "",
    ]

    # Sample BadCases per category (top 10 decode misses + top 5 F failures)
    decode_fails = [
        c for c in report["cases"]
        if c["group"] != "F" and c["rank"] != 1
    ]
    if decode_fails:
        lines += [
            "## 5. 代表性 BadCase 抽样（每组前 5 例）",
            "",
            "| ID | 组别 | 目标 | T9 输入 | 排名 | 根因 | Top-5 候选 |",
            "|---|---|---|---|---:|---|---|",
        ]
        for g in ("A", "B", "C", "D", "E"):
            shown = 0
            for c in decode_fails:
                if c["group"] != g:
                    continue
                rk = str(c["rank"]) if c["rank"] else "MISS"
                t5 = " / ".join(c.get("final_top5", []))
                lines.append(
                    f"| `{c['id']}` | {g} | {c['target']} | `{c['digits']}` | {rk} | `{c['root_cause']}` | {t5} |"
                )
                shown += 1
                if shown >= 5:
                    break

    f_fails = [c for c in report["cases"] if c["group"] == "F" and not c.get("passed")]
    if f_fails:
        lines += [
            "",
            "### F 组典型失败原因抽样（每个子场景首例）",
            "",
            "| ID | 子场景 | 失败原因 |",
            "|---|---|---|",
        ]
        seen_sc = set()
        for c in f_fails:
            sc = c["scenario"]
            if sc in seen_sc:
                continue
            seen_sc.add(sc)
            lines.append(f"| `{c['id']}` | `{sc}` | `{c.get('failure_reason', '')}` |")

    lines.append("")
    return "\n".join(lines)


def render_diff_markdown(diff: Dict[str, Any], baseline_path: str, current_path: str) -> str:
    status_badge = "PASS" if diff["gate_passed"] else "FAIL (BLOCKED)"
    b_ov = diff["baseline_overall"]
    c_ov = diff["current_overall"]

    def delta_pct(cur: float, base: float) -> str:
        d = (cur - base) * 100.0
        return f"{d:+.2f} pp"

    def delta_num(cur: float, base: float, fmt: str = ".4f") -> str:
        d = cur - base
        return f"{d:+{fmt}}"

    lines: List[str] = [
        f"# qizi-eval 回归对比与门禁报告 — **{status_badge}**",
        "",
        f"- **基线文件**：`{baseline_path}`",
        f"- **当前结果**：`{current_path}`",
        f"- **门禁判定**：**{status_badge}**"
        + (f"（阻断原因：{'; '.join(diff['gate_reasons'])}）" if diff["gate_reasons"] else "（`SevereBroke == 0` 且净 `MRR >= 0`）"),
        f"- **逐例变动**：`SevereBroke` = **{diff['severe_broke_count']}**，`Broke (Top-1→非1)` = {diff['broke_count']}，`Fixed (非1→Top-1)` = {diff['fixed_count']}，净 `ΔMRR` = **{diff['delta_mrr']:+.6f}**",
        "",
        "## 1. 综合指标对比",
        "",
        "| 指标 | 基线 | 当前 | 变化 |",
        "|---|---:|---:|---:|",
        f"| Top-1 | {fmt_pct(b_ov['top1'])} | {fmt_pct(c_ov['top1'])} | {delta_pct(c_ov['top1'], b_ov['top1'])} |",
        f"| Top-3 | {fmt_pct(b_ov['top3'])} | {fmt_pct(c_ov['top3'])} | {delta_pct(c_ov['top3'], b_ov['top3'])} |",
        f"| Top-5 | {fmt_pct(b_ov['top5'])} | {fmt_pct(c_ov['top5'])} | {delta_pct(c_ov['top5'], b_ov['top5'])} |",
        f"| **MRR** | **{b_ov['mrr']:.4f}** | **{c_ov['mrr']:.4f}** | **{delta_num(c_ov['mrr'], b_ov['mrr'])}** |",
        f"| 首选完整句命中率 | {fmt_pct(b_ov['first_full_sentence_hit'])} | {fmt_pct(c_ov['first_full_sentence_hit'])} | {delta_pct(c_ov['first_full_sentence_hit'], b_ov['first_full_sentence_hit'])} |",
        f"| Recall@20 | {fmt_pct(b_ov['recall20'])} | {fmt_pct(c_ov['recall20'])} | {delta_pct(c_ov['recall20'], b_ov['recall20'])} |",
        f"| Junk+Dup@5 | {fmt_pct(b_ov['junk_dup_at5'])} | {fmt_pct(c_ov['junk_dup_at5'])} | {delta_pct(c_ov['junk_dup_at5'], b_ov['junk_dup_at5'])} |",
        f"| 平均选词次数 | {b_ov['avg_selections']:.3f} | {c_ov['avg_selections']:.3f} | {delta_num(c_ov['avg_selections'], b_ov['avg_selections'], '.3f')} |",
        f"| 平均翻页+修改 | {b_ov['avg_pages_and_mods']:.3f} | {c_ov['avg_pages_and_mods']:.3f} | {delta_num(c_ov['avg_pages_and_mods'], b_ov['avg_pages_and_mods'], '.3f')} |",
        f"| P95 单键延迟 (μs) | {b_ov['latency_us']['p95']:.0f} | {c_ov['latency_us']['p95']:.0f} | {delta_num(c_ov['latency_us']['p95'], b_ov['latency_us']['p95'], '.0f')} |",
        f"| F 组状态机通过率 | {fmt_pct(b_ov['group_f_pass_rate'])} | {fmt_pct(c_ov['group_f_pass_rate'])} | {delta_pct(c_ov['group_f_pass_rate'], b_ov['group_f_pass_rate'])} |",
        "",
        "## 2. 分组对比（A–F）",
        "",
        "| 分组 | 基线 Top-1 / 通过率 | 当前 Top-1 / 通过率 | 基线 MRR | 当前 MRR | ΔMRR |",
        "|---|---:|---:|---:|---:|---:|",
    ]
    for g in ("A", "B", "C", "D", "E"):
        bg = diff["baseline_by_group"][g]
        cg = diff["current_by_group"][g]
        lines.append(
            f"| {GROUP_LABELS[g]} | {fmt_pct(bg['top1'])} | {fmt_pct(cg['top1'])} | "
            f"{bg['mrr']:.4f} | {cg['mrr']:.4f} | {delta_num(cg['mrr'], bg['mrr'])} |"
        )
    bf = diff["baseline_by_group"]["F"]
    cf = diff["current_by_group"]["F"]
    lines.append(
        f"| {GROUP_LABELS['F']} | {fmt_pct(bf['pass_rate'])} | {fmt_pct(cf['pass_rate'])} | — | — | — |"
    )

    lines += [
        "",
        "## 3. 5 类失败根因变化",
        "",
        "| 根因 | 基线 | 当前 | 变化 |",
        "|---|---:|---:|---:|",
    ]
    for rc in ROOT_CAUSES:
        bv = b_ov["root_causes"].get(rc, 0)
        cv = c_ov["root_causes"].get(rc, 0)
        lines.append(f"| `{rc}` | {bv} | {cv} | {cv - bv:+d} |")

    top30 = diff["top30_regressions"]
    lines += [
        "",
        f"## 4. Top-30 退化样例（实际共 {len(top30)} 条）",
        "",
    ]
    if not top30:
        lines.append("无退化样例。")
    else:
        lines += [
            "| 严重 | ID | 组 | 目标 | T9 输入 | 基线→当前 | ΔMRR | 根因 | 当前 Top-5 / 详情 |",
            "|---|---|---|---|---|---|---:|---|---|",
        ]
        for r in top30:
            sev = "SEVERE" if r["severe"] else "warn"
            br = str(r["base_rank"]) if r["base_rank"] is not None else "MISS"
            cr = str(r["curr_rank"]) if r["curr_rank"] is not None else "MISS"
            detail = " / ".join(r.get("curr_top5", [])) or r.get("detail", "")
            lines.append(
                f"| **{sev}** | `{r['id']}` | {r['group']} | {r['target']} | `{r['digits']}` | "
                f"{br} → {cr} | -{r['mrr_drop']:.4f} | `{r['root_cause']}` | {detail} |"
            )

    lines.append("")
    return "\n".join(lines)


def _eval_shard(payload: Dict[str, Any]) -> List[Dict[str, Any]]:
    """Worker entrypoint: runs an isolated engine adapter on a shard of cases."""
    cases: List[Dict[str, Any]] = payload["cases"]
    engine: str = payload["engine"]
    env_dir: str = payload["env_dir"]
    version: str = payload["version"]
    top_k: int = payload["top_k"]
    worker_id: int = int(payload.get("worker_id", 0))
    ckpt_file: str = str(payload.get("checkpoint_file", ""))
    adapter_kwargs: Dict[str, Any] = dict(payload.get("adapter_kwargs", {}))
    is_qizi_core = engine.strip().lower() in ("qizi-t9-core", "qizi_t9_core")

    t0 = time.monotonic()
    out: List[Dict[str, Any]] = []
    ckpt_fh = open(ckpt_file, "a", encoding="utf-8") if ckpt_file else None
    try:
        with create_adapter(engine, env_dir=env_dir, version_label=version, **adapter_kwargs) as adapter:
            entered_f = False
            total = len(cases)
            for idx, case in enumerate(cases, 1):
                group = case["group"]
                if group == "F":
                    if not entered_f:
                        entered_f = True
                        adapter.fresh_session(wipe_userdb=True)
                    elif is_qizi_core:
                        # Spec Section VII.1: Group F enables/destroys kReadWrite UserDB sandbox per case.
                        adapter.fresh_session(wipe_userdb=True)
                    res = run_group_f_script(adapter, case, candidate_limit=top_k)
                    rec = res
                else:
                    s1, last_step = run_strategy1_direct(
                        adapter,
                        case,
                        dict_ref=None,
                        candidate_limit=top_k,
                        reset_after=False,
                    )
                    s2 = run_strategy2_greedy(
                        adapter,
                        case,
                        candidate_limit=top_k,
                        initial_step=last_step,
                    )
                    rec = {
                        "id": case["id"],
                        "group": group,
                        "target": case["target"],
                        "pinyin": case.get("pinyin", ""),
                        "digits": case["digits"],
                        "tags": case.get("tags", []),
                        "noise_type": case.get("noise_type"),
                        "rank": s1["rank"],
                        "final_top5": s1["final_top5"],
                        "final_preedit": s1["final_preedit"],
                        "first_hit_key": s1["first_hit_key"],
                        "is_full_sentence": s1["is_full_sentence"],
                        "strategy2": s2,
                        "keystroke_latencies_us": s1["keystroke_latencies_us"],
                    }
                out.append(rec)
                if ckpt_fh is not None:
                    ckpt_fh.write(json.dumps(rec, ensure_ascii=False) + "\n")
                    ckpt_fh.flush()
                if idx % 25 == 0 or idx == total:
                    print(
                        f"[qizi-eval] [w{worker_id}] {idx}/{total} (last={case['id']}, {time.monotonic() - t0:.1f}s)",
                        flush=True,
                    )
    finally:
        if ckpt_fh is not None:
            ckpt_fh.close()
    return out


def cmd_run(args: argparse.Namespace) -> int:
    from concurrent.futures import ProcessPoolExecutor, as_completed
    import os
    from metrics import attribute_failure, evaluate_top5_quality

    corpus_path = Path(args.corpus).resolve()
    env_dir = Path(args.env_dir).resolve()
    out_json = Path(args.output).resolve()
    out_md = Path(args.report).resolve() if args.report else None
    ckpt_dir = Path(args.checkpoint_dir).resolve() if args.checkpoint_dir else None

    cases = load_corpus(corpus_path)
    if args.limit and args.limit > 0:
        cases = cases[: args.limit]

    workers = max(1, int(args.workers or min(4, os.cpu_count() or 1)))
    print(f"[qizi-eval] Loading dict reference from {REPO_ROOT / 'Resources/SharedSupport'}...")
    dict_ref = DictReference(REPO_ROOT / "Resources/SharedSupport")

    raw_by_id: Dict[str, Dict[str, Any]] = {}
    if ckpt_dir is not None:
        ckpt_dir.mkdir(parents=True, exist_ok=True)
        for p in sorted(ckpt_dir.glob("shard_*.jsonl")):
            with p.open("r", encoding="utf-8") as f:
                for line in f:
                    s = line.strip()
                    if not s:
                        continue
                    try:
                        rec = json.loads(s)
                        raw_by_id[rec["id"]] = rec
                    except json.JSONDecodeError:
                        continue
        if raw_by_id:
            print(f"[qizi-eval] Resumed {len(raw_by_id)} completed cases from {ckpt_dir}")

    pending_cases = [c for c in cases if c["id"] not in raw_by_id]
    is_qizi_core = args.engine.strip().lower() in ("qizi-t9-core", "qizi_t9_core")
    version_label = args.version
    if not version_label:
        version_label = "qizi-t9-core-v1" if is_qizi_core else "v0.5.6-octagram"

    adapter_kwargs: Dict[str, Any] = {}
    if is_qizi_core:
        if args.qizi_core_dict:
            adapter_kwargs["core_dict_path"] = args.qizi_core_dict
        if args.qizi_fallback_dict:
            adapter_kwargs["fallback_dict_path"] = args.qizi_fallback_dict
        if args.qizi_kenlm:
            adapter_kwargs["kenlm_path"] = args.qizi_kenlm
        if args.qizi_bridge:
            adapter_kwargs["bridge_bin"] = args.qizi_bridge
        adapter_kwargs["enable_1edit"] = not bool(args.no_1edit)
        fuzzy_raw = str(args.fuzzy_flags).strip().lower()
        adapter_kwargs["fuzzy_flags"] = 0x1FF if fuzzy_raw == "all" else int(fuzzy_raw, 0)

    print(
        f"[qizi-eval] Starting engine={args.engine} version={version_label} "
        f"total={len(cases)} pending={len(pending_cases)} workers={workers} env={env_dir}..."
    )
    t_start = time.monotonic()

    # Round-robin sharding balances long D-group sentences evenly across workers
    # while keeping exact corpus order when reassembling by case id.
    shards: List[List[Dict[str, Any]]] = [[] for _ in range(workers)]
    for i, c in enumerate(pending_cases):
        shards[i % workers].append(c)
    non_empty_shards = [s for s in shards if s]

    if len(non_empty_shards) == 1:
        ckpt_file = str(ckpt_dir / "shard_1.jsonl") if ckpt_dir else ""
        for r in _eval_shard({
            "cases": non_empty_shards[0],
            "engine": args.engine,
            "env_dir": str(env_dir),
            "version": version_label,
            "top_k": args.top_k,
            "worker_id": 1,
            "checkpoint_file": ckpt_file,
            "adapter_kwargs": adapter_kwargs,
        }):
            raw_by_id[r["id"]] = r
    elif len(non_empty_shards) > 1:
        with ProcessPoolExecutor(max_workers=len(non_empty_shards)) as pool:
            futs = [
                pool.submit(
                    _eval_shard,
                    {
                        "cases": sh,
                        "engine": args.engine,
                        "env_dir": str(env_dir),
                        "version": version_label,
                        "top_k": args.top_k,
                        "worker_id": wid,
                        "checkpoint_file": str(ckpt_dir / f"shard_{wid}.jsonl") if ckpt_dir else "",
                        "adapter_kwargs": adapter_kwargs,
                    },
                )
                for wid, sh in enumerate(non_empty_shards, 1)
            ]
            done_count = len(cases) - len(pending_cases)
            for fut in as_completed(futs):
                part = fut.result()
                for r in part:
                    raw_by_id[r["id"]] = r
                done_count += len(part)
                print(
                    f"[qizi-eval] Worker finished: {done_count}/{len(cases)} "
                    f"({time.monotonic() - t_start:.1f}s)"
                )

    # Reassemble in exact corpus order & compute Junk+Dup@5 + 5-way attribution once on main process
    results: List[Dict[str, Any]] = []
    all_latencies_us: List[int] = []
    for c in cases:
        r = raw_by_id[c["id"]]
        all_latencies_us.extend(r.get("keystroke_latencies_us", []))
        if r["group"] != "F":
            top5_q = evaluate_top5_quality(r["final_top5"], r["target"], dict_ref)
            r["top5_quality"] = top5_q
            r["root_cause"] = attribute_failure(
                group=r["group"],
                target=r["target"],
                rank=r["rank"],
                top5_quality=top5_q,
                passed_sm=None,
                dict_ref=dict_ref,
            )
        results.append(r)

    elapsed_total = time.monotonic() - t_start
    summary = aggregate_metrics(results, all_latencies_us)

    # Compact per-case latency summary in JSON to keep baseline_v0.json clean & git-friendly
    compact_cases: List[Dict[str, Any]] = []
    for r in results:
        rc = dict(r)
        lats = rc.pop("keystroke_latencies_us", [])
        rc["latency_us_max"] = max(lats) if lats else 0
        rc["latency_us_mean"] = round(sum(lats) / len(lats), 1) if lats else 0.0
        rc["keystroke_count"] = len(lats)
        compact_cases.append(rc)

    report = {
        "schema_version": 1,
        "metadata": {
            "engine": args.engine,
            "version": version_label,
            "corpus_file": corpus_path.name,
            "corpus_count": len(cases),
            "workers": workers,
            "timestamp_utc": dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
            "elapsed_seconds": round(elapsed_total, 2),
        },
        "summary": summary,
        "cases": compact_cases,
    }

    out_json.parent.mkdir(parents=True, exist_ok=True)
    out_json.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"[qizi-eval] Wrote JSON report: {out_json}")

    if out_md is not None:
        md = render_baseline_markdown(report)
        out_md.parent.mkdir(parents=True, exist_ok=True)
        out_md.write_text(md, encoding="utf-8")
        print(f"[qizi-eval] Wrote Markdown report: {out_md}")

    ov = summary["overall"]
    print(
        f"[qizi-eval] DONE in {elapsed_total:.1f}s | "
        f"Top-1={fmt_pct(ov['top1'])} Top-5={fmt_pct(ov['top5'])} "
        f"MRR={ov['mrr']:.4f} Recall@20={fmt_pct(ov['recall20'])} "
        f"Junk+Dup@5={fmt_pct(ov['junk_dup_at5'])} "
        f"F-pass={fmt_pct(ov['group_f_pass_rate'])} "
        f"P95={ov['latency_us']['p95']:.0f}us"
    )
    return 0


def cmd_compare(args: argparse.Namespace) -> int:
    base_path = Path(args.baseline).resolve()
    curr_path = Path(args.current).resolve()
    baseline = json.loads(base_path.read_text(encoding="utf-8"))
    current = json.loads(curr_path.read_text(encoding="utf-8"))

    diff = compare_reports(baseline, current)
    md = render_diff_markdown(diff, base_path.name, curr_path.name)

    if args.diff_report:
        out = Path(args.diff_report).resolve()
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(md, encoding="utf-8")
        print(f"[qizi-eval] Wrote diff report: {out}")

    print(
        f"[qizi-eval] Gate={'PASS' if diff['gate_passed'] else 'FAIL'} | "
        f"SevereBroke={diff['severe_broke_count']} "
        f"Broke={diff['broke_count']} Fixed={diff['fixed_count']} "
        f"DeltaMRR={diff['delta_mrr']:+.6f}"
    )

    if not diff["gate_passed"]:
        if args.gate:
            print(f"::error title=qizi-eval-gate::Regression gate FAILED: {'; '.join(diff['gate_reasons'])}")
        print("\nTop regressions:")
        for r in diff["top30_regressions"][:10]:
            print(
                f"  - [{ 'SEVERE' if r['severe'] else 'warn' }] {r['id']} ({r['group']}) "
                f"{r['target']} [{r['digits']}]: {r['base_rank']} -> {r['curr_rank']} "
                f"({r['root_cause']})"
            )
        if args.gate:
            return 1
    return 0


def cmd_zero_cross_talk(args: argparse.Namespace) -> int:
    from adapters.qizi_t9_core_adapter import QiziT9CoreAdapter

    fuzzy_raw = str(args.fuzzy_flags).strip().lower()
    fuzzy_flags = 0x1FF if fuzzy_raw == "all" else int(fuzzy_raw, 0)
    kwargs: Dict[str, Any] = {
        "env_dir": args.env_dir,
        "enable_1edit": not bool(args.no_1edit),
        "fuzzy_flags": fuzzy_flags,
    }
    if args.qizi_core_dict:
        kwargs["core_dict_path"] = args.qizi_core_dict
    if args.qizi_fallback_dict:
        kwargs["fallback_dict_path"] = args.qizi_fallback_dict
    if args.qizi_kenlm:
        kwargs["kenlm_path"] = args.qizi_kenlm
    if args.qizi_bridge:
        kwargs["bridge_bin"] = args.qizi_bridge

    with QiziT9CoreAdapter(**kwargs) as adapter:
        res = adapter.check_zero_cross_talk(args.corpus)
    print(
        f"[qizi-eval] Zero-Cross-Talk Gate: {'PASS' if res.get('ok') else 'FAIL'} | "
        f"cases={res.get('cases')} non_empty={res.get('non_empty')} "
        f"mismatches={res.get('mismatches')}"
        + (f" first_mismatch={res.get('first_mismatch')}" if res.get("first_mismatch") else "")
    )
    return 0 if res.get("ok") else 1


def build_parser() -> argparse.ArgumentParser:
    p = argparse.ArgumentParser(description="qizi-eval: real T9 keystroke evaluation & CI regression gate")
    sub = p.add_subparsers(dest="cmd", required=True)

    run_p = sub.add_parser("run", help="Run evaluation on corpus and output JSON + Markdown report")
    run_p.add_argument("--corpus", default=str(SCRIPT_DIR / "corpus_v1.jsonl"))
    run_p.add_argument("--env-dir", default=str(REPO_ROOT / ".tmp/qizi-eval-env"))
    run_p.add_argument("--engine", default="librime")
    run_p.add_argument("--version", default="", help="Version label (auto-defaults per engine)")
    run_p.add_argument("--top-k", type=int, default=20)
    run_p.add_argument("--workers", type=int, default=0, help="Parallel worker processes (0=auto up to 4)")
    run_p.add_argument("--checkpoint-dir", default="", help="Optional dir for resumable per-shard checkpoints")
    run_p.add_argument("--limit", type=int, default=0, help="Optional cap on cases for quick smoke test")
    run_p.add_argument("--qizi-core-dict", default="", help="Path to qizi_core.qdict")
    run_p.add_argument("--qizi-fallback-dict", default="", help="Path to qizi_fallback.qdict")
    run_p.add_argument("--qizi-kenlm", default="", help="Path to qizi_chat.klm")
    run_p.add_argument("--qizi-bridge", default="", help="Path to qizi_t9_core_bridge binary")
    run_p.add_argument("--no-1edit", action="store_true", help="Disable 1-edit tolerance (for ablation check)")
    run_p.add_argument("--fuzzy-flags", default="0", help="Fuzzy bitmask (int/hex) or 'all'")
    run_p.add_argument("--output", required=True, help="Output JSON path")
    run_p.add_argument("--report", default="", help="Optional Markdown report path")
    run_p.set_defaults(func=cmd_run)

    cmp_p = sub.add_parser("compare", help="Compare current JSON against baseline and optionally enforce gate")
    cmp_p.add_argument("--baseline", default=str(SCRIPT_DIR / "baseline_v0.json"))
    cmp_p.add_argument("--current", required=True)
    cmp_p.add_argument("--diff-report", default=str(SCRIPT_DIR / "report_diff.md"))
    cmp_p.add_argument("--gate", action="store_true", help="Exit non-zero if SevereBroke > 0 or delta_mrr < 0")
    cmp_p.set_defaults(func=cmd_compare)

    zct_p = sub.add_parser("zero-cross-talk", help="Run 100-case sequential Reset() vs fresh_session gate")
    zct_p.add_argument("--corpus", default=str(SCRIPT_DIR / "corpus_v1.jsonl"))
    zct_p.add_argument("--env-dir", default=str(SCRIPT_DIR / ".cache"))
    zct_p.add_argument("--qizi-core-dict", default="")
    zct_p.add_argument("--qizi-fallback-dict", default="")
    zct_p.add_argument("--qizi-kenlm", default="")
    zct_p.add_argument("--qizi-bridge", default="")
    zct_p.add_argument("--no-1edit", action="store_true")
    zct_p.add_argument("--fuzzy-flags", default="0")
    zct_p.set_defaults(func=cmd_zero_cross_talk)

    return p


def main(argv: List[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    return args.func(args)


if __name__ == "__main__":
    raise SystemExit(main())


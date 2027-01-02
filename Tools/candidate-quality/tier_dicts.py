#!/usr/bin/env python3
"""Tier Qizi dictionary entries A/B/C/D and emit compact runtime hash sets.

Tiers (word-level tier = best entry tier across sources; runtime looks up words):
  A normal            - no penalty (runtime tier_a_hashes.txt)
  B lowered           - low-frequency / composed-absent runtime tier:
                        no B hash file is shipped; a word absent from
                        the A/C/D sets (B entry or no dictionary entry
                        at all, i.e. composed拼凑) is runtime "low"
  C exact-only        - only on exact full-pinyin match, sunk below A
  D suppressed-default- excluded from default generation/partial input;
                        policy suggestion: reachable only via exact full
                        input + explicit candidate expansion

Short-word commonness (2026-12-26 candidate-quality batch 1): base
two-char entries below BASE_TWO_CHAR_LOW_WEIGHT are B, not A. The base
dictionary is the only two-char source and its wt>=50 tail is dense
with person/place names and cold words (彭玉166/僧院163/烹刑152 were
A, indistinguishable from 朋友365101 at runtime). Professional
protection below still lifts exact professional terms back to A.

Signals: source trust (base > ext > tencent raw), weight, length,
char commonness (approx 一级字: chars in base wt>=1000 words + top-3500
8105 chars = 4563 chars), cross-source overlap, professional protection
(CNC/materials/software/machining/IME terms, latin/digit words),
anomalies (very-rare/non-BMP chars, repeated-char spam, particle-tail
fragments, digit strings, very long floor-weight phrases).

Runtime data: FNV-1a 32 hash of UTF-8 word bytes, sorted unique hashes,
delta unsigned-LEB128 varint, base64 text, for tiers A/C/D. Lookup
order: exceptions, then D, then C, then A, else low (B or absent).
If tier_a_hashes.txt is missing (old bundle) the runtime fails open:
low does not exist and non-C/D words rank as A, as before. An explicit
exceptions file covers hash collisions that would otherwise
misclassify a word (computed exactly at build time, checked first).
See tier_format.md emitted alongside for the Swift decoder.
"""
import argparse, base64, collections, json, os, random, re, sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from candidate_quality import load_dict, common_chars, PRO_HAND, PARTICLE, NUMCHARS

# Professional keyword substrings (tech / CNC / materials / software / machining).
PRO_KEYWORDS = """数控 加工中心 车床 铣床 磨床 钻床 镗床 机床 刀具 铣刀 车刀 钻头 丝锥
夹具 模具 治具 量具 卡尺 千分尺 百分表 公差 配合 粗糙度 主轴 进给 转速 切削
铣削 车削 磨削 钻孔 攻丝 倒角 圆角 螺纹 螺丝 螺母 螺栓 轴承 齿轮 丝杆 导轨
伺服 步进电机 变频器 传感器 控制器 工件 毛坯 铸件 锻件 焊接 焊机 激光切割
线切割 电火花 冲压 折弯 钣金 注塑 压铸 热处理 淬火 回火 退火 渗碳 氮化
阳极氧化 电镀 喷涂 喷砂 抛光 拉丝 不锈钢 铝合金 钛合金 铜合金 碳钢 合金钢
工具钢 模具钢 硬质合金 钨钢 材料 硬度 强度 韧性 导热 绝缘 半导体 芯片 电路
电路板 电阻 电容 电压 电流 功率 接口 协议 服务器 数据库 软件 编程 代码 程序
算法 系统 网络 输入法 键盘 候选词 拼音 词库 引擎 固件 驱动 操作系统 应用程序
发动机 缸盖 变速箱 底盘 悬架 刹车 轮毂 轮胎 液压 气动 气缸 油缸 阀门 管道
电机 发电机 变压器 配电 光伏 锂电池 充电 放电 机器人 自动化 流水线 生产线
质检 检验 测量 校准 精度 误差 图纸 建模 仿真 渲染 视频 音频 摄像头 显示器
处理器 内存 硬盘 显卡 主板 电源 散热 风扇 刨床 锯床 剪板机 折弯机 冲床 压机
注塑机 挤出 吹塑 真空 镀膜 蚀刻 光刻 晶圆 封装 三坐标 影像测量 投影仪 显微镜
光谱 色谱 离心机 搅拌 反应釜 干燥 粉碎 筛选 包装机 封口 贴标 喷码 条码 二维码
扫码 打印 扫描 铣 镗""".split()
PRO_RE = re.compile("|".join(map(re.escape, sorted(PRO_KEYWORDS, key=len, reverse=True))))
PRO_EXACT = set(PRO_KEYWORDS) | set(PRO_HAND)
TIER_ORDER = {"A": 0, "B": 1, "C": 2, "D": 3}
# Base two-char entries below this weight are B (low), not A.
# Chosen by harness eval of the 200 vs 500 variants (batch1-report.md);
# --base-two-char-threshold overrides it for that comparison.
BASE_TWO_CHAR_LOW_WEIGHT = 500
SOURCES = ("base", "ext", "tencent", "8105", "others")


def fnv1a32(word):
    h = 2166136261
    for b in word.encode("utf-8"):
        h ^= b
        h = (h * 16777619) & 0xFFFFFFFF
    return h


def encode_hash_set(words):
    hashes = sorted({fnv1a32(w) for w in words})
    out = bytearray()
    prev = 0
    for h in hashes:
        delta = h - prev
        prev = h
        while True:
            byte = delta & 0x7F
            delta >>= 7
            if delta:
                out.append(byte | 0x80)
            else:
                out.append(byte)
                break
    return hashes, base64.b64encode(bytes(out)).decode()


def decode_hash_set(b64):
    raw = base64.b64decode(b64)
    hashes, cur, shift, acc = [], 0, 0, 0
    for byte in raw:
        acc |= (byte & 0x7F) << shift
        if byte & 0x80:
            shift += 7
        else:
            cur += acc
            hashes.append(cur)
            acc, shift = 0, 0
    return hashes


def classify(r, common, known, word_srcs,
             base_two_char_threshold=BASE_TWO_CHAR_LOW_WEIGHT):
    w, wt, src = r["word"], r["wt"], r["src"]
    L = len(w)
    pro = bool(PRO_RE.search(w)) or bool(re.search(r"[A-Za-z0-9]", w))
    rare = [c for c in w if c not in common]
    very_rare = [c for c in w if c not in known or ord(c) > 0xFFFF]
    same_char = len(set(w)) == 1 and L >= 3
    abab = L >= 4 and L % 2 == 0 and w[: L // 2] == w[L // 2:]
    particle = L >= 3 and w[-1] in PARTICLE
    digit_word = L >= 3 and all(c in NUMCHARS for c in w)
    overlap = len(word_srcs[w]) >= 2

    def out(tier, reason):
        return tier, reason, pro

    if src == "8105":  # single chars: exact syllable must still find common ones
        if ord(w) > 0xFFFF and wt < 10000:
            return out("D", "8105_nonbmp_low")
        if wt >= 5000:
            return out("A", "8105_common_char")
        if wt >= 500:
            return out("B", "8105_mid_char")
        if w in PRO_EXACT:
            return out("B", "8105_pro_char_floor_B")
        if wt >= 50:
            return out("C", "8105_rare_char_exact")
        return out("D", "8105_very_rare_char")
    if src == "others":  # section-aware: these entries exist for special handling
        if r["sec"] == "叠字":
            return out("C", "others_diezi")
        if r["sec"] in ("错音", "错字"):
            return out("C", "others_wrong_form_hint")
        if r["sec"] == "容错词":
            return out("A" if wt >= 5000 else "B", "others_tolerant_reading")

    # D: suppressed by default - true anomalies / fragments only.
    if very_rare and wt <= 100:
        return out("D", "very_rare_char_low")
    if same_char and L >= 6 and wt < 1000:
        return out("D", "repeated_char_spam6")
    if particle and L >= 5 and wt <= 50 and src == "tencent":
        return out("D", "particle_fragment_long_low")
    # digit strings and very long phrases are C (exact-only), not D:
    # they are legitimate when typed in full, they just must not generate.

    # C: exact-only.
    tier, reason = "A", "default"
    if (L >= 9 and wt < 5000) or (L >= 7 and wt < 1000):
        tier, reason = "C", "long_phrase_low"
    elif L >= 5 and wt < (100 if src in ("ext", "tencent") else 50):
        tier, reason = "C", "midlong_low"
    elif src == "tencent" and wt <= 14:
        tier, reason = "C", "tencent_floor_weight"
    elif src == "ext" and wt <= 7:
        tier, reason = "C", "ext_floor_weight"
    elif src == "base" and wt <= 7 and L >= 3:
        tier, reason = "C", "base_very_low_long"
    elif particle and wt < 1000:
        tier, reason = "C", "particle_tail_fragment"
    elif same_char and L >= 4 and wt < 1000:
        tier, reason = "C", "repeated_char4_low"
    elif digit_word and wt < 1000:
        tier, reason = "C", "digit_string"
    elif rare and wt < 200:
        tier, reason = "C", "rare_char_very_low"

    # B: lowered.
    if tier == "A":
        if L >= 7 and wt < 5000:
            tier, reason = "B", "long_phrase_mid"
        elif src == "tencent" and wt < 500:
            tier, reason = "B", "tencent_raw_midlow"
        elif src == "ext" and wt < 100:
            tier, reason = "B", "ext_midlow"
        elif src == "base" and L == 2 and wt < base_two_char_threshold:
            tier, reason = "B", "base_two_char_low"
        elif src == "base" and wt < 50:
            tier, reason = "B", "base_low"
        elif L >= 5 and wt < 1000:
            tier, reason = "B", "midlong_midlow"
        elif rare:
            tier, reason = "B", "rare_char_mid_high_weight"
        elif same_char and L >= 4 and wt < 50000:
            tier, reason = "B", "repeated_char4_mid"
        elif abab and wt < 500:
            tier, reason = "B", "repeated_pattern_low"
        elif particle and wt < 5000:
            tier, reason = "B", "particle_tail_mid"

    # Professional protection (term-like entries only, len<=8: long phrases
    # and particle fragments containing a keyword are not protected).
    if pro and L <= 8 and tier in ("C", "D"):
        tier, reason = "B", f"pro_protection_floor_B({reason})"
    if pro and L <= 8 and tier == "B" and ((w in PRO_EXACT) or (L <= 6 and wt >= 500)):
        tier, reason = "A", f"pro_protection_A({reason})"
    if w in PRO_EXACT and tier != "A":
        tier, reason = "A", f"pro_exact_term({reason})"
    # Cross-source overlap = corroboration, but not enough alone for A at tiny weight.
    if overlap and tier in ("C", "D"):
        tier = {"C": "B", "D": "C"}[tier]
        reason = f"overlap_boost({reason})"
    elif overlap and tier == "B" and wt >= 500:
        tier, reason = "A", f"overlap_boost({reason})"
    return out(tier, reason)


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--dict-dir", default=os.path.expanduser(
        "~/workspace/hamster-clipboard/Resources/SharedSupport"))
    ap.add_argument("--out-dir", required=True)
    ap.add_argument("--tiers-tsv", required=True, help="word<TAB>tier for eval tool")
    ap.add_argument("--dump-entries", default=None, help="optional per-entry TSV dump")
    ap.add_argument("--base-two-char-threshold", type=int,
                    default=BASE_TWO_CHAR_LOW_WEIGHT,
                    help="base two-char entries below this weight are B")
    args = ap.parse_args()
    os.makedirs(args.out_dir, exist_ok=True)

    data = {n: load_dict(args.dict_dir, n) for n in SOURCES}
    common = common_chars(data)
    known = set()
    for r in data["base"]:
        known.update(r["word"])
    known |= {r["word"] for r in data["8105"]}
    word_srcs = collections.defaultdict(set)
    allrows = []
    for src in SOURCES:
        for r in data[src]:
            word_srcs[r["word"]].add(src)
            allrows.append(r)
    for r in allrows:
        r["tier"], r["reason"], r["pro"] = classify(
            r, common, known, word_srcs,
            base_two_char_threshold=args.base_two_char_threshold)

    # Word-level tier = best entry tier (runtime lookup is by word).
    word_tier, word_best = {}, {}
    for r in allrows:
        w = r["word"]
        if w not in word_tier or TIER_ORDER[r["tier"]] < TIER_ORDER[word_tier[w]]:
            word_tier[w] = r["tier"]
            word_best[w] = r
    with open(args.tiers_tsv, "w", encoding="utf-8") as f:
        for w in sorted(word_tier):
            f.write(f"{w}\t{word_tier[w]}\n")
    if args.dump_entries:
        with open(args.dump_entries, "w", encoding="utf-8") as f:
            for r in allrows:
                f.write(f"{r['word']}\t{r['src']}\t{r['py'] or ''}\t{r['wt']}\t{r['tier']}\t{r['reason']}\n")

    # Runtime hash sets + collision exceptions.
    words_by_tier = {t: [w for w, x in word_tier.items() if x == t] for t in "ABCD"}
    hash_sets, file_info = {}, {}
    for t in "ACD":
        hashes, b64 = encode_hash_set(words_by_tier[t])
        assert decode_hash_set(b64) == hashes, f"roundtrip failed tier {t}"
        hash_sets[t] = set(hashes)
        path = os.path.join(args.out_dir, f"tier_{t.lower()}_hashes.txt")
        with open(path, "w", encoding="utf-8") as f:
            f.write(f"# Qizi tier {t} word hash set\n")
            f.write("# hash=FNV-1a-32(utf8 word) encoding=sorted-unique delta unsigned-LEB128 varint, base64\n")
            f.write(f"# words={len(words_by_tier[t])} unique_hashes={len(hashes)}\n")
            for i in range(0, len(b64), 76):
                f.write(b64[i:i + 76] + "\n")
        file_info[t] = dict(path=os.path.basename(path), words=len(words_by_tier[t]),
                            unique_hashes=len(hashes), bytes=os.path.getsize(path))
    exceptions = []
    for w, t in word_tier.items():
        h = fnv1a32(w)
        # lookup order: exceptions > D > C > A > low (B/absent)
        looked = "D" if h in hash_sets["D"] else "C" if h in hash_sets["C"] \
            else "A" if h in hash_sets["A"] else "B"
        if looked != t:
            exceptions.append((w, t, looked))
    exc_path = os.path.join(args.out_dir, "tier_exceptions.txt")
    with open(exc_path, "w", encoding="utf-8") as f:
        f.write("# Hash-collision exceptions: word<TAB>true_tier. Check BEFORE hash sets.\n")
        f.write(f"# count={len(exceptions)}\n")
        for w, t, _ in sorted(exceptions):
            f.write(f"{w}\t{t}\n")
    file_info["exceptions"] = dict(path=os.path.basename(exc_path),
                                   count=len(exceptions),
                                   bytes=os.path.getsize(exc_path),
                                   by_true_tier=dict(collections.Counter(t for _, t, _ in exceptions)),
                                   examples=[list(e) for e in sorted(exceptions)[:20]])
    # Full lookup verification over every word.
    exc_map = {w: t for w, t, _ in exceptions}
    for w, t in word_tier.items():
        if w in exc_map:
            assert exc_map[w] == t
            continue
        h = fnv1a32(w)
        looked = "D" if h in hash_sets["D"] else "C" if h in hash_sets["C"] \
            else "A" if h in hash_sets["A"] else "B"
        assert looked == t, (w, t, looked)

    rng = random.Random(20261224)
    def sample(rows, n=15):
        rows = sorted(rows, key=lambda r: (r["word"], r["src"]))
        return [dict(word=r["word"], src=r["src"], wt=r["wt"], reason=r["reason"])
                for r in rng.sample(rows, min(n, len(rows)))]
    pro_rows = [r for r in allrows if r["pro"]]
    summary = dict(
        dict_dir=args.dict_dir, common_chars=len(common), known_chars=len(known),
        entries_total=len(allrows), unique_words=len(word_tier),
        entry_tier_by_source={
            src: dict(collections.Counter(r["tier"] for r in data[src])) | {"total": len(data[src])}
            for src in SOURCES},
        word_tier_counts=dict(collections.Counter(word_tier.values())),
        reason_counts=dict(collections.Counter(
            r["reason"].split("(")[0] for r in allrows).most_common()),
        pro_entries=len(pro_rows),
        pro_entry_tiers=dict(collections.Counter(r["tier"] for r in pro_rows)),
        pro_word_tiers=dict(collections.Counter(
            word_tier[w] for w in {r["word"] for r in pro_rows})),
        latin_digit_entries=sum(1 for r in allrows if re.search(r"[A-Za-z0-9]", r["word"])),
        overlap_words=sum(1 for s in word_srcs.values() if len(s) >= 2),
        runtime_files=file_info,
        runtime_cd_bytes=file_info["C"]["bytes"] + file_info["D"]["bytes"]
        + file_info["exceptions"]["bytes"],
        runtime_acd_bytes=sum(file_info[t]["bytes"] for t in "ACD")
        + file_info["exceptions"]["bytes"],
        base_two_char_threshold=args.base_two_char_threshold,
        lookup_verification="all words roundtrip-verified (exceptions + D>C>B>A hash lookup)",
        samples={t: sample([r for r in allrows if r["tier"] == t]) for t in "ABCD"},
        highest_weight_C=[dict(word=r["word"], src=r["src"], wt=r["wt"], reason=r["reason"],
                               word_tier=word_tier[r["word"]])
                          for r in sorted((r for r in allrows if r["tier"] == "C"),
                                          key=lambda x: -x["wt"])[:50]],
        highest_weight_D=[dict(word=r["word"], src=r["src"], wt=r["wt"], reason=r["reason"],
                               word_tier=word_tier[r["word"]])
                          for r in sorted((r for r in allrows if r["tier"] == "D"),
                                          key=lambda x: -x["wt"])[:50]],
        highest_weight_wordlevel_C=[dict(word=w, src=word_best[w]["src"],
                                         wt=word_best[w]["wt"], reason=word_best[w]["reason"])
                                    for w in sorted(words_by_tier["C"],
                                                    key=lambda w: -word_best[w]["wt"])[:50]],
        highest_weight_wordlevel_D=[dict(word=w, src=word_best[w]["src"],
                                         wt=word_best[w]["wt"], reason=word_best[w]["reason"])
                                    for w in sorted(words_by_tier["D"],
                                                    key=lambda w: -word_best[w]["wt"])[:50]],
        probes={p: [dict(src=r["src"], wt=r["wt"], tier=r["tier"], reason=r["reason"])
                    for r in allrows if r["word"] == p]
                for p in ["候选词", "购物啊", "确实", "铣刀", "发动机缸盖", "系统缺陷",
                          "数控", "加工中心", "铝合金", "软件", "哈哈哈哈", "湸"]},
    )
    with open(os.path.join(args.out_dir, "tier_summary.json"), "w", encoding="utf-8") as f:
        json.dump(summary, f, ensure_ascii=False, indent=1)
    print(json.dumps({k: summary[k] for k in (
        "entries_total", "unique_words", "entry_tier_by_source", "word_tier_counts",
        "reason_counts", "pro_entries", "pro_entry_tiers", "pro_word_tiers",
        "latin_digit_entries", "overlap_words", "runtime_files",
        "runtime_cd_bytes", "runtime_acd_bytes",
         "base_two_char_threshold", "probes")},
        ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()

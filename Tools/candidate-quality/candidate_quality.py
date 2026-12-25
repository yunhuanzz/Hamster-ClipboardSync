#!/usr/bin/env python3
"""CandidateQuality: dict-layer candidate recall evaluation for Qizi dictionaries.

This is a DICT-LAYER SIMULATION, not librime: no sentence LM, no user learning,
no partial/fuzzy matching. Candidate pool for a case is either
  - exact: entries (base/ext/8105) whose full pinyin equals the input, or
  - t9:    entries (base/ext, len>=2) whose concatenated pinyin letters map
           to the same digit string.
tencent.dict.yaml has no pinyin, so it cannot enter either pool (noted in report).
others.dict.yaml is excluded from pools per task spec.
Ranking baseline: weight desc. Ranking tiered (--tiers): D removed,
A/B by adjusted weight (B x0.1), then C (exact-only, sunk below A/B).

Junk annotation is PRE-REGISTERED here, independent of any tier assignment:
an entry is junk-signal if it has a non-common char, a non-BMP char,
is a low-weight particle-tail fragment, a repeated-char spam form,
a low-weight digit-string, or is a very-low-weight ext/base long entry.
Tiering rules reuse some of these signals, so Junk@10 improvement is partly
by construction; Top1/5/10/MRR on expected words and hand forbidden cases
are the independent checks. See report.md.
"""
import argparse, collections, json, os, random, re, sys

DEFAULT_DICT_DIR = os.path.expanduser(
    "~/workspace/hamster-clipboard/Resources/SharedSupport")
SEED = 20261224
PARTICLE = set("啊呢吧吗呀哦嗯啦哇")
NUMCHARS = set("〇零一二三四五六七八九十百千万亿点")
T9MAP = {}
for _d, _letters in [("2", "abc"), ("3", "def"), ("4", "ghi"), ("5", "jkl"),
                     ("6", "mno"), ("7", "pqrs"), ("8", "tuv"), ("9", "wxyz")]:
    for _c in _letters:
        T9MAP[_c] = _d

# Hand professional terms (CNC / materials / software / machining / IME domain).
# Dataset takes the first 100 present with pinyin in base/ext; missing ones are
# reported as a dictionary-coverage finding.
PRO_HAND = """数控机床 加工中心 车床 铣床 磨床 钻床 镗床 刀具 铣刀 车刀 钻头 丝锥
夹具 模具 治具 量具 卡尺 千分尺 百分表 公差 粗糙度 主轴 进给 转速 切削 铣削
车削 磨削 钻孔 攻丝 倒角 螺纹 螺丝 螺母 螺栓 轴承 齿轮 丝杆 导轨 伺服 电机
变频器 传感器 控制器 工件 毛坯 铸件 焊接 激光切割 线切割 电火花 冲压 折弯
钣金 注塑 压铸 热处理 淬火 回火 退火 阳极氧化 电镀 喷涂 抛光 不锈钢 铝合金
钛合金 碳钢 合金钢 工具钢 模具钢 硬质合金 钨钢 硬度 强度 半导体 芯片 电路板
电阻 电容 电压 电流 接口 协议 服务器 数据库 软件 编程 代码 算法 输入法 键盘
候选词 拼音 词库 固件 驱动 操作系统 发动机 缸盖 变速箱 液压 气缸 阀门 机器人
自动化 流水线 质检 测量 校准 精度 图纸 建模 仿真 渲染 摄像头 显示器 处理器
内存 硬盘 显卡 主板 电源 散热 三坐标 显微镜 光谱 离心机 反应釜 二维码 条码
打印机 扫描仪 触摸屏 锂电池 充电器 逆变器 光伏 太阳能 高铁 地铁 隧道 桥梁
混凝土 钢筋 水泥 瓷砖 地板 吊顶 门窗 幕墙 数控 加工 材料 候选 排序 权重
分词 注音 声调 韵母 声母 简拼 全拼 双拼 九键 触点 震动 剪贴板 常用语""".split()

# Hand ambiguity cases: (pinyin, expected, named_forbidden)
HAND_AMBIGUITY = [
    ("que shi", "确实", ["湸"]),
    ("hou xuan ci", "候选词", ["购物啊"]),
    ("wo men", "我们", []), ("jin tian", "今天", []), ("xue xi", "学习", []),
    ("gong zuo", "工作", []), ("shou ji", "手机", []), ("dian nao", "电脑", []),
    ("shu ru fa", "输入法", []), ("xian zai", "现在", []),
    ("ming tian", "明天", []), ("peng you", "朋友", []),
    ("xi huan", "喜欢", []), ("zhi dao", "知道", []), ("ke yi", "可以", []),
    ("mei you", "没有", []), ("zhe ge", "这个", []), ("na ge", "那个", []),
    ("xie xie", "谢谢", []), ("zai jian", "再见", []),
]

# Hand replacements (真机回归例, 单一事实来源): slot id ->
# case. 生成/同步时按槽位替换低价值 ambiguity 例
# (003 我们 / 004-008 今天学习工作手机电脑 / 099 na /
# 100 bi), 总数不变 (quick 1000 / full 5000, ambiguity
# 100/400)。旧流程手写例只改内嵌 JSON, gen-dataset 一跑
# 就被生成的 003/099/100 覆盖、jsonl 与内嵌长期不一致;
# 现在 gen 与 sync-embedded 都过 apply_hand_replacements。
# forbidden = 不许进前 10; forbiddenFirst = 只不许排第 1
# (合法词/前缀词应沉下去而不是消失: 是啊/内容; 垃圾
# HCl/'2' 同口径只禁首位, 目的地由排序测试钉死)。
# forbiddenFirst 为空时不写字段 (旧数据兼容, 读侧默认 [])。
HAND_REPLACEMENTS = {
    "ambiguity_forbidden-003": dict(
        id="ambiguity_forbidden-hand-zhiyoujietu",
        pinyin="zhi you jie tu", expected="只有截图",
        forbidden=["只有"], forbiddenFirst=[]),
    "ambiguity_forbidden-004": dict(
        id="ambiguity_forbidden-hand-shibushi",
        pinyin="shi bu shi", expected="是不是",
        forbidden=[], forbiddenFirst=["是啊"]),
    "ambiguity_forbidden-005": dict(
        id="ambiguity_forbidden-hand-meirongde",
        pinyin="mei rong de", expected="美容的",
        forbidden=[], forbiddenFirst=["内容"]),
    "ambiguity_forbidden-006": dict(
        id="ambiguity_forbidden-hand-qingdangeiwo",
        pinyin="qing dan gei wo", expected="清单给我",
        forbidden=[], forbiddenFirst=["2"]),
    "ambiguity_forbidden-007": dict(
        id="ambiguity_forbidden-hand-daqingdangeiwo",
        pinyin="da qing dan gei wo", expected="打清单给我",
        forbidden=[], forbiddenFirst=[]),
    "ambiguity_forbidden-008": dict(
        id="ambiguity_forbidden-hand-wanquanmeiyou",
        pinyin="wan quan mei you", expected="完全没有",
        forbidden=[], forbiddenFirst=["HCl"]),
    "ambiguity_forbidden-009": dict(
        id="ambiguity_forbidden-hand-meicigengxin",
        pinyin="mei ci geng xin", expected="每次更新",
        forbidden=[], forbiddenFirst=["每次"]),
    "ambiguity_forbidden-010": dict(
        id="ambiguity_forbidden-hand-kanbudao",
        pinyin="kan bu dao", expected="看不到",
        forbidden=[], forbiddenFirst=["凵"]),
    "ambiguity_forbidden-011": dict(
        id="ambiguity_forbidden-hand-cd",
        pinyin="c d", expected="吃的",
        forbidden=[], forbiddenFirst=["别的"]),
    "ambiguity_forbidden-012": dict(
        id="ambiguity_forbidden-hand-meiyoubiaoqian",
        pinyin="mei you biao qian", expected="没有标签",
        forbidden=[], forbiddenFirst=["没有"]),
    "ambiguity_forbidden-013": dict(
        id="ambiguity_forbidden-hand-douyou",
        pinyin="dou you", expected="都有",
        forbidden=[], forbiddenFirst=["豆有吗"]),
    "ambiguity_forbidden-014": dict(
        id="ambiguity_forbidden-hand-jiban",
        pinyin="ji ban", expected="几版",
        forbidden=[], forbiddenFirst=["CH\u2083OH"]),
    "ambiguity_forbidden-015": dict(
        id="ambiguity_forbidden-hand-lajihouyuan",
        pinyin="la ji hou yuan", expected="垃圾后院",
        forbidden=[], forbiddenFirst=["垃圾"]),
    "ambiguity_forbidden-016": dict(
        id="ambiguity_forbidden-hand-wodazi",
        pinyin="wo da zi", expected="我打字",
        forbidden=[], forbiddenFirst=["我打"]),
    "ambiguity_forbidden-099": dict(
        id="ambiguity_forbidden-hand-pinyinlan",
        pinyin="pin yin lan", expected="拼音兰",
        forbidden=["拼音"], forbiddenFirst=[]),
    "ambiguity_forbidden-100": dict(
        id="ambiguity_forbidden-hand-dachangju",
        pinyin="da chang ju", expected="打长句",
        forbidden=["大长裤"], forbiddenFirst=[]),
}


def t9_digits(pinyin):
    return "".join(T9MAP.get(c, "") for c in pinyin.replace(" ", ""))


def apply_hand_replacements(cases, fmt):
    """fmt='exact' (dataset.jsonl) 或 't9' (内嵌/full jsonl)。
    按槽位 id 替换; 已是手写 id 时原样保留 (幂等, 对已
    同步文件重跑不翻倍)。槽位缺失直接报错, 不静默丢例。"""
    hand_ids = {c["id"] for c in HAND_REPLACEMENTS.values()}
    # full 集的拼音兰/打长句已在扩增段尾部, 099/100 槽位
    # (na/bi) 保留原例, 不再替换出重复 id; quick 集无手写
    # 例时才按槽位替换。已存在的手写例视为槽位已满足。
    present_hand = {c["id"] for c in cases} & hand_ids
    seen_slots = set(present_hand)
    out = []
    for case in cases:
        slot = case["id"]
        if slot in hand_ids:
            seen_slots.add(slot)
            out.append(case)
            continue
        repl = HAND_REPLACEMENTS.get(slot)
        if repl is None or repl["id"] in present_hand:
            out.append(case)
            continue
        seen_slots.add(repl["id"])
        if fmt == "exact":
            new = dict(id=repl["id"], category="ambiguity_forbidden",
                       input_type="exact", input=repl["pinyin"],
                       expected=repl["expected"],
                       forbidden=list(repl["forbidden"]),
                       named_forbidden=[],
                       note="hand replacement (HAND_REPLACEMENTS)")
        else:
            new = dict(id=repl["id"], category="ambiguity_forbidden",
                       input=t9_digits(repl["pinyin"]),
                       pinyin=repl["pinyin"],
                       expected=repl["expected"],
                       forbidden=list(repl["forbidden"]))
        if repl["forbiddenFirst"]:
            new["forbiddenFirst"] = list(repl["forbiddenFirst"])
        out.append(new)
    missing = hand_ids - seen_slots
    if missing:
        raise ValueError(f"hand replacement slots missing: {sorted(missing)}")
    return out


def embedded_case(case):
    """dataset.jsonl (exact/t9 混合) -> 内嵌格式 (九键数字
    串 + pinyin; t9 例 pinyin 为空串, 与现内嵌集一致)。
    forbidden 与 named_forbidden 合并去重保序。"""
    if case.get("input_type") == "exact":
        inp, pinyin = t9_digits(case["input"]), case["input"]
    else:
        inp, pinyin = case["input"], case.get("pinyin", "")
    forbidden = list(dict.fromkeys(
        list(case.get("forbidden", []))
        + list(case.get("named_forbidden", []))))
    new = dict(id=case["id"], category=case["category"],
               input=inp, pinyin=pinyin,
               expected=case["expected"], forbidden=forbidden)
    if case.get("forbiddenFirst"):
        new["forbiddenFirst"] = list(case["forbiddenFirst"])
    return new


def sync_embedded(jsonl_path, embedded_path):
    """jsonl -> 内嵌 JSON 同步 (quick/full 共用): 先过手写
    替换再转格式; wrapper 的 version/seed/note 沿用现有
    内嵌文件, 没有则用默认值。写回前校验例数不变。"""
    with open(jsonl_path, encoding="utf-8") as f:
        cases = [json.loads(line) for line in f if line.strip()]
    # full jsonl 已是内嵌格式 (无 input_type), quick 是
    # exact/t9 混合; 替换的 fmt 按文件形态判。
    fmt = "exact" if any("input_type" in c for c in cases) else "t9"
    cases = apply_hand_replacements(cases, fmt)
    embedded = [embedded_case(c) for c in cases]
    wrapper = dict(version=2, seed=SEED, note="", cases=embedded)
    if os.path.exists(embedded_path):
        with open(embedded_path, encoding="utf-8") as f:
            old = json.load(f)
        for key in ("version", "seed", "note"):
            if key in old:
                wrapper[key] = old[key]
    with open(embedded_path, "w", encoding="utf-8") as f:
        json.dump(wrapper, f, ensure_ascii=False)
    print(f"sync-embedded {jsonl_path} -> {embedded_path}: "
          f"{len(embedded)} cases")
    return embedded


def load_dict(dict_dir, name):
    """Rows: dict(word, py, wt, src, sec). py None when absent."""
    rows, inbody, sec = [], False, ""
    path = os.path.join(dict_dir, f"{name}.dict.yaml")
    with open(path, encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.rstrip("\n")
            if line.strip() == "...":
                inbody = True
                continue
            if not inbody:
                continue
            if line.startswith("#####") or line.startswith("###"):
                sec = line.strip("# ").strip()
                continue
            if not line or line.startswith("#"):
                continue
            p = line.split("\t")
            if name == "tencent":
                rows.append(dict(word=p[0], py=None, wt=int(p[1]), src=name, sec=sec))
            elif len(p) == 3:
                try:
                    wt = int(p[2])
                except ValueError:
                    wt = 0
                rows.append(dict(word=p[0], py=p[1], wt=wt, src=name, sec=sec))
            elif len(p) == 2:
                try:
                    rows.append(dict(word=p[0], py=None, wt=int(p[1]), src=name, sec=sec))
                except ValueError:
                    rows.append(dict(word=p[0], py=p[1], wt=0, src=name, sec=sec))
            else:
                rows.append(dict(word=p[0], py=None, wt=0, src=name, sec=sec))
    return rows


def common_chars(data):
    """Approx 一级字: chars in base words wt>=1000, plus top-3500 chars by 8105 weight."""
    base_hi = set()
    for r in data["base"]:
        if r["wt"] >= 1000:
            base_hi.update(r["word"])
    c8105 = {}
    for r in data["8105"]:
        c8105[r["word"]] = max(c8105.get(r["word"], 0), r["wt"])
    top3500 = {c for c, _ in sorted(c8105.items(), key=lambda x: (-x[1], x[0]))[:3500]}
    return base_hi | top3500


def junk_signal(r, common):
    """Pre-registered junk annotation (see module docstring). Returns reason or None."""
    w, wt, src = r["word"], r["wt"], r["src"]
    if any(ord(c) > 0xFFFF for c in w):
        return "nonbmp_char"
    if any(c not in common for c in w) and wt < 1000:
        return "rare_char_low"
    if len(w) >= 3 and w[-1] in PARTICLE and wt < 1000:
        return "particle_tail_fragment"
    if len(set(w)) == 1 and len(w) >= 4 and wt < 50000:
        return "repeated_char"
    if len(w) >= 3 and all(c in NUMCHARS for c in w) and wt < 1000:
        return "digit_string_low"
    if src == "ext" and wt <= 7 and len(w) >= 3:
        return "ext_floor_weight"
    if src == "base" and wt <= 7 and len(w) >= 3:
        return "base_very_low_long"
    if src == "8105" and wt < 50:
        return "8105_very_rare_char"
    return None


def dedupe_pool(entries):
    """One entry per word: max weight, tie-break source priority base>ext>8105."""
    prio = {"base": 0, "ext": 1, "8105": 2, "others": 3, "tencent": 4}
    best = {}
    for r in entries:
        cur = best.get(r["word"])
        if cur is None or (r["wt"], -prio[r["src"]]) > (cur["wt"], -prio[cur["src"]]):
            best[r["word"]] = r
    return list(best.values())


class Pools:
    def __init__(self, data):
        self.exact = collections.defaultdict(list)
        self.t9 = collections.defaultdict(list)
        for src in ("base", "ext", "8105"):
            for r in data[src]:
                if not r["py"]:
                    continue
                self.exact[r["py"]].append(r)
                if src in ("base", "ext") and len(r["word"]) >= 2:
                    digits = "".join(T9MAP.get(c, "") for c in r["py"].replace(" ", ""))
                    if digits:
                        self.t9[digits].append(r)
        self._exact_dedup = {}
        self._t9_dedup = {}

    def pool(self, case):
        # full/内嵌格式无 input_type, input 恒为九键数字串。
        if case.get("input_type", "t9") == "t9":
            key, index, cache = case["input"], self.t9, self._t9_dedup
        else:
            key, index, cache = case["input"], self.exact, self._exact_dedup
        if key not in cache:
            cache[key] = dedupe_pool(index.get(key, []))
        return cache[key]

    def prefix_pool(self, case):
        """Supplementary crude sentence proxy: exact + entries whose pinyin is a
        strict syllable-prefix of the input (first-word competitors, len>=2)."""
        syll = case["input"].split()
        entries = list(self.pool(case))
        for k in range(1, len(syll)):
            for r in self.exact.get(" ".join(syll[:k]), []):
                if len(r["word"]) >= 2:
                    entries.append(r)
        return dedupe_pool(entries)


def rank_pool(pool, tiers):
    """tiers None -> baseline. Else dict word->A/B/C/D."""
    if tiers is None:
        return sorted(pool, key=lambda r: (-r["wt"], r["word"]))
    kept = [r for r in pool if tiers.get(r["word"], "A") != "D"]
    def key(r):
        t = tiers.get(r["word"], "A")
        if t == "C":
            return (1, -r["wt"], r["word"])
        adj = r["wt"] * (0.1 if t == "B" else 1.0)
        return (0, -adj, r["word"])
    return sorted(kept, key=key)


def gen_dataset(dict_dir, out_path):
    data = {n: load_dict(dict_dir, n) for n in ("base", "ext", "8105", "tencent")}
    common = common_chars(data)
    pools = Pools(data)
    rng = random.Random(SEED)
    cases = []

    def add(category, input_type, inp, expected, forbidden=(), named=(), note=""):
        cases.append(dict(id=f"{category}-{len([c for c in cases if c['category']==category])+1:03d}",
                          category=category, input_type=input_type, input=inp,
                          expected=expected, forbidden=sorted(set(forbidden)),
                          named_forbidden=list(named), note=note))

    # 1) short exact: 2-syllable groups, expected = top base common word wt>=1000,
    #    pool>=5 homophones. Ext/8105 entries may outrank it in baseline.
    eligible = []
    for py, entries in pools.exact.items():
        if len(py.split()) != 2:
            continue
        pool = dedupe_pool(entries)
        if len(pool) < 5:
            continue
        base_common = [r for r in pool if r["src"] == "base" and r["wt"] >= 1000
                       and len(r["word"]) == 2
                       and all(c in common for c in r["word"])]
        if not base_common:
            continue
        exp = max(base_common, key=lambda r: (r["wt"], r["word"]))
        eligible.append((py, exp["word"]))
    eligible.sort()
    rng.shuffle(eligible)
    for py, word in eligible[:300]:
        add("short_exact", "exact", py, word, note="expected=top base common wt>=1000")

    # 2) sentence proxy: len>=4 exact entries, stratified by length.
    by_len = collections.defaultdict(list)
    seen = set()
    for src in ("base", "ext"):
        for r in data[src]:
            if (len(r["word"]) >= 4 and r["py"] and len(r["py"].split()) >= 4
                    and r["wt"] >= 500 and r["word"] not in seen
                    and all(c in common for c in r["word"])):
                seen.add(r["word"])
                by_len[min(len(r["word"]), 6)].append(r)
    for length, quota in ((4, 150), (5, 90), (6, 60)):
        lst = sorted(by_len[length], key=lambda r: (r["word"], r["py"]))
        rng.shuffle(lst)
        for r in lst[:quota]:
            add("sentence_proxy", "exact", r["py"], r["word"],
                note=f"len={len(r['word'])} src={r['src']} wt={r['wt']}")

    # 3) T9: expected base len2-3 wt>=5000 common, digit pool>=10.
    eligible = []
    seen = set()
    for r in data["base"]:
        if (2 <= len(r["word"]) <= 3 and r["wt"] >= 5000 and r["py"]
                and r["word"] not in seen
                and all(c in common for c in r["word"])):
            seen.add(r["word"])
            digits = "".join(T9MAP.get(c, "") for c in r["py"].replace(" ", ""))
            if len(dedupe_pool(pools.t9.get(digits, []))) >= 10:
                eligible.append((digits, r["word"]))
    eligible.sort()
    rng.shuffle(eligible)
    used_words = set()
    for digits, word in eligible:
        if word in used_words:
            continue
        used_words.add(word)
        add("t9", "t9", digits, word, note="expected=base len2-3 wt>=5000")
        if len([c for c in cases if c["category"] == "t9"]) >= 200:
            break

    # 4) professional hand list.
    word_py = {}
    for src in ("base", "ext"):
        for r in data[src]:
            if r["py"] and (r["word"] not in word_py or r["wt"] > word_py[r["word"]][1]):
                word_py[r["word"]] = (r["py"], r["wt"], src)
    tencent_words = {r["word"] for r in data["tencent"]}
    pro_present, pro_missing = [], []
    for term in PRO_HAND:
        if term in word_py:
            pro_present.append(term)
        else:
            pro_missing.append(dict(term=term, in_tencent_only=term in tencent_words))
    for term in pro_present[:100]:
        py, wt, src = word_py[term]
        add("professional", "exact", py, term, note=f"hand list src={src} wt={wt}")

    # 5) ambiguity / forbidden: 20 hand + 80 generated homophone groups with junk.
    for py, expected, named in HAND_AMBIGUITY:
        pool = dedupe_pool(pools.exact.get(py, []))
        forb = [r["word"] for r in pool if junk_signal(r, common) and r["word"] != expected]
        add("ambiguity_forbidden", "exact", py, expected, forbidden=forb,
            named=named, note="hand case; forbidden=junk-signal pool entries")
    eligible = []
    hand_pys = {py for py, _, _ in HAND_AMBIGUITY}
    for py, entries in pools.exact.items():
        if py in hand_pys or not (1 <= len(py.split()) <= 3):
            continue
        pool = dedupe_pool(entries)
        if len(pool) < 12:
            continue
        junk = [r for r in pool if junk_signal(r, common)]
        # expected: top common-char entry; base preferred for multi-syllable,
        # 8105 single chars are the only option for 1-syllable groups.
        cand = [r for r in pool if r["wt"] >= 1000
                and all(c in common for c in r["word"])
                and (r["src"] == "base" or len(py.split()) == 1)]
        if len(junk) < 2 or not cand:
            continue
        exp = max(cand, key=lambda r: (r["wt"], r["word"]))
        eligible.append((py, exp["word"],
                         sorted(r["word"] for r in junk if r["word"] != exp["word"])))
    eligible.sort()
    rng.shuffle(eligible)
    for py, word, forb in eligible[:80]:
        add("ambiguity_forbidden", "exact", py, word, forbidden=forb,
            note="generated homophone group pool>=12 junk>=2")

    # 手写回归例按槽位替换低价值 ambiguity 例 (总数不变);
    # 不过这一道, 重新生成会把真机例覆盖回 我们/今天/na/bi。
    cases = apply_hand_replacements(cases, "exact")
    with open(out_path, "w", encoding="utf-8") as f:
        for c in cases:
            f.write(json.dumps(c, ensure_ascii=False) + "\n")
    meta = dict(seed=SEED, total=len(cases),
                by_category=dict(collections.Counter(c["category"] for c in cases)),
                pro_hand_total=len(PRO_HAND), pro_present=len(pro_present),
                pro_missing=pro_missing, common_chars=len(common))
    with open(out_path + ".meta.json", "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False, indent=1)
    print(json.dumps(meta, ensure_ascii=False, indent=1))
    return cases


def evaluate(dict_dir, dataset_path, tiers_path, label, out_path, suspects_path):
    data = {n: load_dict(dict_dir, n) for n in ("base", "ext", "8105")}
    common = common_chars(data)
    pools = Pools(data)
    tiers = None
    if tiers_path:
        tiers = {}
        with open(tiers_path, encoding="utf-8") as f:
            for line in f:
                parts = line.rstrip("\n").split("\t")
                if len(parts) >= 2:
                    tiers[parts[0]] = parts[1]
    cases = [json.loads(l) for l in open(dataset_path, encoding="utf-8") if l.strip()]

    per_case = []
    suspect_counter = collections.Counter()
    suspect_examples = {}
    for case in cases:
        pool = pools.pool(case)
        ranked = rank_pool(pool, tiers)
        words = [r["word"] for r in ranked]
        rank = words.index(case["expected"]) + 1 if case["expected"] in words else None
        top10 = ranked[:10]
        junk10 = [r for r in top10 if junk_signal(r, common) and r["word"] != case["expected"]]
        junk_ranked = [(i + 1, r) for i, r in enumerate(ranked)
                       if junk_signal(r, common) and r["word"] != case["expected"]]
        tier_junk10 = None
        if tiers is not None:
            tier_junk10 = [r for r in top10
                           if tiers.get(r["word"], "A") in ("C", "D")
                           and r["word"] != case["expected"]]
        forb = set(case.get("forbidden", [])) | set(case.get("named_forbidden", []))
        forb_hits = [w for w in words[:10] if w in forb]
        named_hits = [w for w in words[:10] if w in set(case.get("named_forbidden", []))]
        # forbiddenFirst 只禁首位 (沉下去即可, 进前十不违规)。
        forb_first_hits = [w for w in words[:1]
                           if w in set(case.get("forbiddenFirst", []))]
        for r in junk10:
            key = (r["word"], r["src"], junk_signal(r, common))
            suspect_counter[key] += 1
            suspect_examples.setdefault(key, dict(
                input=case["input"], category=case["category"],
                expected=case["expected"], rank=words.index(r["word"]) + 1,
                wt=r["wt"], tier=(tiers or {}).get(r["word"])))
        # supplementary prefix pool (sentence/short only, exact input)
        prefix_rank = None
        if case.get("input_type") == "exact" and case["category"] in ("sentence_proxy", "short_exact"):
            pranked = rank_pool(pools.prefix_pool(case), tiers)
            pwords = [r["word"] for r in pranked]
            prefix_rank = pwords.index(case["expected"]) + 1 if case["expected"] in pwords else None
        per_case.append(dict(
            id=case["id"], category=case["category"], input=case["input"],
            expected=case["expected"], pool_size=len(pool), rank=rank,
            junk10=len(junk10), junk10_words=[r["word"] for r in junk10],
            junk3=sum(1 for i, _ in junk_ranked if i <= 3),
            junk5=sum(1 for i, _ in junk_ranked if i <= 5),
            junk_above_expected=sum(1 for i, _ in junk_ranked
                                    if rank is not None and i < rank),
            tier_junk10=(len(tier_junk10) if tier_junk10 is not None else None),
            forbidden_hits=forb_hits, named_forbidden_hits=named_hits,
            forbidden_first_hits=forb_first_hits,
            expected_tier=(tiers or {}).get(case["expected"]),
            top10=words[:10], prefix_rank=prefix_rank))

    def agg(rows):
        n = len(rows)
        if not n:
            return {}
        ranks = [r["rank"] for r in rows]
        def top(k):
            return sum(1 for x in ranks if x is not None and x <= k) / n
        return dict(
            n=n, top1=top(1), top5=top(5), top10=top(10),
            mrr=sum(1.0 / x for x in ranks if x) / n,
            junk10_avg=sum(r["junk10"] for r in rows) / n,
            junk3_avg=sum(r["junk3"] for r in rows) / n,
            junk5_avg=sum(r["junk5"] for r in rows) / n,
            junk_above_expected_avg=sum(r["junk_above_expected"] for r in rows) / n,
            junk10_case_rate=sum(1 for r in rows if r["junk10"] > 0) / n,
            tier_junk10_avg=(sum(r["tier_junk10"] for r in rows) / n
                             if rows[0]["tier_junk10"] is not None else None),
            forbidden_violation_cases=sum(1 for r in rows if r["forbidden_hits"]),
            forbidden_hits_total=sum(len(r["forbidden_hits"]) for r in rows),
            named_forbidden_hits=sum(len(r["named_forbidden_hits"]) for r in rows),
            forbidden_first_violation_cases=sum(
                1 for r in rows if r.get("forbidden_first_hits")),
            forbidden_first_hits_total=sum(
                len(r.get("forbidden_first_hits", [])) for r in rows),
            missing_expected=sum(1 for x in ranks if x is None),
            mean_pool_size=sum(r["pool_size"] for r in rows) / n,
            median_rank=sorted(x for x in ranks if x)[len([x for x in ranks if x]) // 2]
            if any(ranks) else None)

    cats = sorted({c["category"] for c in cases})
    metrics = dict(label=label, tiers=bool(tiers_path),
                   overall=agg(per_case),
                   by_category={c: agg([r for r in per_case if r["category"] == c])
                                for c in cats},
                   prefix_supplementary={
                       # full/内嵌格式无 exact 例时 rows 为空,
                       # 指标记 0 不除零崩 (旧版 eval full 必崩)。
                       c: (lambda rows: dict(
                           n=len(rows),
                           top1=(sum(1 for r in rows if r["prefix_rank"] == 1) / len(rows)) if rows else 0,
                           top10=(sum(1 for r in rows if r["prefix_rank"] and r["prefix_rank"] <= 10) / len(rows)) if rows else 0,
                           mrr=(sum(1.0 / r["prefix_rank"] for r in rows if r["prefix_rank"]) / len(rows)) if rows else 0)
                       )([r for r in per_case if r["category"] == c and r["prefix_rank"] is not None])
                       for c in ("short_exact", "sentence_proxy")},
                   per_case=per_case)
    with open(out_path, "w", encoding="utf-8") as f:
        json.dump(metrics, f, ensure_ascii=False, indent=1)
    suspects = [dict(word=k[0], src=k[1], junk_reason=k[2], top10_appearances=v,
                     example=suspect_examples[k])
                for k, v in suspect_counter.most_common(200)]
    misses = [dict(id=r["id"], category=r["category"], input=r["input"],
                   expected=r["expected"], rank=r["rank"], top10=r["top10"])
              for r in per_case if r["rank"] is None or r["rank"] > 10]
    with open(suspects_path, "w", encoding="utf-8") as f:
        json.dump(dict(label=label, junk_suspects_top200=suspects,
                       expected_rank_gt10=misses), f, ensure_ascii=False, indent=1)
    print(label, json.dumps({k: metrics[k] for k in ("overall", "by_category",
          "prefix_supplementary")}, ensure_ascii=False, indent=1))
    return metrics


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--dict-dir", default=DEFAULT_DICT_DIR)
    sub = ap.add_subparsers(dest="cmd", required=True)
    g = sub.add_parser("gen-dataset")
    g.add_argument("--out", required=True)
    e = sub.add_parser("eval")
    e.add_argument("--dataset", required=True)
    e.add_argument("--tiers", default=None, help="word<TAB>tier TSV; omit for baseline")
    e.add_argument("--label", required=True)
    e.add_argument("--out", required=True)
    e.add_argument("--suspects", required=True)
    sy = sub.add_parser("sync-embedded")
    sy.add_argument("--jsonl", required=True)
    sy.add_argument("--embedded", required=True)
    args = ap.parse_args()
    if args.cmd == "gen-dataset":
        gen_dataset(args.dict_dir, args.out)
    elif args.cmd == "sync-embedded":
        sync_embedded(args.jsonl, args.embedded)
    else:
        evaluate(args.dict_dir, args.dataset, args.tiers, args.label,
                 args.out, args.suspects)


if __name__ == "__main__":
    main()

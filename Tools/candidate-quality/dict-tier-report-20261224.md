# 栖字词典分级 + CandidateQuality 评测报告

顺序：先建评测工具并冻结数据集 → 跑 baseline（未分级）→ 再做分级干预 → 同一工具、同一数据集复跑。工具是评测，分级是干预，两者不混。

**诚实标注：这是 dict-layer simulation，不是 librime。** 本机无 librime 二进制（`which rime_deployer/rime_api_console`、`/usr` 下 find librime 均为空，2026-12-24 检查）。模拟没有句子 LM、用户学习、简拼/模糊音、部分选词；候选池只有 exact 全拼同音组和 T9 同数字串组。因此它测的是「词典层召回与垃圾尾巴」，测不了整句生成质量——而分级的主要收益恰在生成池收缩（见 §4 结构效应），模拟会系统性低估。

## 1. 工具 + 数据集

工具 `candidate_quality.py`（gen-dataset / eval 两个子命令）：

- exact 池：base/ext/8105 中全拼与输入完全相等的条目，按词去重（取最大权重）。**tencent 无拼音，进不了任何池**；others 按任务规格排除。也就是说 981,543 条 tencent（占总条目 52%）在模拟中不可见，分级对它的作用只能看结构计数。
- T9 池：base/ext、词长≥2、拼音字母映射数字串相同（8105 单字权重尺度与词权重不可比，排除）。
- baseline 排序：权重降序。tiered 排序：D 移除，A/B 按调整权重（B×0.1），C 沉到 A/B 之后。
- Junk 标注在工具里预注册、独立于分级标签：非常用字（见下）且权重<1000、非 BMP 字、语气词尾碎片（啊呢吧吗呀哦嗯啦、权重<1000）、叠字 spam、数字串低权重、ext/base 极低权重长条目、8105 权重<50 单字。分级规则复用了其中部分信号，所以 Junk 改善**部分是构造性的**；独立检验是 expected 的 Top1/5/10/MRR 和手写 forbidden 例。
- 常用字（一级字近似）：出现在 base 权重≥1000 词中的字 ∪ 8105 权重 top3500 字，共 4,563 字。

数据集 `dataset.jsonl`，确定性生成，seed=20261224，共 1000 例：

| 类别 | n | 构造 |
|---|---:|---|
| 短词 exact | 300 | 双音节同音组（pool≥5），expected=组内 base 常用字最高权重词（≥1000） |
| 长句代理 exact | 300 | 词长≥4、音节≥4、权重≥500、常用字条目（长4/5/6+ = 150/90/60），输入=其全拼 |
| T9 数字 | 200 | expected=base 2–3 字权重≥5000 常用词，输入=拼音数字串，pool≥10 |
| 专业词 | 100 | 手写 CNC/材料/软件/加工/输入法词表前 100 个有拼音条目者 |
| 歧义/forbidden | 100 | 20 手写（que shi→确实 forbidden 湸；hou xuan ci→候选词 forbidden 购物啊；我们/今天/学习/工作/手机/电脑/输入法/现在/明天/朋友/喜欢/知道/可以/没有/这个/那个/谢谢/再见）+ 80 生成同音组（pool≥12、junk≥2） |

已知偏差（读数字时要扣掉）：expected 多为「最高权重常用词」，所以 exact 类 Top1 天然接近 1，价值在回归检测和 junk 尾巴，不在证明排序好；长句代理 exact pool 平均只有 1.01，Top1 无信息量，另有 prefix 补充池（exact + 拼音为输入严格前缀的短词竞争者，粗糙模拟整句首词竞争）单列。手写专业词表 170 个中 168 个有拼音条目，缺：丝杆(五本词典均无)、阳极氧化(仅tencent无拼音)——这是词典覆盖发现，丝杆建议补词、阳极氧化建议给 tencent 条目注音或移入 base/ext。

## 2. Baseline 数字（未分级）

| 类别 | n | Top1 | Top5 | Top10 | MRR | Junk@3 | Junk@5 | Junk@10 | Junk@10例率 | forbidden违规例/hits | 平均pool |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 短词 exact | 300 | 0.997 | 1.000 | 1.000 | 0.998 | 0.017 | 0.117 | 0.220 | 0.180 | 0/0 | 6.85 |
| 长句代理 exact | 300 | 0.997 | 1.000 | 1.000 | 0.998 | 0.000 | 0.000 | 0.000 | 0.000 | 0/0 | 1.01 |
| T9 数字 | 200 | 0.315 | 0.875 | 0.985 | 0.544 | 0.000 | 0.000 | 0.080 | 0.065 | 0/0 | 22.40 |
| 专业词 | 100 | 0.680 | 0.970 | 1.000 | 0.802 | 0.040 | 0.060 | 0.090 | 0.080 | 0/0 | 2.69 |
| 歧义/forbidden | 100 | 1.000 | 1.000 | 1.000 | 1.000 | 0.000 | 0.010 | 0.450 | 0.200 | 20/45 | 25.47 |
| **总体** | 1000 | 0.829 | 0.972 | 0.997 | 0.888 | 0.009 | 0.042 | 0.136 | 0.095 | 20/45 | 9.65 |

补充 prefix 池（粗糙整句代理，非主指标）：短词 Top1 0.997；长句 Top1 0.047 / Top10 0.973 / MRR 0.359——无 LM 时短常用词凭权重碾压长词整句，这正是 librime 句子模型要解决的，dict 层测不了。

Baseline 观察：

- 专业词 Top1 只有 0.680：不是被垃圾挤，是被常用同音词压。例：che chuang 期望「车床」#2，前面是「车窗」；tang chuang 期望「镗床」#2，前面是「躺床」；dao ju 期望「刀具」#2，前面是「道具」；xi dao 期望「铣刀」#2，前面是「吸到」；che dao 期望「车刀」#5，前面是「车道、扯到、车到、撤到」；jia ju 期望「夹具」#4，前面是「家具、加剧、家居」。分级解决不了这个，需要专业词加权/学习/LM。
- T9 Top1 0.315、Top10 0.985：数字串歧义下纯权重排序的上限，expected 掉出 top10 共 3 例（全是 T9）。
- 歧义类 forbidden 违规 20/100 例、45 hits，几乎全是单音节组尾部的生僻字（如 pin→颦姘牝玭、nai→佴氖萘艿鼐迺）。
- 手写 named forbidden 命中 0，但原因要说清：**湸不在这五本词典里**（grep 无），**购物啊在 tencent 无拼音**、进不了 exact 池。dict 层模拟对这两个真实投诉案例是盲的——它们来自 librime 生成/自动注音路径，只能真机或 librime 环境验证。分级侧能做的：购物啊已判 C（语气词尾碎片），生成时不参与、exact 才沉底出。

## 3. 分级规则 / 计数（干预）

词级 tier（同词多条目取最好 tier，运行时按词查）：**A 正常 / B 降权（×0.1）/ C exact-only（全拼精确匹配才出且沉 A/B 后）/ D 默认抑制（不进生成与部分输入；建议策略：exact 全输入 + 展开候选时才可达）**。

信号：来源信任（base>ext>tencent 原始词向量）、权重、词长、字常用度（上）、跨源重叠（仅 315 词跨源，词典本就去重，重叠信号弱）、专业保护（34 类理由见下；CNC/材料/软件/加工/输入法关键词表 + 含拉丁/数字词——但五本词典拉丁/数字词条目数为 0，该规则当前无对象）、异常（非常用/非 BMP 字、叠字 spam、语气词尾碎片、数字串、超长低权重短语）。

核心规则（顺序即优先级，完整实现见 `tier_dicts.py::classify`）：

- 8105 单字按权重：≥5000 A / ≥500 B / ≥50 C / <50 D；非 BMP 且 <10000 直接 D；专业单字（铣/镗）保底 B。
- others 按段：叠字→C、错音/错字提示→C、容错词→B（≥5000 A）。词级取最好 tier，所以「应该」这类 others 里 C、base 里 A 的词最终是 A，不误伤。
- D 只留真异常：非常用字（不在 base 任何词也不在 8105）且权重≤100；同字重复≥6 且权重<1000；tencent 语气词尾碎片长≥5 权重≤50。数字串、超长机构名这类「打全了是 legit」的只进 C 不进 D（审计后修正）。
- C：长短语（≥9 字权重<5000，或 7–8 字权重<1000）；5–6 字低权重（ext/tencent<100、base<50）；tencent 权重≤14 / ext 权重≤7 的地板权重条目；base ≥3 字权重≤7；语气词尾碎片权重<1000；叠字≥4 低权重；数字串权重<1000；非常用字权重<200。
- B：tencent 权重<500、ext<100、base<50、5 字以上权重<1000、非常用字中高权重（螺蛳 w512 这类 base 特意收录的 niche 词降权不沉底）、叠字中权重、ABAB 低权重、语气词尾中权重。
- 专业保护（仅词长≤8 的术语型条目，长短语/碎片含关键词不保护，如「换个显卡吧」仍 D）：含专业关键词本应 C/D 的保底 B；精确专业术语或权重≥500 的 B 升 A。例：候选词 A、铣刀 A、发动机缸盖（tencent w7）B、系统缺陷（ext w7）B、铣/镗 B。
- 跨源重叠升一档（C→B、D→C；B→A 需权重≥500，防「拱券 w1」靠重叠变 A）。

条目级 tier × 来源（共 1,873,842 条）：

| 来源 | 总数 | A | B | C | D |
|---|---:|---:|---:|---:|---:|
| base | 543,423 | 289,398 | 92,491 | 160,998 | 536 |
| ext | 339,214 | 47,554 | 91,869 | 199,569 | 222 |
| tencent | 981,543 | 23,765 | 298,521 | 657,412 | 1,845 |
| 8105 | 8,757 | 3,095 | 1,945 | 1,695 | 2,022 |
| others | 905 | 2 | 88 | 815 | 0 |

词级（1,870,585 唯一词）：A 362,504（19.4%）/ B 484,340（25.9%）/ C 1,019,201（54.5%）/ D 4,540（0.2%）。C 占一半以上主要是 tencent 原始短语地板权重条目——产品语义是「默认生成池只留 A+B 846,844 词（45.3%），其余打全拼才找得到」，不是删词。专业词条目 33,121 条，词级 tier 分布 {"B": 29109, "A": 3733, "C": 242, "D": 9}（C/D 共 251 词，其中词长≤8 的仅 9 个语气词尾碎片（如换个显卡吧、换个软件吧、换个键盘吧、杀毒软件吧、比较好的词库啊、网络游戏啊、配不），余为 >8 字长短语；干净术语无一被压到 C/D）。

理由计数（条目级）：

| 理由 | 条数 |
|---|---:|
| tencent_floor_weight | 417,046 |
| default | 360,621 |
| midlong_low | 310,002 |
| tencent_raw_midlow | 277,455 |
| ext_floor_weight | 107,484 |
| base_very_low_long | 88,983 |
| base_low | 79,001 |
| long_phrase_low | 74,619 |
| ext_midlow | 70,891 |
| midlong_midlow | 26,906 |
| pro_protection_floor_B | 24,633 |
| particle_tail_fragment | 8,783 |
| rare_char_very_low | 7,278 |
| digit_string | 3,650 |
| 8105_common_char | 3,095 |
| particle_tail_mid | 2,003 |
| 8105_mid_char | 1,942 |
| particle_fragment_long_low | 1,813 |
| 8105_very_rare_char | 1,811 |
| 8105_rare_char_exact | 1,695 |
| rare_char_mid_high_weight | 1,380 |
| very_rare_char_low | 752 |
| others_wrong_form_hint | 456 |
| others_diezi | 359 |
| long_phrase_mid | 312 |
| 8105_nonbmp_low | 211 |
| repeated_pattern_low | 196 |
| repeated_char4_low | 134 |
| others_tolerant_reading | 90 |
| pro_protection_A | 82 |
| overlap_boost | 72 |
| repeated_char4_mid | 46 |
| repeated_char_spam6 | 38 |
| 8105_pro_char_floor_B | 3 |

运行时数据（格式见 `tier_format.md`，含 Swift 解码）：FNV-1a 32(UTF-8 词) → 排序去重 → delta unsigned-LEB128 varint → base64 文本。查序 D>C>B>A，hash 碰撞例外表先查（构建时精确算出 247 个会被误判的词，逐词列明，构建脚本已对全部 1,870,585 词做 lookup 回验通过）。

| 文件 | 词数 | 唯一hash | 字节 |
|---|---:|---:|---:|
| tier_c_hashes.txt | 1,019,201 | 1,019,094 | 2,740,678 |
| tier_d_hashes.txt | 4,540 | 4,540 | 19,086 |
| tier_exceptions.txt | 247 | - | 3,385 |
| tier_b_hashes.txt（可选） | 484,340 | 484,308 | 1,402,399 |

C+D+例外 = 2,763,149 B（<3MB ✓）；含 B 集共 4,165,548 B，B 降权可按包体积预算取舍。

## 4. After 数字 + Delta（同一工具、同一数据集）

| 类别 | n | Top1 | Top5 | Top10 | MRR | Junk@3 | Junk@5 | Junk@10 | Junk@10例率 | forbidden违规例/hits | 平均pool |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 短词 exact | 300 | 0.997 | 1.000 | 1.000 | 0.998 | 0.003 | 0.087 | 0.207 | 0.167 | 0/0 | 6.85 |
| 长句代理 exact | 300 | 0.997 | 1.000 | 1.000 | 0.998 | 0.000 | 0.000 | 0.000 | 0.000 | 0/0 | 1.01 |
| T9 数字 | 200 | 0.315 | 0.875 | 0.985 | 0.544 | 0.000 | 0.000 | 0.030 | 0.025 | 0/0 | 22.40 |
| 专业词 | 100 | 0.680 | 0.970 | 1.000 | 0.802 | 0.030 | 0.050 | 0.090 | 0.080 | 0/0 | 2.69 |
| 歧义/forbidden | 100 | 1.000 | 1.000 | 1.000 | 1.000 | 0.000 | 0.010 | 0.380 | 0.180 | 18/38 | 25.47 |
| **总体** | 1000 | 0.829 | 0.972 | 0.997 | 0.888 | 0.004 | 0.032 | 0.115 | 0.081 | 18/38 | 9.65 |

| 类别 | ΔTop1 | ΔTop10 | ΔMRR | ΔJunk@3 | ΔJunk@5 | ΔJunk@10 | Δforbidden hits |
|---|---:|---:|---:|---:|---:|---:|---:|
| 短词 exact | +0.000 | +0.000 | +0.000 | -0.013 | -0.030 | -0.013 | +0 |
| 长句代理 exact | +0.000 | +0.000 | +0.000 | +0.000 | +0.000 | +0.000 | +0 |
| T9 数字 | +0.000 | +0.000 | +0.000 | +0.000 | +0.000 | -0.050 | +0 |
| 专业词 | +0.000 | +0.000 | +0.000 | -0.010 | -0.010 | +0.000 | +0 |
| 歧义/forbidden | +0.000 | +0.000 | +0.000 | +0.000 | +0.000 | -0.070 | -7 |
| **总体** | +0.000 | +0.000 | +0.000 | -0.005 | -0.010 | -0.021 | -7 |

读法（不夸大）：

- **Top1/5/10/MRR 零变化**：expected 从未被分级挤掉（无回归），也没被抬升——专业词被常用同音词压（车窗>车床）不是分级能修的。分级在 exact 模拟里是纯 junk 尾巴干预。
- Junk 头部降幅明显：总体 Junk@3 0.009→0.004、Junk@5 0.042→0.032、Junk@10 0.136→0.115；T9 Junk@10 0.080→0.030（pool 大、C 沉出 top10）；短词 Junk@3 0.017→0.003。Junk@10 降幅小是因为 exact pool 平均 9.7 个、C 沉底仍在 top10 内——真实候选栏首屏看的是 top3–5，那里改善最大。forbidden hits 45→38、违规例 20→18，剩余多为单音节组 A/B 不满 10 个时 C 生僻字填尾——exact 单音节下这是「可达性」而非污染，是否要在展开列表也折叠 C 是产品决策。
- prefix 补充池长句略降：Top1 0.047→0.043、Top10 0.973→0.963、MRR 0.359→0.340。原因是 expected 中 90/300 是 B/C 长词，被沉到前缀短词之后。**实现指导：C 的沉底只应在同一 exact 程度内比较（exact 对 exact），不能沉到部分/前缀候选之下**；整句生成里 exact 长匹配应靠长度/LM 赢前缀短词。模拟的全局沉底是粗糙实现，真机接入时按此修正。
- 结构效应（模拟测不到、但计数确凿）：默认生成池从 1,870,585 词收至 A+B 846,844 词；tencent 条目中 A+B 仅 322,286/981,543（32.8%）留在生成池，其余 exact-only。这对 librime 整句候选污染的实际效果必须真机/librime 验证，本文不宣称已测。

## 5. Junk 嫌疑清单

Baseline top10 里的 junk 嫌疑（预注册信号命中，嫌疑≠定罪，螺蛳/请缨/西岐这类 niche legit 词也在内；完整 200 条见 `suspects_baseline.json`，共 134 个不同嫌疑词）：

| 词 | 来源 | 信号 | 输入 | expected | 名次 | 权重 |
|---|---|---|---|---|---:|---:|
| 解㑊 | base | rare_char_low | xie yi | 协议 | #7 | 1 |
| 螺蛳 | base | rare_char_low | luo si | 罗斯 | #4 | 512 |
| 辘轳 | base | rare_char_low | lu lu | 露露 | #7 | 266 |
| 獾油 | base | rare_char_low | huan you | 患有 | #5 | 8 |
| 锌的 | base | rare_char_low | xin de | 新的 | #5 | 739 |
| 采掇 | base | rare_char_low | cai duo | 才多 | #4 | 29 |
| 碑碣 | base | rare_char_low | bei jie | 北街 | #5 | 21 |
| 紫葳 | base | rare_char_low | zi wei | 滋味 | #9 | 1 |
| 盛筵 | base | rare_char_low | sheng yan | 盛宴 | #5 | 188 |
| 吕雉 | base | rare_char_low | lv zhi | 绿植 | #7 | 28 |
| 狎亵 | base | rare_char_low | xia xie | 瞎写 | #5 | 9 |
| 巯基 | base | rare_char_low | qiu ji | 秋季 | #7 | 1 |
| 烟渚 | base | rare_char_low | yan zhu | 眼珠 | #6 | 1 |
| 弁言 | base | rare_char_low | bian yan | 边沿 | #5 | 23 |
| 白醭 | base | rare_char_low | bai bu | 摆布 | #5 | 1 |
| 请缨 | base | rare_char_low | qing ying | 轻盈 | #2 | 239 |
| 蚍蜉 | base | rare_char_low | pi fu | 皮肤 | #4 | 66 |
| 芘芣 | base | rare_char_low | pi fu | 皮肤 | #5 | 1 |
| 仵工 | base | rare_char_low | wu gong | 武功 | #8 | 34 |
| 圬工 | base | rare_char_low | wu gong | 武功 | #9 | 2 |

Tiered 后仍在 top10 的嫌疑（多为 B 降权后 pool 太小仍露头，或单音节 C 填尾；完整见 `suspects_tiered.json`）：

| 词 | 来源 | 信号 | 输入 | expected | 名次 | tier |
|---|---|---|---|---|---:|---|
| 解㑊 | base | rare_char_low | xie yi | 协议 | #8 | tier=C |
| 螺蛳 | base | rare_char_low | luo si | 罗斯 | #4 | tier=B |
| 辘轳 | base | rare_char_low | lu lu | 露露 | #9 | tier=B |
| 獾油 | base | rare_char_low | huan you | 患有 | #6 | tier=C |
| 锌的 | base | rare_char_low | xin de | 新的 | #5 | tier=B |
| 采掇 | base | rare_char_low | cai duo | 才多 | #5 | tier=C |
| 碑碣 | base | rare_char_low | bei jie | 北街 | #5 | tier=C |
| 紫葳 | base | rare_char_low | zi wei | 滋味 | #9 | tier=C |
| 盛筵 | base | rare_char_low | sheng yan | 盛宴 | #8 | tier=C |
| 吕雉 | base | rare_char_low | lv zhi | 绿植 | #7 | tier=C |
| 狎亵 | base | rare_char_low | xia xie | 瞎写 | #5 | tier=C |
| 巯基 | base | rare_char_low | qiu ji | 秋季 | #7 | tier=C |
| 烟渚 | base | rare_char_low | yan zhu | 眼珠 | #6 | tier=C |
| 弁言 | base | rare_char_low | bian yan | 边沿 | #5 | tier=C |
| 白醭 | base | rare_char_low | bai bu | 摆布 | #5 | tier=C |

分级误伤审计（最高权重 C/D 词，人工看是否降错）：

- C 最高权重：科科斯（基林）群岛(3333)、特里斯坦-达库尼亚(3333)、特里斯坦-达库尼亚群岛(3333)、国务院发展研究中心(2856)、我不知道你在说什么(2766)、全国人民代表大会常务委员(1740)、城市居民最低生活保障(1596)、啦啦啦啦啦啦啦啦啦啦(1528)、中国人民政治协商会议(1326)、有中国特色的社会主义(1310)。多为 ≥9 字机构名/长短语 exact-only——打全拼时同音 A/B 竞争者极少，实际仍排前；生成时不污染。可接受，但「国务院发展研究中心」这类若用户常打，应靠用户学习抬升而非改规则。
- D 最高权重：𤭢(1000,8105_nonbmp_low)、人人人人人人人人(996,repeated_char_spam6)、嘿嘿嘿嘿嘿嘿(996,repeated_char_spam6)、谢谢谢谢谢谢(920,repeated_char_spam6)、嗯嗯嗯嗯嗯嗯(885,repeated_char_spam6)、不不不不不不(851,repeated_char_spam6)、嘎嘎嘎嘎嘎嘎(726,repeated_char_spam6)、啦啦啦啦啦啦啦(705,repeated_char_spam6)、哇哇哇哇哇哇(705,repeated_char_spam6)、啦啦啦啦啦啦啦啦(616,repeated_char_spam6)。叠字 spam 与非 BMP 字，抑制合理；𤭢 w1000 是 8105 权重异常值（cei 音），建议词典侧核查该权重来源。
- D 随机样本：𫄨章绘句、你当我不知道吗、椀、帮我找房子吧、相不相信呢、脿、又冷又热呢、挲、增加不增加呀、打不打扑克啊、味道很香呀、觍。语气词尾碎片 + 生僻单字，符合 D 定义。
- C 随机样本：紧缺工种(tencent,7)、修容霜(tencent,7)、悄悄地发生(ext,14)、大麦屿街道(tencent,7)、你觉得我怎么样(ext,291)、环宇牌(base,5)、俄勒冈法螺(base,1)、承继大统(tencent,7)、温州分公司(tencent,7)、昂贵的代价(tencent,55)、洪公公(tencent,14)、不用上班吗(base,969)。tencent/ext 地板权重短语为主，exact 可达。

## 附：文件与复现

| 文件 | 大小 |
|---|---:|
| build_report.py | 24,466 B |
| candidate_quality.py | 22,316 B |
| dataset.jsonl | 210,924 B |
| dataset.jsonl.meta.json | 381 B |
| metrics_baseline.json | 480,027 B |
| metrics_tiered.json | 475,602 B |
| report.md | 20,251 B |
| suspects_baseline.json | 35,314 B |
| suspects_tiered.json | 29,850 B |
| tier_b_hashes.txt | 1,402,399 B |
| tier_c_hashes.txt | 2,740,678 B |
| tier_d_hashes.txt | 19,086 B |
| tier_dicts.py | 16,922 B |
| tier_exceptions.txt | 3,385 B |
| tier_format.md | 3,884 B |
| tier_summary.json | 34,998 B |

复现（词典目录默认 ~/workspace/hamster-clipboard/Resources/SharedSupport）：

```
python3 candidate_quality.py gen-dataset --out dataset.jsonl
python3 candidate_quality.py eval --dataset dataset.jsonl --label baseline --out metrics_baseline.json --suspects suspects_baseline.json
python3 tier_dicts.py --out-dir . --tiers-tsv tiers.tsv
python3 candidate_quality.py eval --dataset dataset.jsonl --tiers tiers.tsv --label tiered --out metrics_tiered.json --suspects suspects_tiered.json
python3 build_report.py
```

未做/待真机：librime 整句生成效果、湸/购物啊真实路径、D 的 exact+展开可达策略、C 在展开列表是否折叠、专业词同音压制（需加权/学习，非分级）。未推送任何东西。

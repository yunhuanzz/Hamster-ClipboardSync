# 全仓库深度审计（第 3 阶段）：目标架构、自动化测试与实施路线图

- **综合基线**：[AUDIT_PHASE1_ARCH.md](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/AUDIT_PHASE1_ARCH.md)（架构摸底与底层缺陷）+ [AUDIT_PHASE2_RANKING_AND_ENGINE.md](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/AUDIT_PHASE2_RANKING_AND_ENGINE.md)（九键解码、候选排序与引擎选型）
- **前置架构决议（已确认）**：
  1. **词库——彻底替换**：以编译期分层的 `Core Dict`（15–25 万精校核心词）+ `Fallback Dict`（生僻字/低频专名兜底）替代现有 187 万未清洗合并 `rime_ice.table.bin` + 运行期 5 张哈希表 + `QiziSeedMemory`。
  2. **九键解码引擎——局部替换**：保留 `librime` 承担 26 键、简繁转换、方案配置与周边生态；新建独立、无全局锁、跨平台共享的 C++ 九键核心 **`QiziT9Core`**（iOS 静态库与 Linux 评测 CLI 共用），替代 `librime` 九键魔改补丁与 Swift 6,870 行影子重放编排。
  3. **语言模型——局部替换**：以 **10–15MB 8-bit 量化剪枝 KenLM 3-gram（mmap 二进制 Trie）** 替代 36.7MB 启发式固定罚分 Octagram `.gram` 与碎片化 Swift `ContextFreqStore` 静态规则；远期可在省出的内存预算内按需叠加 2–4MB INT8 极小端侧神经 Reranker（仅重排 Top-K 长句）。
- **实施原则**：本阶段不修改核心业务代码；第一批低风险 PR 合并第 1 阶段与第 2 阶段的“纯止血项”；**凡会被 `QiziT9Core` 整块淘汰的旧影子重放与多层重排代码明确标注“不做重修、待替换”，杜绝无效返工。**

---

## 一、目标架构设计

### 1.1 为什么现有架构必须局部重构（而非继续修补）与“不重构边界”

为了杜绝“没有实际收益的大规模重构”，先严格界定**哪些必须重构、为什么局部修补已走到尽头**，以及**哪些必须保留**：

| 模块 | 决策 | 为什么不能靠局部修补解决 / 为何保留 |
|---|---|---|
| **九键解码 + 整句/前缀生成 + 选词状态机** | **必须重构（抽离 `QiziT9Core`）** | 现有 4 大根因（`RC-1` `replaceInputKeys` 破坏性清组字重敲、`RC-2` 双轨选词撕裂、`RC-3` Swift 字符串倒扫猜引擎分段、`RC-4` 48MB 查询缓存）本质上全部来自同一个结构性矛盾：**`librime` 1.8.5 原生面向 26 键确定性字母流、单会话不可并发重入、不原生发射前缀词与匹配级别元数据**。为硬改九键已堆出 4,891 行 `librime.patch` + 76 条声母 `derive` + 6,870 行 `PartialWordCandidates.swift` 影子重放，边际收益已转负，任何局部修补都在制造新的状态竞态。 |
| **九键词库体系与运行期分级表** | **必须重构（编译期双库）** | 现有体系先将 98.2 万条无原生拼音、靠脚本注音的 `tencent.dict.yaml` 全部编进 29.2MB `table.bin`（全库 54.5% 为 C 级垃圾），再背 3.8MB 磁盘 / ~5.5MB Extension 堆内存的 5 张哈希表事后拦截，还因 `shift=4` 压缩导致 iOS 正式包 0.38% 常用词误杀。靠调阈值或加例外表永远治不了词图源头污染与内存压力。 |
| **九键候选排序管线（5 遍重排）** | **必须重构（C++ 单一排序器）** | 现有链路依次经过 `applyContextRerank` → `applyLearnedSelectionBoost` → `applyAdmissionGate` → `applyDictTierGate` → `weChatCandidateLayout` → `enforceFullCoverageBeforePrefix`（内部含 6 套子规则且每次合并连跑两遍），多套规则互相覆写，导致“修一个 Case 坏三个旧 Case”。必须合并为唯一一次结构化评分/动态分层管线。 |
| **语言模型（Octagram → KenLM）** | **必须局部替换** | Octagram 36.7MB 吃掉近半 IPA 预算与 ~24MB 长句 mmap 活跃页，且非概率归一化模型（单次搭配命中可暴涨 20.83 nats 压倒整句，`Line::context()` 仅看前 2 词/3 字）。改用 10–15MB 量化 KenLM 3-gram 可同时把体积、内存减半并消除分值畸变。 |
| **26 键方案（`rime_ice`）、OpenCC、键盘 UI 布局、剪贴板同步、语音听写、App Group 容器框架** | **保留，不做大规模重构** | 26 键在 `librime` 下架构匹配度高；UI/剪贴板/语音与九键解码高度解耦，只需接入统一的 `InputEngineProtocol` 与生命周期内存修复（`WKWebView` 懒加载、`didReceiveMemoryWarning`、`viewWillDisappear` 刷盘），无需重写。 |

---

### 1.2 “不做重修、待替换”旧逻辑豁免清单（避免返工）

以下模块已在 Phase 1/2 发现缺陷，但将在 Wave 2 上线 `QiziT9Core` 时被**整体删除或替换**。在 Wave 0/1 阶段**严禁投入精力精修或重构以下逻辑**：

| 旧代码位置 | 对应缺陷 | 明确处置策略 |
|---|---|---|
| [PartialWordCandidates.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift) 全部影子捕获/重放/双波合并（`capturePartialWordShadow`、`captureFullParseShadow`、`captureLockedCompositionShadow`、`mergePartialShadowIntoSuggestions`、`mergeFullParseShadow`、`freezeFrontFive`） | `P0-1`、`P0-2`、`P1-1`、`P1-6`、`P2-4`、`P2-5` | **【不做重修、待替换】**。仅在 Wave 0 补一条最小安全护栏（当存在原生已选前段时跳过破坏性后台 `replaceInputKeys` 影子重放，防止静默丢前段），其余 6,000+ 行留待 Wave 2 随 `QiziT9Core` 整块删除。 |
| [PartialWordCandidates.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift) 五遍后处理重排与 `displaySegments` 启发式反推 | `P1-5`、排序震荡、近似重复 | **【不做重修、待替换】**。Wave 0 不再新增任何 `if` 规则补丁或调桶参数；由 Wave 2 C++ `UnifiedRanker` 一次性替代。 |
| [NineKeyTolerance.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/NineKeyTolerance.swift) 24 变体 Rime 会话重放管线（除死代码清理外） | `P0-1`、后台队列拥塞 | **【不做重修、待替换】**。Wave 0 仅删 6,091 条 `jianpinPhraseIndex` 死代码释内存；容错能力由 Wave 2 在 `QiziT9Core` Lattice 构建期原生引入 1-edit 边替代。 |
| [EnginePipeline.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/EnginePipeline.swift) `applyPlainKeyRun` 字符串倒扫猜测与 `build-282` 首波同步锁段补位 | `P1-2`、`P1-6`、`P1-7`、`P3-3` | **【不做重修、待替换】**。Wave 0 仅修 `P1-2` 一行全字母态防清锁守卫；其余在 Wave 2 随九键切入 `QiziT9Core` 后剥离。 |
| [LibrimeKit/librime.patch](file:///home/antigravity/yunhuanzz/LibrimeKit/librime.patch) 九键专属魔改（`UserBucketFirst`、假完整跳过、`max_sentences`） | `P2-6`、`P3-1` | **【不做深度扩展、待剥离】**。Wave 0 仅调整 `Table::query_state_cache_` 上限防 Jetsam（`P0-3`），不再为九键在 `librime` 内部继续新增 C++ 魔改补丁。 |

---

### 1.3 目标系统全景架构图（iOS / Linux 跨平台共享核心）

```mermaid
flowchart TD
    subgraph Platforms["平台适配层（薄壳，不含解码/排序算法）"]
        iOS["iOS Keyboard Extension (Swift)<br/>按键事件 / 触点坐标 / UI渲染 / MarkedText / 生命周期"]
        Linux["Linux 自动化评测 CLI (qizi-eval)<br/>逐键仿真器 / 黄金语料回归 / 指标报告 / CI门禁"]
    end

    subgraph Bridge["薄桥接层 (C ABI / Swift-C++ Interop)"]
        API["QiziT9Session C API<br/>pushDigit / backspace / selectCandidate / lockSyllable / reset / commit"]
    end

    subgraph Core["跨平台共享核心库：QiziT9Core (纯 C++17，无全局锁，可重入)"]
        SM["1. CompositionSession<br/>单一事实源状态机<br/>rawDigits / committedSegments[] / lockedSpans[] / gen"]
        Cache["2. IncrementalLatticeCache<br/>前缀增量 DAG 缓存 (硬封顶 4 MiB)<br/>+ LRU 快照缓存 (64 条)"]
        Dec["3. T9LatticeDecoder<br/>原生 T9 音节图构建 (Exact/Prefix/Fuzzy/Edit1 边)<br/>宽束搜索 Beam 16-32 + 头词多样性"]
        Rank["4. UnifiedRanker<br/>硬过滤 -> 近似重复折叠 -> 4态动态分桶<br/>-> 桶内有界线性加分 -> 唯一输出快照"]
        UserMem["5. UserHistoryStore<br/>持久层 SQLite/FlatLog (30天半衰期 + 原子撤销)<br/>+ 会话层 SessionRecency (近20次/10min)"]
    end

    subgraph Assets["离线编译产物 (只读 mmap，iOS & Linux 逐字节一致)"]
        CoreDict["Core Dict (5-8 MB)<br/>15-25万精校词 + 3500一级字"]
        FallbackDict["Fallback Dict (2-3 MB)<br/>生僻单字 + 长尾专名 (禁自由组句)"]
        LM["KenLM 量化 3-gram (10-15 MB)<br/>8-bit Kneser-Ney Trie"]
    end

    subgraph Legacy26["保留生态（仅 26 键与辅助能力）"]
        Rime26["原生 librime (26键 rime_ice + OpenCC + 符号)"]
    end

    iOS --> API
    Linux --> API
    iOS -.->|"26键模式"| Rime26
    API --> SM
    SM --> Cache
    Cache --> Dec
    Dec --> CoreDict
    Dec --> FallbackDict
    Dec --> LM
    Dec --> UserMem
    Dec --> Rank
    UserMem --> Rank
    Rank -->|"SessionSnapshot (只读值类型)"| API
```

---

### 1.4 八大核心子模块目标设计

#### 1. 输入状态管理：`CompositionSession`（单一事实源，根治 `RC-1 / RC-2 / RC-3`）
- **状态完全归属 C++ `CompositionSession`**，Swift 侧变为纯只读视图订阅者，彻底删除 `t9UserInputKey` 派生猜测、`remainingInputOffset` 倒扫、`selectCandidatePinyin` 单层元组、`EnginePipelineState.shared` 单例与 VC 实例世代分裂。
- **核心数据结构（统一单组字态）**：
  ```cpp
  struct CommittedSegment {
    std::string text;           // 选中词文本（允许含英文/数字/Emoji）
    std::vector<std::string> syllables;
    uint16_t digit_start;       // 在 raw_digits 中的精确字节起止
    uint16_t digit_end;
  };
  struct LockedSpan {
    uint16_t digit_start;
    uint16_t digit_end;
    std::string syllable;       // 用户左边栏锁定的精确音节
  };
  struct CompositionSession {
    uint64_t generation;        // 每次有效变更单调递增
    std::string raw_digits;     // 完整九键数字输入（纯 '2'-'9'）
    std::vector<TouchPoint> touches; // 同长度触点偏移，供容错边加权
    std::vector<CommittedSegment> committed; // 已选前段（栈式，退格直接 pop！）
    std::vector<LockedSpan> locks;           // 多段锁栈（退格按边界精确失效，杜绝僵尸复活）
    uint16_t remaining_start() const;        // 唯一权威剩余偏移 = committed.empty() ? 0 : committed.back().digit_end
  };
  ```
- **统一选词交互语义（精确满足确认的目标 UX）**：
  - 输入 4 字选前 2/3 字 → `selectCandidate(id)` 将该词压入 `committed` 栈，推进 `remaining_start`，**绝不提前 commit 到宿主文档**，随即仅针对 `raw_digits[remaining_start..]` 增量解码剩余候选；
  - 按退格键 → 若 `remaining` 非空，删末位数字（并自动弹出越界的 `locks`）；若 `remaining` 为空且 `committed` 非空，**直接 `committed.pop_back()` 还原回原始数字串**（恢复该段候选）；
  - 点重输/清空 → 清空 `raw_digits / committed / locks` 全部状态；
  - 剩余数字全部消费完（或用户点整句/按空格确认整句）→ 生成唯一完整文本，一次性 `commit` 至宿主，并仅写一条完整记录进 `UserHistoryStore`（支持上屏后立即退格原子撤销本次学习）。

#### 2. 九键解码器：`QiziT9Core::T9LatticeDecoder`
- **无全局锁、实例隔离**：每个会话拥有独立轻状态，只读共享 mmap 的词典与 LM；彻底消灭并发访问引擎 SIGSEGV 风险，并让多线程/批量离线评测成为可能。
- **原生 T9 音节 DAG 构建（替代 76 条 `derive` 爆炸）**：
  - 对未消费区间 `[remaining_start, len)`，按 T9 数字映射表（227 键 ↔ 435 音节）枚举所有合法音节跨度 `[i, j)`；
  - 若 `[i, j)` 被 `locks` 覆盖，只允许锁定音节通过；
  - **一等公民边类型（`MatchKind`）与原生代价**：
    1. `ExactFull`：完整数字串精确匹配音节（代价 `0`）；
    2. `TailPrefix`：仅允许出现在输入末尾段 `[i, len)` 的音节真前缀（例如尾段 `7` 匹配 `shi/shen`，代价 `-δ_tail`）；
    3. `InitialAbbrev`：仅在总长 `<= 4` 键短码下允许的多段单键声母缩写（例如 `53` 匹配 `k'y`，受显式预算控制，绝不污染长句词图！）；
    4. `FuzzySyllable`：仅当用户开启对应模糊音组时激活（如 `z/zh`、`n/l`），显式带可配罚分 `-δ_fuzzy`，天然区别于精确边；
    5. `Edit1Tolerance`：仅当纯精确图的最优路径平均分低于置信阈值（或无精确全覆盖路径）时，**按需在 Lattice 层为高偏移触点位注入 1-edit 邻键替换/删插边**（带强罚分 `-δ_edit1`），彻底取代后台 24 次 Rime 会话重放！
- **单次前向解码同步多产出（消灭 3–4 波影子重放）**：
  - 宽束搜索：`BeamWidth = 16`（展开态可扩至 `24`），每状态启用**头词家族多样性保护**（同一首词最多占 3 槽，杜绝单一首词霸占整个 Beam）；
  - 软时间预算：单次解码预算 **12ms**（超过即停止扩展新低分边，直接输出当前最优完整解，保 P99 延迟不尖刺）；
  - **单次前向遍历自然产出全部候选集合**：
    - `fullSentences`：到达终点 `len` 的 Top-K 整句路径（含 `ExactFull`、`TailPrefix`、`Fuzzy`/`Edit1` 元数据）；
    - `prefixWords`：起点 `remaining_start` 出发、落在中间节点 `m < len` 的高频 2–4 字词（**直接从 DAG 起点出边读取，零额外解码成本，彻底淘汰 Swift 前缀重放！**）；
    - `singles`：起点首个音节跨度的精确常用单字（Core 一级字优先，Fallback 二级/集外单字按需分页附加）。

#### 3. 词库双层编译架构（Core Dict + Fallback Dict）
- **离线编译流水线（`Tools/dict-builder/`）**：
  - 输入：`8105.dict.yaml` + `base.dict.yaml` + 人工/语料清洗后的 `ext` 精华 + 专业词白名单 + 现代中文对话语料词频；**彻底剔除未校对自动注音的 `tencent.dict.yaml` 地板碎片**。
  - **产出 ① `qizi_core.dict`（约 15–25 万词，~5–8MB mmap）**：
    - 全量 3,500 一级常用字 + 精校 2–4 字常用词/高频短语；
    - 每个条目存储 `(t9_code, pinyin_id, word_utf8, log10_unigram_prob, flags)`，按 T9 数字码建立 Double-Array Trie（或 FST）索引；
    - 编译期即完成垃圾过滤与词频归一化（不再需要任何运行期 `tier_a/c/d/high` 哈希表！）。
  - **产出 ② `qizi_fallback.dict`（约 3–5 万生僻单字 + 专名，~2–3MB mmap）**：
    - 收录 `8105` 二级/集外单字与低频专名；
    - **硬隔离规则**：`Fallback Dict` **绝不参与多段自由组句 DAG 构建**，仅在①单音节精确查找或②完整数字串精确查整词（且 Core 无高分精确词）时作为低优先级兜底召回。
  - **资源净收益**：词典二进制从 `29.2MB + 3.8MB 哈希表` 骤降至 `~8–11MB`，Extension 堆内存立省 `~5.5MB` 哈希数组，并彻底根除 `shift=4` 0.38% 误杀与冷启动懒加载 fail-open 问题。

#### 4. 语言模型与用户历史
- **主语言模型：量化剪枝 KenLM 3-gram（`qizi_chat.klm`，10–15MB mmap）**：
  - 使用现代中文口语对话 + 通用语料训练 3-gram Modified Kneser-Ney 模型，通过 KenLM `build_binary -a 22 -q 8 -b 8 trie` 生成 8-bit 量化 Trie 二进制，只读 `mmap` 映射；
  - 相比 36.7MB Octagram：具备严格概率回退归一化（无单次搭配暴涨 21 nats 失真）、体积省 **22–26MB**、长句 mmap 活跃页减半、单次查分耗时 < 0.3μs。
- **用户历史收口为 2 层单一事实源（取代现有 7 套存储）**：
  - **持久层（`user_history.db`，轻量 SQLite WAL 或紧凑双表日志，置于 App Group）**：
    - 表 A `user_unigram(t9_code, word, eff_count, last_used_ts, pinned, suppressed)`；
    - 表 B `user_bigram(prev_word, next_word, eff_count, last_used_ts)`；
    - 写入策略：仅整句/最终确认提交写一次；纠错选词（`rank > 1`）加权 `1.0`，首选上屏加权 `0.25`（防误选自我强化）；每次提交记录 `last_commit_tx_id`，紧随其后的退格直接原子回滚；30 天指数半衰期衰减；上限 30,000 条 LRU 淘汰；
    - **`LearnedWordJournal` 退回纯统计/UI 展示镜像，彻底切断其对排序的影响**；**彻底删除 `QiziSeedMemory` 开发者硬编码**。
  - **会话层（`SessionRecency`，内存环形缓冲）**：保留最近 20 次提交（10 分钟有效期），仅作同匹配层内微调增益。

#### 5. 候选质量评估、去重与动态分层排序器（`UnifiedRanker`，唯一一次排序）
所有候选从 `T9LatticeDecoder` 产出后携带完整 `CandidateMeta`（`matchKind`, `consumedDigits`, `lmScore`, `dictProb`, `userScore`, `source`, `wordFreqRank`, `isFallback`），经 C++ `UnifiedRanker` **一次性**完成以下 5 步，禁止 Swift 侧再做二次分桶重排：

1. **硬过滤门**：剔除 `suppressed` 条目；存在有效汉字候选时剔除非汉字噪音（无意义字母/符号/化学式碎片）。
2. **语义与近似重复折叠**：
   - 精确文本去重（优先保留更高 `matchKind` 元数据，绝不让低置信前缀覆盖高置信整词）；
   - **近似句折叠**：对 `len >= 4` 的长句，若两条候选共享 `>= 60%` 公共前缀且编辑距离 `<= 1`（仅尾字或单字微调变体），同家族全表最多保留得分最高的 **2 条**，其余折叠移至展开尾，彻底根治“近似句刷屏”。
3. **场景自适应动态分桶（4 种输入态明确分支，弹性上限不凑数）**：
   - **态 1（1–2 键短码）**：`L0` 显式 Pin + 极常用精确单字（Core Top-120 高频单字） → `L1` 高频 2 字补全/简拼（主条 `<= 3`） → `L2` 其余精确单字 → `L3` 同码异读/Fallback 单字。
   - **态 2（2–4 段中短输入，未锁前段）**：`L0` 精确全覆盖（整词/整句，按统一分排） → `L1` 尾段补全 + 高置信前缀词（2–3 字混排） → `L2` 模糊/1-edit 容错（仅 `L0` 为空或 `L0` 平均 LM 分低于置信阈时进主条第 2 位，否则退展开） → `L3` 精确单字兜底。
   - **态 3（≥5 段长句输入）**：`L0` 精确整句（主条 `<= 2`、展开 `<= 4`，强制不同句首优先） → `L1` 常用前缀词（2–4 字按 `覆盖加权 × 词频` 混排，主条 `<= 3`，4–5 字封顶 `<= 4`） → `L2` 高置信近似/容错整句（主条 `0–1`、展开 `<= 2`） → `L3` 精确单字兜底（一级字在前，Fallback 单字分页在后）。
   - **态 4（已选前段 / 已锁音节态）**：完全按 `remaining` 长度退化复用态 1–3，且严格尊重 `locks` 约束。
4. **桶内唯一可解释线性加权打分**：
   $$S(c) = w_{\text{lm}} \cdot \text{LM}_{\text{norm}}(c) + w_{\text{dict}} \cdot \log P_{\text{dict}}(c) + w_{\text{cov}} \cdot \text{CovRatio}(c) + \min\!\Big(B_{\max},\; w_{\text{user}} \cdot \ln(1 + \text{eff\_count})\Big) + \Delta S_{\text{ctx}}(c \mid \text{prev}) - P_{\text{match}}(c)$$
   - 其中 $P_{\text{match}}$ 对 `ExactFull = 0`、`Fuzzy > 0`、`Edit1 > Fuzzy`；
   - **严守桶边界**：`userScore` 与 `ctxScore` 均设严格上界 $B_{\max}$，且**只在同桶内排序，绝不跨桶越级**（仅用户显式 `Pin` 允许进入 `L0` 首位）。
5. **单一高亮不变量**：返回列表第 0 项恒为空格上屏目标，Swift UI 仅原样渲染，彻底消灭“高亮胶囊在第 2/3 位撒谎”和主线程循环发 `XK_Down` 移高亮（根治 `P1-6`）。

#### 6. 异步调度与并发模型（单生成周期、取消友好）
- **1 条专用解码串行队列**（`qizi.t9-core`, `.userInteractive`）+ `std::atomic<uint64_t> latest_gen`；
- 按键入队前在主线程原子自增 `latest_gen` 并记入 `InputEvent`；队列取出任务时若 `event.gen != latest_gen`（或解码中途每步检查发现过期），**立即协作式早退**（快速连打自然合并，零积压）；
- **单键一次计算、一次发布**：取消当前 3–4 波异步影子回填与 `freezeFrontFive` 冻结补丁；主线程收到 `SessionSnapshot` 后仅校验 `snapshot.generation == currentGen`，一次更新候选栏 + 顶部拼音栏（彻底根治 `P1-5` 拼音与候选脱节、以及 `P0-4` 跨线程读写 `@MainActor` 数据竞争）；
- **生命周期治理**：`viewWillDisappear` 立即触发 `UserHistoryStore.flushSync(timeoutMs: 150)` 并释放文件锁（根治 `P1-3` 丢学习与 `0xdead10cc`）；`didReceiveMemoryWarning` 立即清空 C++ `IncrementalLatticeCache` 与 Swift 视图缓存（根治 `P0-3`）；`VoiceDictationController` 的 `WebAudioCapture`（`WKWebView`）改为按需懒创建（根治 `P1-4`）。

#### 7. 缓存架构（前缀增量复用 + 严格内存封顶）
- **`IncrementalLatticeCache`（C++ 内部，总内存硬上限 4 MiB）**：
  - 正常打字 90%+ 场景是末尾追加 1 个数字或删 1 个数字。缓存上一输入串每个节点位置 `0..L` 的 DAG 边表与 Beam 状态；追加 1 键只需增量扩展新结尾节点 `[L, L+1)` 的跨度边并推进 1 步 Beam，**单键解码从全句 $O(L)$ 降为增量 $O(1)$ 步进**，P95 延迟可稳控在 `< 5ms`；
  - 内存开销硬封顶 **4 MiB**（对比现有 `librime.patch` `Table::query_state_cache_` 的 **48 MiB** 缩减 **92%**！）。
- **LRU 候选快照缓存（64 条）**：复合键 `(remainingDigits, locksHash, prevContextTail, userHistoryEpoch)`，任何历史写入/锁段变化自动递增 `userHistoryEpoch`，零脏缓存污染（根治 `P2-5`）。

#### 8. iOS / Linux 跨平台职责边界表

| 能力维度 | C++ 共享核心（`QiziT9Core`，iOS & Linux 100% 一致） | iOS 平台层（Swift，薄壳） | Linux 评测层（`qizi-eval` CLI） |
|---|---|---|---|
| 状态机与选词 | `CompositionSession`（输入/选词/锁段/退格/撤销/重置） | 转发 UI 事件、维护 `setMarkedText`（UTF-16 长度）与宿主提交 | 驱动逐键状态机仿真器 |
| 解码与容错 | `T9LatticeDecoder`（Core/Fallback 查词 + KenLM + 模糊/1-edit 边） | 采集触点偏移 `(dx, dy)` 传入 C API | 注入可控高斯/邻键噪声触点 |
| 排序与去重 | `UnifiedRanker`（过滤/近似折叠/4态分桶/线性打分） | 原样渲染 `SessionSnapshot`（顶部拼音、左边栏音节、候选条、展开面板） | 记录每键候选序与指标统计 |
| 历史学习 | `UserHistoryStore` + `SessionRecency` | 提供 App Group 文件路径、`viewWillDisappear` 触发刷盘 | 独立临时 DB，隔离或模拟多轮复打学习 |
| 平台专属功能 | 无 | 26 键 `librime`、常用语补全、Emoji 联想、剪贴板同步、语音听写、皮肤键盘 | 语料生成、黄金回归比对、HTML/MD 错误报告、CI 门禁退出码 |

---

## 二、自动化九键测试与评估闭环设计

### 2.1 现有测试为何没能暴露当前输入问题（5 大盲区【已证实】）

1. **CI 流水线零测试门禁**：[.github/workflows/build-ipa.yml](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/.github/workflows/build-ipa.yml#L1-L138) 仅执行 `xcodebuild` 编译、瘦身、校验 IPA ≤ 90MB 并直接发 Release，**从未运行 `xcodebuild test`、`swift test` 或任何离线评测脚本**，破坏性改动可直接合入发包。
2. **Swift 单元测试脱离真实引擎与异步状态机**：[FullPinyinRankingTest.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Tests/HamsterKeyboardTests/RimeContext/FullPinyinRankingTest.swift#L25-L80)、`PartialWordCandidatesTest.swift`、`Phase1bIdleShadow281Test.swift` 均为手工构造 3–5 个带完美 `subtitle` 的 Mock 候选测单个纯函数，测不到真实引擎剪枝（`beam=7 / max_homophones=3`）、无注释候选、多波影子回填竞态、`replaceInputKeys` 清组字、以及跨线程数据竞争（`P0-4`）。
3. **Python 离线评测（[Tools/candidate-quality/README.md](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Tools/candidate-quality/README.md#L26-L32)）是“无引擎查表模拟”**：只查 `base/ext/8105` 同音词权重，不含 LM、不含整句解码、不含 `tencent` 98 万词；且数据集 `dataset.jsonl` 中大量用例是词库里权重最高的词，导致 exact Top-1 虚高至 `0.997`，完全掩盖真实口语长句崩溃。
4. **App 内真机评测（[CandidateQualityViewController.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsteriOS/Sources/UILayer/Keyboard/CandidateQualityViewController.swift#L480-L520)）是“一次性喂满数字的静态终帧快照”**：循环喂完全部数字后仅抓最终 1 帧并走专用 `displayOrderedCandidatesForEvaluation`，**完全绕过了真实键盘的逐键中间态、分段选词、退格撤销、锁段、异步影子跳变与 `phys_footprint` 监控**。
5. **打包与测试环境口径分裂**：单测与 Linux 仿真器读的是 32-bit `tier_c_hashes.txt`，而 iOS 正式包经 `slim_ipa_payload.py` 压成 28-bit `tier_c_hashes.rice`；同时测试不带 `QiziSeedMemory` 真实状态、且 `v0.5.4-octagram` 二进制落后于 `LibrimeKit` HEAD，导致测试绿灯、真机翻车。

---

### 2.2 真实九键逐键模拟自动化评估闭环

```mermaid
flowchart LR
    Corpus["1. 分层对话语料库<br/>(2,000+ 例，版本冻结)"] --> Annotate["2. 精准注音与转码<br/>多音字校对 -> T9数字串<br/>+ 可选邻键误触噪声"]
    Annotate --> Sim["3. 逐键交互仿真器 (qizi-eval)<br/>链接 C++ QiziT9Core<br/>(过渡期可并行跑 librime 基线)"]
    Sim --> Trace["4. 逐键轨迹采集<br/>每键候选Top20 / 命中名次<br/>分段选词 / 退格 / 耗时(us)"]
    Trace --> Metrics["5. 指标计算与失败归因<br/>10项核心指标 + BadCase 聚类<br/>(漏召回 / 排序倒挂 / 垃圾污染 / 近似刷屏)"]
    Metrics --> Gate{"6. 自动化回归门禁<br/>(PR CI 强制校验)"}
    Gate -->|"达标且 Broke <= 阈"| Pass["生成对比报告 & 准予合并"]
    Gate -->|"退化超标"| Fail["阻断 PR & 输出 Top-30 退化样例"]
```

#### 闭环各环节详细规范
1. **分层黄金数据集（`eval/corpus_v1.jsonl`，共 2,000 例，按类型冻结且独立于训练语料）**：
   - `A. 短码高频（200 例）`：1–2 键高歧义码（`96` 我/我们、`22` 吧/把/不错、`33` 的/得、`53` 了/可以 等）；
   - `B. 日常双字/三字词（500 例）`：覆盖口语、职场、生活、数码常用词（非单纯按词库权重采样，按真实对话语料分布采样）；
   - `C. 日常中短整句（600 例，4–8 字）`：真实聊天句（如“今天晚上吃什么”“帮我看看这个”“我先去忙了”“有点卡顿啊”）；
   - `D. 长对话整句（300 例，9–18 字）`：长句切分与首句命中核心战场（含历史真实回归锚点如“脑子里全是你”“我在挑外卖中”“分别什么时候”）；
   - `E. 容错与模糊音用例（200 例）`：按真实九键物理邻键矩阵注入 1 键误触、1 键漏打、1 键多打，以及平翘舌/前后鼻音模糊场景；
   - `F. 交互状态机脚本（200 例）`：专门测 **4 字选前 2/3 字 → 剩余段正确保留 → 退格撤销回拼音 → 左栏连续锁 2 段再退格 → 中英/数字混合前段选词 → 上屏后退格撤销学习**（直接锁定 Phase 1 全部 P0/P1 状态机场景！）。
2. **真实用户操作模拟器（`KeystrokeSimulator`）**：
   - 对每条目标句 $(T, D = d_1 d_2 \dots d_n)$，模拟人类真实逐键输入与选词策略：
     - **策略 1（整句直打评估）**：逐键输入 $d_1 \dots d_n$，每键记录候选列表与解码耗时；打完后记录目标句 $T$ 的最终排名、Top-1/3/5 命中、有效/无效/重复候选占比。
     - **策略 2（真实贪心分段选词评估——测“平均选词次数 / 翻页 / 修改次数”）**：每打完一个词边界或打完全句后，若目标在首屏（Top-5）直接点选（若在 #1 则空格，0 翻页）；若不在首屏则查前段最长前缀词是否在首屏（选前段继续打尾段，记 1 次分段选词）；若首屏均无，模拟翻页（每页 5 词，记翻页次数）或锁拼音/删重打（记修改次数），直至拼出目标句 $T$。
3. **自动错误归因报告（`eval/report_diff.md`）**：
   - 每次参数或代码改动自动与主干基线 `baseline.json` 对比，自动将失败用例归类为 5 类根因：
     1. `RECALL_MISS_DICT`（目标词不在 Core/Fallback 词库）；
     2. `RECALL_MISS_BEAM`（词在词库但被 Beam 剪掉）；
     3. `RANK_INVERSION_LM`（目标在候选池内但被低质量长句/异读压住）；
     4. `DUPLICATE_FLOOD`（前 5 被近似变体占满）；
     5. `STATE_MACHINE_BUG`（分段/退格/锁段后状态偏移不符预期）。
   - **真机一致性核对**：同一套 `QiziT9Core` 静态库编进 iOS 测试 Target，每发大版本在真机跑 200 例抽样校验（对比 iOS 与 Linux 输出 **100% 逐词一致**，并记录真机 `phys_footprint` 与 P95 延迟）。

---

### 2.3 核心评估指标定义与验收门禁

| 指标名称 | 精确定义与计算方式 | 目标门禁（Wave 2 验收线） |
|---|---|---|
| **Top-1 准确率** | 目标词/句最终排在第 1 位的用例占比 | 短词 ≥ 82% / 4–8 字整句 ≥ 72% / 长句 ≥ 62% |
| **Top-3 / Top-5 命中率** | 目标词/句落入主候选条首屏前 3 / 前 5 的占比 | Top-3 ≥ 90% / Top-5 ≥ 94% |
| **MRR（平均倒数排名）** | $\frac{1}{N}\sum_{i=1}^{N}\frac{1}{\text{rank}_i}$（未命中记 0） | 综合 ≥ 0.80 |
| **首选完整句命中率** | 对 ≥4 字目标句，打完完整九键串后第 1 位即为目标完整句（非短词抢位、非错句）的占比 | ≥ 68%（相比当前基线显著提升） |
| **候选覆盖率（Recall@20）** | 目标词/句出现在前 20 位候选中的比例（衡量解码器是否过剪枝） | ≥ 97% |
| **无效 / 重复候选比例（Junk+Dup@5）** | 首屏前 5 候选中：生僻/乱拼垃圾词 + 与前序候选共享 ≥60% 前缀且编辑距离 ≤1 的近似重复项所占槽位比 | ≤ 5%（垃圾率 ≤ 2%，近似重复 ≤ 3%） |
| **平均选词次数（Selections/Sentence）** | 仿真器完整打出一条目标句所需的平均点选/空格确认次数（理想整句直打 = `1.0`） | 4–8 字句 ≤ 1.35 / 长句 ≤ 1.85 |
| **平均翻页与修改次数** | 完整打出一条目标句所需的展开翻页次数 + 锁段/退格重选次数 | 翻页 ≤ 0.25 次/句；状态机脚本通过率 **100%** |
| **每键解码延迟（P50 / P95 / P99 / Max）** | 从 `pushDigit` 入口到 `SessionSnapshot` 产出的纯解码+排序耗时（真机 A15+ 实测） | P50 ≤ 3ms / P95 ≤ 10ms / P99 ≤ 15ms / Max ≤ 25ms |
| **扩展内存水位（`phys_footprint`）** | 真机 `HamsterKeyboard` 进程在启动后、连续打 3 句 18 码长句 + 展开面板后的峰值物理内存 | 峰值 ≤ 35 MiB（留足 ≥ 15 MiB Jetsam 安全余量） |
| **回归破坏红线（PR Gate）** | 对比基线 `baseline.json`，原先 Top-1 命中变为未进 Top-5 的严重退化例数 | 严重退化数 `SevereBroke == 0`，净 MRR ≥ 0 |

---

## 三、分优先级实施路线图（P0 → P3）

路线图按工程依赖与风险分为 **4 个波次（Wave 0 → Wave 3）**，同时明确标注每项对应的 **P0–P3 优先级** 与前两阶段缺陷编号：
- **Wave 0（第 1 周，第一批低风险止血 PR）**：合并第 1 阶段与第 2 阶段全部“纯止血项”，零大架构改动、可独立验证与回滚。
- **Wave 1（第 2–3 周，词库重构 + 自动化评估闭环）**：彻底替换词库 + 搭建 `qizi-eval` 逐键评估闭环与 CI 门禁（为 Wave 2 换芯铺设客观标尺）。
- **Wave 2（第 4–7 周，核心换芯）**：上线跨平台 C++ `QiziT9Core` + 量化 KenLM 3-gram + 单一动态分层排序器，整块下线旧影子重放与 5 遍重排。
- **Wave 3（第 8 周，清理收尾与长期维护性）**：统一双仓桥接代码、清理历史遗留目录与死配置。

---

### P0 级任务（致命：崩溃、状态破坏、Jetsam 强杀、严重常用词误杀）

#### P0-A（Wave 0 / PR-1）：iOS 扩展内存止血与崩溃修复（合入 Phase 1 `P0-3 / P0-4 / P0-5`）
- **修改模块**：
  - [LibrimeKit/librime.patch](file:///home/antigravity/yunhuanzz/LibrimeKit/librime.patch#L1760-L1764)（`kQueryStateCacheGenBytes` 从 `24 MiB` 降为 `3 MiB`，总上限 `6 MiB`，并暴露清理接口）
  - [KeyboardInputViewController.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/Controller/KeyboardInputViewController.swift#L217-L220)（取消注释 `didReceiveMemoryWarning`，清理 Swift 缓存与 C++ 缓存）、[L1680-L1683](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/Controller/KeyboardInputViewController.swift#L1680-L1683)（`setMarkedText` 的 `selectedRange` 改用 `.utf16.count`）
  - [RimeContext.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/RimeContext.swift#L8075-L8140)（`loadMoreCandidates` 改在主线程先拍 `let currentCount = suggestions.count` 值拷贝再进后台队列，消除跨线程读 `@MainActor` `Array` Data Race）
- **修改原因**：根治长句 48MB 脏堆内存触发 Jetsam 强杀（`P0-3`）、展开并发 `EXC_BAD_ACCESS` 崩溃（`P0-4`）、内嵌模式中文光标越界崩溃（`P0-5`）。
- **潜在影响范围**：长句 C++ 查询缓存命中率略有下降（缓存上限缩至 6 MiB），但换取极高的扩展存活率；内嵌模式与展开分页无功能回归。
- **验证方法**：
  - 自动化：Xcode 开启 Thread Sanitizer（TSan）跑 `HamsterKeyboardKitTests` + 内嵌中文 `utf16.count` 单测；
  - **真机必跑实验**：Instruments Allocations Attach 真机 `HamsterKeyboard`，连续打 3 句 18 码长句 + 展开面板，验证峰值 `phys_footprint` 下降且无 Jetsam；开启内嵌编码模式分段选中文验证光标位置正常不崩溃。
- **回滚方案**：3 处均为独立局部修改，直接 `git revert` 对应 PR（`LibrimeKit` 切回 `v0.5.4-octagram` tag）即可秒级回滚。

#### P0-B（Wave 0 / PR-2）：止血旧影子破坏已选前段 + 修复正式包 0.38% 常用词误杀 + 清除死代码与个人种子（合入 Phase 1 `P0-1` 止血 + Phase 2 全部止血项）
- **修改模块**：
  - [RimeContext.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/RimeContext.swift) / [PartialWordCandidates.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift)（**最小安全护栏**：检测到当前已有原生已选前段或锁段时，禁止后台 idle 影子/容错触发 `replaceInputKeys`——*不做旧影子重修，仅阻断破坏性覆盖*）
  - [RareCharFilter.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/RareCharFilter.swift#L362-L368)（调整 `DictTierIndex.tier(of:)` 查表序为 **`dHashes` → `aHashes` → `cHashes`**，彻底消除 `tier_c_hashes.rice` `shift=4` 对 Tier A 常用词的 0.38% 静默误杀）
  - [NineKeyTolerance.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/NineKeyTolerance.swift#L194-L245)（删除恒返回空的 `jianpinPhraseIndex` 与 `jianpinPhraseCandidates` 及无引用短语表解析）
  - [QiziSeedMemory.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/QiziSeedMemory.swift)、[LearnedWordJournal.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/LearnedWordJournal.swift#L298)、[UserDefaults+.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Extensions/UserDefaults+.swift#L1014)、[ContextFreqStore.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/ContextFreqStore.swift#L315-L330)（清除开发者个人硬编码种子、个人抑制词及开发语境硬编码词对）
- **修改原因**：止血分段选词后停手前段被后台抹掉（`P0-1`）、修补 iOS 正式包 ~1,200 个常用词静默降级、释放 6,091 条死索引内存、消除个人数据污染通用用户。
- **潜在影响范围**：① 分段选词后不再弹后台容错/影子补发（影响极小，反而消除跳动）；② 开发者本人若依赖 `QiziSeedMemory` 冷启动恢复“杏林北二路”等个人词，改用标准个人词库导入/备份功能替代。
- **验证方法**：
  - 自动化：新增 `tier_c_hashes.rice`（`shift=4`）回归单测，遍历全部 318k Tier A 词验证误判为 Tier C 的数量从 ~1,200 降至 `0`；验证分段选词后停手 500ms `committedPrefix` 不丢失；
  - **真机必跑实验**：打 4 字九键码选前 2 字后停手 1 秒再打第 3–4 字并按空格，确认前段不再丢失或被重算。
- **回滚方案**：单 PR 独立提交，任一子项异常均可逐文件 `git revert`。

#### P0-C（Wave 2 / PR-6）：上线 `QiziT9Core` 彻底根治双轨选词与破坏性重放（彻底解决 `P0-1 / P0-2 / P1-1 / P1-2 / P1-5 / P1-6 / P1-7 / P2-2 / P2-4 / P2-5`）
- **修改模块**：
  - 新增 `Packages/QiziT9Core/`（C++17 源码 + SPM C++ target，同时提供 CMakeLists 给 Linux `qizi-eval`）
  - 新增 `Packages/HamsterKeyboardKit/Sources/T9Core/T9EngineAdapter.swift`（薄 Swift 适配器，通过 Feature Flag `useQiziT9Core` 切换九键引擎）
  - 待稳定后删除 [PartialWordCandidates.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift) 九键影子重放与 5 遍重排代码。
- **修改原因**：从根源替换不适合九键的 `librime` 魔改与 Swift 影子补丁，统一单组字选词状态机、单次前向解码、结构化元数据与 4 MiB 增量缓存。
- **潜在影响范围**：九键全链路行为切换（26 键完全不受影响）。
- **验证方法**：
  - 自动化：`qizi-eval` 2,000 例逐键回归全指标过门禁（Top-1/Top-5/MRR/首选整句/状态机 200 例 100% 通过）；
  - **真机必跑实验**：真机 A/B 切换 Feature Flag 对比实测 3 天日常输入，采集 `TypingDiagnostics` P50/P95/P99 延迟与 `phys_footprint` 内存水位，确认零 `EXC_BAD_ACCESS` / 零 Jetsam / 分段选词+退格撤销+锁段行为 100% 符合目标 UX。
- **回滚方案**：**运行时 Feature Flag `useQiziT9Core`**（默认关闭 → 灰度开启 → 全量开启），发现任何真机异常可一键切回旧通道（在旧代码正式删除前保留 1 个完整发版周期的安全回退窗口）。

---

### P1 级任务（严重：生命周期丢学习、内存浪费、词库/LM/排序核心质量）

#### P1-A（Wave 0 / PR-3）：生命周期收尾与内存/锁止血（合入 Phase 1 `P1-2 / P1-3 / P1-4 / P1-8`）
- **修改模块**：
  - [KeyboardInputViewController.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/Controller/KeyboardInputViewController.swift#L126,L143-L160)（`viewWillDisappear` 立即调用 `flushUserDictionary()` 刷盘；移除 `viewWillAppear` 无条件触发语音控制器初始化）
  - [VoiceDictationController.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/Voice/VoiceDictationController.swift#L22,L43)（`WebAudioCapture` 改为 `lazy var`，仅在用户真实点击语音键时才初始化 `WKWebView`）
  - [EnginePipeline.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/EnginePipeline.swift#L1179-L1193)（修复 `P1-2`：全字母已锁态追加数字时 `coalescible = false`，不走 `replaceInput` 清锁）
  - [RareCharFilter.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/RareCharFilter.swift#L607-L659)（修复 `P1-8`：移除 `.userInteractive` 队列上的 `Thread.sleep(0.05)` 轮询，改为 `.userInitiated` 异步预加载 + 无锁完成即生效）
- **修改原因**：防止选词后 2 秒内收起键盘丢学习与挂起持锁 `0xdead10cc`（`P1-3`）、为所有非语音用户省去数 MiB `WKWebView` 常驻内存（`P1-4`）、修全锁追加数字掉锁（`P1-2`）、消除优先级反转卡顿（`P1-8`）。
- **潜在影响范围**：首次点击语音按钮时增加 ~150–300ms 一次性 `WKWebView` 冷启（非语音用户完全收益）；`viewWillDisappear` 增加 < 10ms 同步刷盘。
- **验证方法**：
  - 自动化：单测验证全字母态 `"an"` 追加 `"2"` 不清空 `locked_spans_`；验证非语音场景初始化键盘后无 `WKWebView` 实例；
  - **真机必跑实验**：打新词上屏后 1 秒内立即收起键盘并强杀宿主，重开键盘验证该词已学习；检查 iOS 分析日志无 `0xdead10cc` 记录；真机点语音键验证语音听写仍正常。
- **回滚方案**：各自为独立小改，直接 `git revert` 对应 commit。

#### P1-B（Wave 1 / PR-4）：搭建 `qizi-eval` 自动化逐键评估闭环与 CI 测试门禁
- **修改模块**：
  - 新增 `Tools/qizi-eval/`（2,000 例分层黄金语料 `corpus_v1.jsonl` + 逐键仿真器 + 指标归因报告生成器）
  - 修改 [.github/workflows/build-ipa.yml](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/.github/workflows/build-ipa.yml)（新增 `test` Job：PR 必跑 Swift 单元测试 + `qizi-eval` 离线回归门禁，不通过则阻断合并）
- **修改原因**：填补当前 CI 零测试盲区，为后续词库替换、KenLM 替换和 `QiziT9Core` 换芯建立客观量化的 A/B 基线，根治“盲调参数震荡”。
- **潜在影响范围**：仅影响开发/CI 流水线（增加约 1–2 分钟 CI 时长），零运行时影响。
- **验证方法**：在现有 `v0.5.4-octagram` 上跑通第一份基线报告 `baseline_v0.json`；故意制造一条人工排序退化提交，验证 CI 门禁能准确捕获并标红阻断。
- **回滚方案**：移除新增 CI Job 或调整门禁为非阻塞（`continue-on-error: true`）。

#### P1-C（Wave 1 / PR-5）：彻底替换词库体系（编译期 Core + Fallback 双库，清除模糊音 `derive` 污染）
- **修改模块**：
  - 新增 `Tools/dict-builder/build_qizi_dicts.py`（从 `8105` + 精校 `base` + 过滤注音 `ext` + 专业词白名单编译生成 `qizi_core.dict` 与 `qizi_fallback.dict`，彻底剥离 `tencent.dict.yaml` 垃圾碎片）
  - [FuzzyPinyin.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/FuzzyPinyin.swift#L75-L84)（将 16 条 `derive` 改为带惩罚的 `fuzz`）
  - [T9SyllableInitials.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/T9SyllableInitials.swift#L294-L321)（移除默认常开的 8 条硬编码模糊声母 `derive`）
  - 同步在 Wave 2 完成后下线 `Packages/HamsterKeyboardKit/Sources/Resources/tier_*.txt`（3.8MB）与 `DictTierStore`（~5.5MB RAM）
- **修改原因**：从源头清除 54.5% 词库垃圾，缩减词典体积 ~18MB+、释放 ~5.5MB Extension 堆内存，并让引擎原生区分精确匹配与模糊匹配。
- **潜在影响范围**：极少数仅存于 `tencent.dict.yaml` 的生僻网络热词/长尾地名首次输入需分段拼出（拼出一次后进入用户词库即记住）；模糊音默认关闭用户不再被 `hu->f / ni->l` 等隐式误伤。
- **验证方法**：
  - 自动化：在 `qizi-eval` 2,000 例语料上对比旧 187 万词库 vs 新 Core+Fallback 双库，验收 `Junk@5` 断崖下降且 `Top-1 / Recall@20` 无退化（专项抽查专业词与二级单字可达性）；
  - **真机必跑实验**：检查 IPA 体积净降幅与键盘启动内存降幅；实测模糊音关闭/开启两种模式下精确音节始终稳压模糊音节。
- **回滚方案**：保留旧 `PrebuiltUserData.zip` 构建脚本开关，一处配置即可切回原词库产物。

#### P1-D（Wave 2 / PR-7）：语言模型局部替换（10–15MB 量化 KenLM 3-gram）与学习存储收口（7 合 2）
- **修改模块**：
  - 新增 `Tools/lm-builder/`（用现有 `hamster-chat-zh-hans` 同源对话语料 + 通用语料训练 3-gram Modified Kneser-Ney 模型并编译 8-bit 量化 KenLM Trie `qizi_chat.klm`）
  - 在 `QiziT9Core` 中集成只读 mmap KenLM 查询 + 统一 `UserHistoryStore`（SQLite/WAL 持久层 + `SessionRecency` 会话层）
  - 切断 `LearnedWordJournal` 排序钩子（回归纯日志展示）、下线 `ContextFreqStore` 静态规则与多路重复记账。
- **修改原因**：消除 Octagram 21 nats 异常暴击、释放 ~20MB IPA 体积与 ~10MB+ mmap 活跃内存、根除 7 套学习系统相互打架。
- **潜在影响范围**：依赖原 `context-freq.json` 的旧上下文计数需提供一次性迁移导入脚本转入 `UserHistoryStore`（或按清零重学策略告知用户）。
- **验证方法**：
  - 自动化：`qizi-eval` 对比 Octagram vs 量化 KenLM 3-gram 的整句 Top-1 / MRR / 单键延迟 / 进程 RSS；专项复测历史顽固长句（`脑子里全是你`、`我在挑外卖中`、`都是湿的好不好`、`现在我试一下卡不卡`）；
  - **真机必跑实验**：真机观测加载 `qizi_chat.klm` 后连续长句 `phys_footprint` 峰值 ≤ 35 MiB，实测纠错选词 1–2 次后同桶排序提升且不跨层劫持全覆盖整句，实测上屏后立即退格原子撤销学习生效。
- **回滚方案**：`QiziT9Core` 内预留 `ILanguageModel` 抽象接口，且受 `useQiziT9Core` Feature Flag 总控；若 KenLM 在特定语境弱于预期，可在不回滚整个引擎的情况下调整语料配比/剪枝阈值重编 `.klm` 文件替换。

---

### P2 级任务（中等：容错体验、跨平台一致性、UI 健壮性）

#### P2-A（Wave 0 / PR-3 附带）：修复 UI 异步闭包悬垂崩溃与展开边栏高亮误判（合入 Phase 1 `P2-1 / P2-3 / P2-7`）
- **修改模块**：
  - [CandidateWordsCollectionView.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/View/Compoents/CandidateWords/CandidateWordsCollectionView.swift#L843,L870)、[ChineseNineGridKeyboard.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/View/StandarKeyboard/ChineseNineGridKeyboard.swift#L45-L188)（`[unowned self]` 全改 `[weak self]`，消除 `P2-7` 键盘快速收起重建时的 `SIGABRT`）
  - [CandidateBarView.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/View/KeyboardToolbar/CandidateBarView.swift#L706-L723)（按段序号而非 `Set<String>` 字面匹配锁定态，消除 `P2-3` 重复音节提前误亮）
  - [irime_api.m](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/RimeKit/Sources/ObjC/irime_api.m#L6,L328)（`notificationDelegate` 改为 `__weak`，并确保 VC 重建重置世代号，消除 `P2-1` 旧 `RimeContext` 泄漏）
- **修改原因**：消除已知偶发崩溃、内存泄漏与展开边栏视觉错误。
- **潜在影响范围**：极低，纯局部安全性与显示修复。
- **验证方法**：快速连续切换输入框/收起弹起键盘 50 次压测无崩溃；展开态输入 `74428744`（是不是）锁首段 `shi` 后推进到第 3 段，验证第 3 段 `shi` 不被误标锁定。
- **回滚方案**：单文件直接 `git revert`。

#### P2-B（Wave 2 / PR-8）：Lattice 原生 1-edit 触点容错 + 跨平台字节级一致性校验
- **修改模块**：
  - `QiziT9Core::T9LatticeDecoder`（按需注入基于触点偏移的 1-edit 邻键替换/删插边，替代 `NineKeyTolerance` 24 变体 Rime 重放）
  - `Tools/qizi-eval/` + `HamsterKeyboardKitTests`（新增跨平台一致性测试：固定 200 条用例在 Linux `qizi-eval` 导出的预期候选 JSON，由 iOS `xcodebuild test` 跑同一份 `QiziT9Core` 断言**逐条输出 100% 相同**）
- **修改原因**：把容错从异步二次跳变变成单次解码低延迟兜底，同时从工程机制上消灭 iOS 与 Linux 双端行为漂移。
- **潜在影响范围**：仅当精确路径缺失或置信度低于阈值时激活容错边，不干扰精确输入。
- **验证方法**：`qizi-eval` E 组（200 例错漏键容错）Top-3 命中率显著提升且不影响精确组 Top-1；iOS/Linux 200 例一致性断言 100% 通过。
- **回滚方案**：通过 `T9DecoderConfig.enableEdit1Tolerance = false` 开关关闭容错边即可即时回退，不影响主解码。

---

### P3 级任务（低优：代码维护性、遗留清理、安全细节）

#### P3-A（Wave 3 / PR-9）：收尾清理与维护性收敛（合入 Phase 1 `P3-2 / P3-4`）
- **修改模块**：
  - [Packages/RimeKit/Sources/ObjC/irime_api.m](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/RimeKit/Sources/ObjC/irime_api.m#L408,L672-L681)（修复 `select_labels` 空指针判空与 `processKey:` `char` 指针误写，并合并 `Packages/RimeKit` 与 `LibrimeKit/Sources/ObjC` 消除双份分叉）
  - 删除未编入 Target 的废弃 `SbxlmKeyboard/` 目录；在 `QiziT9Core` 全量稳定 1 个版本后，彻底删除旧九键影子重放代码（`PartialWordCandidates.swift` 绝大部分、`NineKeyTolerance.swift`、`DictTierStore`、`tier_*.txt`）与 `LibrimeKit` 中不再使用的九键专属补丁
  - 统一 `TypingDiagnostics` 埋点：补充采集 `extension_phys_footprint_mb`（`task_info(TASK_VM_INFO)`）、`queue_wait_ms`、`decode_ms`、`stale_drop_rate`、`jetsam_heartbeat`，持续监控真机体验。
- **修改原因**：大幅削减长期维护负债（预计净删代码 > 8,000 行 Swift + > 3,000 行 C++ patch），建立可持续演进的监控体系。
- **潜在影响范围**：需确认无外部脚本依赖 `SbxlmKeyboard/` 或旧 `tier_*.txt` 路径。
- **验证方法**：全量编译打包（IPA 体积目标压降至 **45–55 MB**，远低于 80MB 上限）+ 全套 CI 测试与真机冒烟。
- **回滚方案**：纯删除/清理类 PR 均可在 Git 历史中一键 `git revert` 恢复。

---

## 四、整体资源与体验预期收益总览（对比现状）

| 维度 | 现状（`build-282`） | Wave 0 止血后 | Wave 2 换芯完成后 |
|---|---|---|---|
| **IPA 体积** | ~75–85 MB（逼近 90MB 红线） | ~72–82 MB | **~45–55 MB**（释放 ~30MB） |
| **Extension 峰值脏内存** | 极高（48MB C++ 缓存 + 5.5MB 哈希表 + `WKWebView` + 24MB `.gram` 活跃页） | 显著回落（C++ 缓存 6MB + 懒加载 `WKWebView`） | **≤ 35 MiB**（4MB 增量缓存 + 0 哈希表 + ~10MB KenLM 活跃页） |
| **单键候选发布次数** | 1 主波 + 2–3 异步影子/容错波（多次跳变） | 同左（但分段选词后不再破坏前段） | **1 次确定性计算、1 次发布（零跳变）** |
| **选词与状态机** | 双轨撕裂（`-4` 提前上屏、退格无法撤销） | 阻断后台破坏已选前段 | **统一单组字态（100% 退格可撤、重输全清、整句学习）** |
| **排序与维护复杂度** | 6,870 行影子/5 遍重排 + 4,891 行 C++ patch + 7 路学习 | 清死代码/个人种子/修 0.38% 误杀 | **单一 C++ `UnifiedRanker` + 2 层学习，iOS/Linux 逐字节一致** |

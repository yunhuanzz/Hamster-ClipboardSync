# 全仓库深度审计（第 2 阶段）：九键解码、候选排序与引擎选型

- **审计对象**：`Hamster-ClipboardSync`（分支 `qizi-phase01`，HEAD `442455d`，`build-282`）与 `LibrimeKit`（分支 `main`，HEAD `41b6c2a`；当前主仓拉取的二进制为 `v0.5.4-octagram` / `c3ffd4c`）
- **前置基线**：第 1 阶段报告 [AUDIT_PHASE1_ARCH.md](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/AUDIT_PHASE1_ARCH.md)，以及已确认的两项运行事实：
  1. Linux 仿真器（`qizi-harness`）与 `v0.5.4-octagram` 一致：`script_translator.cc` 无 `deceptive_partial` 跳过逻辑，且仍硬编码 `kSentenceCandidates = 10`（`script_translator.cc:1539`），未读取 `translator/max_sentences`。
  2. 目标分段选词交互模型为统一单组字态（已选前缀留在 composition 内不提前提交、退格撤销回拼音、重置全清、整句一次上屏进 `userdb`）。
- **审计纪律**：全程只读未修改任何源代码；每条结论均附代码证据（文件路径、符号、行号）及状态标签 **【已证实】/【合理怀疑】/【需运行验证】**。

---

## 一、九键解码审计

### 1.1 数字到拼音映射的正确性与多组合处理

| 检查项 | 状态 | 代码证据与审计结论 |
|---|---|---|
| 九键编码表内部一致性 | **【已证实】** | [T9Constants.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/T9/T9Constants.swift#L1-L260) 中 `t9ToPinyinMapping`（227 个数字键）与 `pinyinToT9Mapping`（435 个音节）双向交叉核验**零冲突**。与词库 `8105.dict.yaml`、`base.dict.yaml` 交叉比对仅缺 4 个极罕见非标准音节：`biang`（3条）、`cei`（2条）、`rua`（1条）、`fiao`（1条），日常输入影响可忽略。 |
| 方案继承与拼写代数脆弱依赖 | **【已证实】** | `t9.schema.yaml` 共享 `rime_ice.table.bin`，独立编译 `t9.prism.bin`。[InputSchemaBuild.sh](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/InputSchemaBuild.sh#L144-L145) 为维持上游 20 行拼写代数计数、避免 `@before 12..87` 位移，将 `hou->ho`、`ong->on` 替换为无操作占位规则 `derive/^zzz$/zzz/`、`derive/^qqq$/qqq/`。这种依赖上游固定行号的补丁方式极易在上游更新时发生静默偏移。 |
| 多组合映射的根本架构失配 | **【已证实】** | librime 原生面向 26 键低歧义字母流，九键将其改造为在 `speller/algebra` 中将 26 字母折叠为 `2-9` 数字。单键 `2-9` 对应 3–4 个字母、一个 3–4 位数字串可对应 4–8 个合法音节（例如 `744 -> shi/qi/ri/pi/...`），使 `Syllabifier` 词图节点扇出比 26 键高出 1–2 个数量级。 |

### 1.2 组合爆炸与过度剪枝的双重夹击

本仓库的九键解码陷入了一个经典的**“上层放水引发组合爆炸 → 底层硬砍引发过度剪枝 → Swift 外挂影子补救”**死循环：

1. **组合爆炸源头：76 条声母 `derive` 强升 `kNormalSpelling`【已证实】**
   - [T9SyllableInitials.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/T9SyllableInitials.swift#L219-L322) 向 `t9.custom.yaml` 写入 **76 条 `derive` 规则**（1 条通用规则 `derive/^([a-z]).{2,}$/$1/` + 75 条定向规则），将几乎所有音节的单字母声母强制升级为 `kNormalSpelling`（正常拼写），目的是绕过 `Syllabifier` 对 `kAbbreviation` 的剪枝。
   - **直接后果**：每个 `2-9` 按键都会同时激活大量单字母缩写边，短码候选池急剧膨胀（[BuiltInCustomPhrases.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/BuiltInCustomPhrases.swift#L48-L61) 注释实测：`哭哭` 落到 `55 #2091`、`汪汪` `99 #2902`、`啦啦` `55 #1666`、`嗯嗯` `33 #974`、`都得` 从 `33 #29` 掉到 `#187`）。
   - **脆弱手工黑名单**：为了不让图爆炸直接击穿热门用例，代码只能靠手工逐条删规则止血——例如刻意省略 `fa->f` 以保护 `4263 好的` 不被 `方法` 抢位；刻意省略 `she->sh` 是因为加上它之后 `6269454782674464 脑子里全是你` 直接从 `#1` 掉成 `NOT FOUND`（[T9SyllableInitials.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/T9SyllableInitials.swift#L205-L208)、[L308-L312](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/T9SyllableInitials.swift#L308-L312)）。

2. **过度剪枝链条：5 道硬截断导致正确候选在到达排序层前就已死亡【已证实】**
   - **截断 ①：`max_homophones: 3` 与 `kScanLimit = 22 / kExactCap = 7`**
     - [LanguageModel.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/LanguageModel.swift#L75) 为压低九键延迟，将 `translator/max_homophones` 从 7 砍到 3。
     - [LibrimeKit/librime.patch](file:///home/antigravity/yunhuanzz/LibrimeKit/librime.patch#L3918-L3986)（`ScriptTranslation::EnrollEntries`）虽给词典精确读音留了 `kExactCap = 7`（扫描上限 `kScanLimit = 22`），但**用户词典条目（L3918）与缩略词条目仍严格受 `max_homophones = 3` 限制**；且在九键单跨度常有 4–6 个合法音节的情况下，超过 22 条扫描上限或 7 个同码音节后，合法高频字词直接被剪出词图（如 [PartialWordCandidates.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L1858-L1863) 记录的 `符号栏` 中 `lan` 被剪出词图）。
   - **截断 ②：`Poet::BeamSearch` 硬编码 `kMaxLineCandidates = 7` 且未开启头词多样性保护**
     - [LibrimeKit/librime.patch](file:///home/antigravity/yunhuanzz/LibrimeKit/librime.patch#L2348) 硬编码 `kMaxLineCandidates = 7`；[octagram-step3.patch](file:///home/antigravity/yunhuanzz/LibrimeKit/octagram-step3.patch#L29) 限制 `lines_per_last_word = 3`。
     - 虽然 [octagram-step4.patch](file:///home/antigravity/yunhuanzz/LibrimeKit/octagram-step4.patch#L30) 与 [LibrimeKit/librime.patch](file:///home/antigravity/yunhuanzz/LibrimeKit/librime.patch#L2359-L2454) 专门实现了 `diverse_head_slot`（防止同一个句首家族霸占全部 7 个 beam 槽位），但 [LanguageModel.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/LanguageModel.swift#L72-L111) **从未配置开启它**（默认 `false`）。
     - 仓库自身实测已证实多个正常长句在中间音节被 beam=7 提前淘汰：`分别什么时候` 在第 3 音节被剪（[T9SyllableInitials.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/T9SyllableInitials.swift#L88-L90)），`我在挑外卖中`、`都是湿的好不好`、`都是屁格调不高` 均未进入最终 beam（[Docs/r15-lm-fork-patch/README.md](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Docs/r15-lm-fork-patch/README.md#L115-L120)）。
   - **截断 ③：发射阶段 `prefix_cap = 3`、`head_cap = 5` 与 `suffix_states` 仅留 1 名替补**
     - [LibrimeKit/librime.patch](file:///home/antigravity/yunhuanzz/LibrimeKit/librime.patch#L2701-L2784)（`Poet::MakeSentencesWithStrategy`）在输出时对同前缀最多放 3 条、同字头最多放 5 条，后缀状态去重只保留 1 名 `first_code`/`first_end_pos` 相同的 runner-up。
   - **截断 ④：`kSentenceCandidates = 10` 硬编码，配置项成死代码**
     - [LanguageModel.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/LanguageModel.swift#L110) 配置了 `translator/max_sentences: 20`，但实测二进制（`v0.5.4-octagram` 及已确认的 `qizi-harness`）中 `script_translator.cc:1539`（对应 [LibrimeKit/librime.patch](file:///home/antigravity/yunhuanzz/LibrimeKit/librime.patch#L4159)）仍硬编码 `kSentenceCandidates = 10`，该配置完全无效。
   - **截断 ⑤：Swift 首波拉取上限与前排冻结**
     - 首波同步仅从引擎拉取 `32` 条（长句 `24` 条），叠加上面引擎层裁剪，大量合法候选在首波不可见；后续异步波次捞回后，又受 `freezeFrontFive`（[PartialWordCandidates.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L4931-L5020)）限制无法正常进入前排。

### 1.3 容错、模糊音与“精确 vs 模糊”区分能力审计

1. **模糊音完全无法区分“精确拼音匹配”与“模糊匹配”【已证实】**
   - [FuzzyPinyin.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/FuzzyPinyin.swift#L75-L84) 的全部 8 组（16 条）模糊音规则均使用 `derive/.../` 而非 `fuzz/.../`。在 librime 中，`derive` 生成的拼写类型为 `kNormalSpelling`（**零可信度惩罚**），而 `fuzz` 才生成带惩罚的 `kFuzzySpelling`。这导致引擎 `Syllabifier`、`ScriptTranslator` 与 `Poet` 从底层就无法分辨一条候选是“精确命中”还是“模糊音命中”。
   - **更隐蔽的默认污染**：即使在用户关闭模糊音开关时，[T9SyllableInitials.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/T9SyllableInitials.swift#L294-L296) 与 [L317-L321](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/T9SyllableInitials.swift#L317-L321) 仍向 `t9.custom.yaml` **永久硬编码常开 8 条模糊声母 `derive` 规则**（`hu->f`、`he->f`、`ni->l`、`lu->n`、`san/sun/sou/sui->sh`），同样以零惩罚 `kNormalSpelling` 生效。

2. **错字母/漏字母容错（`NineKeyTolerance`）合理性评估与死代码缺陷【已证实】**
   - **引擎层剥离正确**：[TypoCorrection.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/TypoCorrection.swift#L42-L50) 永久移除 librime 内置 `corrector`（因在九键下触发组合爆炸，实测均值 588ms / 峰值 16s），这一止损决策是正确的。
   - **Swift 侧一位编辑变体设计合理但代价高昂**：[NineKeyTolerance.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/NineKeyTolerance.swift#L117-L178) 枚举邻键替换、删除、插入 200–400 个 1-edit 变体，用 `SmartCorrectionData` 音节一元概率 DP + `TouchBiasStore` 触点偏移打分后取 Top 24 成对重放进全局 Rime 引擎。**缺陷在于**：
     1. 复用全局单实例 Rime 会话重放，必须在串行引擎队列上反复清空/重输/恢复状态，加剧主链路排队和延迟抖动；
     2. 仅覆盖 1-edit 且使用无上下文音节一元 DP，无法处理连续两键漏打或换位；
     3. 虽用 `index = -3` 区分容错来源，但在 [PartialWordCandidates.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L4970-L4974)（`freezeFrontFive`）中允许 ≥4 字的 `-3` 容错整句插入前 5，在 [L4127-L4129](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L4127-L4129)（`partitionRank`）中将前 4 条 `-3` 容错放进 `rank 1`（高于单字与部分覆盖），当精确整句因 beam=7 漏召回时，容错句会直接抢占前排。
   - **【已证实】100% 死代码 + Extension 内存浪费缺陷**：
     - [NineKeyTolerance.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/NineKeyTolerance.swift#L194-L229) 的 `jianpinPhraseIndex` 在首次 ≥3 键输入时懒解析 [SmartCorrectionData.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/SmartCorrectionData.swift) 中全部 **6,091 条** `syllables.count >= 3` 的短语并常驻内存；
     - 然而 [NineKeyTolerance.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/NineKeyTolerance.swift#L243-L244)（`jianpinPhraseCandidates`）却加上了 `.filter { $0.text.count < 3 }`。经脚本全量核查 `SmartCorrectionData.phraseTableText`：**6,091 条中 `syllables.count >= 3` 且 `text.count < 3` 的条目数为 0**！该表完整构建并常驻 Extension 内存，却在运行时**恒返回空数组**。

---

## 二、候选生成审计

### 2.1 事实澄清：不存在任何生成式 AI / LLM 候选链路【已证实】

经全仓代码检索（`openai|llm|qwen|gpt|claude|gemini|deepseek|coreml|MLModel|neural|onnx|llama`）：
- **候选生成链路中完全没有在线或端侧大语言模型 / 神经网络推理**（语音听写仅调用 `DoubaoASRClient` / Apple Speech）。
- 代码注释中偶见 `qwen14b-zh-hans`，仅指历史上曾用过的**离线蒸馏统计 `.gram` 文件**，现已替换为基于语料频次构建的离线 Octagram n-gram/搭配表 `hamster-chat-zh-hans.gram`（[LanguageModel.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/LanguageModel.swift#L68-L74)）。
- 用户体感到的“不自然的 AI 拼接句”和“AI 猜测”，真实来源是以下三者：
  1. **Octagram 短窗口束搜索拼接**（`Poet::BeamSearch` 仅回看前 2 词 / 3 字）；
  2. **Swift 规则式尾字拼接影子**（`captureFullParseShadow` / `captureLockedCompositionShadow` 机械拼接 `prefixText + tailChar.text`）；
  3. **Swift 一位编辑容错与静态上下文搭配表**（`NineKeyTolerance` + `ContextFreqStore.builtInCollocations`）。

### 2.2 全量候选与排序干预来源盘点

| # | 来源 | 运行层级 | 标记 / 机制 | 代码入口 | 已知风险与缺陷 |
|---|---|---|---|---|---|
| 1 | `rime_ice` 主词库 + Octagram 整句 | C++ librime | `index >= 0`；5 表合编 `1,873,842` 条（29.2MB `table.bin`）+ `36.7MB` `.gram` | `t9.schema.yaml`、[LanguageModel.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/LanguageModel.swift#L72-L111) | `tencent.dict.yaml` 98.2 万条无原生拼音靠自动注音，54.5% 全库为 C 级地板词，严重污染词图与整句生成。 |
| 2 | 补充词典 `hamster_supplemental` | C++ librime | `table_translator` 挂 `@before 0`，`initial_quality: 1.2` | [SupplementalDictionary.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/SupplementalDictionary.swift#L89-L96) | 为绕过 `MergedTranslation::Elect` 局部最大缺陷而硬置最前；规模小（目前主要用于 `QQ` 等补位），无系统性问题。 |
| 3 | 用户自定义短语 `custom_phrase_t9` | C++ librime | `initial_quality: 99`；表内权重列实际无效 | [BuiltInCustomPhrases.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/BuiltInCustomPhrases.swift#L27-L37) | 22 个内置种子已下线，但保留在用户侧一旦添加仍会以 `quality ≈ 99` 绝对压制词典与学习。 |
| 4 | librime `userdb`（LevelDB） | C++ librime | `t9.userdb`，影响 `UserBucketFirst` 与 `EnrollEntries` | [LibrimeKit/librime.patch](file:///home/antigravity/yunhuanzz/LibrimeKit/librime.patch#L3700-L3930) | 与 Swift 层 6 套个性化存储各自独立，同一上屏动作被多处重复记账与加权。 |
| 5 | 影子短词 / 整音节影子 | Swift 后台重放 | `index = -4`；前缀切码重放 + `prefixText + tailChar` 拼装 | [PartialWordCandidates.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L820-L863)、[L1495](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L1495)、[L5730](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L5730)、[L6576](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L6576) | 多次重放全局 Rime 引擎产生额外延迟；异步回填触发二次重排；机械尾字拼接会产出不自然组合。 |
| 6 | 一位编辑容错变体 | Swift 后台重放 | `index = -3`；Top 24 变体成对重放 | [NineKeyTolerance.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/NineKeyTolerance.swift#L117-L178) | 含 6,091 条死代码索引内存浪费；异步回填跳变；无 exact 时或被 `freezeFrontFive` 放进前 5。 |
| 7 | 常用语前缀补全 | Swift 同步 | `index = -1`；`CFStringTransform` 贪心转 T9 码（≥3 键触发） | [PhraseAutocomplete.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PhraseAutocomplete.swift#L94-L160) | 多音字只取系统默认读音；`keysCache` 满 512 整表清零。 |
| 8 | 零输入联想 | Swift 同步 | `ExternalSuggestionKind.association`（最多 3 条） | [AssociationStore.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/AssociationStore.swift#L44-L160) | 内置以古诗+少量日常句为主，历史实测 86 次展示仅 1 次命中（L48-L52）。 |
| 9 | Emoji 联想 | Swift 同步 | `index = -2`；47 条静态关键词映射，插在前 10 之后 | [EmojiAssociation.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/EmojiAssociation.swift#L15-L36)、[RimeContext.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/RimeContext.swift#L7533-L7555) | 仅看前 8 个汉字候选子串包含，无语境消歧。 |
| 10 | 7 套个性化/上下文重排系统 | Swift 同步/异步 | `LearnedWordJournal` + **`QiziSeedMemory`** + `ContextFreqStore` + `SessionRecency` + `PersonalDictionaryStore` overlays + `pinnedCandidates` + `suppressedCandidates` | [LearnedWordJournal.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/LearnedWordJournal.swift)、[QiziSeedMemory.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/QiziSeedMemory.swift)、[ContextFreqStore.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/ContextFreqStore.swift)、[SessionRecency.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/SessionRecency.swift)、[RimeContext.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/RimeContext.swift#L6759-L6870) | **多重事实源冲突 + 个人硬编码污染全量用户**（见下）。 |

### 2.3 来源冲突、垃圾词污染与去重误删缺陷

1. **【已证实】开发者个人数据被硬编码进发行包，污染所有用户排序与过滤**
   - [QiziSeedMemory.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/QiziSeedMemory.swift#L25-L1089)（1,090 行）将开发者本人的选词记录（如 `"候选词" x23`、`"杏林北二路" x4`、`"元交" x6`、`"购物啊" x6`、`"他妈的" x4`、`"剪贴板" x6`）与 160 条个人抑制项硬编码进代码，并在 [LearnedWordJournal.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/LearnedWordJournal.swift#L298) 和 [UserDefaults+.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Extensions/UserDefaults+.swift#L1014) 注入首次运行状态。
   - [ContextFreqStore.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/ContextFreqStore.swift#L314-L330) 的 `builtInCollocations` 同样硬编码了大量开发者调试输入法时的个人词对（`"优化": ["候选", "排序", ...]`, `"候选": ["排序", "词", ...]`, `"打字": ["速度", "体验", "手感", "延迟"]`）。
   - 这些硬编码条目享有 `exemptWords` 豁免权与 `learnedCount >= 2` 强提权，直接造成通用用户冷启动排序偏差。

2. **【已证实】文档声称与代码实现严重背离：7 套学习系统叠加导致双重加权**
   - [LearnedWordJournal.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/LearnedWordJournal.swift#L18) 注释明确写着：“*日志只是展示层镜像，不参与候选排序*”。
   - **事实恰恰相反**：[RimeContext.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/RimeContext.swift#L6759-L6870)（`applyLearnedSelectionBoost`）直接读取 `learnedJournalCache`，将同码或段词前缀 `count >= 2` 的词**无视引擎排序直接顶到 `#1`**！同时 `learnedExemptWords()` 让这些词豁免 `RareCharFilter`、`applyAdmissionGate` 和 `applyDictTierGate`。
   - 结果：一次上屏同时被 `userdb`、`LearnedWordJournal`、`ContextFreqStore`、`SessionRecency`、`AssociationStore` 五路记账，再叠加 `PersonalDictionaryStore` overlays 与 `pinnedCandidates`，形成不可控的反馈放大环。

3. **【已证实】词库垃圾在运行期靠 5 张哈希表硬堵，且 iOS 正式包存在 0.38% 静默误杀 Bug**
   - 仓库将 187 万词条（其中 54.5% / 101.9 万条为 C 级低质或地板权重词，仅 `tencent.dict.yaml` 就占 65.7 万条 C 级词，见 [dict-tier-report-20261224.md](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Tools/candidate-quality/dict-tier-report-20261224.md#L65-L75)）全量编译进 29.2MB `rime_ice.table.bin`，再在 Swift 运行期携带 3.8MB 磁盘 / ~5.5MB Extension 堆内存的 5 张哈希表（`tier_a / tier_c / tier_d / tier_high / tier_extreme_single`）做后置拦截。
   - **致命打包缺陷**：[Tools/slim_ipa_payload.py](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Tools/slim_ipa_payload.py#L338-L350) 在打包 iOS IPA 时将 `tier_c_hashes.txt` 压缩为 `shift = 4` 的 **28-bit 有损 Rice 哈希**（`tier_c_hashes.rice`），而 `tier_exceptions.txt`（247 条碰撞例外）是基于 **32-bit 无截断哈希**生成的（[dict-tier-report-20261224.md](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Tools/candidate-quality/dict-tier-report-20261224.md#L116)）。
   - 在 [RareCharFilter.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/RareCharFilter.swift#L362-L368) 中，`DictTierIndex.tier(of:)` **先查 `cHashes`（28-bit）再查 `aHashes`**！按 $1 - (1 - 2^{-28})^{1,019,094} \approx 0.379\%$ 计算，**约 1,200 个 Tier A 常用词在 iOS 正式包中会被静默误判为 Tier C 并遭降权**——且因为单元测试和 Linux 仿真器读的是未压缩 `.txt`（`shift = 0`），自动化测试完全抓不到此 Bug！
   - 此外，`DictTierStore` 后台懒加载完成前全表 fail-open（[RareCharFilter.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/RareCharFilter.swift#L586-L593)），导致键盘刚唤起后的前几次按键分级门与 `shortCodeMode` 静默失效。

4. **【已证实】去重与封顶机制误删高质量候选**
   - **`mergePartialWords` 用影子词替换引擎原词**：[PartialWordCandidates.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L832-L833) 按纯文本 `partialTexts` 从 `exact` 中剔除重名项，保留 `index = -4` 影子版本。当引擎中存在同名高置信项（带完整引擎下标与原注释）时会被替换，改变其后续高亮对齐与点击上屏路径。
   - **`weChatCandidateLayout` 激进截断第 4 句起的长句**：[PartialWordCandidates.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L5324-L5348)、[L5390-L5392](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L5390-L5392)、[L5461-L5469](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L5461-L5469) 将整句组硬封顶 3 条，其余 `text.count > 5` 的整句归入 `unverified` 后被 `.filter { $0.text.count <= 5 }` **永久丢弃**（即便在展开页也不可达）。若前 3 条中有 1–2 条是撞码假句，正确整句排第 4 即彻底消失。
   - **缺乏近似重复折叠**：Swift 侧仅使用 `Set<String>` 按字面完全相等去重（如 `seen.insert(candidate.text)`），引擎整句 + 词典长词 + 影子拼接 + 容错变体汇流后，仅尾字差一字或前段高度重合的近似候选成片刷屏。

---

## 三、候选排序与分层机制审查

### 3.1 六大典型排序失真症状的精确代码根因

| 表面症状 | 验证状态 | 底层代码根因（精确位置） |
|---|---|---|
| **1. 两字词抢占完整句第一位** | **【已证实】** | ① **底层整句缺席/沉底**：`max_homophones=3` + `Poet` `kMaxLineCandidates=7`（无 `diverse_head_slot`）直接剪死正确整句；② **短词混排强行打头**：[PartialWordCandidates.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L820-L862)（`mergePartialWords`）默认 `keepWholeFirst = false`，直接把前 3 个影子短词塞到整句之前；已分段且 `<=4` 段时 `enforceFullCoverageBeforePrefix`（[L3767-L3770](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L3767-L3770)）把 `index == -4` 短词直接塞进 `bucket 0`；③ **学习层无视整句**：[RimeContext.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/RimeContext.swift#L6847-L6863)（`applyLearnedSelectionBoost`）允许段词前缀匹配与 `count >= 2` 词直接领衔首位。 |
| **2. 低质量长句仅凭长度排前面** | **【已证实】** | ① **覆盖长度主导排序**：[PartialWordCandidates.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L2846-L2861)（`candidateCoverageLength`）在同类内按字数封顶段数降序，长句天然压短词；② **长句豁免分级门**：[PartialWordCandidates.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L3010)（`candidateClassBucket`）、[L3748](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L3748) 与 [RareCharFilter.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/RareCharFilter.swift#L884-L898)（`applyDictTierGate`）明确对 `>=4` / `>=5` 字整句不做常用度分级；③ **无注释长句直进 rank 0**：[PartialWordCandidates.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L4198-L4201)（`partitionRank`）将 `segments.count >= 5` 的无注释全长句直接划入 `rank 0`；④ `t9` 下 `word_penalty: 7`（比 26 键 10 低）配合未压缩的 Octagram 搭配正分，偏向输出低质量多段拼接长句。 |
| **3. 拼音不匹配排前面** | **【已证实】** | ① **模糊声母零惩罚常开**：[T9SyllableInitials.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/T9SyllableInitials.swift#L294-L296)、[L317-L321](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/T9SyllableInitials.swift#L317-L321) 8 条模糊 `derive` 永不扣分；开启 `FuzzyPinyin` 后全部 16 条也都是 `derive`；② **段表启发式反推漂移**：[PartialWordCandidates.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L242-L350)（`displaySegments`）根据前 10 个候选的注释反推“标准拼音切分”，一旦第 1 个高亮候选本身切分错误，整个后置分类基准随之漂移；③ **强上下文跨音节拉桶**：[RimeContext.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/RimeContext.swift#L7510-L7516)（`applyContextRerank`）在 `contextScore >= 1.1` 时把同码异读拉进 `bucket 0`。 |
| **4. 常用词排名过低** | **【已证实】** | ① **词图前剪枝**：`max_homophones=3` + `kScanLimit=22` 直接截断多音节数字码下的常用词；② **声母规则撑爆短码池**：76 条 `derive` 规则使 2–3 键码下合法候选从几十个暴涨到数千个，低-中频常用口语词（`哭哭/啦啦/嗯嗯/都得`）被挤到数百上千位；③ **iOS 正式包 `shift=4` 静默误杀**：[Tools/slim_ipa_payload.py](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Tools/slim_ipa_payload.py#L338-L350) + [RareCharFilter.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/RareCharFilter.swift#L363-L366) 让约 0.38% Tier A 常用词被误判为 Tier C 沉底；④ **前排冻结锁死错序**：首波未拉到的常用词即使被异步影子捞回，也常被 `freezeFrontFive` 挡在 5 名开外。 |
| **5. 大量近似重复候选** | **【已证实】** | C++ `Poet` 的 `prefix_cap=3 / head_cap=5`（[LibrimeKit/librime.patch](file:///home/antigravity/yunhuanzz/LibrimeKit/librime.patch#L2701-L2760)）只管束 `Poet` 产出的 10 条整句，不管词典多字词、影子短词、容错变体和续抓页；Swift 侧全链路只有 `Set<String>` 精确相等去重，无公共前缀/尾字单字替换/同构切分折叠机制。 |
| **6. 不自然的“AI”拼接句** | **【已证实】** | 并非 LLM 生成，而是：① Octagram `Line::context()` 仅看前 2 词/3 字，且单次搭配命中可获得高达 ~21 nats 正收益，淹没整句合理性——虽然 [octagram-output-compression.patch](file:///home/antigravity/yunhuanzz/LibrimeKit/octagram-output-compression.patch#L82-L104) 已实现输出压缩 `collocation_scale_cap`，但 [LanguageModel.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/LanguageModel.swift#L72-L111) **未启用该参数**；② Swift 影子机械拼接 `prefixText + tailChar.text` 产出不自然长串；③ `tencent.dict.yaml` 中大量网络口语残片和错误自动注音词参与 `Poet` 自由拼接。 |

### 3.2 客观评估：是否适合采用“分层排序架构”？（反迎合评审）

#### 核心判断：**大方向适合，但现状早已不是“缺分层”，而是“在错误位置堆了 5 套彼此冲突的补丁式分层”**

审视当前代码会发现一个极其关键的事实：仅 [PartialWordCandidates.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift) 就已膨胀到 **6,870 行**，主链路和异步波次上依次叠了 **5 道互相改写排序的独立管线**：
1. `applyContextRerank`（按 `candidateClassBucket` 分桶重排前 30）
2. `applySessionRecencyBoost` + `applyLearnedSelectionBoost`（按 `remainingSegments` 强提至 #1/#2）
3. `applyAdmissionGate`（按 GB2312 + `candidateClassBucket` 重排）
4. `applyDictTierGate`（按 `keep / lowExact / cExact / cTail / dTail / drop` 切块搬移）
5. `weChatCandidateLayout`（按整句/5/4/3/2/单字分桶）+ `enforceFullCoverageBeforePrefix`（内部又同时维护 `candidateClass`、`bucket()`、`isSoftJunk`、`applyExpandedFrontQualityGate`、`partitionRank()`、`partitionFinal()` **六套子规则**，且在 `mergePartialShadowIntoSuggestions` 和 `mergeFullParseShadow` 中每合并一次竟**连续调用两遍 `enforceFullCoverageBeforePrefix`**，见 [L5758-L5791](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L5758-L5791)、[L6611-L6630](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKeyboardKit/Sources/RimeContext/PartialWordCandidates.swift#L6611-L6630)！）

#### 对“固定 6 层模板（精确完整句 → 高置信近似完整句 → 上下文长句 → 三字词 → 常用双字词 → 单字兜底）”的客观批评

如果机械套用上述固定 6 层模板，在九键真实输入中会产生 **3 个新缺陷**：
1. **忽略输入阶段态差异**：
   - 在 **2 键短码**（如 `96` 我/我们、`22` 吧/把/不错）和 **2–3 音节短词** 场景下，用户意图就是单字/双字词；强行让“完整句/近似完整句”压在高频双字词/极常用单字前面会毁掉短码手感。
   - 在 **已选前缀态**（如 4 字已选前 2 字，剩 2 段）或 **长句分段选词态**（≥5 段），用户若看到首句不对，接下来要的是前 2–3 字的高频词组，若把低置信“近似完整句 + 上下文长句”填满首屏前 5 位，用户无法单手快速选短词纠偏。
2. **按字数硬分“三字词 > 双字词”违背中文词频分布**：
   - 中文高频词 70%+ 是双字词。九键 6–8 键输入下，把三字词硬排在全部双字词之前，会让低频 3 字撞码词压死高频 2 字前缀词。**前缀层应按“覆盖音节匹配度 × 词频/LM 分”混合排序，只对超长（≥4字）前缀设上限，而不是把 3 字硬压在 2 字头上**。
3. **“精确 vs 近似”不能继续靠 Swift 猜 `subtitle`**：
   - 只要底层解码器不输出结构化匹配类型，Swift 侧就不得不继续用 `displaySegments` 去猜拼音切分，任何分层架构都会反复被无注释候选、多音字和默认切分漂移击穿。

#### 推荐的目标架构：两阶段统一排序与动态分层（取代 5 遍重排）

```text
[阶段 A：解码召回层（C++ 核心）]
  单次前向解码产出结构化 CandidateRecord：
  { text, readingSyllables[], consumedDigits, matchKind (Exact|TailComplete|Prefix|Fuzzy|Edit1),
    lmLogProb, dictWeight, dictTier (CoreA|CoreB|ExtC), userCount, source }
         │
         ▼
[阶段 B：单一不可变合并排序器（Swift 仅执行一次，禁止多轮互踩）]
  1. 硬过滤门：剔除永久抑制、非汉字噪音（有汉字时）、低质垃圾碎片
  2. 语义/近似去重折叠：精确去重 + 同前缀/尾字单变体折叠（同干最多保留 2 个最优代表）
  3. 场景自适应分桶（仅 1 次分桶，4 种输入态明确分支）：
     - 态 1（单段 1-2 键短码）：L0 极常用精确单字/Pin → L1 高频2字补全/简拼(≤3) → L2 其余精确单字 → L3 异读/兜底
     - 态 2（2-4 段中短输入）：L0 精确全覆盖（整句/整词按统一分排）→ L1 尾段补全/高置信前缀词 → L2 容错/模糊兜底 → L3 单字
     - 态 3（≥5 段长句输入）：L0 精确整句(≤2-3) → L1 常用前缀词(2-4字混排，按覆盖×词频) → L2 近似/容错整句(≤2) → L3 单字兜底
     - 态 4（已锁前缀态）：    L0 剩余全覆盖精确词 → L1 剩余前缀词(2-3字) → L2 剩余单字
  4. 桶内统一可解释线性加权打分（唯一打分公式，无隐藏插队）
  5. 唯一一次高亮对齐（首位 === 空格目标，彻底消除“胶囊撒谎”）
```

### 3.3 四个关键设计问题的明确回答

1. **如何让精确匹配稳定优先于“AI/LM/容错/模糊”猜测？**
   - **硬分层隔离（Hard Tiering）而非软调权**：将 `matchKind` 作为分层主键：`ExactFullCoverage`（Layer 0）严格优先于 `TailCompletion / ExactPrefix`（Layer 1），严格优先于 `Fuzzy / Edit1Tolerance`（Layer 2）。
   - **修复模糊音底层标签**：将 [FuzzyPinyin.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/FuzzyPinyin.swift) 的 `derive` 全部改为带罚分的 `fuzz`（并清除 [T9SyllableInitials.swift](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Packages/HamsterKit/Sources/Rime/T9SyllableInitials.swift#L294-L321) 常开的 8 条硬编码模糊 `derive`），使引擎层天然识别 `kFuzzySpelling` 并附加明确扣分。
   - **仅在精确层“空或低质”时允许降级补位**：只有当 Layer 0 为空，或 Layer 0 最优候选的 `lmLogProb / syllableCount` 低于明确置信阈值（说明精确路径极可能是撞码废话）时，才允许 Layer 2 高置信 1-edit 容错句进入第 2 位（永不未经确认直接抢占第 1 位，除非 Layer 0 为空）。

2. **如何控制每层候选数量？**
   - **采用“弹性上限（Cap），绝不用保底配额（Quota）”**，并将**主候选栏首屏（Top 5–6）**与**展开面板**解耦：
     - 精确整句层（长句态）：主条最多 **2 条**（第 1 条精确首选 + 第 2 条不同句首/不同语义的高分备选），展开页最多 **4 条**；不足时不凑数。
     - 高置信近似/容错层：精确层有高分句时主条 **0 条**、展开页最多 **2 条**；精确层为空/低质时主条最多 **1 条**（排第 2 位）。
     - 前缀词组层（2–4 字）：长句态主条最多 **3 条**（紧跟前 2 条整句，保证首屏既见整句又可秒选短词），展开页 2–3 字不硬截死、4–5 字封顶 **4 条**。
     - 近似重复折叠上限：共享超过 60% 前缀且仅尾字不同的长句家族，全表最多保留 **2 条**。
     - 单字兜底：主条在多段输入下最多占尾部 **1–2 槽**（当好词不足时自动补位），展开页按常用字（GB2312 一级）→ 二级 → 集外懒加载分页，不把生僻字推入前两屏。

3. **用户选择历史应如何参与排序？**
   - **合并 7 套存储为 2 层单一事实源**：
     - **持久层**：仅保留 1 份统一的用户词频/共现库（删除 `QiziSeedMemory` 个人硬编码；`LearnedWordJournal` 回归纯展示/审计日志，彻底切断其对排序的干预；清理 `ContextFreqStore` 开发者硬编码表）。
     - **会话层**：保留轻量内存级 `SessionRecency`（仅近 20 次提交、10 分钟内有效）。
   - **有界对数加分 + 严守桶边界**：
     - 历史加分公式必须有上界且随时间衰减：
       $$\Delta S_{\text{user}}(w \mid c) = \min\!\Big(B_{\max},\; \alpha \cdot \ln(1 + \text{eff\_count}(w, c))\Big)$$
       其中 $\text{eff\_count}$ 按 30 天半衰期衰减，且**仅在纠错选词（`rank > 1`）时记全权 `1.0`，首选上屏记低权 `0.2–0.3` 防止“误选自我强化”**；退格撤销立即原子回滚。
     - **绝不跨匹配层越权**：用户历史只能在**同一匹配层内部**参与竞争（例如在 `ExactFullCoverage` 内把用户常打的 `候选词` 顶过 `后选词`），**禁止非全覆盖的历史短词抢占全覆盖精确整句的第 1 位**；只有用户显式“置顶（Pin）”才允许跨层。

4. **如何避免频繁调权导致排序不稳定？**
   - **根因诊断**：本仓库过去“修一个 Bad Case 坏三个旧 Case”的震荡根因不是参数不好调，而是**“多套独立重排相互覆盖 + 局部 if-else 打补丁 + 离线仿真与 iOS 真机口径不一致（`shift=4` 哈希差异、`max_sentences` 死配置、无同步引擎行为一致校验）”**。
   - **四条工程铁律**：
     1. **唯一打分函数 + 集中配置**：全链路只允许一处线性/分级打分器，所有超参收敛到一个版本化结构体中，禁止在 `PartialWordCandidates`、`RareCharFilter`、`RimeContext` 里分散写特例 `if`；
     2. **删除“单条投诉写一条硬规则”的工作流**：任何排序调整只能通过改特征权重、改词库分层或修解码召回实现，禁止在代码中硬编码特定词面/特定拼音的特例分支；
     3. **建立端到端黄金评测门禁（与真机同二进制/同资源）**：固定 1,000–2,000 条覆盖短码/短词/中长句/专业词/容错/分段选词的真实九键评测集，每次调参必须同时输出 `Top1 / Top3 / Top5 / MRR / Junk@5 / 回归破坏数（Broke）`，设红线 `Broke == 0` 或净收益严格过门才准合入；
     4. **禁止无界动态权重和跨波次翻盘**：同一输入串只做一次确定性计算并发布（取消当前 3–4 波异步影子回填与 `freezeFrontFive` 事后拉扯）。

---

## 四、专项决策：输入引擎、语言模型与词库是否应该替换？

以下结论严格立足于本仓库实测约束：
- **iOS IPA 硬上限**：80–90MB（[.github/workflows/build-ipa.yml](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/.github/workflows/build-ipa.yml#L118-L121)）；
- **iOS Keyboard Extension Jetsam 内存硬红线**：~48–70MB（[Docs/r15-lm-fork-patch/README.md](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Docs/r15-lm-fork-patch/README.md#L95-L113) 实测加载 39MB `.gram` 后长句九键多触碰 ~24MB mmap 常驻页，再加上 Swift 5 张哈希表 ~5.5MB 堆内存与 6,091 条死索引，已逼近警戒线）；
- **跨平台一致性要求**：iOS 真机与 Linux `qizi-harness` 必须运行同一套解码与排序逻辑；
- **维护负债**：`LibrimeKit` 已背负 **6,004 行定制补丁**（含 4,891 行 `librime.patch`）且主仓仍滞后于 `LibrimeKit` HEAD，Swift 侧又外挂了 **6,870 行** `PartialWordCandidates.swift` + **10,147 行** `RimeContext.swift`。

### 决策总览表（明确抉择，不折中）

| 模块 | 明确结论 | 一句话核心理由 |
|---|---|---|
| **1. 输入引擎** | **局部替换** | 保留 librime 作为 26 键/配置/简繁/部署底盘，**替换九键解码与整句搜索核心层**：用专为 T9 设计的原生 C++ Lattice/Beam 解码器（一次前向解码同步产出整句+前缀词+结构化匹配元数据）取代 `ScriptTranslator+Poet(beam=7)` 九键魔改及 6,870 行 Swift 影子重放。 |
| **2. 语言模型** | **局部替换** | 放弃 36.7MB 启发式固定罚分 Octagram `.gram` 与碎片化 Swift `ContextFreqStore` 静态规则；**替换为紧凑量化 Kneser-Ney 3-gram（KenLM 二进制 Trie，10–15MB mmap）**，中期可叠加超轻量 2–4MB INT8 端侧神经 Reranker 仅做 Top-K 整句重排（绝不上端侧 LLM 或逐键云端）。 |
| **3. 词库** | **彻底替换** | 彻底废除“187 万未清洗词条（54.5% 垃圾）合编进 29.2MB `table.bin` + 运行期 5 张哈希表事后拦截（含 `shift=4` 0.38% 误杀 Bug）+ 硬编码个人种子 `QiziSeedMemory`”的畸形体系；**重建为编译期分层清洗的精简核心词库（15–25 万精校词，~5–8MB）+ 独立低优先级生僻/长尾兜底库**。 |

---

### 4.1 输入引擎：为什么是【局部替换】？

- **为什么不能“继续优化”？【已证实】**
  - librime 1.8.5 的核心数据结构与剪枝假设天生面向 26 键确定性字母输入：`Syllabifier` 剪枝、`MergedTranslation::Elect` 局部最大选词、`Poet` 硬编码 `kMaxLineCandidates = 7`、`script_translator.cc` 硬编码 `kSentenceCandidates = 10`、不原生发射前缀词列表、以及全局单会话不可并发重入。
  - 为强行适配九键，团队已经写了 **4,891 行 `librime.patch`** + **76 条 `derive` 魔改** + **6,870 行 Swift 影子重放与 5 遍后处理**，依然无法根治 beam=7 提前剪死正确句、前缀词必须反复清空/重放引擎、主链路与后台队列抢锁卡顿等结构性顽疾。继续在旧框架上打补丁，投入产出比已经转负。
- **为什么不是“彻底替换”？【已证实】**
  - 仓库已围绕 librime 深度集成了 26 键雾凇拼音、`OpenCC` 简繁转换、`userdb` 同步/导出、方案部署、符号/部首反查、`LibrimeKit` 静态 XCFramework 构建流水线。若彻底推倒重写全套输入法引擎（涵盖 26 键、方案系统、所有滤镜与部署器），开发周期长（3–6 个月）、稳定性风险高，且对 26 键无必要。
- **局部替换的落地形态与风险**：
  - **形态**：实现一个独立、无全局锁、可重入的 **C++ T9 核心解码模块（`QiziT9Core`）**，供 iOS（静态库直连 Swift）与 Linux `qizi-harness` 共享，负责九键专属的数字串 → 音节 Lattice 构建（原生区分 `Exact / Fuzzy / Edit1Tolerance` 边权重）→ 可配宽束搜索（Beam 16–32 + 头词多样性）→ **单次调用同时返回 Top-K 整句 + Top-M 前缀词 + 单字 + 结构化元数据**。26 键与周边仍走原生 librime（剥离九键专属的 C++ 补丁负担）。
  - **风险与对策**：需重新对接 `userdb` 读写（可将用户学习统一到单一 SQLite/LevelDB 表，26 键与 9 键共享读音键），初期需约 3–5 周工程投入，但完成后可直接删掉 >6,000 行 Swift 影子重放代码与大部分 `librime.patch`，彻底解决状态撕裂、多波跳动和跨平台漂移。

### 4.2 语言模型：为什么是【局部替换】？

- **为什么不能“继续优化”现有 Octagram？【已证实】**
  - **数学模型天花板**：Octagram 并非严格概率归一化的统计语言模型，而是“命中 collocation 给伪计数、未命中扣固定罚分 `-12/-24`”的启发式查表器。仓库自身的 [octagram-output-compression.patch](file:///home/antigravity/yunhuanzz/LibrimeKit/octagram-output-compression.patch#L82-L85) 已实测证实：**单次搭配命中可比未命中多出 20.83 nats，导致单个口语搭配缺失就瞬间击沉整句**；同时 `Line::context()` 仅看前 2 词/3 字。
  - **体积与内存性价比极差**：`hamster-chat-zh-hans.gram` 占 **36.7MB 磁盘（压缩 32MB）**，吃掉接近 40% 的 IPA 预算，并在长句解码时拉起 ~24MB mmap 活跃页，挤压 Extension 内存安全余量。
- **为什么不是“彻底替换”为端侧 LLM 或云端模型？【已证实】**
  - **端侧 LLM 不可行**：iOS Keyboard Extension 48–70MB Jetsam 上限下，即便是极小量化的端侧生成模型（30–100MB+ KV cache）也会导致高频 OOM 闪退，且单次推理耗时远超输入法 <15ms/键的交互预算。
  - **云端重排不可行**：[Docs/language-model-proposal.md](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Docs/language-model-proposal.md#L120-L128) 已实测福建 → 洛杉矶 RTT 153–158ms，逐键联网不可用，且面临输入隐私出境的红线。
- **局部替换的落地形态与风险**：
  - **短期（立即可做，零换模成本）**：先在现有配置中评估开启已实现但未启用的 `collocation_scale_cap` 与 `diverse_head_slot`，量化验证收益。
  - **中期（核心替换）**：配合 `QiziT9Core` 将 Octagram 替换为 **KenLM 量化剪枝 3-gram Trie（如 8-bit 量化 + 概率剪枝，二进制 mmap 仅 10–15MB）**——具备严格 Modified Kneser-Ney 平滑概率、无暴涨 21 nats 异常分差、查询 O(1) 微秒级、体积砍半以上，直接释放 ~20MB IPA 空间和 ~10MB+ 活跃页内存；同时清理 `ContextFreqStore` 开发者硬编码，保留轻量动态上下文统计。
  - **远期可选增益**：在 KenLM 省出的包体与内存预算内，仅对最终候选 Top-8 整句（长句 ≥4 字）异步或按需运行 **2–4MB INT8 端侧极小神经重排模型**（如 Char/Subword TinyGRU/Distilled-BERT 极简版，CoreML/ANE 推理 <5ms），作为二阶段重排而非首阶段解码器。
  - **风险与对策**：KenLM 需准备干净的现代汉语口语+通用对话语料重训（可复用当前 `hamster-chat-zh-hans` 同源语料，消除 LGPL/版权风险并同步产出词表词频）。

### 4.3 词库：为什么是【彻底替换】？

- **为什么必须“彻底替换”现有词库体系？【已证实】**
  1. **源头毒性过重**：现有 187 万词条中 `tencent.dict.yaml` 占 98.2 万条（52.4%），无原生拼音且靠多音字 5:100 规则自动注音，错音、口语碎片（`购物啊`、`换个显卡吧`）和地板权重词泛滥，仓库自身审计已判 **54.5%（101.9 万词）为 C 级**（[dict-tier-report-20261224.md](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Tools/candidate-quality/dict-tier-report-20261224.md#L65-L75)）。
  2. **“先注毒再过滤”的资源灾难**：为了把这 100 万垃圾词留在 `rime_ice.table.bin`（29.2MB）里，又不得不在 Swift 侧外挂 3.8MB 磁盘 / ~5.5MB 堆内存的 5 张哈希表（`tier_a/c/d/high/extreme`），还因为瘦身压缩 `shift=4` 引发 **0.38% Tier A 常用词静默误杀 Bug**。
  3. **词频地板分扭曲与个人污染**：`8105` 生僻单字重校准地板分过高导致 `湸` 压常用词（[Docs/qizi-dict-audit-20261224.md](file:///home/antigravity/yunhuanzz/Hamster-ClipboardSync/Docs/qizi-dict-audit-20261224.md#L24-L29)）；`QiziSeedMemory` 1,090 行把作者个人词与抑制硬编码给所有用户。
- **彻底替换的落地形态与风险**：
  - **两级编译期分库（替代运行期 5 张哈希表）**：
    1. **主核心词库（Core Dict，约 15–25 万词，~5–8MB）**：仅收录 `8105` 一级常用字（3,500 字）+ 经过人工/语料双校准的 `base` 核心词 + 高置信正确注音的常用 3–4 字词与专业词白名单。每个词条在编译期即携带真实语料对数频率与分级标签，彻底移除 `tencent` 地板碎片和错音词。
    2. **兜底扩展词库（Fallback Dict，独立表，~2–3MB）**：收录二级/集外生僻单字（`8105` 其余字）和低频专名/长词，**严禁参与多段自由组句图构建**，仅在精确单音节查找或精确全拼且主库无高置信词时触发，按需分页加载。
  - **直接收益**：
    - 彻底删除 3.8MB `tier_*` 资源文件与 ~5.5MB Extension 堆内存占用，一举消除 `shift=4` 误杀 Bug 和冷启动懒加载窗口期失效；
    - 词典二进制从 ~29.2MB 压至 ~8–11MB，为 IPA 留出 ~18MB+ 充裕空间；
    - 九键单跨度同码竞争条目大幅收缩，直接从根源缓解 `max_homophones` 与 Beam 拥挤。
  - **风险与对策**：精简主词库可能使极少数长尾专名（地名、人名、生僻行业词）首打需分段拼出，但只要兜底扩展库支持单字精确可达 + 统一用户词库一次学会后即长期记住，综合体验远优于让 100 万垃圾词持续污染 99% 的日常输入。

---

## 五、优先级落地路线图（建议执行顺序）

| 阶段 | 行动项 | 解决的根因 | 预期效果 |
|---|---|---|---|
| **止血期（1周内，不动大架构）** | ① 删除 `QiziSeedMemory` 个人硬编码与 `ContextFreqStore` 开发者词对；② 移除 `NineKeyTolerance.jianpinPhraseIndex` 6,091 条死代码索引；③ 修复 `RareCharFilter.swift:363` `tier_c_hashes.rice` `shift=4` 误杀（改先查 `aHashes` 或恢复 32-bit / 删 `tier_c`）；④ 修正 `kSentenceCandidates = 10` 死配置，评测开启 `diverse_head_slot` 与 `collocation_scale_cap`。 | 个人数据污染、内存浪费、iOS 正式包常用词静默误杀、长句 beam/上限死锁。 | 立即消除明显 Bug 与无效内存占用，无架构破坏风险。 |
| **减负重构期（2–3周）** | ① **彻底替换词库**：编译期切分 Core（15–25万）+ Fallback 库，下线 5 张运行期哈希表；② 清理 8 条硬编码模糊 `derive` 并将 `FuzzyPinyin` 改为 `fuzz`；③ 收口 7 套学习存储为 2 层单一事实源，冻结 1,500 例真实九键回归集。 | 源头 54.5% 垃圾词污染、精确/模糊不可分、7 路学习互相打架、调权震荡。 | 包体直降 ~20MB、Extension 堆内存降 ~6MB+、垃圾候选率断崖下降。 |
| **内核升级期（4–6周）** | ① **局部替换九键解码核心**（独立 C++ `QiziT9Core` 供 iOS & Linux 共享，单次解码输出结构化元数据+前缀词，下线 6,870 行 Swift 影子重放与 5 遍重排）；② **局部替换语言模型**（10–15MB 量化 KenLM 3-gram 替代 36.7MB Octagram）；③ 落地两阶段统一动态分层排序器。 | 九键图爆炸/过剪枝矛盾、多波异步跳变、队列阻塞、Octagram 21 nats 失真、iOS/Linux 双端口径漂移。 | 彻底根治“不跟手+排序飘+选词乱”，形成可持续迭代的清晰架构。 |

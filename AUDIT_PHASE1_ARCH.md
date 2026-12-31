# 栖字（Qizi / Hamster-ClipboardSync）全仓库深度审计报告（第 1 阶段：架构摸底与底层缺陷定位）

- **审计基准时间**：2026-12-30
- **审计范围**：
  - 主仓库 `Hamster-ClipboardSync`（分支 `qizi-phase01`，HEAD `442455d`，`build-282`）
  - 引擎仓库 `LibrimeKit`（分支 `main`，HEAD `41b6c2a`；主仓库当前拉取二进制 Release 标签为 `v0.5.4-octagram` / `c3ffd4c`）
- **审计准则**：仅做只读事实摸底、调用链还原与根因定位，未修改任何源代码；所有结论均绑定代码路径、符号名与精确行号，并严格区分 **【已证实】/【合理怀疑】/【需运行验证】**。

---

## 目录

1. [完整项目结构与跨平台差异梳理](#1-完整项目结构与跨平台差异梳理)
2. [按键到候选栏完整调用链还原](#2-按键到候选栏完整调用链还原)
3. [状态管理与部分选词链路深度审计](#3-状态管理与部分选词链路深度审计)
4. [性能、并发异步任务与 iOS 扩展生命周期审计](#4-性能并发异步任务与-ios-扩展生命周期审计)
5. [P0–P3 问题清单（含共同根因归并）](#5-p0p3-问题清单含共同根因归并)

---

## 1. 完整项目结构与跨平台差异梳理

### 1.1 顶层工程与模块拓扑图

```mermaid
flowchart TD
  subgraph XcodeProject["Hamster.xcodeproj (iOS 15+)"]
    App["Hamster (主 App Target)\nHamster/AppDelegete.swift\nHamster/SceneDelegate.swift\nShortcuts/RimeDeploy*Intent"]
    KbdExt["HamsterKeyboard (键盘扩展 Target)\nHamsterKeyboardInputViewController.swift"]
    Sbxlm["SbxlmKeyboard (遗留扩展源码目录)\nSbxlmKeyboard/KeyboardViewController.swift"]
  end

  subgraph SPMPackages["本地 Swift Packages (Packages/*)"]
    HiOS["HamsteriOS\n设置/词库管理/输入统计/候选质量评测/备份/iCloud"]
    HFS["HamsterFileServer\n内置 WebDAV/HTTP Wi-Fi 词库文件服务 (Vue 前端)"]
    HKK["HamsterKeyboardKit\n核心键盘控制器、九宫格/26键视图、RimeContext(10147行)、\nPartialWordCandidates(6870行)、EnginePipeline(1236行)、\nNineKeyTolerance(932行)、RareCharFilter(1066行)、语音听写"]
    HUI["HamsterUIKit\nNibLess 基础视图组件"]
    HK["HamsterKit\nAppGroup 文件与配置、个人词库/记忆词日志、输入统计、\n打字诊断、T9 常量与首字母补丁、语言模型补丁、剪贴板同步"]
    RK["RimeKit\nSwift Rime 单例 + ObjC IRimeAPI(950行) + C rime_api.h"]
  end

  subgraph EngineFork["独立引擎仓库 LibrimeKit + 打包资源"]
    XC["Frameworks/*.xcframework\n(librimeFramework.sh 拉取 v0.5.4-octagram)\nlibrime + boost + glog + leveldb + marisa + opencc + yaml-cpp"]
    Res["Resources/SharedSupport + Tools/slim_ipa_payload.py\nPrebuiltUserData.zip (rime_ice.table.bin 29.2MB + t9.prism.bin)\nhamster-chat-zh-hans.gram (36.7MB Octagram)\ntier_a/c/d/high/extreme_single 分级哈希表"]
  end

  App --> HiOS
  App --> HKK
  App --> HK
  KbdExt --> HKK
  HiOS --> HKK
  HiOS --> HFS
  HiOS --> HUI
  HiOS --> HK
  HKK --> HUI
  HKK --> HK
  HKK --> RK
  RK --> HK
  RK --> XC
  App -. "App Group 共享容器\n(group.* UserDefaults + Rime 目录 + JSON 日志)" .- KbdExt
  Res -. "首次启动解压 / 部署同步" .- App
```

### 1.2 核心子系统职责与规模盘点

| 子系统 | 核心文件（含行数） | 架构实现方式 |
|---|---|---|
| **iOS 主 App** | `Hamster/AppDelegete.swift`, `SceneDelegate.swift`, `Packages/HamsteriOS/Sources/**`（含 `CandidateQualityViewController.swift`, `InputStatisticsViewController.swift`, `PersonalDictionaryViewController.swift`, `RimeViewModel.swift`） | 负责首次启动解压 `PrebuiltUserData.zip`、RIME 重新部署（`RimeContext.deployment`）、个人词库/常用语编辑、剪贴板同步配置、真机候选质量回归评测、输入统计与 `qizi-consistency` 一致性录制导出。 |
| **键盘 Extension** | `HamsterKeyboard/HamsterKeyboardInputViewController.swift` (12行，空子类继承 `KeyboardInputViewController` 2016行)；另存 `SbxlmKeyboard/KeyboardViewController.swift`（未进入当前 `PBXNativeTarget` 主构建列表，`project.pbxproj:375-402` 仅 `Hamster` 与 `HamsterKeyboard` 两个 NativeTarget） | 承载全部实时输入交互；`KeyboardInputViewController` 持有实例级 `RimeContext`、`KeyboardContext`、`StandardKeyboardActionHandler`，但底层共享进程级单例 `Rime.shared`、`EnginePipelineState.shared`、`DictTierStore.shared`、`ContextFreqStore.shared`、`VoiceDictationController.shared`。 |
| **librime 集成方式** | `librimeFramework.sh:16-22`, `Packages/RimeKit/Package.swift:18-73`, `Packages/RimeKit/Sources/ObjC/irime_api.m` (950行), `Packages/RimeKit/Sources/Swift/Rime.swift` (344行), `LibrimeKit/librimeBuild.sh:18-260`, `LibrimeKit/librime.patch` (4892行) | 因 iOS 静态库链接会裁剪未引用模块初始化器，`librimeBuild.sh:22-106` 将 `librime-lua`（含 Lua 5.4）和 `librime-octagram` 源码直接拷入 `librime/src/rime/`，重写 `core_module.cc` 静态注册 `grammar` 与 `lua` 组件，编译成 `librime.xcframework`。Fork 扩展了 3 个 C 接口：`RimeReplaceInput`、`RimeReplaceInputSpan`、`RimeLockInputSpan`（`LibrimeKit/librime.patch:4362-4426`）。 |
| **九键编解码** | `InputSchemaBuild.sh:108-152, 279-320`, `Packages/HamsterKit/Sources/Rime/T9SyllableInitials.swift` (452行), `T9DeriveRulesCleanup.swift`, `T9Constants.swift`, `RimeContext.swift:148-289, 4656-4890` | **双层编解码**：① 引擎层：`t9.schema.yaml` 继承 `rime_ice`，复用同一份 `rime_ice.table.bin`，仅单独编译 `t9.prism.bin`（`InputSchemaBuild.sh:368-373`）；通过 `t9.custom.yaml` 在 `speller/algebra/@before 12..87` 注入 76 条音节首字母规则，并将 `hou->ho`、`ong->on` 两条缩写 derive 替换为占位规则 `derive/^zzz$/zzz/` 防插入点错位。② Swift 显示层：用 `pinyinToT9Mapping` / `t9ToPinyinMapping` 在引擎外二次做 DP 音节切分（`displaySegments`）、顶部拼音派生（`t9UserInputKey`）及左栏锁定坐标对齐（`sidebarTapTarget`）。 |
| **词库 / 用户词典 / 语言模型** | `InputSchemaBuild.sh:158-415`, `Tools/slim_ipa_payload.py:1-488`, `LanguageModel.swift:56-210`, `SupplementalDictionary.swift`, `PersonalDictionaryStore.swift` (748行), `LearnedWordJournal.swift` (510行), `QiziSeedMemory.swift` (1089行) | **多轨并存**：① 静态主词典：重校准权重的雾凇词库（`8105/base/ext/others/tencent`），打包时由 `slim_ipa_payload.py` 剥离全部 `.dict.yaml` 源文本，只留 `build/rime_ice.table.bin`（source-less 模式）；② 补充词典：`hamster_supplemental` + `custom_phrase_t9.txt`；③ 引擎用户词典：`t9.userdb`（LevelDB，依赖延迟 2s 发送 `XK_F24` 触发 `CommitPendingTransaction` 落盘，`RimeContext.swift:2355-2392`）；④ Swift 侧平行用户记忆：`learned-words.json`（`LearnedWordJournal`）+ `UserDefaults` 置顶/抑制/覆盖层 + `QiziSeedMemory` 预置种子；⑤ 本地语言模型：`hamster-chat-zh-hans.gram`（36.68 MiB，Octagram mmap 只读映射）。 |
| **候选生成与排序** | `LibrimeKit/librime.patch:2519-4171`, `EnginePipeline.swift:762-930`, `RimeContext.swift:5254-6100`, `PartialWordCandidates.swift` (6870行), `RareCharFilter.swift` (1066行) | **引擎 + Swift 12+ 层混合重排**：引擎侧 `ScriptTranslation` 查词图 + `Poet::MakeSentences`（Beam=7，硬编码最多 10 条整句）产出原始菜单；Swift 侧按码长抓定长池（40/32/24/12），再串行执行：假完整过滤 → 触点纠错重排 → 上下文重排 → 非全拼与 Emoji 沉底 → 会话近期加权 → GB2312 生僻字降权 → 置顶/抑制过滤 → 学习日志提权 → 二次全拼分区 + 词库 A/C/D 分级门（`DictTierStore`）+ 准入门 → 整音节影子合并 → 短词影子/微信式布局 → Emoji 联想 → 常用语前置 → 终局覆盖率分区（`enforceFullCoverageBeforePrefix`）→ 高亮胶囊归一与引擎高亮回拨（`alignEngineHighlightToDisplayFirst`），晚到异步波再叠加 `freezeFrontFive` 前 5 冻结。 |
| **上下文 / 纠错 / AI 预测** | `ContextFreqStore.swift` (671行), `SessionRecency.swift`, `AssociationStore.swift`, `PhraseAutocomplete.swift`, `EmojiAssociation.swift`, `TouchBiasStore.swift`, `NineKeyTolerance.swift` (932行), `SmartCorrectionData.swift` (6144行), `Voice/*` | ① 组字期上下文：引擎侧 Octagram `preceding_text` + Swift 侧 `ContextFreqStore`（16 字累积前文 `recentContextText`）；② 提交后预测：`AssociationStore` 二元学习对子与种子联想词；③ 智能纠错：九键禁用引擎 `corrector`（防组合爆炸），改由 Swift `NineKeyTolerance` 枚举全位置一位编辑（200–400 变体）经 `SmartCorrectionData` 音节 logP DP + `TouchBiasStore` 触点偏移打分取前 24 变体做后台影子查询；④ 语音大模型：隐藏 `WKWebView` 采集 PCM 喂给 Apple 离线或豆包流式 ASR（`DoubaoASRClient.swift`）。 |
| **UI 交互层** | `KeyboardRootView.swift`, `ChineseNineGridKeyboard.swift` (551行), `KeyboardToolbarView.swift` (3108行), `CandidateBarView.swift` (986行), `CandidateWordsCollectionView.swift` (1214行), `CandidatesPagingView.swift` | 收起态为顶部拼音行（`KeyboardToolbarView` 更新 `phoneticLabel`）+ 单行横滑候选条 + 右侧展开圆钮 + 左侧纵向拼音/符号边栏（`SymbolsVerticalView`）；展开态为原键盘高度内「词频 / 单字」分段胶囊 + 左侧 64pt 4 格等高拼音锁定栏（`pinyinRailView`）+ 5 行气泡流式网格 + 右下 62×40 悬浮删除键。 |

### 1.3 iOS 与 Linux 版本（`qizi-harness` / Linux 模拟器）差异核查表

仓库内并无独立 Linux 客户端目录，但通过 `TestRecorder.swift`、`RareCharFilter.swift`、`EnginePipeline.swift` 及构建脚本与 `LibrimeKit` 对比，可完整还原 iOS 真机与 Linux 评测/重放模拟器（`qizi-harness`）之间的 **7 处代码与运行时差异**：

| 维度 | iOS 真机 / XCFramework 行为 | Linux (`qizi-harness` / Linux 构建) 行为 | 代码证据与一致性风险 | 状态 |
|---|---|---|---|---|
| **1. 编译边界与 UIKit 条件编译** | 全量编译 UIKit / WebKit / CoreHaptics / Combine UI 链路 | 仅 `TestRecorder.swift:57-585` 标记 `PURE-CORE-BEGIN..END`（纯 `Foundation`）；仅 `ClipboardSyncService.swift`（8处）与 `KeyboardToolbarView.swift`（10处）带 `#if canImport(UIKit)`，`HamsterKeyboardKit` 整体无法直接在 Linux `swift build` | `TestRecorder.swift:57-60, 585`；Linux 侧采用独立模拟器复刻/桥接状态机并与导出 JSON trace 比对（`consistency/compare.py`），**天然存在双端逻辑漂移面** | 【已证实】 |
| **2. `LibrimeKit` C++ 引擎版本漂移** | `librimeFramework.sh:16` 锁定下载 Release **`v0.5.4-octagram`**（commit `c3ffd4c`） | `LibrimeKit` `main` HEAD 已推进至 `v0.5.5-octagram` 及 **`41b6c2a`**（`script_translator.cc` 新增 C++ 层九键假完整候选跳过 `deceptive_partial`） | `librimeFramework.sh:16` vs `LibrimeKit/librime.patch:4858-4888`；iOS 旧二进制未跳过假完整词，假完整词占用了固定首抓池（`fetchCount = 32/24`）名额后才在 Swift 层被滤掉，导致 **iOS 首抓池有效候选少于含 `41b6c2a` 的引擎** | 【已证实】 |
| **3. `translator/max_sentences: 20` 旋钮悬空** | `LanguageModel.swift:110` 与 `InputSchemaBuild.sh:289` 已向 `t9.custom.yaml` 写入 `translator/max_sentences: 20`，但 `LibrimeKit` C++ 源码硬编码 `const size_t kSentenceCandidates = 10;`（未读该配置） | 若 Linux 测试环境已打上 `max_sentences` 补丁则产出 20 条整句，若同用 `LibrimeKit` 源码则同样只有 10 条 | `LanguageModel.swift:105-111` vs `LibrimeKit/librime.patch:4159, 4256-4270`（`translator_commons.cc` 完全未读取 `max_sentences`） | 【已证实】 |
| **4. 词库分级表精度与冷启动时序** | ① 打包脚本 `slim_ipa_payload.py:338-350` 将 iOS 端 `tier_c_hashes.txt` 转为 **`shift=4`（28位截断）的 `.rice`**（注释明示约 `0.38%` 非 C 词误判为 C 沉底）；② 键盘首键触发 `.utility` 异步懒加载（`RareCharFilter.swift:648-658`），加载完成前 `tier()` 全部 fail-open 返回 `.a` | 源码仓库保留未截断 32 位 `tier_c_hashes.txt`，且评测/模拟器同步预载完成后再跑序列 | `Tools/slim_ipa_payload.py:228-233, 338-350`；`RareCharFilter.swift:526-541, 640-663`。这会导致 **iOS 真机刚启动前几键的分级排序与稳定态/Linux 模拟器不一致，且真机 `.rice` 存在 0.38% 哈希截断碰撞差** | 【已证实】 |
| **5. GB2312 字符集编码实现** | 通过 CoreFoundation `CFStringEncodings.EUC_CN` 转字节判一级/二级字（此前曾误用 `GB_2312_80` 导致真机全部汉字不降权，现已修为 `EUC_CN`） | Linux harness 使用 `iconv("GB2312")`（即 EUC-CN 口径） | `RareCharFilter.swift:21-67`（当前代码口径已对齐，但依赖 CoreFoundation 与系统 `iconv` 边界码位映射一致） | 【已证实】 |
| **6. 异步调度与单波耗时量级** | 真机单段重译约 `40–110ms`，触摸与 `150ms/280ms` `DispatchQueue.main.asyncAfter` idle 定时器、CADisplayLink 120Hz 交织并发 | 注释载明 Linux sim 单段重译“慢一个量级”（`EnginePipeline.swift:192-196`），因此 `build-280` 将墙钟预算改为子查询计数预算（`budgetUnits = 8`） | `EnginePipeline.swift:183-200`；虽然子查询预算同为 8，但 **iOS 真机连打间隔与 `150ms/280ms` 墙钟定时器、`keyBuffer` 合并批次大小取决于真实线程抢占，无法被单线程确定性 sim 完全复现** | 【已证实】 |
| **7. 插件加载与内存约束** | iOS 静态编译 `lua` + `octagram` 进 `librime`，运行于 **48–70 MiB Jetsam 脏内存红线** 与 App Group 文件锁 `0xdead10cc` 监管下 | Linux 进程无扩展 Jetsam 限制（注释记 Linux 长句 `.gram` + 词库常驻数十 MB 正常通过，`Docs/r15-lm-fork-patch/README.md:99-111`） | `LibrimeKit/librime.patch:2145`（`kQueryStateCacheGenBytes = 24MB × 2` 在 Linux 无痛，在 iOS 扩展直逼 Jetsam 上限） | 【已证实】 |

---

## 2. 按键到候选栏完整调用链还原

### 2.1 端到端时序与线程流转图（按下九宫格数字键 `2`–`9`）

```mermaid
sequenceDiagram
  autonumber
  participant Touch as UIKit Touch / MainThread
  participant Btn as KeyboardButton+Touch
  participant Handler as StandardKeyboardActionHandler
  participant VC as KeyboardInputViewController
  participant RC as RimeContext (@MainActor)
  participant Pipe as EnginePipelineState (qizi.rime-engine)
  participant Cpp as Rime.shared / IRimeAPI / librime(C++)
  participant UI as Toolbar + CandidateBar + NineGridSidebar

  Touch->>Btn: touchesBegan -> tryHandlePress(touch)
  Note over Btn: TypingDiagnostics.noteTouchDown()<br/>CATransaction.flush() 先刷按下态<br/>TouchBiasStore.record(char, dx, dy)
  Btn->>Touch: touchesEnded -> tryHandleRelease(touch)
  Btn->>Handler: handle(.release, on: .character("5"))
  Handler->>Handler: triggerFeedback() (Haptic/Audio)
  Handler->>VC: gestureAction -> insertText("5")
  VC->>RC: tryHandleInputText("5")
  RC->>RC: beginInputIntent() -> generation += 1<br/>取消 pendingShadowSchedule / deferredShadow / prefetch

  alt 首键且无后台积压 (appliedInputKeys.count < 1 && pending == 0 && !stickyAsync)
    RC->>Cpp: Rime.shared.inputKey("5") -> RimeProcessKey
    RC->>Cpp: syncContext(nil) -> captureEngineSnapshot()
    Note over RC,Cpp: 主线程同步抓 context/commit/status/inputKeys<br/>+ candidateListLimit(count:40)
  else 第 2 码起或有积压 (asyncCompositionLengthThreshold == 1)
    RC->>Pipe: enqueueEngineKey(.text("5")) -> keyBuffer.append
    Note over Pipe: enqueueOperation 移除队列中所有未执行 droppable 影子任务
    Pipe->>Cpp: [后台串行队列] scheduleKeyDrain -> applyPlainKeyRun(run)
    Note over Pipe,Cpp: 若无汉字分段且非"字母+数字"混合，调 RimeReplaceInput(edited) 一次整串重译；<br/>否则回退逐键 RimeProcessKey
    Pipe->>Cpp: captureEngineSnapshot()
    Note over Pipe,Cpp: ① getContext/getCommit/getStatus/getInput<br/>② candidateListLimit(40/32/24/12, minCount==count)<br/>③ 若0候选: capturePrefixCandidateShadow (replaceInputKeys x2!)<br/>④ build-282: 若 >=7码且前10无HQ全覆盖且无新键积压:<br/>同步跑 captureFullParseShadow(前2读法+尾字组合, 至多3次重译)
    Pipe->>RC: DispatchQueue.main.async + semaphore.wait() 阻塞后台队列等待主段
  end

  RC->>RC: syncContext(snapshot) [MainThread]
  Note over RC: 写入 rimeContext / appliedInputKeys / InputState<br/>12层重排管线 -> setEngineSuggestions (触发 @Published suggestions #1)<br/>alignEngineHighlightToDisplayFirst() (主线程调 Rime 核对/挪高亮!)<br/>写 userInputKey = preedit (触发 userInputKeyPublished)
  RC->>UI: Combine 同步/异步分发
  Note over UI: ① VC sink: 若 enableEmbeddedInputMode -> setMarkedText<br/>② KeyboardToolbarView sink (同步): 读 t9UserInputKey 刷顶部拼音栏<br/>③ CandidateWordsCollectionView: scheduleReload() 下一 runloop 刷候选条<br/>④ ChineseNineGridKeyboard sink: getPinyinCandidates() 刷左侧音节栏
  RC->>RC: scheduleShadowWaves() -> 登记 150ms(<9码)/280ms(>=9码) idle 定时器
  Pipe-->>Pipe: semaphore.signal() 放行 worker 取下一任务

  opt 用户停手满 150ms / 280ms (或点按展开触发 firePendingShadowWavesNow)
    RC->>Pipe: scheduleSingleShadowWave (droppable: true, budgetUnits: 8)
    Pipe->>Cpp: capturePartialWordShadow / captureExpandedShortWordShadow<br/>+ captureFullParseShadow + computeToleranceCandidates
    Pipe->>RC: 主段合并: mergePartial -> mergeFullParse -> applySmartCorrection<br/>(各自分别过 freezeFrontFive 并写 suggestions, 顶部拼音栏不重刷!)
    RC->>Pipe: scheduleExpandedCandidatePrefetch(delay: 0) 后台预取展开表
  end
```

### 2.2 调用链各模块职责、输入/输出与状态归属表

| 序号 | 模块与关键函数 | 线程归属 | 输入 | 输出 | 持有的核心状态（归属） |
|---|---|---|---|---|---|
| 1 | `KeyboardButton+Touch.swift`<br>`tryHandlePress` (`L19-75`)<br>`tryHandleRelease` (`L77-151`) | Main | `UITouch` (坐标、时间戳) | 归一化触点偏移写入 `TouchBiasStore`；松手产出 `(.release, .character(d))` | `isPressed`, `dragStartLocation`, `TouchBiasStore.touches` (上限 64 条环形记录) |
| 2 | `StandardKeyboardActionHandler.swift`<br>`handle(_:on:replaced:)` (`L117-137`) | Main | `KeyboardGesture`, `KeyboardAction` | 触发震动/按键音；调用 `KeyboardInputViewController.insertText` | `isSpaceDragGestureActive` |
| 3 | `KeyboardInputViewController.swift`<br>`insertText` (`L1169-1200`)<br>`setupCombineRIMEInput` (`L1641-1862`) | Main | 单字符数字串 `"2"`..`"9"` | 调 `rimeContext.tryHandleInputText`；监听 `userInputKeyPublished` 将 `commitText` 写入 `textDocumentProxy` | `cancellables`, `undoDeleteSnapshot`, `phraseCompletionSuppressNextTextChange` |
| 4 | `RimeContext.swift`<br>`tryHandleInputText` (`L4513-4596`)<br>`beginInputIntent` (`L121-138`) | Main | 单字符输入 | 递增 `inputState.generation` 并同步给 `EnginePipelineState`；取消待发 idle 影子与预取；分流同步或异步路径 | `inputState`, `pendingShadowSchedule`, `deferredShadowWorkItem`, `expandedPrefetchWorkItem` |
| 5 | `EnginePipeline.swift`<br>`EnginePipelineState` (`L56-528`)<br>`scheduleKeyDrain` (`L997-1151`)<br>`applyPlainKeyRun` (`L1158-1207`) | `NSLock` 跨线程 + `qizi.rime-engine` (`userInteractive`) | `EngineKeyInput` 缓冲队列 | 批量合并连续纯组字键/退格，调 `Rime.shared.replaceInput` 或 `inputKey`；产出 `EngineSnapshot` 并用 `DispatchSemaphore` 等待主线程应用完毕 | **进程级单例** `operationQueue`, `keyBuffer`, `nextGeneration`, `lastAppliedGeneration`, `inputGeneration`, `lastAppliedInputKeys`, `urgentSelections`, `urgentClears`, `shadowUnitsRemaining` |
| 6 | `Packages/RimeKit` + `LibrimeKit`<br>`IRimeAPI` (`irime_api.m`)<br>`ScriptTranslator` / `Table` / `Poet` / `Octagram` | 调用方独占（无内部会话级互斥保证） | 按键码 / 整串替换 / Span 替换与锁定 | 更新 C++ `Context` (`input_`, `locked_spans_`, `composition_`)、词图缓存与候选迭代器 | **进程级单例** `Rime.shared.session`；C++ `Context::input_`, `locked_spans_`, `Table::query_state_cache_cur_/prev_` (48MB 上限), `ScriptTranslator::enroll_cache_` (8192 桶), `t9.userdb` LevelDB 事务 |
| 7 | `RimeContext.swift`<br>`syncContext` (`L5254-5715`) | Main | `EngineSnapshot` | 12 层候选重排；更新 `suggestions`、`commitText`、`userInputKey`、`lastSidebarRemainder`；对齐引擎高亮；注册 idle 影子定时器 | `suggestions`, `rimeContext`, `userInputKey`, `candidatePublicationVersion`, `partialWordSelections`, `toleranceSelections`, `fullParseShadowCache`, `partialPrefixShadowCache`, `expandedFrozenTable` |
| 8 | `KeyboardToolbarView.swift` (`L780-930`)<br>`CandidateBarView.swift` (`L587-853`)<br>`CandidateWordsCollectionView.swift` (`L554-993`)<br>`ChineseNineGridKeyboard.swift` (`L180-251, 517-549`) | Main | `@Published suggestions`, `userInputKeyPublished`, `$externalSuggestionsKind` | 渲染顶部拼音行（含锁定段加粗）、收起横滑候选条/展开流式气泡网格、九宫格左栏/展开页左栏候选音节 | `expandedSnapshot`, `expandedSnapshotInput`, `expandedSnapshotPublication`, `lastCollapseSignature`, `railSyllables`, `sidebarInputKey` |

---

## 3. 状态管理与部分选词链路深度审计

### 3.1 多事实源（Multiple Sources of Truth）全景盘点

尽管 `build-278` 引入了 `RimeContext.InputState` 试图收敛状态（`RimeContext.swift:78-104`），但当前代码中同一逻辑概念仍分散在 **5–8 个独立存储点** 中，且生命周期（实例级 vs 进程级单例）不一致：

| 状态维度 | 事实源清单（文件 : 属性 : 行号） | 同步机制与撕裂（Desync）风险 | 状态 |
|---|---|---|---|
| **1. 当前原始输入码串** | ① C++ `Context::input_` (`Rime.shared.getInputKeys()`)<br>② **进程单例** `EnginePipelineState.shared.lastAppliedInputKeys` (`EnginePipeline.swift:76`)<br>③ **实例属性** `RimeContext.inputState.fullKeys` (`RimeContext.swift:97`)<br>④ 前缀模式副本 `prefixCandidateFullInput` / `prefixCandidateInput` / `prefixCandidateTail` (`RimeContext.swift:565-575`)<br>⑤ 提交前快照 `pendingCommitCode` (`RimeContext.swift:681`) | **生命周期错配【已证实】**：`EnginePipelineState.shared` 与 `Rime.shared` 是进程级单例，而 `KeyboardInputViewController.rimeContext` 是 VC 实例级属性（`KeyboardInputViewController.swift:603`）。宿主重建键盘 VC 时，新 `RimeContext` 的 `inputState` 从 `0 / ""` 起步，而 `EnginePipelineState.shared.lastAppliedInputKeys` 与 `lastAppliedGeneration` 仍保留旧 VC 残留值！ | 【已证实】 |
| **2. 当前预编辑串（preedit）与切分段** | ① C++ `Composition::GetPreedit()` (`rimeContext?.composition.preedit`)<br>② `RimeContext.userInputKey` (`RimeContext.swift:60`)<br>③ `RimeContext.inputState.preedit` (`RimeContext.swift:98`)<br>④ 计算属性 `RimeContext.t9UserInputKey`（5 层回退实时派生，`RimeContext.swift:148-237`）<br>⑤ `CandidateWordsCollectionView.currentUserInputKey` / `expandedSnapshotInput` (`CandidateWordsCollectionView.swift:594, 854`)<br>⑥ `ChineseNineGridKeyboard.sidebarInputKey` (`ChineseNineGridKeyboard.swift:201`) | **派生源脱钩【已证实】**：`t9UserInputKey` 依赖 `suggestions` 首选注释反推拼音，但 `KeyboardToolbarView` 只订阅 `userInputKeyPublished`、不订阅 `$suggestions`（`KeyboardToolbarView.swift:780-785`）。idle 影子波/纠错波异步改写 `suggestions` 首选后，`userInputKey` 字符串未变，顶部拼音栏定格在首波旧读音，与候选栏首选读音矛盾。 | 【已证实】 |
| **3. 已确认前缀 / 分段选词状态** | ① C++ `Composition` 内 `kSelected` / `kConfirmed` 段（仅活在引擎内存，未进文档）<br>② 从 `preedit` 倒推的 `committedPrefixText()` / `remainingInputOffset()` (`RimeContext.swift:4792-4890`)<br>③ 边栏快照 `lastSidebarRemainder: (offset, remainingKeys)?` (`RimeContext.swift:352`)<br>④ 点选临时快照 `selectionCommittedPrefix` (`RimeContext.swift:689`)<br>⑤ 学习账本 `recordedSegmentsThisComposition` / `pendingSegmentSelection` (`RimeContext.swift:715, 723`) | **启发式字符扫描脆弱性【已证实】**：Swift 从不直接读取 C++ `Composition` 的真实分段边界（`IRimeComposition` 只桥接了 `selStart/selEnd/preedit`，未桥接 `segments` 数组，`irime_api.m:663-670`），而是靠 `remainingInputOffset()` 从 `preedit` 末尾倒扫“数字/小写字母/空格”来猜测哪里是未提交输入！一旦已选候选本身末尾含小写英文字母或数字（如选了 `"iPhone"`、`"3D"`、`"A1"` 或英文词），倒扫会把已选候选尾部的字母/数字误算进 `remainingLen`，导致 **`offset` 算错、已选前缀被截断或重敲**！ | 【已证实】 |
| **4. 已锁定拼音段** | ① C++ `Context::locked_spans_` (`LibrimeKit/librime.patch:1576-1581`)<br>② `Rime.shared.getInputKeys()` 中被替换成小写字母的子串<br>③ 单步退格解锁记录 `selectCandidatePinyin: (String, Int, Int)?`（**仅存最后 1 次**，`RimeContext.swift:344`）<br>④ `t9LockedSyllables(in:)` 逐段字符串比对派生 (`RimeContext.swift:251-283`)<br>⑤ 展开左栏 `CandidateBarView.railSyllables` (`CandidateBarView.swift:154, 707`) | **多段锁定不可逆与状态丢失【已证实】**：① `selectCandidatePinyin` 只存最近 1 次锁定，用户连续锁两段（如先锁 `hou` 再锁 `xuan`）后按退格，只能解锁第 2 段 `xuan`，第 1 段 `hou` 永久退化为逐字母退格（`h-o-u`）；② 展开页左栏用 `Set(t9LockedSyllables).contains(syllable)` 按字符串判锁定（`CandidateBarView.swift:721`），导致后段出现与前段同音音节（如 `shi'bu'shi` 第二次出现 `shi`）时未锁先亮“已锁定”。 | 【已证实】 |
| **5. 候选列表与回放身份映射** | ① C++ `Menu` 实时候选流（按引擎下标 `0..N` 寻址）<br>② `RimeContext.suggestions`（混入 `index >= 0` 引擎项、`-1` 常用语、`-2` Emoji、`-3` 纠错、`-4` 影子短词/整音节组合）<br>③ 旁路回放字典 `partialWordSelections[UUID]` / `toleranceSelections[UUID]` (`RimeContext.swift:579, 590`)<br>④ 展开冻结表 `expandedFrozenTable` (`RimeContext.swift:477`)<br>⑤ UI 集合视图快照 `CandidateWordsCollectionView.expandedSnapshot` (`CandidateWordsCollectionView.swift:645, 857`) | **UUID 重建失效与菜单漂移【已证实】**：每次 `syncContext` 开头执行 `partialWordSelections = [:]`（`RimeContext.swift:5621`），而 `CandidateSuggestion.id` 每次构造都是全新 `UUID()`。若用户在展开快照点选 `-4` 影子短词时 `suggestions` 刚经历一波重刷，`id` 无法在新表命中，且 `selectTappedCandidate` 的直上屏兜底限定了 **`tapped.index >= 0` 才允许直上屏**（`RimeContext.swift:3327, 3346`），导致 **`index == -4`（影子短词/组合词，如“符号栏”）或 `index == -3`（纠错词）一旦 UUID 在换表瞬间失配，点击被直接静默丢弃（`noteCandidateTapDropped`）**！ | 【已证实】 |
| **6. 异步任务代数（8 套并行计数器）** | `inputState.generation`、`inputState.compositionID`、`EnginePipelineState.nextGeneration`、`lastAppliedGeneration`、`partialWordGeneration`、`fullParseGeneration`、`toleranceGeneration`、`candidateFetchToken`（外加 `candidatePublicationVersion`） | 虽在 `build-278~280` 做了镜像桥接，但 8 套代数分别控制队列跳过、段间抢占、主段合并、续抓分页与 UI 点选恢复，耦合极深，且多处绕过 `inputState.generation` 单独增减子代数。 | 【已证实】 |

---

### 3.2 重点场景逐行推演：输入 4 字拼音选择前 2/3 字后的全链路行为

用户重点关注的“**输入 4 字拼音（如 10–12 位九键码）选择前 3 字（或前 2 字）**”场景，在当前架构中实际上**分裂为两条截然不同的执行路径**，且**两条路径均存在严重底层缺陷**：

#### 路径 A：点选的是影子短词候选（`CandidateSuggestion.index == -4`，长句下前排短词的主要来源）
- **触发入口**：`PartialWordCandidates` 为 3–5+ 音节输入生成的 1/2/3 字前缀短词均标记为 `index = -4`（`PartialWordCandidates.swift:754, 6136`），并在 `mergePartialWords` / `weChatCandidateLayout` 中排到候选栏前排甚至首位（空格键在 `RimeContext.swift:4537-4544` 也会直接拦截选中它）。
- **选词执行过程（`RimeContext.swift:3437-3498`）【已证实】**：
  1. **整串清空并逐键重算前缀**：第 `3460` 行调用 `Rime.shared.replaceInputKeys(replay.prefixFullInput, startPos: 0, count: currentFull.count)`。在 `irime_api.m:438-439` 中，`replaceInputKeys` 执行 **`RimeClearComposition(session)` + `RimeSimulateKeySequence`**——直接清空当前组字并逐字符把前 3 字的码重敲一遍（触发 `K` 次整句翻译）！
  2. **破坏分段组字态，直接上屏进宿主文档并 `reset()`**：因为此时引擎里的输入只有前 3 字的码，`Rime.shared.selectCandidate`（`L3485`）选完后输入被 100% 消费，引擎立刻产出 `commitText` 退出组字态（`!isComposing`）；紧接着 `syncContext()`（`L3486`）**直接把前 3 字提交进宿主文本框，执行 `self.reset()` 清空整个组字会话，甚至触发一次 `showAssociationSuggestions`（把联想词挂上候选栏）**！
  3. **后台重敲剩余尾巴拼音**：第 `3489` 行 `enqueueTailKeysAndRecordSegment`（`PartialWordCandidates.swift:6853-6868`）把 `replay.tailKeys`（第 4 字的剩余数字码）作为**全新组字（`compositionID += 1`）**塞进 `enqueueEngineKey` 异步排水重敲。
- **导致的连锁后果【已证实】**：
  - **退格/撤销语义彻底错乱**：在原生输入法（及路径 B）中，选定前 3 字尚未整句上屏时按退格，应**撤销前 3 字的选定、退回完整 4 字拼音重选**；但路径 A 已将前 3 字直接写死进宿主文档并开启了新组字，此时按退格只能逐位删第 4 字的剩余数字码，删空后再按退格会直接删掉文档里第 3 个汉字，**无法回退重选前 3 字**。
  - **重输键（`reset`）只清第 4 字**：点“重输”只能清掉剩余尾巴的新组字，前 3 字已落入宿主文档无法一并清空。
  - **整句自造词学习断裂**：引擎 `t9.userdb` 永远学不到这 4 个字拼成的完整短语（因为 `reset()` 切断了 Rime `Composition`）。
  - **候选栏中间态闪烁**：在 `syncContext()`（`L3486`）到后台 `tailKeys` 排水完成回主线程之间，主线程已发布了 `reset()` + `Association` 联想词，存在 1 个异步周期的“联想词闪现再跳回剩余拼音候选”（展开态下靠 `expandedSelectionTapTime` 硬延迟收起掩盖，`CandidateWordsCollectionView.swift:574-585, 970-972`）。
  - **二次分段死穴（先走路径 B 选第 1 词，再走路径 A 选第 2 词）**：若用户打 5 字先选了引擎原生词 `"今天"`（留在 `preedit` 未上屏），随后后台 `capturePartialWordShadow`（`PartialWordCandidates.swift:666, 700`）或点选 `-4` 短词（`RimeContext.swift:3460`）用 `committedKeys + prefixKeys` 调 `replaceInputKeys`，`RimeClearComposition` 会**把引擎里已选好的 `"今天"` 当场销毁并从第 0 位按纯数字重译**！

#### 路径 B：点选的是引擎原生部分候选（`CandidateSuggestion.index >= 0`）
- **选词执行过程（`RimeContext.swift:3716-3811`）【已证实】**：
  1. `Rime.shared.selectCandidate(index: found)` 在 librime 内部将该 `Segment` 置为 `kSelected`，保留在 `preedit`（如 `"今天天气426"`）中，不立即写宿主文档，也不清 `fullKeys`（`Rime.shared.getInputKeys()` 仍为完整 10–12 位数字串）。
  2. **但只要用户停手满 `150ms / 280ms`（或打开展开面板）触发后台单波影子任务，已选好的前段就会在引擎底层被悄悄摧毁！【已证实】**
     - 证据链：分段选词后的 `syncContext` 尾部照常调用 `scheduleShadowWaves`（`RimeContext.swift:5704`）。
     - `150ms/280ms` 后 `scheduleSingleShadowWave` 在 `qizi.rime-engine` 执行：
       - 若剩余段满足短词影子或长组字（`partialWanted == true`），调用 `capturePartialWordShadow`（`PartialWordCandidates.swift:700, 712`）或 `captureExpandedShortWordShadow`（`L6067, 6086`）→ **调用 `Rime.shared.replaceInputKeys(...)`**！
       - 若剩余段触发智能纠错（`toleranceWanted == true`，例如剩余 `>=6` 码非 A 档或 `<5` 个候选），调用 `toleranceShadowCandidates`（`NineKeyTolerance.swift:875, 923`）→ **调用 `Rime.shared.replaceInputKeys(...)`**！
       - 若触发整音节尾字组合（`captureFullParseShadow` `PartialWordCandidates.swift:2127, 2146` 或 `captureLockedCompositionShadow` `L2381, 2393`）→ **代码注释写着“区间替换剩余段（整串替换会丢已选前缀区间的段锁）”，却误调了 `Rime.shared.replaceInputKeys(...)` 而非 `replaceInputSpan(...)`**！
     - 上述任一 `replaceInputKeys` 一执行，其内部 `RimeClearComposition(session)` + `RimeSimulateKeySequence(fullKeys)`（`irime_api.m:438-439`）**立即把 librime session 中用户刚选定的前 3 字（`kSelected` 段）彻底清空，把整个 4 字输入串重新作为未选定的纯数字串从头重算了一遍**！
     - 更隐蔽的是：影子函数恢复输入后特意“不调 `syncContext`”（如 `PartialWordCandidates.swift:709` `// 恢复完整输入 (不 sync, 显示不变)`），因此 UI 上的 `preedit` 表面还画着 `"今天天气..."`，但**底层 C++ 引擎的已选段已经没了**！当用户再按下一键、按空格上屏、或点剩余候选时，引擎按无已选段的整串输入响应，出现**已选前段丢失、整串重算翻盘、或靠 `flushSelectionPrefixIfCommitDroppedIt`（`RimeContext.swift:698-706`）强行补写文档造成重复/错位**（这也直接解释了代码库中为何反复出现 `2026-12-24: 添加常用语分两段选, 只剩常用语` 等症状补丁）！
  3. **退格解锁同样摧毁已选前段【已证实】**：若用户在选定前段后点左边栏锁了一个音节（走 `lockInputSpan` 保住了前段），紧接着按一下退格键解锁该音节，`KeyboardInputViewController.deleteBackwardNow`（`L817`）调用 `tryHandleReplaceInputTextsNow`（`RimeContext.swift:4625`）→ **再次调用 `Rime.shared.replaceInputKeys`** → `RimeClearComposition` 把前面已选定的汉字分段与更早锁定的所有音节全部清空重算！

#### 过期候选覆盖与点选竞态核查
- **已建立的防线【已证实】**：
  1. `EnginePipelineState.beginMainPhase(generation:)`（`EnginePipeline.swift:507-513`）保证主段 `generation` 严格单调递增。
  2. `EnginePipelineState.enqueueOperation`（`L243-270`）在非 `droppable` 操作入队时从队列真移除未执行的 `droppable` 任务；`scheduleSingleShadowWave` 主段（`RimeContext.swift:1494-1501`）校验 `inputState.generation == generation && appliedInputKeys == fullKeys && !hasUrgentSelection && !hasUrgentClear && bufferedKeyCount == 0`。因此**在正常按键/选词已 bump `inputState.generation` 后，旧输入的异步影子波不会覆盖新输入状态**。
- **仍存留的 2 处竞态漏洞【已证实】**：
  1. **展开/主条点选 `-4`/`-3` 候选在波次换表瞬间被静默吞掉**：当用户在 idle 波次刚落地的同一帧点选 `-4` 短词/组合词或 `-3` 纠错词时，旧 `UUID` 被新波替换，`selectTappedCandidate`（`RimeContext.swift:3327, 3346`）只对 `tapped.index >= 0` 放行 `directCommitDisplayedCandidate`，`index < 0` 直接进入 `noteCandidateTapDropped()`——表现为**用户点选候选词毫无反应（需再点一次）**。
  2. **`applyPlainKeyRun` 全锁定态追加新键丢失全部段锁**：当用户把当前已打数字全部通过边栏锁成字母（如打 `26` 锁成 `"an"`，此时 `current = "an"` 不含数字），再继续按下一个数字键（如 `2`）时，`EnginePipeline.swift:1179-1182` 的守卫 `if current.contains(where: { $0.isLowercase }), current.contains(where: { $0.isNumber })` 因 `current` 暂无数字而判 `false`，直接走 `Rime.shared.replaceInput("an2")` 清空 `locked_spans_`，已锁定的 `"an"` 被引擎重新拆成 `a'n`！

---

## 4. 性能、并发异步任务与 iOS 扩展生命周期审计

### 4.1 按键与影子链路性能缺陷审计

1. **`replaceInputKeys` 造成的 $O(L)$ 倍整句重译风暴【已证实】**
   - `irime_api.m:420-440` 的 `replaceInputKeys` 调用 `RimeClearComposition` + `RimeSimulateKeySequence(session, newInput)`。对于长度 $L$（例如 15 码）的九键串，**单次 `replaceInputKeys` 并非 1 次翻译，而是从第 1 码到第 $L$ 码逐键执行 $L$ 次 `RimeProcessKey`（每次都重建音节图、查词典、跑 Octagram 7-beam 造句）**！
   - 仍在热路径/影子路径调用 `replaceInputKeys` 的位置共 **7 处**：
     - `EnginePipeline.swift:949, 962`（`capturePrefixCandidateShadow`：0 候选时前缀查询+恢复 = **$P + L$ 次整句翻译**，随按键快照同步执行！）
     - `PartialWordCandidates.swift:700, 712, 776, 783`（`capturePartialWordShadow`：短词查询+恢复 = **$P + L$ 次翻译**）
     - `PartialWordCandidates.swift:6067, 6086`（`captureExpandedShortWordShadow`：至多 4 个音节组未命中缓存时 = **$\sum (P_i + L)$，15 码长句单波可达 80–100+ 次 `RimeProcessKey` 翻译**！）
     - `PartialWordCandidates.swift:2127, 2146` 与 `2381, 2393`（`captureFullParseShadow` / `captureLockedCompositionShadow` 尾字组合：**含 `build-282` 首波同步补位路径**，单次尾字查询+恢复触发 **$(C + 3) + L$ 次逐键翻译**！）
     - `NineKeyTolerance.swift:875, 923`（`toleranceShadowCandidates`：每个未缓存容错变体触发 $L$ 次逐键翻译，单波 8 预算额度 + 恢复可达 **$9 \times L \approx 135$ 次 `RimeProcessKey` 翻译**！）
     - `RimeContext.swift:1310`（`restoreEngineInput`）与 `RimeContext.swift:3460, 3523, 3644, 4625`（选词回放与退格解锁）。
2. **`build-282` 首波同步补位将至多 3 次重译（含尾段 `replaceInputKeys` 逐键重敲）塞回首波按键快照【已证实】**
   - `EnginePipeline.swift:883-912` 在后台按键排水快照 `captureEngineSnapshot()` 内，只要 `remainingKeys.count >= 7` 且前 10 无高质量全覆盖句，就**同步阻塞首波快照发布**去跑 `captureFullParseShadow(readingLimit: 2)`（2 次 `lockInputSpan` + `replaceInputSpan` 恢复 = 4 次重译，若命中尾段组合再加 2 次 `replaceInputKeys` 逐键重敲！）。虽然快打有新键入缓冲时会跳过，但**用户每打到一个停顿尾键或中速打字（键间隔 > 单键排水耗时）时，该键的首波候选上屏延迟直接叠加 4 到 $4+2L$ 次引擎翻译耗时**。
3. **后台引擎队列用 `DispatchSemaphore` 反向同步阻塞等待主线程 UI 重排【已证实】**
   - `EnginePipeline.swift:661-700` 与 `724-738`：`qizi.rime-engine` 跑完 `background()` 后创建 `DispatchSemaphore(value: 0)`，投递 `DispatchQueue.main.async` 并原地 `semaphore.wait()`，直到主线程跑完整个 `syncContext`（12 层候选重排 + `alignEngineHighlightToDisplayFirst` 引擎调用 + Combine 同步 `KeyboardToolbarView` 富文本排版）才释放 worker 处理下一任务。
   - **后果**：主线程一旦有 UIKit 布局/渲染负载，后台引擎队列跟着一起停摆，新按键只能在 `keyBuffer` 里干等；且 `alignEngineHighlightToDisplayFirst`（`RimeContext.swift:7624-7645`）在主线程同步调用 `Rime.shared.candidateListWithIndex` 及 `moveEngineHighlightTo`（循环发 `XK_Home` + $K$ 次 `XK_Down` 按键进 librime，`RimeContext.swift:9554-9558`！），进一步拉长主线程阻塞帧时间。
4. **“单波一次发布”实为单主段内最多连续 3 次写 `@Published suggestions` + 3 次对齐引擎高亮【已证实】**
   - `RimeContext.swift:1519-1553` 中，`mergePartialShadowIntoSuggestions`、`mergeFullParseShadow`、`applySmartCorrectionAccumulatedMain` 各自独立给 `self.suggestions` 赋值并调用 `alignEngineHighlightToDisplayFirst()`，导致同一主段内触发最多 **3 次全表 Hash 计算、`candidatePublicationVersion.wave` 连跳 3 波、Combine 下游 `ChineseNineGridKeyboard` / `CandidateBarView` 连跑 3 轮**。
5. **跨线程数据竞争（Data Race）与 QoS 优先级反转【已证实】**
   - **无锁跨线程读 `@MainActor suggestions`**：`RimeContext.swift:8113` 在 `qizi.rime-engine` 后台闭包内直接读取 `self.suggestions.count`，与主线程重写 `self.suggestions` 构成 Swift `Array` 数据竞争（潜在 COW 缓冲区释放崩溃）。
   - **无锁跨线程读写 `fetchedCandidateEndIndex`**：`RimeContext.swift:874, 8075, 8137, 8527` 在后台 `captureEngineSnapshot` / `loadMoreCandidates` 与主线程之间无锁共享读写。
   - **QoS 优先级反转**：`DictTierStore.loadedIndex()` 在 `.utility` 低优队列异步解码 3.8MB 分级表（`RareCharFilter.swift:649`），而跑在 `.userInteractive` 最高优引擎队列上的 `captureTailCompletionShadow`（`PartialWordCandidates.swift:6211`）调用 `preloadSynchronouslyForEvaluation()` 用 `Thread.sleep(0.05)` 轮询等待 `.utility` 线程（`RareCharFilter.swift:615-617`），无 QoS 提升，可把引擎串行队列硬卡数百毫秒。
6. **缓存污染与失配【已证实】**
   - `fullParseShadowCache` / `fullParseShadowNegativeCache` 仅以 `fullKeys` 为键（`EnginePipeline.swift:877-883`, `PartialWordCandidates.swift:1764-1768`），未包含 `remainingKeys` / 已选前缀偏移；且原生分段选词 `selectCandidateNow` 先调 `syncContext()`（内含 `captureEngineSnapshot()` 查该缓存）、后调 `recordSegmentSelection()` 清理该缓存（`RimeContext.swift:3742-3760, 3802-3808`），导致分段选词当帧读到选词前的旧 `fullKeys` 正/负缓存，直接跳过 `firstWaveFillPlan` 首波补位！

---

### 4.2 iOS 键盘 Extension 内存与生命周期审计

iOS 对第三方键盘扩展（`com.apple.keyboard-service`）施加极严苛的 **Jetsam 脏内存上限（通常 48–70 MiB）** 与 **App Group 文件锁挂起查杀（`0xdead10cc`）**。逐项核查代码后发现多处高危隐患：

| 项目 | 代码位置 | 实测/推算内存与生命周期风险 | 状态 |
|---|---|---|---|
| **1. C++ `Table::query_state_cache_` 双代 48 MiB 脏内存上限** | `LibrimeKit/librime.patch:1760-1764, 2145-2153` | `kQueryStateCacheGenBytes = 24 << 20`（24 MiB），且采用 `cur_` + `prev_` 双代 `std::unordered_map` 轮转（总计允许 **48 MiB 有效载荷**，算上 `unordered_map` 节点与 `vector` 容量开销可达 **55–65 MiB 脏堆内存**）！≥12 码长句打字及影子变体查询会持续往该表灌入新键，**单这一项缓存即可在长句输入中直接触顶 iOS 扩展 Jetsam 杀进程**。 | 【已证实】（代码阈值硬编码 2×24MB；真机触发频次【需运行验证】） |
| **2. C++ `ScriptTranslator::enroll_cache_` 8192 桶** | `LibrimeKit/librime.patch:3302-3304, 4243-4244` | 最多缓存 8192 个跨度的 `DictEntryList`（`shared_ptr<DictEntry>` 数组 + `flags`），无字节上限，满 8192 才整表 `clear()`，额外占用数 MiB 脏内存。 | 【已证实】 |
| **3. `VoiceDictationController` 无条件实例化 `WKWebView`** | `KeyboardInputViewController.swift:126` → `VoiceDictationController.swift:22, 43, 118` → `WebAudioCapture.swift:62-79` | `VoiceSettings.isEnabled` 默认为 `true`（`VoiceSettings.swift:124`）；且更致命的是 `VoiceDictationController.capture = WebAudioCapture()` 是**非 lazy 存储属性**！即便用户关闭了语音开关或未开完全访问，`viewWillAppear` 访问 `VoiceDictationController.shared` 的瞬间就已在扩展进程内创建了 `WKWebView` 实例与 WebKit 跨进程连接，白占数 MiB 脏内存与启动耗时。 | 【已证实】 |
| **4. Swift 分级表/纠错表/控制器常驻内存 & `didReceiveMemoryWarning` 被注释** | `KeyboardInputViewController.swift:217-220`, `RareCharFilter.swift:547-583`, `SmartCorrectionData.swift` (6144行), `irime_api.m:6` | ① `didReceiveMemoryWarning()` 被整段注释掉，收到系统内存告警时**零释放**（不清 C++ `query_state_cache_`/`enroll_cache_`，不清 Swift `fullParseShadowCache`/`partialPrefixShadowCache`/`toleranceCandidateCache`）；② `DictTierIndex` 解码 `tier_c` + `tier_a` 期间存在 ~10–14 MiB 瞬时峰值，常驻约 6–8 MiB；③ `irime_api.m:6` 的 `static id<IRimeNotificationDelegate> notificationDelegate` 为 ARC 静态强引用，导致旧 `RimeContext` 在 VC 销毁后直到下次 `startNow` 前无法被释放。 | 【已证实】 |
| **5. `viewWillDisappear` 不落盘 `userdb` 也不释放 App Group LevelDB 文件锁（`0xdead10cc` + 丢学习）** | `KeyboardInputViewController.swift:143-160`, `RimeContext.swift:2274-2280, 2349-2392` | ① **丢学习【已证实】**：`RimeContext.swift:2350` 注释假设“键盘收起走 shutdown 立即 flush”，但 `viewWillDisappear` 与 `deinit` **根本没有调用 `shutdownRIME()` 或 `flushUserDictionary()`**！用户选完最后一个词在 2 秒内收起键盘，若扩展挂起后被系统回收，内存中的 LevelDB 事务来不及走 2s `deferredFlushWorkItem` 即永久丢失；② **`0xdead10cc` 风险【合理怀疑】**：`startNow` 仅调 `applyUntilFirstUserAuthenticationProtection` 降低了文件保护等级（解决锁屏加密类的 `0xdead10cc`），但 `Rime.shared` 常驻不关意味着扩展挂起期间**始终持有共享 App Group 目录内 `t9.userdb/LOCK` 的 `fcntl` 文件锁**——在 iOS RunningBoard 规则下，后台挂起进程持有 App Group 共享容器文件锁仍会在主 App 或系统访问容器时被以 `0xdead10cc` 终止。 | ① 丢学习路径【已证实】；② 挂起持锁触发 `0xdead10cc`【合理怀疑 / 需运行验证】 |
| **6. `.gram` (36.7MB) 与 `rime_ice.table.bin` (29.2MB) mmap 页面压力** | `LanguageModel.swift:62`, `Tools/slim_ipa_payload.py:7` | 两者均为只读 `mmap`（Clean Memory，不直接计入 Jetsam Dirty 额度），但长句 9 键随机访问约 24MB trie 页会推高物理工作集（Footprint），在低内存机型上加剧后台其它 App 与扩展自身的页面换出抖动。 | 【需运行验证】 |

---

### 4.3 建议采集的性能与稳定性指标清单

结合现有 `TypingDiagnostics.swift` 已采集项与当前盲区，第 2 阶段优化前建议在真机建立以下基线指标（全部统计 **P50 / P95 / P99 / Max**）：

| 指标类别 | 具体指标名 | 采集起止点定义 | 现有 `TypingDiagnostics` 覆盖状态 |
|---|---|---|---|
| **端到端感知延迟** | `touchRelease_to_firstCandidateRender_ms` | 手指松开（退格为按下）`UITouch.timestamp` → `CandidateWordsCollectionView.applyReload()` 完成首波 `reloadData/layoutIfNeeded` | **部分覆盖**（现有 `noteCandidateUpdate` 记在 `syncContext` 结束，**未包含** `scheduleReload()` 下一 runloop 的 UICollectionView 排版渲染耗时及 `KeyboardToolbarView` 拼音行排版耗时） |
| **候选稳定延迟** | `touchRelease_to_candidateSettled_ms` | 最后一次按键松手 → 同一输入串最后一波候选变化落地（含首波同步补位 + idle 影子波） | 已有波次间隔统计，需拆出快打期 vs 停手期分布 |
| **选词与锁拼音响应** | `tapCandidate_to_commitOrNextMenu_ms`<br>`tapSidebarSyllable_to_railAdvance_ms` | 点按候选 cell / 左栏音节 → 上屏完成或剩余段新候选渲染完成（拆出 `queueWait_ms` + `selectGateFetch_ms` + `engineSelect_ms` + `uiReload_ms`） | **有盲区**（`<12` 码同步 `selectCandidateNow` 的 `engineMenuTextsForGate` 抓 16/32/80 条及 `sidebar` `<12` 码同步 `lockInputSpan` 未单独拆分计时） |
| **队列与引擎吞吐** | `engineQueue_wait_ms`<br>`mainSemaphore_wait_ms` | 任务入 `EnginePipelineState.operationQueue` → worker 取走耗时；以及 worker 在 `semaphore.wait()` 等待主线程 `syncContext` 的阻塞耗时 | **缺失 `mainSemaphore_wait_ms`**（这是定位主线程反卡后台队列的关键指标） |
| **引擎真实重译放大率** | `rime_compose_calls_per_keystroke`<br>`replaceInputKeys_char_replays_per_wave` | 每次用户按键触发的底层 `RimeProcessKey` + `RimeReplaceInput*` + `RimeLockInputSpan` 实际 C++ `Compose` 次数（特别是 `replaceInputKeys` 逐字符循环次数） | **完全缺失**（当前把一次 `replaceInputKeys` 当作一次调用看，掩盖了内部 $L$ 次 `RimeProcessKey` 放大） |
| **异步任务效率** | `tasks_enqueued_per_key`<br>`stale_cancelled_task_ratio`<br>`main_suggestions_publishes_per_wave` | 每键入队操作数、（队列取消 + 队首跳过 + 主段丢弃）/ 总入队 droppable 比例、单波主段写 `@Published suggestions` 次数 | 已有 `skippedStale`，缺“单波主段多次发布”计数 |
| **内存与生存周期** | `extension_phys_footprint_mb` (P50/P95/Max)<br>`cpp_table_query_cache_bytes`<br>`memory_warning_count`<br>`extension_uptime_and_jetsam_flag` | `task_info(TASK_VM_INFO)` 采集 `phys_footprint`（iOS Jetsam 真实判据！），记录启动后、12+ 码长句后、展开网格后的峰值；在 `UserDefaults` 打存活心跳标记检测上次会话是否非正常终止（Jetsam / `0xdead10cc`） | **完全缺失** |

---

## 5. P0–P3 问题清单（含共同根因归并）

### 5.1 表面症状与共同根因（Root-Cause Clusters）归并

审计发现，近期数个版本（`build-245` ~ `build-282`）反复修补的“分段选词丢前段”、“选拼音要点两三下”、“长句打完候选还在跳”、“退格锁段错乱”、“长句偶发闪退/卡顿”，并非孤立 Bug，而是源自 **4 个共同底层根因**：

- **共同根因 RC-1：`irime_api.m` 的 `replaceInputKeys` 是“清组字 + 逐键重敲 $N$ 次”的破坏性实现，却在 7 处影子查询、选词回放与退格解锁中被误当作“无损区间替换”调用**
  - *派生的表面症状*：① 选完前 2/3 字后停手 150ms 或点展开，后台影子瞬间清空 C++ 已选分段导致整句重算/丢前段；② 锁拼音后按退格解锁把前面已选词和已锁段全清掉；③ 一次影子/纠错波次在后台放大成数十至上百次整句重译，堵死串行队列导致后续点选/选拼音没反应。
- **共同根因 RC-2：双轨制分段选词模型（原生 `index >= 0` 留 `preedit` vs 影子 `index == -4` 强制 `replaceInputKeys` + 提交上屏 + `reset()` + 异步重敲尾巴）**
  - *派生的表面症状*：① 选前排短词（`-4`）后无法按退格撤销重选、重输键无法一并清除、整句无法学进 `userdb`；② 提交瞬间闪现联想词、展开态不得不加 `expandedSelectionTapTime` 延迟收起补丁；③ 波次换表瞬间 `-4/-3` 候选 UUID 失配且被 `tapped.index >= 0` 门拦截导致点选吞键。
- **共同根因 RC-3：Swift 层缺少引擎真实分段结构（`Composition` segments），全靠字符串特征（倒扫数字/小写字母、注释拼音反推、多副本缓存）逆向猜测引擎状态**
  - *派生的表面症状*：① 已选词含英文/数字时 `remainingInputOffset` 倒扫越界；② 顶部拼音栏 `t9UserInputKey` 与候选栏异步波脱节；③ 全锁字母态（`"an"`）追加数字误走 `replaceInput` 丢段锁；④ 展开左栏用 `Set<String>` 按字面匹配锁定态导致同音后段未锁先亮；⑤ 单例 `EnginePipelineState.shared` 与实例 `RimeContext.inputState` 跨 VC 重建世代撕裂。
- **共同根因 RC-4：iOS 扩展进程无内存水位治理且生命周期收尾缺失（C++ 48MB 查询缓存 + 无条件 `WKWebView` + `didReceiveMemoryWarning` 注释 + `viewWillDisappear` 不落盘不放锁）**
  - *派生的表面症状*：① 长句输入脏内存逼近 Jetsam 红线被系统静默杀进程（键盘突然消失/切回系统键盘）；② 选完词 2 秒内收起键盘丢最后一次 `userdb` 学习；③ 挂起持 `t9.userdb/LOCK` 面临 `0xdead10cc` 查杀。

---

### 5.2 P0–P3 分级缺陷明细表

#### P0（致命：破坏核心输入正确性、数据竞争崩溃、扩展被系统强杀）

| ID | 级别 | 验证状态 | 涉及文件 / 函数 / 行号 | 触发条件 | 根本原因 | 用户体验影响 |
|---|---|---|---|---|---|---|
| **P0-1** | P0 | **【已证实】** | `Packages/RimeKit/Sources/ObjC/irime_api.m` `replaceInputKeys` (`L420-440`)<br>`PartialWordCandidates.swift` (`L700, 712, 2127, 2146, 2381, 2393, 6067, 6086`)<br>`NineKeyTolerance.swift` (`L875, 923`)<br>`RimeContext.swift` (`L1310, 4625`) | 输入 4+ 字九键码并选定前段（`index >= 0`）或锁定音节后：停手 ≥150ms/280ms 触发 idle 影子/纠错波、或打开展开面板、或按退格解锁音节 | `replaceInputKeys` 内部执行 `RimeClearComposition` + `RimeSimulateKeySequence`（逐字符 `RimeProcessKey`），直接抹掉 C++ `Composition` 中已选定的 `kSelected` 前段与段锁（`tolerance` 恢复后甚至未调 `relockSegmentSpans`），同时把单次子查询放大为 $L$ 次整句翻译 | 已选好的前段在底层丢失、下一键/空格整句被错误重算或前缀丢失；后台队列被上百次重译塞满，点候选/锁拼音严重卡顿（共同根因 **RC-1**） |
| **P0-2** | P0 | **【已证实】** | `RimeContext.swift` `selectCandidateNow` (`L3437-3498`)<br>`PartialWordCandidates.swift` `enqueueTailKeysAndRecordSegment` (`L6853-6868`) | 输入 3–5+ 字九键码，点击（或空格选中）前排 `index == -4` 的分段短词候选（如 4 字选前 2/3 字） | `-4` 短词回放用 `replaceInputKeys` 截断尾巴使前缀直接满足 100% 消费并自动 commit 上屏 + `reset()`，再把 `tailKeys` 当全新组字异步重敲入队 | 前 2/3 字立即写死进宿主文档：按退格无法撤销选词退回拼音、点重输清不掉前段、整句不入 `userdb` 学习、中间闪现联想词；若此前已有原生已选前段还会将其抹掉（共同根因 **RC-2**） |
| **P0-3** | P0 | **【已证实】** | `LibrimeKit/librime.patch` `Table::Query` / `kQueryStateCacheGenBytes` (`L1760-1764, 2145-2153`)<br>`ScriptTranslator::enroll_cache_` (`L3302, 4243-4244`)<br>`KeyboardInputViewController.swift` `didReceiveMemoryWarning` (`L217-220`) | 在 iOS 键盘扩展内连续输入 ≥12 码长句、触发多读法影子与 24 变体容错查询 | `Table` 查询状态缓存硬编码 `24 MiB × 2 代 = 48 MiB` 载荷上限（加上 `unordered_map` 开销可达 55–65 MiB 脏堆内存），叠加 `enroll_cache_`（8192 桶）、`DictTierStore`（6–8 MiB）及 `WKWebView`，且 `didReceiveMemoryWarning` 被注释掉无任何释放路径 | 极易突破 iOS Keyboard Extension 48–70 MiB Jetsam 脏内存红线，导致打长句中途键盘闪退消失（共同根因 **RC-4**；具体机型崩溃阈值 **【需运行验证】**） |
| **P0-4** | P0 | **【已证实】** | `RimeContext.swift` `loadMoreCandidates` (`L8075, 8113, 8137`)<br>`RimeContext.swift` `candidateListLimit` (`L874, 8526-8527`) | 展开候选面板或停顿预取触发后台 `loadMoreCandidates` 期间，主线程同时发生 `suggestions` 更新或快照抓取 | `qizi.rime-engine` 后台闭包无锁直接读取 `@MainActor` 属性 `self.suggestions.count`（`L8113`），且跨线程无锁读写 `self.fetchedCandidateEndIndex` | Swift `Array` 引用计数缓冲区并发读写属未定义行为（Data Race），高并发下可触发 `EXC_BAD_ACCESS` 崩溃，分页游标也会错位 |
| **P0-5** | P0 | **【已证实】** | `KeyboardInputViewController.swift` `setupCombineRIMEInput` (`L1680, 1683`) | 开启“内嵌编码模式”（`enableEmbeddedInputMode == true`），且九键/26键分段选词后 `t9UserInputKey` / `inputText` 含中文字符（如 `"今天tian'qi"`） | `setMarkedText(_:selectedRange:)` 的 `NSRange` 使用 UTF-16 码元长度，代码却误传了 `t9UserInputKey.utf8.count`（1 个汉字 UTF-8 为 3 字节、UTF-16 为 1 码元，偏移直接越界 `2N`） | 传入越界 `selectedRange` 导致宿主输入框光标错乱或触发 `NSRangeException` 崩溃 |

---

#### P1（严重：高频交互无响应/吞键、段锁丢失、学习丢失、明显掉帧）

| ID | 级别 | 验证状态 | 涉及文件 / 函数 / 行号 | 触发条件 | 根本原因 | 用户体验影响 |
|---|---|---|---|---|---|---|
| **P1-1** | P1 | **【已证实】** | `RimeContext.swift` `selectTappedCandidate` (`L3309-3355`)<br>`CandidateWordsCollectionView.swift` (`L975-991`) | idle 影子波/续抓波刚刷新 `suggestions` 的瞬间，用户点击主条或展开快照中的 `-4`（短词/组合词如“符号栏”）或 `-3`（纠错词） | 换表重建了新 `UUID`，`id` 匹配失败；`text+index+subtitle` 恢复失败或落入展开快照分支时，直上屏兜底限定 `if tapped.index >= 0`，拒绝所有负下标影子/纠错候选 | 用户明确看到的候选词点击后被静默丢弃（“点候选词没反应，要点第二下”）（共同根因 **RC-2**） |
| **P1-2** | P1 | **【已证实】** | `EnginePipeline.swift` `applyPlainKeyRun` (`L1179-1182, 1191-1193`) | 用户先将当前输入全部通过边栏锁成拼音字母（如打 `26` 锁 `"an"`，此时输入串 `"an"` 全字母无数字），接着继续按下一个九键数字（如 `2`） | 守卫 `current.contains(isLowercase) && current.contains(isNumber)` 漏判“已全锁、尚无后续数字”状态，`coalescible` 为 `true` 调用 `Rime.shared.replaceInput("an2")` 调 `ctx->Clear()` 清空 `locked_spans_` | 用户刚锁好的首段音节在继续打字时瞬间解锁失效（如 `"an"` 被重拆成 `a'n`）（共同根因 **RC-3**） |
| **P1-3** | P1 | **【已证实】**（丢学习）/<br>**【合理怀疑】**（`0xdead10cc`） | `KeyboardInputViewController.swift` `viewWillDisappear` (`L143-160`), `deinit` (`L270-272`)<br>`RimeContext.swift` `scheduleDeferredUserDictionaryFlush` (`L2355-2392`) | 用户选词上屏后 2 秒内收起键盘 / 锁屏 / 切宿主 App | `build-262` 将上屏 `XK_F24` LevelDB 事务提交延迟到 2.0s 空闲定时器，但 `viewWillDisappear` 从未调用 `flushUserDictionary()` 或 `shutdownRIME()`；扩展挂起时既不刷盘，又持续持有 App Group 共享目录内 `t9.userdb/LOCK` 文件锁 | ① 最后一次选词后立即收起键盘，若进程被回收则 `userdb` 学习丢失；② 挂起持有 App Group 锁存在被 RunningBoard 以 `0xdead10cc` 强杀风险（共同根因 **RC-4**） |
| **P1-4** | P1 | **【已证实】** | `KeyboardInputViewController.swift` (`L126`)<br>`VoiceDictationController.swift` (`L22, 43, 112-120`)<br>`WebAudioCapture.swift` (`L62-79`)<br>`VoiceSettings.swift` (`L122-128`) | 任意用户每次弹出键盘（`viewWillAppear`） | `VoiceSettings.isEnabled` 默认 `true`，且 `VoiceDictationController.capture = WebAudioCapture()` 为非 lazy 属性；即使关掉语音开关，`VoiceDictationController.shared` 初始化时仍无条件在扩展内创建 `WKWebView` | 不使用语音的用户也白白承担扩展内 `WKWebView` 实例化延迟与数 MiB 常驻脏内存开销（共同根因 **RC-4**） |
| **P1-5** | P1 | **【已证实】** | `KeyboardToolbarView.swift` `combine` / `updateCandidateBar` (`L780-785, 898`)<br>`RimeContext.swift` `t9UserInputKey` (`L148-237`), `scheduleSingleShadowWave` (`L1519-1553`) | 首波 exact 候选非整音节全覆盖（如 `5483393684` 首波切分异于整音节），停手 150ms/280ms 后 idle 影子波/纠错波更新了 `suggestions` 首选 | `t9UserInputKey` 从 `suggestions` 动态派生读音，但异步影子合并只写 `suggestions`、不重发 `userInputKeyPublished`，而 `KeyboardToolbarView` 未订阅 `$suggestions` | 候选栏首选词已变成新读音词（如“旧的问题”），顶部拼音栏却一直停留在首波的旧切分拼音不更新（共同根因 **RC-3**） |
| **P1-6** | P1 | **【已证实】** | `EnginePipeline.swift` (`L661-700, 883-912`)<br>`RimeContext.swift` `alignEngineHighlightToDisplayFirst` (`L7610-7647, 9550-9560`) | ≥7 码且前 10 无高质量全覆盖句的按键（触发 `build-282` 首波同步补位），以及每波 `syncContext` 收尾对齐高亮 | ① `build-282` 在首波快照内同步跑至多 2 读法锁段 + 1 次尾字 `replaceInputKeys` 逐键重译；② 后台队列通过 `semaphore.wait()` 死等主线程跑完 12 层重排 + 主线程同步调 `Rime` 循环发 `XK_Down` 移高亮 | 中速打字或句尾停顿键首波延迟陡增；主线程与后台引擎队列互相串行锁死，无法流水线并行 |
| **P1-7** | P1 | **【已证实】** | `RimeContext.swift` `remainingInputOffset` (`L4792-4820`), `committedPrefixText` (`L4877-4890`), `EnginePipeline.swift` (`L1187-1190, 1215-1234`) | 分段选词选中的前段候选包含小写英文字母、数字或扩展区汉字（如 `"iPhone"`、`"3D"`、Emoji、CJK 扩展 B+） | Swift 不读引擎 `Composition` 真实分段游标，靠倒扫 `ch.isNumber \|\| ch.isLowercase \|\| ch == " "` 推断剩余码长，且 `applyPlainKeyRun` 仅按 `U+4E00..9FFF` / `3400..4DBF` 判是否存在已选分段 | 已选前段尾部的字母/数字被误判为未翻译输入码，导致偏移算错、前段被 `replaceInput` 抹掉或重复重敲（共同根因 **RC-3**） |
| **P1-8** | P1 | **【已证实】** | `RareCharFilter.swift` `DictTierStore` (`L607-659`)<br>`PartialWordCandidates.swift` (`L6211`) | 键盘冷启动后立即快速打字并点开展开面板（触发 `captureTailCompletionShadow`） | 冷启动首查在 `.utility` 低优线程异步解码 3.8MB 分级表（完成前全部 fail-open 当 A 档）；随后 `.userInteractive` 引擎队列调 `preloadSynchronouslyForEvaluation()` 用 `Thread.sleep(0.05)` 轮询苦等 `.utility` 线程 | ① 冷启动前几键候选分级排序与稳定态不一致；② 发生 `.userInteractive` 等 `.utility` 的优先级反转，卡住整个引擎队列 |

---

#### P2（中等：特定交互错乱、单波重复渲染、缓存失配、版本/配置漂移）

| ID | 级别 | 验证状态 | 涉及文件 / 函数 / 行号 | 触发条件 | 根本原因 | 用户体验影响 |
|---|---|---|---|---|---|---|
| **P2-1** | P2 | **【已证实】** | `EnginePipeline.swift` (`L63`)<br>`RimeContext.swift` (`L76, 94-104`)<br>`KeyboardInputViewController.swift` (`L603`)<br>`irime_api.m` (`L6, 328`) | 宿主切换输入框或系统重建 `KeyboardInputViewController` 实例 | `EnginePipelineState.shared` 与 `Rime.shared` 为进程级单例，但 `RimeContext` 及其 `inputState` 为 VC 实例级；且 `irime_api.m` 的 `static id notificationDelegate` 强引用旧 `RimeContext` | 新 VC 的 `inputState.generation` 从 0 重新计数，低于单例残留的 `inputGeneration` / `lastAppliedInputKeys`；旧 `RimeContext` 内存泄漏至下次 `startNow` |
| **P2-2** | P2 | **【已证实】** | `RimeContext.swift` `selectCandidatePinyin` (`L344, 4618-4628`)<br>`KeyboardInputViewController.swift` (`L814-823`) | 用户通过左边栏连续锁定 2 个及以上音节（如先锁 `hou` 再锁 `xuan`），然后按退格键 | `selectCandidatePinyin` 仅保存最后 1 次锁定的元组，回退第 2 段后即置 `nil`（且回退本身误用 `replaceInputKeys`） | 第 1 个锁定段无法退格恢复回九键数字，只能按 26 键字母逐个删掉重打 |
| **P2-3** | P2 | **【已证实】** | `CandidateBarView.swift` `refreshPinyinRailIfExpanded` (`L706-723`) | 展开面板下输入含重复读音的词句（如 `是不是` `74428744`），锁定首段 `shi` 后推进到第 3 段 | 用 `Set(t9LockedSyllables).contains(syllable)` 按音节字符串而非段序号判断当前待选音节是否已锁定 | 第 3 段尚未锁定的候选音节 `shi` 被错误渲染为高亮圆点“已锁定”状态 |
| **P2-4** | P2 | **【已证实】** | `RimeContext.swift` `scheduleSingleShadowWave` (`L1518-1553`) | 停手触发单波影子且 `partial`、`fullParse`、`tolerance` 同时有命中 | 主段内依次调用三个合并函数，每个函数内部各自写 `self.suggestions = ...` 并调 `alignEngineHighlightToDisplayFirst()` | 宣称“单波一次发布”，实际单次主段内最多连发 3 次 `@Published suggestions` 通知、连算 3 次全表签名、主线程连调 3 轮引擎移高亮 |
| **P2-5** | P2 | **【已证实】** | `RimeContext.swift` (`L3741-3761, 3801-3809`)<br>`EnginePipeline.swift` (`L877-883`)<br>`PartialWordCandidates.swift` (`L1764-1768`) | 长串输入在选词前已写入 `fullParseShadowCache` 或 `fullParseShadowNegativeCache`，随后用户原生分段选定首词 | 缓存键仅用 `fullKeys`（分段选词前后 `fullKeys` 不变），且 `selectCandidateNow` 先跑 `syncContext()` 查缓存、后跑 `recordSegmentSelection()` 清缓存 | 分段选词后的首帧快照误命中选词前的整串正/负缓存，导致剩余段的首波 `firstWaveFillPlan` 同步补位被错误跳过 |
| **P2-6** | P2 | **【已证实】** | `librimeFramework.sh` (`L16`)<br>`LanguageModel.swift` (`L105-111`)<br>`LibrimeKit/librime.patch` (`L4159, 4858-4888`) | 构建打包与运行九键输入方案 | ① `librimeFramework.sh` 仍拉取 `v0.5.4-octagram`，落后于 `LibrimeKit` `v0.5.5-octagram` 及 `main` HEAD `41b6c2a`（C++ 层假完整候选跳过）；② `LanguageModel.swift` 写入 `translator/max_sentences: 20`，但 `LibrimeKit` C++ 硬编码 `kSentenceCandidates = 10` 未实现该配置项 | ① C++ 假完整候选未在引擎层跳过，挤占 iOS 首抓 32 条定长窗口名额；② 预期的 20 条整句上限从未生效，实际仍封顶 10 条 |
| **P2-7** | P2 | **【已证实】** | `CandidateWordsCollectionView.swift` (`L843, 870`)<br>`ChineseNineGridKeyboard.swift` (`L45, 51, 169, 182, 188`) | 键盘快速收起/再弹出（`viewWillSetupKeyboard` 销毁旧 `KeyboardRootView`）时恰有 `setCollectionViewLayout` 完成回调或 `DispatchQueue.main` 异步队列消息待执行 | 异步闭包捕获 `[unowned self]` 而非 `[weak self]` | 视图销毁窗口期若异步回调晚到一拍，直接触发 Swift `unowned` 悬垂引用 `SIGABRT` 闪退 |

---

#### P3（轻微 / 边界隐患：罕见路径崩溃面、僵尸段锁、遗留冗余代码）

| ID | 级别 | 验证状态 | 涉及文件 / 函数 / 行号 | 触发条件 | 根本原因 | 用户体验影响 |
|---|---|---|---|---|---|---|
| **P3-1** | P3 | **【已证实】** | `LibrimeKit/librime.patch` `Context::ValidLockedSpans` (`L1465-1532`) | 用户锁段（如 `[0,3) = "jin"`），不走 `Clear()` 而通过普通退格删到 `"ji"` 后再重敲 `"n"` | `Context::PopInput` / `DeleteInput` 未清理已失效的 `locked_spans_` 条目，`ValidLockedSpans()` 仅做惰性子串比对 | 重敲凑回相同字母串时，早先已被退格打破的旧段锁会“僵尸复活” |
| **P3-2** | P3 | **【已证实】** | `Packages/RimeKit/Sources/ObjC/irime_api.m` `getContext:` (`L672-681`), `processKey:` (`L408`) | ① 自定义方案启用 `select_labels` 但某页候选数少于 `page_size` 或某项为 `NULL`；② 传入空串给 `processKey:` | ① 循环按 `ctx.menu.page_size` 读 `ctx.select_labels[i]` 未判空即 `@(label_str)`；② `const char *code = [keyCode UTF8String][0]` 类型写错（把 `char` 赋给 `const char *` 再强转 `int`） | ① 非空 `select_labels` 含空指针时抛 ObjC 异常崩溃；② 编译器类型隐患与非 ASCII 符号负值扩展 |
| **P3-3** | P3 | **【已证实】** | `EnginePipeline.swift` `capturePrefixCandidateShadow` (`L935-976`) | 用户乱按超长九键串致使引擎完整串 0 候选 | 在按键快照内同步执行两次 `replaceInputKeys`（前缀逐键重敲 + 全串逐键重敲恢复）且日志在每次按键都打 `Logger.statistics.error/info` | 乱按长串时每多按一键都在后台串行队列跑数十次无效翻译 |
| **P3-4** | P3 | **【已证实】** | `SbxlmKeyboard/*`<br>`Packages/RimeKit` vs `LibrimeKit/Sources/ObjC` | 仓库维护与双仓演进 | ① `SbxlmKeyboard` 目录仍在仓库但不在 `project.pbxproj` NativeTarget 中；② `Packages/RimeKit/Sources/ObjC/irime_api.m`（950行）与 `LibrimeKit/Sources/ObjC/irime_api.m`（649行）双份分叉维护 | 极易改了一边漏改另一边，增加认知与维护负担 |

---

## 6. 需确认或真机运行验证事项清单

以下事项无法仅凭静态源码 100% 定量，需你在真机或外部环境协助确认：

1. **外部 `qizi-harness`（Linux 模拟器）的引擎基线确认**：`TestRecorder.swift` 多处引用外部 `qizi-harness` 与 `consistency/compare.py`。请确认 Linux 模拟器链接的 `librime` 是否已包含 `LibrimeKit` HEAD `41b6c2a`（假完整跳过）以及 `translator/max_sentences` C++ 补丁？若是，当前 iOS 线上包（`v0.5.4-octagram`）与 Linux 模拟器的首抓池已经存在确定性分歧。
2. **真机扩展 `phys_footprint` 内存水位实测（验证 P0-3 / P1-4）**：使用 Xcode Debug Gauges 或 Instruments Allocations Attach 到真机 `HamsterKeyboard` 进程，观测：① 刚弹出键盘（含 `WKWebView` 预热与 `DictTierStore` 解码完）；② 连续输入两句 18–24 码九键长句并触发纠错/展开面板后的峰值 `Memory (phys_footprint)`，确认 C++ `Table::query_state_cache_`（双代 48 MiB 上限）实际吃掉了多少脏内存、距离宿主设备 Jetsam 阈值还剩多少余量。
3. **真机后台崩溃日志（`.ips`）核查（验证 P0-3 / P1-3 / P0-4）**：在 iOS「设置 → 隐私与安全性 → 分析与改进 → 分析数据」中检索 `HamsterKeyboard-*.ips`（以及 `JetsamEvent-*.ips`），确认近期是否有：
   - `termination: 0xdead10cc`（验证挂起持有 `t9.userdb/LOCK` 是否仍触发查杀）；
   - Jetsam `per-process-limit` 内存强杀记录；
   - `CandidateWordsCollectionView` / `RimeContext.loadMoreCandidates` 相关的 `EXC_BAD_ACCESS` 或 `unowned` `SIGABRT` 栈。
4. **选词交互产品预期确认（为第 2 阶段架构收敛定锚）**：当用户输入 4 字九键码并点选候选栏中的 2 字或 3 字前缀短词时，你的目标交互是否应与微信输入法/iOS 原生拼音完全一致——即**所有前缀选词统一保留在组字区（不提前写死进宿主文档），支持按退格键逐段反悔退回拼音、支持重输键一键全清、并在整句选完时一次性上屏并记入整句用户词典**？

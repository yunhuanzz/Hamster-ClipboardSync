# QIZI_T9_CORE_SPEC.md

> **文档状态**：Wave 2 正式定稿规范（`Hamster-ClipboardSync` 分支 `qizi-phase01`）  
> **源码落位**：`Core/QiziT9Core/`（同仓双端共享 C++17 核心，零跨仓发版摩擦）  
> **适用范围**：九键（`t9`）解码、排序、用户学习与统一单组字态状态机

---

## 一、总体架构、路由边界与旧架构冻结项

### 1. 双端同源拓扑与路由边界

| 模块 / 路径 | 职责与技术约束 |
| :--- | :--- |
| **`Core/QiziT9Core/`** | 纯 C++17 核心静态库（无 Apple/Objective-C 依赖），通过 `CMakeLists.txt` 供 Linux `Tools/qizi-eval/` 直接编译，同时通过本地 SwiftPM C++ Target / Xcode Static Lib 接入 iOS `HamsterKeyboardKit`。 |
| **键盘路由层（Swift）** | **严格按输入布局二选一**：仅九键（`t9`）路由至 `QiziT9Core`；26 键拼音与 OpenCC 繁简转换**完全保留在 `librime`**，互不干扰。 |
| **瘦桥接层（`.mm` / C ABI）** | iOS 侧仅负责转发按键事件与渲染 `SessionSnapshot`，**彻底淘汰旧 Swift 6,870 行影子重放与 5 遍重排**；严禁在 Swift 侧维护第二份拼音串、影子段栈或做二次候选重排。 |

### 2. 并发、内存与文件锁红线

- **全局零互斥锁**：只读资源 `EngineResources`（`mmap` 词库 + 8-bit 量化 KenLM）加载后完全不可变，多线程无锁共享；`CompositionSession` 单线程独占，每次动作同步返回不可变 `SessionSnapshot`。
- **单波同步快照 + `revision_id` 版本锁**：每次按键在预算内同步产出完整首屏快照；展开分页调用 `FetchCandidates(revision_id, offset, limit)` 严格校验 `revision_id`，过期请求直接返回空，根治多波候选跳变与展开上屏卡空白。
- **Jetsam 内存红线**：`.qdict` 与 `.klm` 全部只读 `mmap`（不占进程堆内存）；单会话增量 Lattice 与缓存硬上限 $\le 2\text{ MiB}$；提供 `TrimMemory()` 对接 `didReceiveMemoryWarning()`。
- **零常驻文件锁（根治 `0xdead10cc`）**：内存 `UserDB` 运行期绝不持有任何磁盘文件句柄或 `LOCK` 文件；仅在 `FlushAndCloseUserDB()`（如 `viewWillDisappear`）时短开短关执行原子 rename 写盘并立刻释放全部 fd。
- **UTF-16 偏移由 C++ 预计算**：内部统一 UTF-8，`PreeditView` 同步产出每个分段的 `utf16_offset` / `utf16_length`，杜绝 `setMarkedText` 越界。

### 3. 架构排除项（严禁在旧 `librime` 架构上返工）

以下能力受限于 `librime` + `Octagram` 的底层数据结构与流式候选模型，严格冻结于旧架构之外，统一由本规范定义的 `QiziT9Core` 一次性根治：

- 严禁在 `librime` `speller/algebra` 中硬塞九键 1-edit 邻键/漏键展开规则（会导致音节组合指数爆炸并触发 Jetsam OOM）。
- 严禁通过放宽旧架构 `beam` / `max_homophones` 来挽救 C/D 组长句召回（缺乏增量 Lattice 缓存只会加剧卡顿与空白）。
- 严禁为 `Octagram` 手工打散点权重补丁解决切分倒挂与语气词语境排序（交由量化 KenLM + `UnifiedRanker` 统一解决）。
- 严禁在 `librime` `script_translator` 中魔改近似句折叠、Core/Fallback 双层隔离或首段前缀词保底槽位。
- 严禁在 `librime` 内硬补上屏反学习事务（`F141` `supported=False`）与中英混输前缀隔离状态机（`F111` 崩溃）。

---

## 二、核心 C++17 接口契约（`Core/QiziT9Core/include/qizi_t9_core.h`）

```cpp
#pragma once

#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace qizi::t9 {

// ---------------------------------------------------------------------------
// 1. 模糊音、1-Edit 容错与排序权重配置（运行期热切换，零词库重编译）
// ---------------------------------------------------------------------------
enum FuzzyFlags : uint32_t {
  kFuzzyNone   = 0,
  kFuzzyZ_Zh   = 1u << 0,
  kFuzzyC_Ch   = 1u << 1,
  kFuzzyS_Sh   = 1u << 2,
  kFuzzyN_L    = 1u << 3,
  kFuzzyF_H    = 1u << 4,
  kFuzzyAn_Ang = 1u << 5,
  kFuzzyEn_Eng = 1u << 6,
  kFuzzyIn_Ing = 1u << 7,
  kFuzzyR_L    = 1u << 8,
};

enum class UserDbMode : uint8_t {
  kReadWrite        = 0,  // 生产环境与 F 组交互学习评测
  kReadOnlyIsolated = 1,  // qizi-eval A–E 组无状态解码基准默认模式（零跨用例污染）
};

struct TypoConfig {
  bool enable_1edit_adj_sub       = true;   // 3x3 九宫格物理上下左右邻键替换
  bool enable_1edit_omission      = true;   // 单键漏敲容错
  uint8_t min_syllables_per_edit  = 4;      // 每 4–6 个音节最多允许 1 次编辑容错
  bool forbid_consecutive_edits   = true;   // 严禁连续两键容错
  float trigger_exact_score_floor = -18.0f; // 0-edit 低于该阈值或无合法句时才允许 1-edit 跃居 Top-1
};

struct RankerWeights {
  float w_lm             = 1.00f;  // KenLM 3-gram 对数概率权重
  float w_lex            = 0.85f;  // Core Dict 静态词频权重
  float w_user           = 1.20f;  // UserDB 饱和衰减增益
  float w_word_count_pen = 1.65f;  // 切分字数/词数先验惩罚（杜绝碎字拆音节）
  float w_fuzzy_pen      = 2.60f;  // 模糊音路径惩罚（保证精确音严格高于模糊音）
  float w_1edit_pen      = 3.40f;  // 1-edit 邻键/漏键容错惩罚
  float w_abbrev_pen     = 1.80f;  // 声母简拼惩罚
  float w_context_bias   = 0.65f;  // 外部左上文偏置（纯基准评测时置 0）
  float exact_core_bonus = 0.90f;  // Core Dict 精确满覆盖单词奖励
};

struct EngineConfig {
  uint32_t fuzzy_flags            = kFuzzyNone;
  UserDbMode user_db_mode         = UserDbMode::kReadWrite;
  bool enable_context_bias        = true;
  bool enable_user_learning       = true;
  uint16_t min_homophones_per_syl = 8;     // 单音节节点保留 >= 8 高频同音字
  uint16_t beam_width_short       = 16;    // 短中码段活跃 Beam 宽度
  uint16_t beam_width_long        = 24;    // 长码段 (>= 15 键) 活跃 Beam 宽度
  uint16_t max_syllables_span     = 6;     // 单词最大音节跨度
  uint32_t soft_budget_us         = 15000; // 15 ms 软预算：超时关闭 1-edit 扩展并收窄次优 Beam
  uint32_t hard_cutoff_us         = 25000; // 25 ms 硬熔断：立即中止扩展并返回当前最优
  TypoConfig typo{};
  RankerWeights weights{};
};

// ---------------------------------------------------------------------------
// 2. 不可变共享只读资源 + 事务型内存 UserDB 句柄
// ---------------------------------------------------------------------------
struct ResourcePaths {
  std::string core_dict_path;      // qizi_core.qdict (mmap)
  std::string fallback_dict_path;  // qizi_fallback.qdict (mmap，物理硬隔离)
  std::string kenlm_path;          // qizi_chat.klm (8-bit quantized trie, mmap)
  std::string user_db_path;        // 可选持久化路径，仅 Load/Flush 短开短关
};

class EngineResources {
 public:
  static std::shared_ptr<EngineResources> Load(const ResourcePaths& paths,
                                               std::string* error_out);
  ~EngineResources();

  // iOS viewWillDisappear / 退后台时调用：原子 rename 写盘并立即关闭全部 fd
  bool FlushAndCloseUserDB(std::string* error_out = nullptr);
  // 响应 didReceiveMemoryWarning：释放可重建临时缓存，保留只读 mmap 映射
  void TrimMemory();
};

// ---------------------------------------------------------------------------
// 3. 快照与候选结构（Swift UI 与 qizi-eval 唯一事实数据源）
// ---------------------------------------------------------------------------
enum class InputState : uint8_t {
  kIdle = 0,
  kShortCode,       // 态 1：短码态
  kPhrase,          // 态 2：词组态
  kSentence,        // 态 3：整句态
  kLockedOrFuzzy,   // 态 4：锁定 / 容错态
};

enum class CandidateBucket : uint8_t {
  kBucket0_PrimaryFull   = 0,  // 首选满覆盖（精确核心词 / Top-1 整句）
  kBucket1_AltFull       = 1,  // 多样化满覆盖备选（同骨架 Top-5 <= 2 槽）
  kBucket2_PrefixAnchor  = 2,  // 首段及分段 Core 前缀锚点词（含 Top-10 保底槽）
  kBucket3_FuzzyOrTypo   = 3,  // 模糊音 / 1-edit 邻键或漏键容错候选
  kBucket4_FallbackRare  = 4,  // Fallback 生僻字/冷门专名（严禁参与常规整句 Beam）
};

struct Candidate {
  uint32_t cand_id          = 0;
  std::string text;                 // UTF-8 文本
  std::string display_pinyin;       // 对应可读拼音（调试与评测用）
  uint16_t digit_start      = 0;    // 覆盖 raw_keys_ 起始下标（== cursor_）
  uint16_t digit_end        = 0;    // 覆盖 raw_keys_ 结束下标（exclusive）
  uint16_t char_count       = 0;    // Unicode 字符数
  CandidateBucket bucket    = CandidateBucket::kBucket1_AltFull;
  float total_score         = 0.0f;
  bool is_full_cover        = false; // digit_end == raw_keys_.size()
  bool is_fallback          = false;
  bool used_fuzzy           = false;
  bool used_1edit           = false;
  bool is_prefix_guaranteed = false; // 标记该候选由首段前缀保底槽位注入
};

struct SyllableChip {
  uint16_t syllable_id = 0;
  std::string text;                 // 如 "xing"
  uint16_t digit_start = 0;
  uint16_t digit_end   = 0;
  bool is_locked       = false;     // 严格按 (digit_start, syllable_id) 判定高亮
};

struct PreeditSegment {
  std::string text;                 // literalPrefix / 已选中文段 / 待解码拼音尾串
  uint16_t digit_start      = 0;
  uint16_t digit_end        = 0;
  uint16_t utf16_offset     = 0;    // 预计算 UTF-16 起始偏移
  uint16_t utf16_length     = 0;    // 预计算 UTF-16 长度
  bool is_literal_prefix    = false; // true=混输冻结前缀（如 "v1"）
  bool is_confirmed_hanzi   = false; // true=组字区已选段（如 "今天"）
};

struct PreeditView {
  std::string full_text;            // 完整展示串（如 "v1上线" 或 "今天tian'qi"）
  uint32_t full_utf16_len  = 0;
  uint32_t caret_utf16_pos = 0;
  std::vector<PreeditSegment> segments;
  bool clear_marked_text   = false; // Reset / Commit 时必为 true
};

enum class ActionEffect : uint8_t {
  kNone = 0,
  kUpdated,                // 组字区与候选已更新
  kCommitted,              // 整句上屏并回到 kIdle（可立即 UndoLastCommit）
  kUndoCommitted,          // 撤销刚上屏整句，要求宿主回删 undo_delete_utf16_len 并恢复 Preedit
  kPassThroughBackspace,   // 无活跃组字且无可撤销上屏记录，交还宿主删字
};

struct SessionSnapshot {
  uint64_t revision_id           = 0;
  ActionEffect effect            = ActionEffect::kNone;
  InputState state               = InputState::kIdle;
  PreeditView preedit;
  std::string commit_text;            // 仅 effect == kCommitted 时非空
  uint32_t undo_delete_utf16_len = 0; // 仅 effect == kUndoCommitted 时非零
  bool userdb_rolled_back        = false; // 供 F141 单测校验原子反学习是否生效
  std::vector<SyllableChip> left_syllables;
  std::vector<Candidate> top_candidates;  // 默认首屏前 24 条（含 Top-10 前缀保底槽）
  uint32_t total_candidates      = 0;
  uint32_t decode_cost_us        = 0;
  bool hit_soft_budget           = false;
  bool hit_hard_cutoff           = false;
};

// ---------------------------------------------------------------------------
// 4. 统一单组字态会话（每输入框 / 评测用例独立实例）
// ---------------------------------------------------------------------------
class CompositionSession {
 public:
  CompositionSession(std::shared_ptr<EngineResources> resources,
                     EngineConfig config);
  ~CompositionSession();

  void UpdateConfig(const EngineConfig& config);
  void SetExternalContext(std::string_view utf8_left_context); // 最多保留尾部 8 字
  void ClearUndoHistory(); // 光标移动 / 切换输入框 / 输入标点时调用

  // 核心交互动作（全部同步返回最新不可变快照）
  SessionSnapshot PushDigit(char digit);             // T9 键 '2'..'9'
  SessionSnapshot PushLiteralChar(char ascii_char);  // ASCII 字母/数字混输前缀（如 'v','1'）
  SessionSnapshot PushSeparator();                   // 分词符 '\''
  SessionSnapshot SelectCandidate(uint32_t cand_id, uint64_t revision_id);
  SessionSnapshot ToggleSyllableLock(uint16_t digit_start, uint16_t syllable_id);
  SessionSnapshot Backspace();                       // 统一处理：撤销段 / 删尾键 / 触发 UndoLastCommit / 透传
  SessionSnapshot UndoLastCommit();                  // 显式上屏撤销 + UserDB 原子回滚（F141）
  SessionSnapshot Reset();                           // 彻底清零全部会话状态与缓存（零跨用例残留）
  SessionSnapshot ForceCommit();                     // 回车/标点强制上屏当前最优

  // 无竞态分页（revision_id 不匹配时返回空）
  std::vector<Candidate> FetchCandidates(uint64_t revision_id,
                                         uint32_t offset,
                                         uint32_t limit) const;

  // 诊断与单测校验接口
  bool CanUndoLastCommit() const;
  std::string DumpDebugTrace() const;
};

}  // namespace qizi::t9
```

---

## 三、`CompositionSession` 统一单组字态状态机

### 1. 单一事实来源字段

会话状态严格由以下 7 个互锁字段唯一定义，不保留任何影子副本：

| 字段 | 类型 | 语义与不变量 |
| :--- | :--- | :--- |
| `literal_prefix_` | `std::string` | 混输冻结前缀（如 `v1`）。仅当 `raw_keys_` 为空或显式进入字母混输时追加，**绝不送入 T9 解码器**；最终上屏时拼在最前面。 |
| `raw_keys_` | `std::string` | 纯 T9 按键序列（`'2'..'9'` 与 `'\''`），长度 $N$。 |
| `locked_segments_` | `std::vector<ConfirmedSeg>` | 组字区内已选定的中文分段栈。每段含 `{digit_start, digit_end, text, syllable_ids}`，严格连续覆盖 `[0, cursor_)`。 |
| `cursor_` | `uint16_t` | 未选尾串起始下标：`locked_segments_.empty() ? 0 : locked_segments_.back().digit_end`。 |
| `keys_pushed_since_last_lock_` | `uint16_t` | 自最近一次部分选词锁段以来新追加的 T9 按键计数。部分选词成功时清零，`PushDigit`/`PushSeparator` 时加 1。 |
| `syllable_locks_` | `std::vector<SyllableLock>` | 左栏手动锁定的音节区间 `{digit_start, digit_end, syllable_id}`，恒满足 `digit_start >= cursor_`。 |
| `last_commit_record_` | `std::optional<CommitUndoRecord>` | 记录上一次满覆盖上屏前的完整状态快照、`committed_utf16_len` 与 `userdb_tx_id`，用于即时撤销与原子反学习。 |

### 2. 全动作状态转移规则（含「选短词留键盘 + 立刻退格回拼音」）

| 动作 | 触发条件 | 状态转移语义 |
| :--- | :--- | :--- |
| **`PushLiteralChar(ch)`** | 任意态 | 清空 `last_commit_record_`；若 `raw_keys_` 为空，直接追加到 `literal_prefix_` 并保持 T9 解码缓冲洁净（解决 `F111` `v1` + `742649426` 混输）。 |
| **`PushDigit(d)` / `PushSeparator()`** | 任意态 | 清空 `last_commit_record_`；`raw_keys_.push_back(d)`；`keys_pushed_since_last_lock_++`；保留 `literal_prefix_`、`locked_segments_` 与 `syllable_locks_`；仅在 `[cursor_, N)` 增量扩展 Lattice 并重排。 |
| **`SelectCandidate(id)`（部分覆盖）** | `cand.digit_end < N` | 将候选压入 `locked_segments_`（**留在键盘组字区内，不上屏**，内嵌编辑模式由 UI 依据 `PreeditView` 独立同步 `markedText`）；更新 `cursor_ = cand.digit_end`；**重置 `keys_pushed_since_last_lock_ = 0`**；清理落入 `[0, cursor_)` 的 `syllable_locks_`；以 `concat(locked_segments_)` 为 KenLM 左上文立即重解码剩余尾串 `[cursor_, N)`；不写 UserDB。 |
| **`SelectCandidate(id)`（满覆盖）** | `cand.digit_end == N` | 保存上屏前完整状态到 `last_commit_record_`；拼接 `commit_text = literal_prefix_ + concat(locked_segments_) + cand.text`；若 `user_db_mode == kReadWrite && enable_user_learning`，将纯中文部分（不含 `literal_prefix_`）作为单笔事务写入内存 UserDB 并记录 `userdb_tx_id`；清空活跃组字区（保留 `last_commit_record_`）；返回 `effect = kCommitted`, `clear_marked_text = true`。 |
| **`Backspace()`（分支 1：撤销已选段回拼音）** | `!raw_keys_.empty()` 且 `!locked_segments_.empty()` 且 `keys_pushed_since_last_lock_ == 0` | **弹出栈顶 `ConfirmedSeg`**：恢复 `cursor_ = popped.digit_start`，**`raw_keys_` 长度与内容保持 100% 恒等**，立即以原拼音尾串重解码 `[cursor_, N)`。例：打出「今天天气」并选完「今天」后立刻按退格，「今天」撤销回拼音，末尾「天气」的键码不被删除；连续锁选 $k$ 段后连续退格严格按 $k \to k-1 \to \dots \to 0$ LIFO 逐段解锁。 |
| **`Backspace()`（分支 2：删尾键）** | `!raw_keys_.empty()` 且（`locked_segments_.empty()` 或 `keys_pushed_since_last_lock_ > 0`） | 弹出 `raw_keys_.back()`；若 `keys_pushed_since_last_lock_ > 0` 则减 1；裁剪越界的 `syllable_locks_`；增量回退 Lattice 末层并重排。 |
| **`Backspace()`（分支 3：上屏后撤销）** | `raw_keys_.empty()` 且 `literal_prefix_.empty()` 且 `last_commit_record_.has_value()` | 自动转调 `UndoLastCommit()`。 |
| **`Backspace()`（分支 4：删混输前缀 / 透传）** | `raw_keys_.empty()` 且无 `last_commit_record_` | 若 `!literal_prefix_.empty()` 则弹出 `literal_prefix_.back()` 返回 `kUpdated`；否则返回 `kPassThroughBackspace`。 |
| **`UndoLastCommit()`** | `last_commit_record_.has_value()` | 若 `userdb_tx_id != 0`，立即调用 `UserDB::RollbackTx(userdb_tx_id)` **原子回滚词频增量**（置 `userdb_rolled_back = true`）；完整恢复上屏前的 `literal_prefix_`、`raw_keys_`、`locked_segments_`、`cursor_`、`syllable_locks_` 并重解码；清空 `last_commit_record_`；返回 `effect = kUndoCommitted` 与 `undo_delete_utf16_len`。 |
| **`Reset()`** | 任意态 | **彻底清零全部会话状态与内部缓存**：清空 `literal_prefix_`、`raw_keys_`、`locked_segments_`、`cursor_ = 0`、`keys_pushed_since_last_lock_ = 0`、`syllable_locks_`、`last_commit_record_`、增量 Lattice DAG 缓存、候选分页快照缓存与 KenLM 局部状态缓存，置 `clear_marked_text = true`。 |

### 3. 7 条强制状态机不变量（全量映射为 C++ 单测）

1. **混输前缀隔离不变量（`F111`）**：输入 ASCII 前缀（如 `v1`）后接纯 T9 码（`742649426`），`v1` 冻结在 `literal_prefix_`，仅纯 T9 尾串进入解码器，`top_candidates` 非空且召回 `上线`。
2. **首段前缀词必达不变量（`F001` / `F043`）**：活跃 T9 码覆盖 $\ge 2$ 音节且首段存在合法 `Core Dict` 词（如 `今天`、`现在`）时，Top-10 必包含该前缀词，不受整句候选挤出。
3. **部分选词保留尾部不变量（`F001`）**：选中前缀词后压入 `locked_segments_` 留在键盘组字区，未消耗尾部键码无损保留并立即触发重解码，禁止提前上屏或丢弃尾部。
4. **部分选词退格原子解锁不变量（`F043`）**：锁选前缀词后立即退格，原子弹出最近一段 `locked_segments_` 并恢复锁选前拼音与候选态，绝不删除尾部原始键码。
5. **多段锁选 LIFO 回退不变量**：连续锁选 $k$ 段后连续退格严格按 $k \to k-1 \to \dots \to 0$ 逐段解锁，任意中间态的 `raw_keys_` 总序列保持恒等。
6. **上屏后退格原子撤销与反学习不变量（`F141`）**：误选上屏（如原 Top-1 `你好`，误选 `你敢`）后在未输新键前退格，经 `UndoLastCommit()` 恢复上屏前组字态并原子回滚本次 UserDB 词频增量，重打原码时原 Top-1（`你好`）不受污染。
7. **全状态彻底清零不变量**：调用 `Reset()` 后全部 7 个状态字段、`markedText`、增量 Lattice 与候选快照缓存 100% 归零，零跨用例脏状态残留。

---

## 四、二进制词库（`.qdict`）与无文件锁事务型 UserDB

### 1. Core / Fallback 物理双层硬隔离

- **`qizi_core.qdict`（唯一参与常规整句解码）**：收录精校高频核心词与一级常用字，唯一允许进入多词整句 Beam Search 与前缀锚点词召回。
- **`qizi_fallback.qdict`（严禁参与常规整句 Beam 竞争）**：收录生僻字、地名、机构简称与长尾专名；**仅在以下两种场景被只读查询**：
  1. 单音节精确跨度匹配（结果归入 `Bucket 4` 沉底或翻页透出）；
  2. 整个未选尾串 `[cursor_, N)` 在 `Core Dict` 无精确满覆盖词且无高分合法整句时的精确专名兜底（结果归入 `Bucket 4`）。

### 2. `.qdict` 零拷贝 `mmap` 二进制布局（64 字节对齐，小端序）

| 段名 | 对齐 / 估算体积 | 精确布局与访问特性 |
| :--- | :--- | :--- |
| **`QDictHeader`** | 64 B | `char magic[4] = "QZTD"`、`uint16_t version`、`uint16_t dict_kind` (`0=Core, 1=Fallback`)、`uint32_t flags`、`uint32_t entry_count`、`uint32_t trie_node_count`、`uint32_t crc32`、其余各段 `uint64_t offset / size`。 |
| **`SyllableTable`** | ~8 KB | 固定 ~412 个普通话标准音节元数据：`SyllableId (uint16_t)`、`char pinyin[8]`、`char t9_digits[8]`、`uint8_t t9_len`、`uint8_t initial_digit`、`uint32_t fuzzy_mask`。 |
| **`SyllableTrie`** | ~2.5 MB | 以 `uint16_t SyllableId` 为边标签的扁平压缩 Trie（Double-Array Trie 或排序子节点数组）。命中叶节点直接返回 `PostingRange{uint32_t start, uint16_t count}`。 |
| **`PostingTable`** | ~3.0 MB | 按**静态对数词频严格降序**预排的定长 `WordEntry`（12 B：`uint32_t str_offset`, `uint16_t str_len`, `int16_t logp_q8`, `uint16_t flags`, `uint16_t meta`）。解码单音节取前 $K \ge 8$ 条或词节点取前 $K$ 条均为 $O(1)$ 切片。 |
| **`ShortCodeIndex`** | ~0.6 MB | 仅 `Core Dict` 包含：2–4 键高频短码表（按 T9 数字串哈希/二分索引），直指 Top-12 高频 `PostingTable` 下标，专供 `kShortCode` 态零遍历命中。 |
| **`StringPool`** | ~2.5 MB | 紧致拼接的 UTF-8 字节池，通过 `(str_offset, str_len)` 构造 `std::string_view`，全路径零堆内存拷贝。 |

### 3. 无文件锁、支持原子回滚的内存 UserDB

- **内存结构**：`unordered_map<UserKey, UserEntry>`，键为 `(syllable_id_seq, text_hash)`，值含 `{uint32_t count, uint64_t last_used_ts, int16_t delta_boost}`；**运行期只读写内存**，不打开任何磁盘文件。
- **事务日志（支撑 `F141` `UndoLastCommit()`）**：每次 `CommitLearn(words)` 生成单调递增 `uint64_t tx_id`，在内存中记录轻量 `UserTxDelta`（保存每条被修改词条修改前的 `{existed, prev_count, prev_ts}`）。调用 `RollbackTx(tx_id)` 时按 `UserTxDelta` **精确还原原值**（若原本不存在则直接删除该键），保证反学习 100% 幂等且不留残余加权。
- **隔离模式**：当 `EngineConfig::user_db_mode == UserDbMode::kReadOnlyIsolated` 时，`CommitLearn` 与持久化全部静默跳过，确保 `qizi-eval` A–E 组评测零状态漂移。
- **短开短关落盘**：仅在 `FlushAndCloseUserDB()` 时将内存表序列化写入 `userdb.qbin.tmp`，`fsync` 后原子 `rename` 覆盖 `userdb.qbin` 并立即 `close(fd)`，杜绝后台锁死触发 `0xdead10cc`。

---

## 五、增量解码引擎与 3×3 九宫格 1-Edit 容错

### 1. 逐键增量 DAG 与前缀状态复用

1. **增量音节 DAG（`SyllableDagCache`）**：按数字位置 `pos` $\in [\text{cursor\_}, N]$ 分层存储以 `pos` 结尾的合法音节边 `(start, end, syllable_id, cost_flags)`。`PushDigit` 追加第 $N$ 个数字时，仅回溯最多 6 步向 `dag[N]` 增量追加新边，前 $N-1$ 层零重算；`Backspace` 删尾键时仅弹出 `dag[N]` 一层。
2. **增量词 Lattice 与 Beam 状态复用（`BeamLayerCache`）**：按数字下标缓存每层的 Top-$B$（$B = 16\text{--}24$）活跃 Beam 路径及对应的 KenLM 3-gram 尾状态指针。仅当新键到达时从 $N-6 \dots N-1$ 的已缓存 Beam 状态向第 $N$ 层扩展。

### 2. 解码宽度与同音字硬约束

- **单音节同音字下限**：每个单音节节点从 `Core Dict` 的降序 `PostingTable` 中至少保留 `min_homophones_per_syl >= 8` 个高频同音字（消除旧引擎 `max_homophones=3` 在 `D002` `8426` 节点提前剪死 `挑` 的死锁）。
- **动态活跃 Beam 宽度**：短中码段（$< 15$ 键）保持 `beam = 16`；长码段（$\ge 15$ 键）提升至 `beam = 24`。

### 3. E 组 3×3 九宫格 1-Edit 邻键替换与漏键容错

- **3×3 九宫格物理 4-邻接矩阵（仅上下左右相邻键，控分支防爆炸）**：

| 误按键 | 允许 1-Edit 替换为的物理邻键 | 覆盖的典型错码样例 |
| :--- | :--- | :--- |
| `2` | `{3, 5}` | `E001` (`8456` → `8426`, `5↔2`) |
| `3` | `{2, 6}` | `E005` (`34` → `64`, `3↔6`) |
| `4` | `{5, 7}` | `E002` (`7536` → `7436`, `5↔4`)、`E003` (`578` → `548`, `7↔4`) |
| `5` | `{2, 4, 6, 8}` | `E001`、`E002` |
| `6` | `{3, 5, 9}` | `E005` |
| `7` | `{4, 8}` | `E003` |
| `8` | `{5, 7, 9}` | `E004` (`29` → `28`, `9↔8`) |
| `9` | `{6, 8}` | `E004` |

- **单键漏敲容错（Omission）**：允许在合法音节匹配失败的区间尝试插入 1 个缺失数字以补全完整高频音节。
- **防误伤四条硬约束**：
  1. **频次上限**：路径上每 4–6 个音节最多允许 1 次编辑容错（`edits_used <= max(1, syllable_count / 4)`）。
  2. **禁连续容错**：严禁相邻两键连续触发 1-edit。
  3. **显式代价比对**：所有 1-edit 边必须叠加惩罚 `-w_1edit_pen`，所有开启的模糊音边必须叠加惩罚 `-w_fuzzy_pen`（确保精确音严格高于模糊音）。
  4. **Top-1 准入门槛**：1-edit 容错路径**仅在 0-edit 精确路径无合法满覆盖句，或其最优得分低于 `trigger_exact_score_floor` 时**才允许跃居 `Bucket 0`（Top-1），否则一律压入 `Bucket 3`，守住开启容错后 B/C/D 组 Top-1 下降 $< 0.5\%$ 的底线。

### 4. 两级时间预算与熔断保护

- **15 ms 软预算（`soft_budget_us = 15000`）**：单次 `PushDigit` 解码耗时越过 15 ms 时，置 `hit_soft_budget = true`，**立即停止当前步的 1-edit 容错边扩展**，并将后续层活跃 Beam 宽度动态收窄至 8。
- **25 ms 硬熔断（`hard_cutoff_us = 25000`）**：耗时触及 25 ms 时，置 `hit_hard_cutoff = true`，中止剩余分支扩展，直接汇总当前最优前缀 + 贪心尾路径送入 `UnifiedRanker` 返回。

---

## 六、量化 KenLM 与 `UnifiedRanker` 4 态 5 桶排序体系

### 1. 8-bit 量化 KenLM 3-gram 约束

- **模型体积与加载**：10–15 MB 8-bit 量化 KenLM 3-gram Trie（`qizi_chat.klm`），只读 `mmap` 加载。
- **口语配比与句尾 `</s>` 建模**：训练集包含高比例真实聊天口语，并在满覆盖整句打分时显式累加句尾转移概率 $\log_{10} P_{\text{KenLM}}(\text{</s>} \mid w_{k-1}, w_k)$，消除句尾语气词与助词得分倒挂。
- **切分字数先验惩罚**：通过 `w_word_count_pen` 显式惩罚冗余切分词/字数，确保少字自然句稳定压制碎字病句。

### 2. 4 态自动判定

| 状态 | 触发条件（`tail_len = N - cursor_`） | 解码与首选侧重 |
| :--- | :--- | :--- |
| **态 1：`kShortCode`** | `tail_len <= 3` 且无手动锁 | 优先合并 `ShortCodeIndex` + 单音节高频字 + 2 字核心词，压制低频声母乱拼。 |
| **态 2：`kPhrase`** | `4 <= tail_len <= 10` 且无锁/容错 | 满覆盖 `Core Dict` 单词享受 `exact_core_bonus`，抑制无意义的 1+1 拆词，保留 Top-2 合法短句备选。 |
| **态 3：`kSentence`** | `tail_len > 10` | 启动 KenLM 3-gram + 增量 Beam（`16–24`）生成满覆盖整句，并在 `Bucket 2` 强制保留按长度降序的合法前缀锚点词。 |
| **态 4：`kLockedOrFuzzy`** | 存在 `syllable_locks_`、手动 `'` 分词符，或 0-edit 精确路径弱/缺失 | 有锁时严格硬过滤匹配锁区间的路径；无精确高分句时激活 1-edit 容错路径并执行代价裁决。 |

### 3. 5 级硬分桶与两条首屏确定性硬规则

| 桶 | 准入规则 | 桶内硬约束 |
| :--- | :--- | :--- |
| **`Bucket 0`（首选满覆盖）** | 当前态最优精确满覆盖词 / Top-1 整句（或触发容错阈值的 1-edit 最优句） | 固定 1 槽（精确核心词与 Top-1 整句分差 $< 0.5$ 时允许 2 槽）。 |
| **`Bucket 1`（多样化满覆盖）** | 其余精确满覆盖词与满覆盖整句 | **规则 A（同骨架长句折叠）**：长度 $\ge 4$ 字的候选，若仅首字或尾字不同，判定为同一骨架；**同一骨架在 Top-5 最多占 2 个槽位**，其余变体折叠后置至第 6 位以后或翻页区。 |
| **`Bucket 2`（Core 前缀锚点词）** | 覆盖 `[cursor_, end)` 且 `end < N` 的合法 `Core Dict` 词（严禁非法残缺后缀词混入前排） | **规则 B（Top-10 首段前缀词保底槽位）**：当活跃 T9 码覆盖 $\ge 2$ 个音节且首段存在合法 `Core Dict` 词（如 `F001` 的 `今天`、`F043` 的 `现在`）时，**强制在 Top-10 内（优先第 5 位或第 6–10 位固定保底槽）保留至少 1–2 个最优首段合法 Core 前缀词**（标记 `is_prefix_guaranteed = true`）；其余前缀词严格按 `digit_end` 降序分层排列。 |
| **`Bucket 3`（模糊/1-edit 候选）** | `used_fuzzy == true` 或 `used_1edit == true` 且未满足 `Bucket 0` 准入的候选 | 严格附带惩罚分排在精确核心候选之后。 |
| **`Bucket 4`（Fallback 兜底）** | 来自 `qizi_fallback.qdict` 的生僻字或精确长尾专名 | 沉底展示，绝不参与多词整句拼接。 |

### 4. 统一可配置打分公式

对候选路径 $c = (w_1, \dots, w_k)$ 在左上文 $h$（`locked_segments_` + 开关开启时的 `external_context`）下的总分为：

$$\text{Score}(c) = w_{\text{lm}} \cdot \Big(\sum_{i=1}^{k} \log_{10} P_{\text{KenLM}}(w_i \mid h, w_{<i}) + \mathbb{I}[\text{full}] \cdot \log_{10} P_{\text{KenLM}}(\text{</s>} \mid w_{k-1}, w_k)\Big) + w_{\text{lex}} \cdot \sum_{i=1}^{k} \log_{10} P_{\text{lex}}(w_i) + w_{\text{usr}} \cdot S_{\text{user}}(c) - w_{\text{wc}} \cdot \text{CharAndSegPenalty}(c) - w_{\text{fuz}} \cdot C_{\text{fuzzy}}(c) - w_{\text{1edit}} \cdot C_{\text{1edit}}(c) - w_{\text{abbr}} \cdot C_{\text{abbrev}}(c) + \mathbb{I}[\text{exact\_core}] \cdot B_{\text{exact}}$$

其中用户动态词频采用饱和衰减函数 $S_{\text{user}}(c) = \min\big(S_{\max},\; \log_2(1 + \text{count}) \cdot 0.5^{\Delta t / T_{1/2}}\big)$。所有权重均支持从 JSON 加载。

---

## 七、防跨用例串味校验、Wave 2 PR 拆解与量化验收门禁

### 1. 绝对无跨用例状态残留纪律

- **`CompositionSession::Reset()` 全清契约**：无条件销毁并重建全部会话级临时缓存（增量 DAG、Beam 状态层、前缀状态、候选分页快照、`last_commit_record_`），禁止任何静态或 `thread_local` 隐式学习缓存跨 `Reset()` 存活。
- **`qizi-eval` 评测模式硬分离**：A–E 组解码基准强制使用 `UserDbMode::kReadOnlyIsolated`；F 组按用例独立启用与销毁 `UserDbMode::kReadWrite` 沙盒。
- **CI 强制等价性单测（Zero-Cross-Talk Gate）**：在 C++ 单测与 CI 门禁中抽取 `corpus_v1.jsonl` 连续 100 条用例，在 `kReadOnlyIsolated` 下对比「复用同一会话顺序跑 100 例（用例间仅 `Reset()`）」与「逐条新建 `fresh_session` 跑同 100 例」，要求 100 例 Top-20 候选文本、顺序与 `total_score` **100% 完全一致**。

### 2. Wave 2 PR 拆解序列

| PR 编号 | 交付内容 | CI 策略 |
| :--- | :--- | :--- |
| **PR-6** | `Core/QiziT9Core/` 骨架 + `.qdict` 离线编译器 + 增量音节 DAG 与单测。 | `[skip ci]` |
| **PR-7** | 量化 KenLM 3-gram 接入 + 增量 Beam（单音节 $\ge 8$ 同音字、Beam 16–24、Core/Fallback 硬隔离、15ms/25ms 熔断）+ 3×3 九宫格 1-edit 容错。 | `[skip ci]` |
| **PR-8** | `UnifiedRanker`（4 态 5 桶、同骨架 Top-5 $\le 2$ 槽、Top-10 前缀保底槽）+ `CompositionSession`（7 条不变量 + 无文件锁事务型 UserDB + `UndoLastCommit`）+ 100 例跨用例零残留单测。 | `[skip ci]` |
| **PR-9** | `Tools/qizi-eval/` 新增 `--engine=qizi-t9-core` 后端，跑完 2,000 例全量基准并通过全部量化验收门禁。 | `[skip ci]` |
| **PR-10** | iOS 极薄 ObjC++/Swift 桥接层上线 + 路由切流（`t9` → `QiziT9Core`，26 键/OpenCC 留 `librime`）+ 彻底删除旧 Swift 6,870 行影子重放与 5 遍重排 + `FlushAndCloseUserDB` 接 `viewWillDisappear`。 | **正常 Push 触发 IPA 真机验收** |

### 3. Wave 2 量化验收门禁（合并 PR-9/PR-10 前必须全绿）

| 验收维度 | 考核指标 | Wave 0/v0 基线 | Wave 2 硬门禁目标 |
| :--- | :--- | :--- | :--- |
| **C 组召回（中短整句）** | Recall@20 | 54.17% | **$\ge 88.0\%$** |
| **D 组召回（长对话整句）** | Recall@20 | 20.00% | **$\ge 75.0\%$** |
| **E 组容错召回（邻键/漏键/模糊）** | Recall@20 | 6.50% | **$\ge 65.0\%$** |
| **容错防误伤** | 开启 1-edit 后 B/C/D 组 Top-1 变动 | — | **下降 $< 0.5\%$** |
| **候选多样性与去重** | `Junk+Dup@5` | 27.52% | **$< 10.0\%$** |
| **逐键延迟（全量）** | P95 | 646.4 ms | **$< 15.0\text{ ms}$** |
| **逐键延迟（D 组 36 键长句）** | P99 | 1,021.4 ms (P95) | **$< 30.0\text{ ms}$** |
| **逐键延迟（极端长尾）** | Max | 3,372.1 ms | **$< 50.0\text{ ms}$** |
| **状态机正确性（F 组 200 例）** | 7 条不变量 C++ 单测 & F 组通过率 | 53.00% (106/200) | **7 条单测 100% 通过，F 组 $\ge 98\%$** |
| **跨用例零残留** | 顺序 100 例 vs `fresh_session` 100 例 | 存在 `enroll_cache_` 漂移 | **100% 候选与排名完全一致** |
| **典型架构必过回归样例** | `D002`、`C045`、`D003`、`B057`、`C050`、`D007`、`C032`、`C018`、`D005`、`D008`、`E001–E005`、`F001`/`F043`/`F111`/`F141` | 全部失败或倒挂 | **100% 达标（严禁硬编码白名单刷过）** |
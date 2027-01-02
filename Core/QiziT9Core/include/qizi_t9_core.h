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
  float w_1edit_pen      = 3.40f;  // 1-edit 邻键/漏键/多键容错惩罚
  float w_abbrev_pen     = 1.80f;  // 声母简拼惩罚
  float w_context_bias   = 0.65f;  // 外部左上文偏置（纯基准评测时置 0）
  float exact_core_bonus = 0.90f;  // Core Dict 精确满覆盖单词奖励
};

struct EngineConfig {
  uint32_t fuzzy_flags            = kFuzzyNone;
  UserDbMode user_db_mode         = UserDbMode::kReadWrite;
  bool enable_context_bias        = true;
  bool enable_user_learning       = true;
  uint16_t min_homophones_per_syl = 12;    // 单音节节点保留 >= 12 高频同音字
  uint16_t beam_width_short       = 48;    // 短中码段活跃 Lattice 状态宽度
  uint16_t beam_width_long        = 64;    // 长码段 (>= 15 键) 活跃 Lattice 状态宽度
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

  EngineResources(const EngineResources&) = delete;
  EngineResources& operator=(const EngineResources&) = delete;

  // iOS viewWillDisappear / 退后台时调用：原子 rename 写盘并立即关闭全部 fd
  bool FlushAndCloseUserDB(std::string* error_out = nullptr);
  // 响应 didReceiveMemoryWarning：释放可重建临时缓存，保留只读 mmap 映射
  void TrimMemory();

  struct Impl;
  const Impl* impl() const noexcept { return impl_.get(); }
  Impl* impl() noexcept { return impl_.get(); }

 private:
  explicit EngineResources(std::unique_ptr<Impl> impl);
  std::unique_ptr<Impl> impl_;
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

  CompositionSession(const CompositionSession&) = delete;
  CompositionSession& operator=(const CompositionSession&) = delete;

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

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

}  // namespace qizi::t9

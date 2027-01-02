#include <cmath>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <string_view>
#include <vector>

#include "qizi/kenlm_model.h"
#include "qizi/qdict_writer.h"
#include "qizi/syllable_table.h"
#include "qizi_t9_core.h"

namespace {

int g_failures = 0;

#define EXPECT_TRUE(cond)                                                            \
  do {                                                                               \
    if (!(cond)) {                                                                   \
      std::cerr << "[FAIL] " << __FILE__ << ":" << __LINE__ << " EXPECT_TRUE(" #cond \
                << ")\n";                                                            \
      ++g_failures;                                                                  \
    }                                                                                \
  } while (0)

#define EXPECT_EQ(a, b)                                                              \
  do {                                                                               \
    const auto _va = (a);                                                            \
    const auto _vb = (b);                                                            \
    if (!(_va == _vb)) {                                                             \
      std::cerr << "[FAIL] " << __FILE__ << ":" << __LINE__ << " EXPECT_EQ(" #a ", " \
                << #b << ") got " << _va << " vs " << _vb << "\n";                   \
      ++g_failures;                                                                  \
    }                                                                                \
  } while (0)

#define EXPECT_NEAR(a, b, eps)                                                         \
  do {                                                                                 \
    const double _va = static_cast<double>(a);                                         \
    const double _vb = static_cast<double>(b);                                         \
    if (std::fabs(_va - _vb) > (eps)) {                                                \
      std::cerr << "[FAIL] " << __FILE__ << ":" << __LINE__ << " EXPECT_NEAR(" #a ", " \
                << #b << ") got " << _va << " vs " << _vb << "\n";                     \
      ++g_failures;                                                                    \
    }                                                                                  \
  } while (0)

std::filesystem::path MakeTempDir(const char* name) {
  auto dir = std::filesystem::temp_directory_path() / name;
  std::filesystem::remove_all(dir);
  std::filesystem::create_directories(dir);
  return dir;
}

const qizi::t9::Candidate* FindCand(const std::vector<qizi::t9::Candidate>& cands,
                                    std::string_view text) {
  for (const auto& c : cands) {
    if (c.text == text) {
      return &c;
    }
  }
  return nullptr;
}

int FindCandIndex(const std::vector<qizi::t9::Candidate>& cands, std::string_view text) {
  for (size_t i = 0; i < cands.size(); ++i) {
    if (cands[i].text == text) {
      return static_cast<int>(i);
    }
  }
  return -1;
}

qizi::t9::SessionSnapshot TypeDigits(qizi::t9::CompositionSession& session,
                                     std::string_view digits) {
  qizi::t9::SessionSnapshot snap{};
  for (char ch : digits) {
    if (ch == '\'') {
      snap = session.PushSeparator();
    } else {
      snap = session.PushDigit(ch);
    }
  }
  return snap;
}

struct SessionFixture {
  std::filesystem::path dir;
  std::string core_path;
  std::string fallback_path;
  std::string klm_path;
  std::string userdb_path;

  ~SessionFixture() { std::filesystem::remove_all(dir); }
};

bool BuildSessionFixture(const char* name, SessionFixture* fx) {
  using namespace qizi::t9;
  fx->dir = MakeTempDir(name);
  fx->core_path = (fx->dir / "core.qdict").string();
  fx->fallback_path = (fx->dir / "fallback.qdict").string();
  fx->klm_path = (fx->dir / "chat_q8.klm").string();
  fx->userdb_path = (fx->dir / "userdb.qbin").string();

  std::vector<DictInputEntry> core_entries = {
      // Phrases for F001, F043, F111, F141, LIFO, and multi-candidate flooding
      {"今天", "jin tian", -1.90, kWordFlagCoreWord},
      {"进店", "jin dian", -2.80, kWordFlagCoreWord},
      {"金田", "jin tian", -3.10, kWordFlagCoreWord},
      {"晚上", "wan shang", -2.00, kWordFlagCoreWord},
      {"玩赏", "wan shang", -3.20, kWordFlagCoreWord},
      {"万象", "wan xiang", -3.30, kWordFlagCoreWord},
      {"现在", "xian zai", -1.95, kWordFlagCoreWord},
      {"县宰", "xian zai", -3.40, kWordFlagCoreWord},
      {"方便", "fang bian", -2.05, kWordFlagCoreWord},
      {"方边", "fang bian", -3.50, kWordFlagCoreWord},
      {"版本", "ban ben", -2.10, kWordFlagCoreWord},
      {"上线", "shang xian", -2.05, kWordFlagCoreWord},
      {"伤心", "shang xin", -2.90, kWordFlagCoreWord},
      {"你好", "ni hao", -1.80, kWordFlagCoreWord},
      {"你敢", "ni gan", -2.50, kWordFlagCoreWord},
      {"拟好", "ni hao", -3.20, kWordFlagCoreWord},
      {"天气", "tian qi", -2.00, kWordFlagCoreWord},
      {"真好", "zhen hao", -2.10, kWordFlagCoreWord},
      {"西安", "xi an", -2.30, kWordFlagCoreWord},
      {"先", "xian", -2.20, kWordFlagSingleL1},
      // Additional homophones so long sentences generate 12+ full-cover candidates
      {"万", "wan", -2.40, kWordFlagSingleL1},
      {"晚", "wan", -2.45, kWordFlagSingleL1},
      {"玩", "wan", -2.50, kWordFlagSingleL1},
      {"完", "wan", -2.55, kWordFlagSingleL1},
      {"上", "shang", -2.10, kWordFlagSingleL1},
      {"商", "shang", -2.60, kWordFlagSingleL1},
      {"伤", "shang", -2.65, kWordFlagSingleL1},
      {"尚", "shang", -2.70, kWordFlagSingleL1},
      {"今", "jin", -2.50, kWordFlagSingleL1},
      {"金", "jin", -2.60, kWordFlagSingleL1},
      {"进", "jin", -2.65, kWordFlagSingleL1},
      {"天", "tian", -2.20, kWordFlagSingleL1},
      {"田", "tian", -2.70, kWordFlagSingleL1},
      {"气", "qi", -2.30, kWordFlagSingleL1},
      {"起", "qi", -2.35, kWordFlagSingleL1},
      {"真", "zhen", -2.20, kWordFlagSingleL1},
      {"好", "hao", -2.00, kWordFlagSingleL1},
      {"你", "ni", -1.80, kWordFlagSingleL1},
      {"敢", "gan", -2.60, kWordFlagSingleL1},
      {"干", "gan", -2.50, kWordFlagSingleL1},
      {"放", "fang", -2.30, kWordFlagSingleL1},
      {"方", "fang", -2.35, kWordFlagSingleL1},
      {"房", "fang", -2.40, kWordFlagSingleL1},
      {"便", "bian", -2.30, kWordFlagSingleL1},
      {"边", "bian", -2.35, kWordFlagSingleL1},
      {"变", "bian", -2.40, kWordFlagSingleL1},
      {"西", "xi", -2.30, kWordFlagSingleL1},
      {"安", "an", -2.30, kWordFlagSingleL1},
      // Emoji/non-BMP test entry (4-byte UTF-8 -> 2 UTF-16 code units)
      {"😀", "ha", -2.50, kWordFlagCoreWord},
      {"哈", "ha", -2.10, kWordFlagSingleL1},
  };

  std::vector<DictInputEntry> fb_entries = {
      {"䶮", "yan", -4.50, kWordFlagFallbackOnly},
  };

  std::string err;
  if (!CompileQDict(core_entries, QDictKind::kCore, fx->core_path, nullptr, &err)) {
    std::cerr << "CompileQDict core failed: " << err << "\n";
    return false;
  }
  if (!CompileQDict(fb_entries, QDictKind::kFallback, fx->fallback_path, nullptr, &err)) {
    std::cerr << "CompileQDict fallback failed: " << err << "\n";
    return false;
  }

  // Minimal 3-gram ARPA -> quantized .klm
  const std::string arpa_path = (fx->dir / "chat.arpa").string();
  {
    std::ofstream ofs(arpa_path);
    ofs << "\\data\\\n"
        << "ngram 1=16\n"
        << "ngram 2=8\n"
        << "ngram 3=2\n\n"
        << "\\1-grams:\n"
        << "-99.0\t<unk>\t0.0\n"
        << "-99.0\t<s>\t-0.1\n"
        << "-1.5\t</s>\t0.0\n"
        << "-1.2\t今天\t-0.2\n"
        << "-1.3\t晚上\t-0.2\n"
        << "-1.2\t现在\t-0.2\n"
        << "-1.3\t方便\t-0.2\n"
        << "-1.3\t天气\t-0.2\n"
        << "-1.4\t真好\t-0.2\n"
        << "-1.1\t你好\t-0.2\n"
        << "-2.4\t你敢\t-0.2\n"
        << "-1.3\t版本\t-0.2\n"
        << "-1.3\t上线\t-0.2\n"
        << "-1.5\t西安\t-0.2\n"
        << "-1.6\t真\t-0.2\n"
        << "-1.5\t好\t-0.2\n\n"
        << "\\2-grams:\n"
        << "-0.3\t<s> 今天\t-0.1\n"
        << "-0.3\t今天 晚上\t-0.1\n"
        << "-0.3\t今天 天气\t-0.1\n"
        << "-0.3\t天气 真好\t-0.1\n"
        << "-0.3\t现在 方便\t-0.1\n"
        << "-0.2\t<s> 你好\t-0.1\n"
        << "-0.2\t你好 </s>\t0.0\n"
        << "-0.4\t版本 上线\t-0.1\n\n"
        << "\\3-grams:\n"
        << "-0.2\t今天 天气 真好\n"
        << "-0.2\t<s> 今天 晚上\n\n"
        << "\\end\\\n";
  }
  if (!KenLmModel::CompileArpaToQuantizedKlm(arpa_path, fx->klm_path, 8, 8, &err)) {
    std::cerr << "CompileArpaToQuantizedKlm failed: " << err << "\n";
    return false;
  }
  return true;
}

// Invariant 1 (F111): Mixed alphanumeric prefix isolation ("v1" + "742649426" -> "v1上线")
void TestInvariant1MixedAlnumPrefixIsolation(const std::shared_ptr<qizi::t9::EngineResources>& res) {
  using namespace qizi::t9;
  EngineConfig cfg{};
  cfg.user_db_mode = UserDbMode::kReadOnlyIsolated;
  CompositionSession session(res, cfg);

  // Step 1: commit "版本" (226236) -> returns to idle with empty raw_keys_.
  SessionSnapshot snap = TypeDigits(session, "226236");
  const Candidate* banben = FindCand(snap.top_candidates, "版本");
  EXPECT_TRUE(banben != nullptr);
  if (banben != nullptr) {
    snap = session.SelectCandidate(banben->cand_id, snap.revision_id);
    EXPECT_EQ(static_cast<int>(snap.effect), static_cast<int>(ActionEffect::kCommitted));
    EXPECT_EQ(snap.commit_text, "版本");
    EXPECT_TRUE(snap.preedit.clear_marked_text);
  }

  // Step 2: push ASCII literal prefix "v1" (never enters T9 decoder).
  snap = session.PushLiteralChar('v');
  EXPECT_EQ(static_cast<int>(snap.effect), static_cast<int>(ActionEffect::kUpdated));
  EXPECT_EQ(snap.preedit.full_text, "v");
  EXPECT_TRUE(!snap.preedit.clear_marked_text);

  snap = session.PushLiteralChar('1');
  EXPECT_EQ(snap.preedit.full_text, "v1");
  EXPECT_EQ(snap.preedit.full_utf16_len, 2u);
  EXPECT_EQ(snap.preedit.segments.size(), 1u);
  EXPECT_TRUE(snap.preedit.segments[0].is_literal_prefix);

  // Step 3: push T9 keys "742649426" (shang xian) -> recalls "上线", preedit keeps "v1" frozen.
  snap = TypeDigits(session, "742649426");
  EXPECT_TRUE(!snap.top_candidates.empty());
  const Candidate* shangxian = FindCand(snap.top_candidates, "上线");
  EXPECT_TRUE(shangxian != nullptr);
  EXPECT_TRUE(snap.preedit.segments.size() >= 2u);
  EXPECT_TRUE(snap.preedit.segments[0].is_literal_prefix);
  EXPECT_EQ(snap.preedit.segments[0].text, "v1");
  EXPECT_EQ(snap.preedit.segments[0].utf16_offset, 0u);
  EXPECT_EQ(snap.preedit.segments[0].utf16_length, 2u);
  EXPECT_EQ(snap.preedit.segments[1].utf16_offset, 2u);
  EXPECT_EQ(snap.preedit.full_utf16_len,
            static_cast<uint32_t>(snap.preedit.segments[0].utf16_length +
                                  snap.preedit.segments[1].utf16_length));

  // Selecting "上线" commits "v1上线" cleanly.
  if (shangxian != nullptr) {
    snap = session.SelectCandidate(shangxian->cand_id, snap.revision_id);
    EXPECT_EQ(static_cast<int>(snap.effect), static_cast<int>(ActionEffect::kCommitted));
    EXPECT_EQ(snap.commit_text, "v1上线");
    EXPECT_TRUE(snap.preedit.clear_marked_text);
  }
}

// Invariants 2 & 3 (F001): Top-10 prefix guarantee + partial selection retains tail losslessly
void TestInvariants2And3PrefixGuaranteeAndPartialSelectKeepTail(
    const std::shared_ptr<qizi::t9::EngineResources>& res) {
  using namespace qizi::t9;
  EngineConfig cfg{};
  cfg.user_db_mode = UserDbMode::kReadOnlyIsolated;
  CompositionSession session(res, cfg);

  // Type "今天晚上" (546842692674264).
  SessionSnapshot snap = TypeDigits(session, "546842692674264");
  EXPECT_TRUE(snap.top_candidates.size() >= 5u);

  // Invariant 2: "今天" MUST appear in Top-10 with is_prefix_guaranteed == true.
  const int jintian_idx = FindCandIndex(snap.top_candidates, "今天");
  EXPECT_TRUE(jintian_idx >= 0 && jintian_idx < 10);
  if (jintian_idx < 0) return;

  const Candidate jintian = snap.top_candidates[static_cast<size_t>(jintian_idx)];
  EXPECT_TRUE(jintian.is_prefix_guaranteed);
  EXPECT_EQ(jintian.digit_start, 0u);
  EXPECT_EQ(jintian.digit_end, 7u);
  EXPECT_TRUE(!jintian.is_full_cover);

  // Invariant 3: Select "今天" -> stays in composition area (NOT committed), tail 92674264 decoded.
  snap = session.SelectCandidate(jintian.cand_id, snap.revision_id);
  EXPECT_EQ(static_cast<int>(snap.effect), static_cast<int>(ActionEffect::kUpdated));
  EXPECT_TRUE(snap.commit_text.empty());
  EXPECT_TRUE(!snap.preedit.clear_marked_text);
  EXPECT_EQ(snap.preedit.segments.size(), 2u);
  EXPECT_TRUE(snap.preedit.segments[0].is_confirmed_hanzi);
  EXPECT_EQ(snap.preedit.segments[0].text, "今天");
  EXPECT_EQ(snap.preedit.segments[0].utf16_offset, 0u);
  EXPECT_EQ(snap.preedit.segments[0].utf16_length, 2u);
  EXPECT_EQ(snap.preedit.segments[1].digit_start, 7u);
  EXPECT_EQ(snap.preedit.segments[1].digit_end, 15u);
  EXPECT_EQ(snap.preedit.segments[1].utf16_offset, 2u);

  // Tail "92674264" must recall "晚上" covering [7, 15).
  const Candidate* wanshang = FindCand(snap.top_candidates, "晚上");
  EXPECT_TRUE(wanshang != nullptr);
  if (wanshang != nullptr) {
    EXPECT_EQ(wanshang->digit_start, 7u);
    EXPECT_EQ(wanshang->digit_end, 15u);
    EXPECT_TRUE(wanshang->is_full_cover);
    snap = session.SelectCandidate(wanshang->cand_id, snap.revision_id);
    EXPECT_EQ(static_cast<int>(snap.effect), static_cast<int>(ActionEffect::kCommitted));
    EXPECT_EQ(snap.commit_text, "今天晚上");
    EXPECT_TRUE(snap.preedit.clear_marked_text);
  }
}

// Invariant 4 (F043): Partial select then immediate Backspace atomically unlocks segment back to pinyin
void TestInvariant4PartialSelectBackspaceAtomicUnlock(
    const std::shared_ptr<qizi::t9::EngineResources>& res) {
  using namespace qizi::t9;
  EngineConfig cfg{};
  cfg.user_db_mode = UserDbMode::kReadOnlyIsolated;
  CompositionSession session(res, cfg);

  // Type "现在方便" (942692432642426, 15 keys).
  SessionSnapshot before_select = TypeDigits(session, "942692432642426");
  const int xianzai_idx = FindCandIndex(before_select.top_candidates, "现在");
  EXPECT_TRUE(xianzai_idx >= 0 && xianzai_idx < 10);
  if (xianzai_idx < 0) return;

  // Lock "现在" ([0, 7)).
  SessionSnapshot after_select = session.SelectCandidate(
      before_select.top_candidates[static_cast<size_t>(xianzai_idx)].cand_id,
      before_select.revision_id);
  EXPECT_EQ(static_cast<int>(after_select.effect), static_cast<int>(ActionEffect::kUpdated));
  EXPECT_EQ(after_select.preedit.segments[0].text, "现在");
  EXPECT_TRUE(FindCand(after_select.top_candidates, "方便") != nullptr);

  // Immediately press Backspace -> must undo "现在" back to pinyin WITHOUT deleting tail keys!
  SessionSnapshot after_bs = session.Backspace();
  EXPECT_EQ(static_cast<int>(after_bs.effect), static_cast<int>(ActionEffect::kUpdated));
  EXPECT_EQ(after_bs.preedit.segments.size(), 1u);
  EXPECT_TRUE(!after_bs.preedit.segments[0].is_confirmed_hanzi);
  EXPECT_EQ(after_bs.preedit.segments[0].digit_start, 0u);
  EXPECT_EQ(after_bs.preedit.segments[0].digit_end, 15u);  // all 15 keys 100% preserved!
  EXPECT_TRUE(FindCand(after_bs.top_candidates, "现在方便") != nullptr);
  EXPECT_EQ(after_bs.top_candidates.front().text, before_select.top_candidates.front().text);

  // Also test pushing 1 key AFTER partial lock: first Backspace deletes that pushed key,
  // second Backspace unlocks the locked segment!
  const int xz2 = FindCandIndex(after_bs.top_candidates, "现在");
  EXPECT_TRUE(xz2 >= 0);
  SessionSnapshot s_locked = session.SelectCandidate(
      after_bs.top_candidates[static_cast<size_t>(xz2)].cand_id, after_bs.revision_id);
  SessionSnapshot s_pushed = session.PushDigit('2');  // raw_keys len = 16, keys_pushed_since_last_lock = 1
  EXPECT_EQ(s_pushed.preedit.segments.size(), 2u);
  EXPECT_EQ(s_pushed.preedit.segments[1].digit_end, 16u);

  SessionSnapshot s_bs1 = session.Backspace();  // deletes '2', keeps "现在" locked
  EXPECT_EQ(s_bs1.preedit.segments.size(), 2u);
  EXPECT_EQ(s_bs1.preedit.segments[0].text, "现在");
  EXPECT_EQ(s_bs1.preedit.segments[1].digit_end, 15u);

  SessionSnapshot s_bs2 = session.Backspace();  // now keys_pushed_since_last_lock == 0 -> unlocks "现在"
  EXPECT_EQ(s_bs2.preedit.segments.size(), 1u);
  EXPECT_EQ(s_bs2.preedit.segments[0].digit_start, 0u);
  EXPECT_EQ(s_bs2.preedit.segments[0].digit_end, 15u);
  (void)s_locked;
}

// Invariant 5: Multi-segment LIFO unlock (k -> k-1 -> ... -> 0) with raw_keys_ length invariant
void TestInvariant5MultiSegmentLifoUnlock(const std::shared_ptr<qizi::t9::EngineResources>& res) {
  using namespace qizi::t9;
  EngineConfig cfg{};
  cfg.user_db_mode = UserDbMode::kReadOnlyIsolated;
  CompositionSession session(res, cfg);

  // "今天天气真好" = 5468426 (7) + 842674 (6) + 9436 (4) + 426 (3) = 20 digits.
  SessionSnapshot s0 = TypeDigits(session, "54684268426749436426");
  EXPECT_EQ(s0.preedit.segments.back().digit_end, 20u);

  // Lock segment 1: "今天" [0, 7)
  const Candidate* c1 = FindCand(s0.top_candidates, "今天");
  EXPECT_TRUE(c1 != nullptr);
  if (c1 == nullptr) return;
  SessionSnapshot s1 = session.SelectCandidate(c1->cand_id, s0.revision_id);
  EXPECT_EQ(s1.preedit.segments.size(), 2u);  // [今天, tail]
  EXPECT_EQ(s1.preedit.segments.back().digit_end, 20u);

  // Lock segment 2: "天气" [7, 13)
  const Candidate* c2 = FindCand(s1.top_candidates, "天气");
  EXPECT_TRUE(c2 != nullptr);
  if (c2 == nullptr) return;
  SessionSnapshot s2 = session.SelectCandidate(c2->cand_id, s1.revision_id);
  EXPECT_EQ(s2.preedit.segments.size(), 3u);  // [今天, 天气, tail]
  EXPECT_EQ(s2.preedit.segments.back().digit_end, 20u);

  // Lock segment 3: "真" [13, 17)
  const Candidate* c3 = FindCand(s2.top_candidates, "真");
  EXPECT_TRUE(c3 != nullptr);
  if (c3 == nullptr) return;
  SessionSnapshot s3 = session.SelectCandidate(c3->cand_id, s2.revision_id);
  EXPECT_EQ(s3.preedit.segments.size(), 4u);  // [今天, 天气, 真, tail]
  EXPECT_EQ(s3.preedit.segments[0].text, "今天");
  EXPECT_EQ(s3.preedit.segments[1].text, "天气");
  EXPECT_EQ(s3.preedit.segments[2].text, "真");
  EXPECT_EQ(s3.preedit.segments[3].digit_start, 17u);
  EXPECT_EQ(s3.preedit.segments[3].digit_end, 20u);

  // Backspace #1: 3 -> 2 segments (unlocks "真"), raw_keys_ length still 20!
  SessionSnapshot u1 = session.Backspace();
  EXPECT_EQ(u1.preedit.segments.size(), 3u);
  EXPECT_EQ(u1.preedit.segments[0].text, "今天");
  EXPECT_EQ(u1.preedit.segments[1].text, "天气");
  EXPECT_EQ(u1.preedit.segments[2].digit_start, 13u);
  EXPECT_EQ(u1.preedit.segments[2].digit_end, 20u);

  // Backspace #2: 2 -> 1 segment (unlocks "天气"), raw_keys_ length still 20!
  SessionSnapshot u2 = session.Backspace();
  EXPECT_EQ(u2.preedit.segments.size(), 2u);
  EXPECT_EQ(u2.preedit.segments[0].text, "今天");
  EXPECT_EQ(u2.preedit.segments[1].digit_start, 7u);
  EXPECT_EQ(u2.preedit.segments[1].digit_end, 20u);

  // Backspace #3: 1 -> 0 segments (unlocks "今天"), raw_keys_ length still 20!
  SessionSnapshot u3 = session.Backspace();
  EXPECT_EQ(u3.preedit.segments.size(), 1u);
  EXPECT_TRUE(!u3.preedit.segments[0].is_confirmed_hanzi);
  EXPECT_EQ(u3.preedit.segments[0].digit_start, 0u);
  EXPECT_EQ(u3.preedit.segments[0].digit_end, 20u);

  // Backspace #4: 0 locked segments -> deletes last digit ('6'), raw_keys_ length becomes 19.
  SessionSnapshot u4 = session.Backspace();
  EXPECT_EQ(u4.preedit.segments.size(), 1u);
  EXPECT_EQ(u4.preedit.segments[0].digit_end, 19u);
}

// Invariant 6 (F141): Post-commit Backspace UndoLastCommit + atomic UserDB rollback
void TestInvariant6PostCommitUndoAndUserDbRollback(const SessionFixture& fx) {
  using namespace qizi::t9;
  ResourcePaths paths{};
  paths.core_dict_path = fx.core_path;
  paths.fallback_dict_path = fx.fallback_path;
  paths.kenlm_path = fx.klm_path;
  paths.user_db_path = fx.userdb_path;
  std::string err;
  auto res = EngineResources::Load(paths, &err);
  EXPECT_TRUE(res != nullptr);
  if (!res) return;

  EngineConfig cfg{};
  cfg.user_db_mode = UserDbMode::kReadWrite;
  cfg.enable_user_learning = true;
  CompositionSession session(res, cfg);

  // Baseline for "64426": "你好" must be Top-1, "你敢" ranked lower.
  SessionSnapshot base = TypeDigits(session, "64426");
  EXPECT_TRUE(!base.top_candidates.empty());
  EXPECT_EQ(base.top_candidates.front().text, "你好");
  const Candidate* nigan_base = FindCand(base.top_candidates, "你敢");
  EXPECT_TRUE(nigan_base != nullptr);
  if (nigan_base == nullptr) return;
  const float orig_nihao_score = base.top_candidates.front().total_score;
  const float orig_nigan_score = nigan_base->total_score;

  // Mistakenly commit "你敢".
  SessionSnapshot committed = session.SelectCandidate(nigan_base->cand_id, base.revision_id);
  EXPECT_EQ(static_cast<int>(committed.effect), static_cast<int>(ActionEffect::kCommitted));
  EXPECT_EQ(committed.commit_text, "你敢");
  EXPECT_TRUE(session.CanUndoLastCommit());

  // Immediately press Backspace -> triggers UndoLastCommit + atomic UserDB rollback!
  SessionSnapshot undone = session.Backspace();
  EXPECT_EQ(static_cast<int>(undone.effect), static_cast<int>(ActionEffect::kUndoCommitted));
  EXPECT_EQ(undone.undo_delete_utf16_len, 2u);
  EXPECT_TRUE(undone.userdb_rolled_back);
  EXPECT_TRUE(!session.CanUndoLastCommit());
  EXPECT_EQ(undone.top_candidates.front().text, "你好");

  // Reset and retype "64426": "你好" must STILL be Top-1 with ZERO UserDB pollution on "你敢"!
  session.Reset();
  SessionSnapshot after_undo = TypeDigits(session, "64426");
  EXPECT_EQ(after_undo.top_candidates.front().text, "你好");
  EXPECT_NEAR(after_undo.top_candidates.front().total_score, orig_nihao_score, 1e-5);
  const Candidate* nigan_after = FindCand(after_undo.top_candidates, "你敢");
  EXPECT_TRUE(nigan_after != nullptr);
  if (nigan_after != nullptr) {
    EXPECT_NEAR(nigan_after->total_score, orig_nigan_score, 1e-5);
  }

  // Contrast test: commit "你敢" WITHOUT undoing, then retype "64426" -> "你敢" score MUST rise!
  SessionSnapshot committed2 = session.SelectCandidate(nigan_after->cand_id, after_undo.revision_id);
  EXPECT_EQ(static_cast<int>(committed2.effect), static_cast<int>(ActionEffect::kCommitted));
  session.ClearUndoHistory();
  EXPECT_TRUE(!session.CanUndoLastCommit());
  SessionSnapshot bs_pass = session.Backspace();
  EXPECT_EQ(static_cast<int>(bs_pass.effect),
            static_cast<int>(ActionEffect::kPassThroughBackspace));

  SessionSnapshot after_learn = TypeDigits(session, "64426");
  const Candidate* nigan_learned = FindCand(after_learn.top_candidates, "你敢");
  EXPECT_TRUE(nigan_learned != nullptr);
  if (nigan_learned != nullptr) {
    EXPECT_TRUE(nigan_learned->total_score > orig_nigan_score + 0.5f);
  }

  // Persist via FlushAndCloseUserDB and reload into fresh EngineResources -> learning survives!
  EXPECT_TRUE(res->FlushAndCloseUserDB(&err));
  auto res2 = EngineResources::Load(paths, &err);
  EXPECT_TRUE(res2 != nullptr);
  if (res2) {
    CompositionSession session2(res2, cfg);
    SessionSnapshot reloaded = TypeDigits(session2, "64426");
    const Candidate* nigan_reloaded = FindCand(reloaded.top_candidates, "你敢");
    EXPECT_TRUE(nigan_reloaded != nullptr);
    if (nigan_reloaded != nullptr) {
      EXPECT_TRUE(nigan_reloaded->total_score > orig_nigan_score + 0.5f);
    }
  }
}

// Invariant 7: Complete state wipe on Reset() + revision_id race guards + ToggleSyllableLock + UTF-16
void TestInvariant7ResetLocksUtf16AndRevisionLock(
    const std::shared_ptr<qizi::t9::EngineResources>& res) {
  using namespace qizi::t9;
  EngineConfig cfg{};
  cfg.user_db_mode = UserDbMode::kReadOnlyIsolated;
  CompositionSession session(res, cfg);

  // Test non-BMP UTF-16 length (emoji "😀" = 4 UTF-8 bytes = 2 UTF-16 units) on commit + undo.
  SessionSnapshot s_ha = TypeDigits(session, "42");
  const Candidate* emoji_cand = FindCand(s_ha.top_candidates, "😀");
  EXPECT_TRUE(emoji_cand != nullptr);
  if (emoji_cand != nullptr) {
    SessionSnapshot s_comm = session.SelectCandidate(emoji_cand->cand_id, s_ha.revision_id);
    EXPECT_EQ(s_comm.commit_text, "😀");
    SessionSnapshot s_undo = session.UndoLastCommit();
    EXPECT_EQ(static_cast<int>(s_undo.effect), static_cast<int>(ActionEffect::kUndoCommitted));
    EXPECT_EQ(s_undo.undo_delete_utf16_len, 2u);  // Surrogate pair = 2 UTF-16 units!
  }
  session.Reset();

  // Test ToggleSyllableLock exact (digit_start, syllable_id) highlighting & filtering on "9426" (xi'an vs xian).
  SessionSnapshot s_xian = TypeDigits(session, "9426");
  const uint16_t xi_id = FindCanonicalSyllableId("xi");
  EXPECT_TRUE(xi_id != kInvalidSyllableId);
  SessionSnapshot s_locked = session.ToggleSyllableLock(0, xi_id);
  EXPECT_EQ(static_cast<int>(s_locked.state), static_cast<int>(InputState::kLockedOrFuzzy));
  bool xi_chip_locked = false;
  for (const auto& chip : s_locked.left_syllables) {
    if (chip.digit_start == 0 && chip.syllable_id == xi_id) {
      xi_chip_locked = chip.is_locked;
    } else {
      EXPECT_TRUE(!chip.is_locked);
    }
  }
  EXPECT_TRUE(xi_chip_locked);
  EXPECT_TRUE(FindCand(s_locked.top_candidates, "西安") != nullptr);

  // Stale revision_id must return empty pagination and kNone on SelectCandidate.
  const uint64_t stale_rev = s_xian.revision_id;
  EXPECT_TRUE(session.FetchCandidates(stale_rev, 0, 10).empty());
  EXPECT_EQ(static_cast<int>(session.SelectCandidate(1, stale_rev).effect),
            static_cast<int>(ActionEffect::kNone));
  EXPECT_TRUE(!session.FetchCandidates(s_locked.revision_id, 0, 10).empty());

  // Toggle OFF restores unlocked state.
  SessionSnapshot s_unlocked = session.ToggleSyllableLock(0, xi_id);
  for (const auto& chip : s_unlocked.left_syllables) {
    EXPECT_TRUE(!chip.is_locked);
  }

  // Dirty all state fields, then Reset() -> verify 100% wipe (Invariant 7).
  session.Reset();
  session.SetExternalContext("今天天气非常好我们去玩");
  session.PushLiteralChar('a');
  SessionSnapshot dirty = TypeDigits(session, "546842692674264");
  const Candidate* jt = FindCand(dirty.top_candidates, "今天");
  if (jt != nullptr) {
    dirty = session.SelectCandidate(jt->cand_id, dirty.revision_id);
  }
  const uint64_t pre_reset_rev = dirty.revision_id;

  SessionSnapshot reset_snap = session.Reset();
  EXPECT_EQ(static_cast<int>(reset_snap.state), static_cast<int>(InputState::kIdle));
  EXPECT_TRUE(reset_snap.preedit.clear_marked_text);
  EXPECT_TRUE(reset_snap.preedit.full_text.empty());
  EXPECT_EQ(reset_snap.preedit.full_utf16_len, 0u);
  EXPECT_TRUE(reset_snap.top_candidates.empty());
  EXPECT_TRUE(!session.CanUndoLastCommit());
  EXPECT_TRUE(session.FetchCandidates(pre_reset_rev, 0, 10).empty());
  SessionSnapshot bs_after_reset = session.Backspace();
  EXPECT_EQ(static_cast<int>(bs_after_reset.effect),
            static_cast<int>(ActionEffect::kPassThroughBackspace));

  // Verify literal-prefix Backspace (Branch 4) and ForceCommit().
  session.PushLiteralChar('v');
  session.PushLiteralChar('2');
  SessionSnapshot lit_bs1 = session.Backspace();
  EXPECT_EQ(static_cast<int>(lit_bs1.effect), static_cast<int>(ActionEffect::kUpdated));
  EXPECT_EQ(lit_bs1.preedit.full_text, "v");
  EXPECT_TRUE(!lit_bs1.preedit.clear_marked_text);

  TypeDigits(session, "64426");
  SessionSnapshot fc = session.ForceCommit();
  EXPECT_EQ(static_cast<int>(fc.effect), static_cast<int>(ActionEffect::kCommitted));
  EXPECT_EQ(fc.commit_text, "v你好");
  EXPECT_TRUE(fc.preedit.clear_marked_text);
  EXPECT_TRUE(session.CanUndoLastCommit());
  SessionSnapshot fc_undo = session.UndoLastCommit();
  EXPECT_EQ(fc_undo.undo_delete_utf16_len, 3u);
  EXPECT_EQ(fc_undo.preedit.segments[0].text, "v");
}

}  // namespace

int main() {
  SessionFixture fx;
  if (!BuildSessionFixture("qizi_test_composition_session", &fx)) {
    return 1;
  }

  qizi::t9::ResourcePaths paths{};
  paths.core_dict_path = fx.core_path;
  paths.fallback_dict_path = fx.fallback_path;
  paths.kenlm_path = fx.klm_path;
  std::string err;
  auto res = qizi::t9::EngineResources::Load(paths, &err);
  EXPECT_TRUE(res != nullptr);
  if (!res) {
    std::cerr << "EngineResources::Load failed: " << err << "\n";
    return 1;
  }

  TestInvariant1MixedAlnumPrefixIsolation(res);
  TestInvariants2And3PrefixGuaranteeAndPartialSelectKeepTail(res);
  TestInvariant4PartialSelectBackspaceAtomicUnlock(res);
  TestInvariant5MultiSegmentLifoUnlock(res);
  TestInvariant6PostCommitUndoAndUserDbRollback(fx);
  TestInvariant7ResetLocksUtf16AndRevisionLock(res);

  if (g_failures > 0) {
    std::cerr << "test_composition_session FAILED with " << g_failures << " failure(s).\n";
    return 1;
  }
  std::cout << "test_composition_session PASSED (all 7 invariants verified).\n";
  return 0;
}

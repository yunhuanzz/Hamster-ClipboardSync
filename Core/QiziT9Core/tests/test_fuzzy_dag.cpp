#include <iostream>
#include <string>
#include <string_view>

#include "qizi/syllable_dag.h"
#include "qizi/syllable_table.h"
#include "qizi_t9_core.h"

namespace {

int g_failures = 0;

#define EXPECT_TRUE(cond)                                                              \
  do {                                                                                 \
    if (!(cond)) {                                                                     \
      std::cerr << "[FAIL] " << __FILE__ << ":" << __LINE__ << " EXPECT_TRUE(" #cond   \
                << ")\n";                                                              \
      ++g_failures;                                                                    \
    }                                                                                  \
  } while (0)

#define EXPECT_EQ(a, b)                                                                \
  do {                                                                                 \
    const auto _va = (a);                                                              \
    const auto _vb = (b);                                                              \
    if (!(_va == _vb)) {                                                               \
      std::cerr << "[FAIL] " << __FILE__ << ":" << __LINE__ << " EXPECT_EQ(" #a ", "   \
                << #b << ") got " << _va << " vs " << _vb << "\n";                     \
      ++g_failures;                                                                    \
    }                                                                                  \
  } while (0)

const qizi::t9::SyllableDagEdge* FindEdge(const qizi::t9::SyllableDagCache& dag,
                                          uint16_t start,
                                          uint16_t end,
                                          std::string_view pinyin) {
  const uint16_t sid = qizi::t9::FindCanonicalSyllableId(pinyin);
  if (sid == qizi::t9::kInvalidSyllableId || end >= dag.layer_count()) {
    return nullptr;
  }
  for (const auto& e : dag.Layer(end)) {
    if (e.start == start && e.end == end && e.syllable_id == sid) {
      return &e;
    }
  }
  return nullptr;
}

void PushAll(qizi::t9::SyllableDagCache* dag, std::string_view digits) {
  dag->Reset();
  for (char c : digits) {
    EXPECT_TRUE(dag->PushDigit(c));
  }
}

void TestSingleFlagToggle(qizi::t9::SyllableDagCache* dag,
                          std::string_view t9_digits,
                          std::string_view target_pinyin,
                          uint32_t flag) {
  using namespace qizi::t9;
  const uint16_t n = static_cast<uint16_t>(t9_digits.size());

  // 1) With kFuzzyNone: target must NOT appear (must be strictly gated by flag).
  dag->SetFuzzyFlags(kFuzzyNone);
  PushAll(dag, t9_digits);
  EXPECT_TRUE(FindEdge(*dag, 0, n, target_pinyin) == nullptr);
  for (size_t pos = 1; pos <= n; ++pos) {
    for (const auto& e : dag->Layer(pos)) {
      EXPECT_TRUE(!e.is_fuzzy());
      EXPECT_EQ(e.fuzzy_flags, static_cast<uint32_t>(kFuzzyNone));
    }
  }

  // 2) Dynamically enable `flag`: target MUST appear as a fuzzy edge with exact flag tag.
  dag->SetFuzzyFlags(flag);
  const SyllableDagEdge* edge = FindEdge(*dag, 0, n, target_pinyin);
  EXPECT_TRUE(edge != nullptr);
  if (edge != nullptr) {
    EXPECT_TRUE(edge->is_fuzzy());
    EXPECT_EQ(edge->fuzzy_flags, flag);
  }

  // 3) Dynamically disable back to kFuzzyNone: target MUST disappear again.
  dag->SetFuzzyFlags(kFuzzyNone);
  EXPECT_TRUE(FindEdge(*dag, 0, n, target_pinyin) == nullptr);
}

void TestAllNineFuzzyFlagsDynamically() {
  using namespace qizi::t9;
  SyllableMatcher matcher(DefaultSyllableTable());
  SyllableDagCache dag(&matcher, kFuzzyNone);

  // 1. z <-> zh
  TestSingleFlagToggle(&dag, "94", "zhi", kFuzzyZ_Zh);
  TestSingleFlagToggle(&dag, "944", "zi", kFuzzyZ_Zh);
  TestSingleFlagToggle(&dag, "9264", "zhang", kFuzzyZ_Zh);

  // 2. c <-> ch
  TestSingleFlagToggle(&dag, "24", "chi", kFuzzyC_Ch);
  TestSingleFlagToggle(&dag, "244", "ci", kFuzzyC_Ch);

  // 3. s <-> sh
  TestSingleFlagToggle(&dag, "74", "shi", kFuzzyS_Sh);
  TestSingleFlagToggle(&dag, "744", "si", kFuzzyS_Sh);

  // 4. n <-> l
  TestSingleFlagToggle(&dag, "526", "nan", kFuzzyN_L);
  TestSingleFlagToggle(&dag, "626", "lan", kFuzzyN_L);
  TestSingleFlagToggle(&dag, "58", "nv", kFuzzyN_L);
  TestSingleFlagToggle(&dag, "68", "lv", kFuzzyN_L);

  // 5. f <-> h (including non-standard surface "fua" -> "hua")
  TestSingleFlagToggle(&dag, "382", "hua", kFuzzyF_H);
  TestSingleFlagToggle(&dag, "426", "fan", kFuzzyF_H);
  TestSingleFlagToggle(&dag, "326", "han", kFuzzyF_H);

  // 6. an <-> ang
  TestSingleFlagToggle(&dag, "9426", "zhang", kFuzzyAn_Ang);
  TestSingleFlagToggle(&dag, "94264", "zhan", kFuzzyAn_Ang);
  TestSingleFlagToggle(&dag, "5426", "liang", kFuzzyAn_Ang);

  // 7. en <-> eng
  TestSingleFlagToggle(&dag, "7436", "sheng", kFuzzyEn_Eng);
  TestSingleFlagToggle(&dag, "74364", "shen", kFuzzyEn_Eng);
  TestSingleFlagToggle(&dag, "36", "eng", kFuzzyEn_Eng);

  // 8. in <-> ing
  TestSingleFlagToggle(&dag, "546", "jing", kFuzzyIn_Ing);
  TestSingleFlagToggle(&dag, "9464", "xin", kFuzzyIn_Ing);

  // 9. r <-> l
  TestSingleFlagToggle(&dag, "5264", "rang", kFuzzyR_L);
  TestSingleFlagToggle(&dag, "7264", "lang", kFuzzyR_L);
  TestSingleFlagToggle(&dag, "54", "ri", kFuzzyR_L);
}

void TestCombinedFuzzyFlagsAndIncrementalEquivalence() {
  using namespace qizi::t9;
  SyllableMatcher matcher(DefaultSyllableTable());
  SyllableDagCache dag(&matcher, kFuzzyNone);
  SyllableDagCache full(&matcher, kFuzzyNone);

  // "926" ("zan") -> "zhang" requires BOTH kFuzzyZ_Zh AND kFuzzyAn_Ang.
  PushAll(&dag, "926");
  EXPECT_TRUE(FindEdge(dag, 0, 3, "zan") != nullptr);
  EXPECT_TRUE(!FindEdge(dag, 0, 3, "zan")->is_fuzzy());
  EXPECT_TRUE(FindEdge(dag, 0, 3, "zhang") == nullptr);

  dag.SetFuzzyFlags(kFuzzyZ_Zh);
  EXPECT_TRUE(FindEdge(dag, 0, 3, "zhang") == nullptr);

  dag.SetFuzzyFlags(kFuzzyAn_Ang);
  EXPECT_TRUE(FindEdge(dag, 0, 3, "zhang") == nullptr);

  const uint32_t both = kFuzzyZ_Zh | kFuzzyAn_Ang;
  dag.SetFuzzyFlags(both);
  const auto* e = FindEdge(dag, 0, 3, "zhang");
  EXPECT_TRUE(e != nullptr);
  if (e != nullptr) {
    EXPECT_TRUE(e->is_fuzzy());
    EXPECT_EQ(e->fuzzy_flags, both);
  }
  // Exact "zan" remains exact (not overwritten by fuzzy).
  const auto* exact_zan = FindEdge(dag, 0, 3, "zan");
  EXPECT_TRUE(exact_zan != nullptr && !exact_zan->is_fuzzy());

  // Incremental PushDigit + Backspace with fuzzy enabled must match full rebuild 100%.
  const uint32_t multi_flags = kFuzzyZ_Zh | kFuzzyS_Sh | kFuzzyN_L | kFuzzyAn_Ang | kFuzzyIn_Ing;
  SyllableDagCache inc(&matcher, multi_flags);
  const std::string seq = "9443265467426";
  for (char c : seq) {
    EXPECT_TRUE(inc.PushDigit(c));
    EXPECT_TRUE(full.RebuildFull(inc.keys(), multi_flags));
    EXPECT_TRUE(inc.Equals(full));
  }
  // Hot toggle fuzzy flags off mid-session and verify equivalence with full rebuild.
  inc.SetFuzzyFlags(kFuzzyNone);
  EXPECT_TRUE(full.RebuildFull(inc.keys(), kFuzzyNone));
  EXPECT_TRUE(inc.Equals(full));

  // Verify no-op SetFuzzyFlags does not trigger unnecessary full rebuild.
  const uint64_t rebuilds_before = inc.stats().full_rebuilds;
  inc.SetFuzzyFlags(kFuzzyNone);
  EXPECT_EQ(inc.stats().full_rebuilds, rebuilds_before);
}

void TestSessionConfigHotToggle() {
  using namespace qizi::t9;
  std::string err;
  auto res = EngineResources::Load(ResourcePaths{}, &err);
  EXPECT_TRUE(res != nullptr);

  EngineConfig cfg{};
  cfg.fuzzy_flags = kFuzzyNone;
  CompositionSession session(res, cfg);
  auto snap1 = session.PushDigit('9');
  EXPECT_TRUE(snap1.effect == ActionEffect::kUpdated);
  auto snap2 = session.PushDigit('4');
  EXPECT_TRUE(snap2.effect == ActionEffect::kUpdated);

  cfg.fuzzy_flags = kFuzzyZ_Zh | kFuzzyAn_Ang;
  session.UpdateConfig(cfg);
  auto snap3 = session.Backspace();
  EXPECT_TRUE(snap3.effect == ActionEffect::kUpdated);
  auto snap4 = session.Reset();
  EXPECT_TRUE(snap4.preedit.clear_marked_text);
}

}  // namespace

int main() {
  TestAllNineFuzzyFlagsDynamically();
  TestCombinedFuzzyFlagsAndIncrementalEquivalence();
  TestSessionConfigHotToggle();
  if (g_failures > 0) {
    std::cerr << "test_fuzzy_dag FAILED with " << g_failures << " failure(s).\n";
    return 1;
  }
  std::cout << "test_fuzzy_dag PASSED.\n";
  return 0;
}

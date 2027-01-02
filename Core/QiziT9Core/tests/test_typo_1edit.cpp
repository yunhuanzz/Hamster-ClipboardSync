#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <string_view>
#include <vector>

#include "qizi/beam_decoder.h"
#include "qizi/kenlm_model.h"
#include "qizi/qdict_reader.h"
#include "qizi/qdict_writer.h"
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

void Test3x3AdjacencyMatrixStrict() {
  using namespace qizi::t9;
  EXPECT_EQ(std::string(T9AdjacentNeighbors('2')), std::string("35"));
  EXPECT_EQ(std::string(T9AdjacentNeighbors('3')), std::string("26"));
  EXPECT_EQ(std::string(T9AdjacentNeighbors('4')), std::string("57"));
  EXPECT_EQ(std::string(T9AdjacentNeighbors('5')), std::string("2468"));
  EXPECT_EQ(std::string(T9AdjacentNeighbors('6')), std::string("359"));
  EXPECT_EQ(std::string(T9AdjacentNeighbors('7')), std::string("48"));
  EXPECT_EQ(std::string(T9AdjacentNeighbors('8')), std::string("579"));
  EXPECT_EQ(std::string(T9AdjacentNeighbors('9')), std::string("68"));
  EXPECT_TRUE(T9AdjacentNeighbors('1').empty());
  EXPECT_TRUE(T9AdjacentNeighbors('0').empty());

  // Diagonal and distant pairs MUST NOT be adjacent (4-adjacency only!).
  EXPECT_TRUE(!AreT9KeysAdjacent('2', '4'));
  EXPECT_TRUE(!AreT9KeysAdjacent('2', '6'));
  EXPECT_TRUE(!AreT9KeysAdjacent('3', '5'));
  EXPECT_TRUE(!AreT9KeysAdjacent('4', '8'));
  EXPECT_TRUE(!AreT9KeysAdjacent('6', '8'));
  EXPECT_TRUE(!AreT9KeysAdjacent('7', '9'));
  EXPECT_TRUE(!AreT9KeysAdjacent('2', '8'));
  EXPECT_TRUE(!AreT9KeysAdjacent('4', '6'));

  // Symmetry check across all T9 digits '2'..'9'.
  for (char a = '2'; a <= '9'; ++a) {
    for (char b = '2'; b <= '9'; ++b) {
      EXPECT_EQ(AreT9KeysAdjacent(a, b), AreT9KeysAdjacent(b, a));
    }
  }
}

void Test1EditRecallAndAntiFalsePositiveGuards() {
  using namespace qizi::t9;
  const auto dir = MakeTempDir("qizi_test_typo_1edit");
  const std::string core_path = (dir / "core.qdict").string();
  const std::string arpa_path = (dir / "chat.arpa").string();
  const std::string klm_path = (dir / "chat_q8.klm").string();

  std::vector<DictInputEntry> core_entries = {
      {"今天", "jin tian", -2.00, kWordFlagCoreWord},
      {"天气", "tian qi", -2.05, kWordFlagCoreWord},
      {"真好", "zhen hao", -2.10, kWordFlagCoreWord},
      {"什么", "shen me", -1.95, kWordFlagCoreWord},
      {"就是", "jiu shi", -1.90, kWordFlagCoreWord},
      {"不错", "bu cuo", -2.10, kWordFlagCoreWord},
      {"你好", "ni hao", -1.85, kWordFlagCoreWord},
      {"先去", "xian qu", -2.10, kWordFlagCoreWord},
      {"想去", "xiang qu", -2.00, kWordFlagCoreWord},
      {"晚上", "wan shang", -2.10, kWordFlagCoreWord},
      {"我们", "wo men", -1.95, kWordFlagCoreWord},
      {"一起", "yi qi", -2.05, kWordFlagCoreWord},
      {"吃饭", "chi fan", -2.10, kWordFlagCoreWord},
      // Singles (including 0-edit exact chars for "di" = 34, "hao" = 426, "shi"/"si" fuzzy test)
      {"的", "de", -1.20, kWordFlagSingleL1},
      {"地", "di", -3.20, kWordFlagSingleL1},
      {"好", "hao", -2.60, kWordFlagSingleL1},
      {"是", "shi", -1.50, kWordFlagSingleL1},
      {"四", "si", -2.00, kWordFlagSingleL1},
      {"你", "ni", -1.50, kWordFlagSingleL1},
      {"天", "tian", -1.80, kWordFlagSingleL1},
      {"气", "qi", -2.20, kWordFlagSingleL1},
      {"先", "xian", -2.30, kWordFlagSingleL1},
      {"想", "xiang", -1.90, kWordFlagSingleL1},
      {"去", "qu", -2.00, kWordFlagSingleL1},
  };

  std::string err;
  EXPECT_TRUE(CompileQDict(core_entries, QDictKind::kCore, core_path, nullptr, &err));

  {
    std::ofstream out(arpa_path, std::ios::binary);
    out << "\\data\\\n"
        << "ngram 1=16\n"
        << "ngram 2=8\n"
        << "ngram 3=2\n"
        << "\n"
        << "\\1-grams:\n"
        << "-6.5000\t<unk>\t0.0000\n"
        << "-99.0000\t<s>\t-0.3000\n"
        << "-1.2000\t</s>\t0.0000\n"
        << "-1.1000\t今天\t-0.2000\n"
        << "-1.1000\t天气\t-0.2000\n"
        << "-1.2000\t真好\t-0.2000\n"
        << "-1.0000\t你好\t-0.2000\n"
        << "-1.1000\t什么\t-0.2000\n"
        << "-1.1000\t就是\t-0.2000\n"
        << "-1.1000\t不错\t-0.2000\n"
        << "-1.2000\t先去\t-0.2000\n"
        << "-1.1500\t想去\t-0.2000\n"
        << "-1.2000\t我们\t-0.2000\n"
        << "-1.2000\t一起\t-0.2000\n"
        << "-1.2000\t吃饭\t-0.2000\n"
        << "-4.5000\t地\t-0.1000\n"
        << "\n"
        << "\\2-grams:\n"
        << "-0.2500\t今天 天气\t-0.1000\n"
        << "-0.2500\t天气 真好\t-0.1000\n"
        << "-0.2000\t真好 </s>\n"
        << "-0.2000\t你好 </s>\n"
        << "-0.2000\t先去 </s>\n"
        << "-0.2500\t我们 一起\t-0.1000\n"
        << "-0.2500\t一起 吃饭\t-0.1000\n"
        << "-0.2000\t吃饭 </s>\n"
        << "\n"
        << "\\3-grams:\n"
        << "-0.1000\t今天 天气 真好\n"
        << "-0.1000\t我们 一起 吃饭\n"
        << "\n"
        << "\\end\\\n";
  }
  EXPECT_TRUE(KenLmModel::CompileArpaToQuantizedKlm(arpa_path, klm_path, 8, 8, &err));

  QDictReader core_dict;
  KenLmModel kenlm;
  EXPECT_TRUE(core_dict.Open(core_path, &err));
  EXPECT_TRUE(kenlm.Open(klm_path, &err));
  SyllableMatcher matcher(core_dict.syllable_table(), core_dict.syllable_count());

  EngineConfig cfg{};
  cfg.typo.enable_1edit_adj_sub = true;
  cfg.typo.enable_1edit_omission = true;
  cfg.typo.min_syllables_per_edit = 4;
  cfg.typo.forbid_consecutive_edits = true;
  cfg.typo.trigger_exact_score_floor = -18.0f;

  BeamLayerCache beam(&core_dict, nullptr, &matcher, &kenlm, cfg);
  std::vector<Candidate> cands;

  // --- E-group 3x3 adjacent-key substitution recall (Spec V.3 table E001-E005) ---

  // E001: 8456 -> 8426 (5->2): "今天天气" with typo "546 8456 8426 74"
  EXPECT_TRUE(beam.RebuildFull("5468456842674"));
  beam.CollectCandidates(&cands);
  EXPECT_TRUE(!cands.empty());
  EXPECT_EQ(cands.front().text, std::string("今天天气"));
  EXPECT_TRUE(cands.front().used_1edit);
  EXPECT_TRUE(cands.front().bucket == CandidateBucket::kBucket0_PrimaryFull);

  // E002: 7536 -> 7436 (5->4): "什么" = 7436 63, mistyped as "753663"
  EXPECT_TRUE(beam.RebuildFull("753663"));
  beam.CollectCandidates(&cands);
  EXPECT_TRUE(!cands.empty());
  EXPECT_EQ(cands.front().text, std::string("什么"));
  EXPECT_TRUE(cands.front().used_1edit);

  // E003: 578 -> 548 (7->4): "就是" = 548 744, mistyped as "578744"
  EXPECT_TRUE(beam.RebuildFull("578744"));
  beam.CollectCandidates(&cands);
  EXPECT_TRUE(!cands.empty());
  EXPECT_EQ(cands.front().text, std::string("就是"));
  EXPECT_TRUE(cands.front().used_1edit);

  // E004: 29 -> 28 (9->8): "不错" = 28 286, mistyped as "29286"
  EXPECT_TRUE(beam.RebuildFull("29286"));
  beam.CollectCandidates(&cands);
  EXPECT_TRUE(!cands.empty());
  EXPECT_EQ(cands.front().text, std::string("不错"));
  EXPECT_TRUE(cands.front().used_1edit);

  // E005: 34 -> 64 (3->6): "你好" = 64 426, mistyped as "34426" (note 34="di" IS a valid exact
  // syllable, producing weak 0-edit "地好" below trigger_exact_score_floor -> "你好" promoted!).
  EXPECT_TRUE(beam.RebuildFull("34426"));
  beam.CollectCandidates(&cands);
  EXPECT_TRUE(!cands.empty());
  const Candidate* nihao_e005 = FindCand(cands, "你好");
  EXPECT_TRUE(nihao_e005 != nullptr);
  if (nihao_e005 != nullptr) {
    EXPECT_TRUE(nihao_e005->used_1edit);
  }
  // When trigger_exact_score_floor is raised above weak "地好", "你好" wins Top-1.
  {
    EngineConfig low_floor_cfg = cfg;
    low_floor_cfg.typo.trigger_exact_score_floor = -10.0f;
    BeamLayerCache beam_e005(&core_dict, nullptr, &matcher, &kenlm, low_floor_cfg);
    EXPECT_TRUE(beam_e005.RebuildFull("34426"));
    beam_e005.CollectCandidates(&cands);
    EXPECT_TRUE(!cands.empty());
    EXPECT_EQ(cands.front().text, std::string("你好"));
    EXPECT_TRUE(cands.front().used_1edit);
  }

  // --- Single-key omission recall ---
  // "天气" = 8426 74, omitted '2' -> "84674" (span "846" has no exact syllable match).
  EXPECT_TRUE(beam.RebuildFull("84674"));
  beam.CollectCandidates(&cands);
  EXPECT_TRUE(!cands.empty());
  EXPECT_EQ(cands.front().text, std::string("天气"));
  EXPECT_TRUE(cands.front().used_1edit);

  // "你好" = 64 426, omitted '2' -> "6446" (span "46" has no exact syllable match).
  EXPECT_TRUE(beam.RebuildFull("6446"));
  beam.CollectCandidates(&cands);
  EXPECT_TRUE(!cands.empty());
  EXPECT_EQ(cands.front().text, std::string("你好"));
  EXPECT_TRUE(cands.front().used_1edit);

  // --- Anti-False-Positive Guard 1: max 1 edit per 4-6 syllables ---
  // "你好" (2 syllables) with TWO edits ("34"->64 AND "526"->426 = "34526"):
  // 2 edits in 2 syllables MUST be blocked!
  EXPECT_TRUE(beam.RebuildFull("34526"));
  beam.CollectCandidates(&cands);
  EXPECT_TRUE(FindCand(cands, "你好") == nullptr);

  // --- Anti-False-Positive Guard 2: forbid consecutive-key edits ---
  // Even with min_syllables_per_edit = 1, two consecutive-key edits on adjacent keys
  // ("64 426": edit last key of syl1 '4'->'5' AND first key of syl2 '4'->'5' -> "65526")
  // MUST be rejected when forbid_consecutive_edits == true!
  {
    EngineConfig consec_cfg = cfg;
    consec_cfg.typo.min_syllables_per_edit = 1;
    consec_cfg.typo.forbid_consecutive_edits = true;
    BeamLayerCache beam_consec(&core_dict, nullptr, &matcher, &kenlm, consec_cfg);
    EXPECT_TRUE(beam_consec.RebuildFull("65526"));
    beam_consec.CollectCandidates(&cands);
    EXPECT_TRUE(FindCand(cands, "你好") == nullptr);
  }

  // --- Anti-False-Positive Guard 3: explicit -w_fuzzy_pen and -w_1edit_pen penalties ---
  {
    EngineConfig fuz_cfg = cfg;
    fuz_cfg.fuzzy_flags = kFuzzyS_Sh;
    BeamLayerCache beam_fuz(&core_dict, nullptr, &matcher, &kenlm, fuz_cfg);
    // Exact "74" ("si") vs fuzzy "74" -> "shi": exact "四" must strictly beat fuzzy "是"
    // or at minimum carry the explicit -w_fuzzy_pen and land in Bucket 3.
    EXPECT_TRUE(beam_fuz.RebuildFull("74"));
    beam_fuz.CollectCandidates(&cands);
    const Candidate* exact_si = FindCand(cands, "四");
    const Candidate* fuzzy_shi = FindCand(cands, "是");
    EXPECT_TRUE(exact_si != nullptr && fuzzy_shi != nullptr);
    if (exact_si != nullptr && fuzzy_shi != nullptr) {
      EXPECT_TRUE(!exact_si->used_fuzzy);
      EXPECT_TRUE(fuzzy_shi->used_fuzzy);
      EXPECT_TRUE(exact_si->bucket == CandidateBucket::kBucket0_PrimaryFull);
      EXPECT_TRUE(fuzzy_shi->bucket == CandidateBucket::kBucket3_FuzzyOrTypo);
      EXPECT_TRUE(exact_si->total_score > fuzzy_shi->total_score);
    }
  }

  // --- Anti-False-Positive Guard 4: 0-edit Top-1 protection (trigger_exact_score_floor) ---
  // Valid 0-edit input "942678" ("先去", exact Core word, high score > -18.0).
  // Even though "9426" omits '4' from "94264" ("想去", slightly higher static/LM prior),
  // enabling 1-edit MUST NOT displace 0-edit Top-1 "先去"! "想去" MUST stay in Bucket 3!
  EXPECT_TRUE(beam.RebuildFull("942678"));
  beam.CollectCandidates(&cands);
  EXPECT_TRUE(!cands.empty());
  EXPECT_EQ(cands.front().text, std::string("先去"));
  EXPECT_TRUE(!cands.front().used_1edit);
  EXPECT_TRUE(cands.front().bucket == CandidateBucket::kBucket0_PrimaryFull);

  const Candidate* xiangqu = FindCand(cands, "想去");
  if (xiangqu != nullptr) {
    EXPECT_TRUE(xiangqu->used_1edit);
    EXPECT_TRUE(xiangqu->bucket == CandidateBucket::kBucket3_FuzzyOrTypo);
  }

  // Also check valid 0-edit sentence "今天天气真好" is 100% unharmed with 1-edit ON vs OFF.
  EngineConfig off_cfg = cfg;
  off_cfg.typo.enable_1edit_adj_sub = false;
  off_cfg.typo.enable_1edit_omission = false;
  BeamLayerCache beam_off(&core_dict, nullptr, &matcher, &kenlm, off_cfg);

  EXPECT_TRUE(beam.RebuildFull("54684268426749436426"));
  EXPECT_TRUE(beam_off.RebuildFull("54684268426749436426"));
  std::vector<Candidate> c_on, c_off;
  beam.CollectCandidates(&c_on);
  beam_off.CollectCandidates(&c_off);
  EXPECT_TRUE(!c_on.empty() && !c_off.empty());
  EXPECT_EQ(c_on.front().text, c_off.front().text);
  EXPECT_EQ(c_on.front().text, std::string("今天天气真好"));
  EXPECT_TRUE(!c_on.front().used_1edit);

  std::filesystem::remove_all(dir);
}

void TestLen1Omit1RecoveryAndMarginGuard() {
  using namespace qizi::t9;
  const auto dir = MakeTempDir("qizi_test_typo_len1_omit");
  const std::string core_path = (dir / "core.qdict").string();
  const std::string arpa_path = (dir / "chat.arpa").string();
  const std::string klm_path = (dir / "chat_q8.klm").string();

  std::vector<DictInputEntry> core_entries = {
      {"到了", "dao le", -1.95, kWordFlagCoreWord},
      {"好吧", "hao ba", -2.00, kWordFlagCoreWord},
      {"到", "dao", -2.20, kWordFlagSingleL1},
      {"好", "hao", -2.10, kWordFlagSingleL1},
      {"了", "le", -1.50, kWordFlagSingleL1},
      {"吧", "ba", -2.10, kWordFlagSingleL1},
      {"啊", "a", -2.40, kWordFlagSingleL1},
      {"饿", "e", -3.20, kWordFlagSingleL1},
      // Rare 2-key syllable ("lo" = 56 -> omit '5' -> '6') with very low static logp (< -3.6)
      // must be filtered out on 1-digit omit_1 to prevent fan-out explosion.
      {"咯", "lo", -5.20, kWordFlagSingleL1},
  };
  std::string err;
  EXPECT_TRUE(CompileQDict(core_entries, QDictKind::kCore, core_path, nullptr, &err));

  {
    std::ofstream out(arpa_path, std::ios::binary);
    out << "\\data\\\n"
        << "ngram 1=7\n"
        << "ngram 2=4\n\n"
        << "\\1-grams:\n"
        << "-6.5000\t<unk>\t0.0000\n"
        << "-99.0000\t<s>\t-0.2000\n"
        << "-1.2000\t</s>\t0.0000\n"
        << "-1.0000\t到了\t-0.2000\n"
        << "-1.0000\t好吧\t-0.2000\n"
        << "-1.5000\t到\t-0.2000\n"
        << "-1.5000\t好\t-0.2000\n\n"
        << "\\2-grams:\n"
        << "-0.2000\t<s> 到了\n"
        << "-0.2000\t到了 </s>\n"
        << "-0.2000\t<s> 好吧\n"
        << "-0.2000\t好吧 </s>\n\n"
        << "\\end\\\n";
  }
  EXPECT_TRUE(KenLmModel::CompileArpaToQuantizedKlm(arpa_path, klm_path, 8, 8, &err));

  QDictReader core_dict;
  KenLmModel kenlm;
  EXPECT_TRUE(core_dict.Open(core_path, &err));
  EXPECT_TRUE(kenlm.Open(klm_path, &err));
  SyllableMatcher matcher(core_dict.syllable_table(), core_dict.syllable_count());

  // 1) SyllableDagCache::Collect1EditEdges must emit 1-digit omit_1 on '3' (e -> le) and '2' (a -> ba).
  SyllableDagCache dag(&matcher, kFuzzyNone);
  EXPECT_TRUE(dag.RebuildFull("3263", kFuzzyNone));
  std::vector<SyllableDagEdge> e3;
  dag.Collect1EditEdges(4, /*enable_adj_sub=*/false, /*enable_omission=*/true, &e3);
  const uint16_t sid_le = FindCanonicalSyllableId("le");
  bool saw_le_omit = false;
  for (const auto& e : e3) {
    if (e.start == 3 && e.end == 4 && e.syllable_id == sid_le && e.is_1edit_omit()) {
      saw_le_omit = true;
    }
  }
  EXPECT_TRUE(saw_le_omit);

  // 2) Full Word Lattice recovery of "到了" from "3263" (dao=326 + le=53 omitted '5' -> '3')
  //    and "好吧" from "4262" (hao=426 + ba=22 omitted '2' -> '2').
  EngineConfig cfg{};
  cfg.typo.enable_1edit_adj_sub = true;
  cfg.typo.enable_1edit_omission = true;
  BeamLayerCache beam(&core_dict, nullptr, &matcher, &kenlm, cfg);

  std::vector<Candidate> cands;
  EXPECT_TRUE(beam.RebuildFull("3263"));
  beam.CollectCandidates(&cands);
  const Candidate* daole = FindCand(cands, "到了");
  EXPECT_TRUE(daole != nullptr);
  if (daole != nullptr) {
    EXPECT_TRUE(daole->used_1edit);
  }

  EXPECT_TRUE(beam.RebuildFull("4262"));
  beam.CollectCandidates(&cands);
  const Candidate* haoba = FindCand(cands, "好吧");
  EXPECT_TRUE(haoba != nullptr);
  if (haoba != nullptr) {
    EXPECT_TRUE(haoba->used_1edit);
  }

  // 3) Rare 2-key syllable ("lo" = 56, logp=-5.20 < -3.6) must NOT explode into 1-digit omit_1
  //    standalone single-char arcs on "6".
  EXPECT_TRUE(beam.RebuildFull("6"));
  beam.CollectCandidates(&cands);
  EXPECT_TRUE(FindCand(cands, "咯") == nullptr);

  std::filesystem::remove_all(dir);
}

}  // namespace

int main() {
  Test3x3AdjacencyMatrixStrict();
  Test1EditRecallAndAntiFalsePositiveGuards();
  TestLen1Omit1RecoveryAndMarginGuard();
  if (g_failures > 0) {
    std::cerr << "test_typo_1edit FAILED with " << g_failures << " failure(s).\n";
    return 1;
  }
  std::cout << "test_typo_1edit PASSED.\n";
  return 0;
}

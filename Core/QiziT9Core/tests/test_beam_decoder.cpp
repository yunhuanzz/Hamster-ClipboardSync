#include <cmath>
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

int FindCandidateIndex(const std::vector<qizi::t9::Candidate>& cands, std::string_view text) {
  for (size_t i = 0; i < cands.size(); ++i) {
    if (cands[i].text == text) {
      return static_cast<int>(i);
    }
  }
  return -1;
}

bool CandidatesExactEqual(const std::vector<qizi::t9::Candidate>& a,
                          const std::vector<qizi::t9::Candidate>& b) {
  if (a.size() != b.size()) {
    return false;
  }
  for (size_t i = 0; i < a.size(); ++i) {
    if (a[i].text != b[i].text || a[i].bucket != b[i].bucket ||
        a[i].digit_start != b[i].digit_start || a[i].digit_end != b[i].digit_end ||
        a[i].is_full_cover != b[i].is_full_cover || a[i].is_fallback != b[i].is_fallback ||
        a[i].used_fuzzy != b[i].used_fuzzy || a[i].used_1edit != b[i].used_1edit ||
        std::fabs(a[i].total_score - b[i].total_score) > 1e-5f) {
      return false;
    }
  }
  return true;
}

struct TestFixture {
  std::filesystem::path dir;
  std::string core_path;
  std::string fallback_path;
  std::string klm_path;
  qizi::t9::QDictReader core_dict;
  qizi::t9::QDictReader fallback_dict;
  qizi::t9::SyllableMatcher matcher;
  qizi::t9::KenLmModel kenlm;

  ~TestFixture() {
    core_dict.Close();
    fallback_dict.Close();
    kenlm.Close();
    std::filesystem::remove_all(dir);
  }
};

bool BuildFixture(const char* name, TestFixture* fx) {
  using namespace qizi::t9;
  fx->dir = MakeTempDir(name);
  fx->core_path = (fx->dir / "core.qdict").string();
  fx->fallback_path = (fx->dir / "fallback.qdict").string();
  fx->klm_path = (fx->dir / "chat_q8.klm").string();

  std::vector<DictInputEntry> core_entries = {
      // Multi-syllable Core phrases
      {"今天", "jin tian", -2.10, kWordFlagCoreWord},
      {"天气", "tian qi", -2.20, kWordFlagCoreWord},
      {"真好", "zhen hao", -2.30, kWordFlagCoreWord},
      {"外卖", "wai mai", -2.40, kWordFlagCoreWord},
      {"现在", "xian zai", -2.15, kWordFlagCoreWord},
      {"西安", "xi an", -2.50, kWordFlagCoreWord},
      {"中午", "zhong wu", -2.40, kWordFlagCoreWord},
      {"吃饭", "chi fan", -2.35, kWordFlagCoreWord},
      {"你好", "ni hao", -2.05, kWordFlagCoreWord},
      {"明天", "ming tian", -2.25, kWordFlagCoreWord},
      {"我们", "wo men", -2.00, kWordFlagCoreWord},
      {"一起", "yi qi", -2.20, kWordFlagCoreWord},
      // Single-syllable Core chars
      {"我", "wo", -1.40, kWordFlagSingleL1},
      {"在", "zai", -1.50, kWordFlagSingleL1},
      {"今", "jin", -2.60, kWordFlagSingleL1},
      {"金", "jin", -2.70, kWordFlagSingleL1},
      {"进", "jin", -2.80, kWordFlagSingleL1},
      {"气", "qi", -2.30, kWordFlagSingleL1},
      {"起", "qi", -2.35, kWordFlagSingleL1},
      {"去", "qu", -2.00, kWordFlagSingleL1},
      {"真", "zhen", -2.40, kWordFlagSingleL1},
      {"好", "hao", -1.80, kWordFlagSingleL1},
      {"的", "de", -1.10, kWordFlagSingleL1},
      {"中", "zhong", -1.90, kWordFlagSingleL1},
      {"吃", "chi", -2.20, kWordFlagSingleL1},
      {"饭", "fan", -2.40, kWordFlagSingleL1},
      {"西", "xi", -2.30, kWordFlagSingleL1},
      {"安", "an", -2.40, kWordFlagSingleL1},
      {"先", "xian", -2.20, kWordFlagSingleL1},
      // 10 homophones for "tiao" (8426) — "挑" deliberately placed at rank #8 (index 7)
      // to verify min_homophones_per_syl >= 8 eliminates the legacy max_homophones=3 deadlock!
      {"天", "tian", -1.80, kWordFlagSingleL1},
      {"田", "tian", -2.40, kWordFlagSingleL1},
      {"甜", "tian", -2.60, kWordFlagSingleL1},
      {"条", "tiao", -1.90, kWordFlagSingleL1},
      {"跳", "tiao", -2.00, kWordFlagSingleL1},
      {"调", "tiao", -2.10, kWordFlagSingleL1},
      {"迢", "tiao", -2.20, kWordFlagSingleL1},
      {"眺", "tiao", -2.30, kWordFlagSingleL1},
      {"窕", "tiao", -2.40, kWordFlagSingleL1},
      {"髫", "tiao", -2.50, kWordFlagSingleL1},
      {"挑", "tiao", -2.60, kWordFlagSingleL1},  // rank #8 in "tiao"!
      {"祧", "tiao", -2.80, kWordFlagSingleL1},
      {"脁", "tiao", -2.90, kWordFlagSingleL1},
  };

  // Fallback dict with artificially VERY HIGH static probability (-0.10) to prove physical
  // isolation: cold words MUST NEVER beat Core full sentences, MUST NEVER enter multi-word
  // Beam search, and MUST NEVER crowd out Core prefix words!
  std::vector<DictInputEntry> fallback_entries = {
      {"䶮", "tian", -0.10, kWordFlagFallbackOnly},
      {"冷门今田", "jin tian", -0.10, kWordFlagFallbackWord},
      {"冷门专名", "biang biang", -2.00, kWordFlagFallbackWord},
  };

  std::string err;
  if (!CompileQDict(core_entries, QDictKind::kCore, fx->core_path, nullptr, &err)) {
    std::cerr << "Compile core failed: " << err << "\n";
    return false;
  }
  if (!CompileQDict(fallback_entries, QDictKind::kFallback, fx->fallback_path, nullptr, &err)) {
    std::cerr << "Compile fallback failed: " << err << "\n";
    return false;
  }

  const std::string arpa_path = (fx->dir / "chat.arpa").string();
  {
    std::ofstream out(arpa_path, std::ios::binary);
    out << "\\data\\\n"
        << "ngram 1=17\n"
        << "ngram 2=11\n"
        << "ngram 3=5\n"
        << "\n"
        << "\\1-grams:\n"
        << "-6.0000\t<unk>\t0.0000\n"
        << "-99.0000\t<s>\t-0.3000\n"
        << "-1.2000\t</s>\t0.0000\n"
        << "-1.0000\t今天\t-0.2500\n"
        << "-1.1000\t天气\t-0.2000\n"
        << "-1.2000\t真好\t-0.2000\n"
        << "-1.0000\t我\t-0.2500\n"
        << "-1.1000\t在\t-0.2500\n"
        << "-1.5000\t挑\t-0.2000\n"
        << "-1.2000\t外卖\t-0.2000\n"
        << "-1.4000\t条\t-0.1000\n"
        << "-1.4000\t跳\t-0.1000\n"
        << "-1.3000\t天\t-0.1000\n"
        << "-1.2000\t我们\t-0.2000\n"
        << "-1.2000\t一起\t-0.2000\n"
        << "-1.2000\t吃饭\t-0.2000\n"
        << "-1.3000\t中午\t-0.2000\n"
        << "\n"
        << "\\2-grams:\n"
        << "-0.3000\t<s> 今天\t-0.1000\n"
        << "-0.2500\t今天 天气\t-0.1000\n"
        << "-0.2500\t天气 真好\t-0.1000\n"
        << "-0.2000\t真好 </s>\n"
        << "-0.3000\t<s> 我\t-0.1000\n"
        << "-0.2500\t我 在\t-0.1000\n"
        << "-0.2000\t在 挑\t-0.1000\n"
        << "-0.1500\t挑 外卖\t-0.1000\n"
        << "-0.1800\t外卖 </s>\n"
        << "-0.2500\t我们 一起\t-0.1000\n"
        << "-0.2000\t一起 吃饭\t-0.1000\n"
        << "\n"
        << "\\3-grams:\n"
        << "-0.1000\t今天 天气 真好\n"
        << "-0.1000\t天气 真好 </s>\n"
        << "-0.1000\t我 在 挑\n"
        << "-0.1000\t在 挑 外卖\n"
        << "-0.1000\t挑 外卖 </s>\n"
        << "\n"
        << "\\end\\\n";
  }
  if (!KenLmModel::CompileArpaToQuantizedKlm(arpa_path, fx->klm_path, 8, 8, &err)) {
    std::cerr << "Compile KLM failed: " << err << "\n";
    return false;
  }

  if (!fx->core_dict.Open(fx->core_path, &err) ||
      !fx->fallback_dict.Open(fx->fallback_path, &err) ||
      !fx->kenlm.Open(fx->klm_path, &err)) {
    std::cerr << "Open fixture failed: " << err << "\n";
    return false;
  }
  fx->matcher.Build(fx->core_dict.syllable_table(), fx->core_dict.syllable_count());
  return true;
}

void TestCoreFallbackHardIsolation() {
  using namespace qizi::t9;
  TestFixture fx;
  EXPECT_TRUE(BuildFixture("qizi_test_beam_isolation", &fx));

  EngineConfig cfg{};
  cfg.typo.enable_1edit_adj_sub = false;
  cfg.typo.enable_1edit_omission = false;

  BeamLayerCache beam(&fx.core_dict, &fx.fallback_dict, &fx.matcher, &fx.kenlm, cfg);

  // 1) Multi-word sentence "今天天气真好" = 546 8426 8426 74 9436 426.
  //    Even though Fallback has "冷门今田" (jin tian) and "䶮" (tian) with logp=-0.10,
  //    NEITHER may enter multi-word Beam or displace Core full sentence or Core prefix "今天"!
  const std::string sentence_keys = "54684268426749436426";
  for (char c : sentence_keys) {
    EXPECT_TRUE(beam.PushDigit(c));
  }
  std::vector<Candidate> cands;
  beam.CollectCandidates(&cands);
  EXPECT_TRUE(!cands.empty());
  EXPECT_EQ(cands.front().text, std::string("今天天气真好"));
  EXPECT_TRUE(cands.front().bucket == CandidateBucket::kBucket0_PrimaryFull);
  EXPECT_TRUE(!cands.front().is_fallback);

  for (const auto& c : cands) {
    // Fallback entries must NEVER be spliced into multi-word sentences.
    EXPECT_TRUE(c.text.find("冷门今田") == std::string::npos);
    EXPECT_TRUE(c.text.find("䶮") == std::string::npos);
  }
  // Core prefix anchor "今天" MUST be present in Bucket 2 (never displaced by Fallback).
  const int jintian_idx = FindCandidateIndex(cands, "今天");
  EXPECT_TRUE(jintian_idx >= 0);
  if (jintian_idx >= 0) {
    EXPECT_TRUE(cands[static_cast<size_t>(jintian_idx)].bucket ==
                CandidateBucket::kBucket2_PrefixAnchor);
  }

  // 2) Single-syllable "8426" (tian/tiao): Fallback "䶮" may appear ONLY in Bucket 4,
  //    strictly AFTER Core Bucket 0/1 entries despite higher static logp (-0.10 vs -1.80)!
  beam.Reset();
  for (char c : std::string_view("8426")) {
    EXPECT_TRUE(beam.PushDigit(c));
  }
  beam.CollectCandidates(&cands);
  const int core_tian_idx = FindCandidateIndex(cands, "天");
  const int fb_rare_idx = FindCandidateIndex(cands, "䶮");
  EXPECT_TRUE(core_tian_idx >= 0);
  EXPECT_TRUE(fb_rare_idx >= 0);
  if (core_tian_idx >= 0 && fb_rare_idx >= 0) {
    EXPECT_TRUE(core_tian_idx < fb_rare_idx);
    EXPECT_TRUE(cands[static_cast<size_t>(fb_rare_idx)].bucket ==
                CandidateBucket::kBucket4_FallbackRare);
    EXPECT_TRUE(cands[static_cast<size_t>(fb_rare_idx)].is_fallback);
  }

  // 3) Rare proper noun "冷门专名" (biang biang = 24264 24264) where Core has NO exact word
  //    and NO full sentence: Fallback exact proper noun fallback MUST succeed in Bucket 4!
  beam.Reset();
  for (char c : std::string_view("2426424264")) {
    EXPECT_TRUE(beam.PushDigit(c));
  }
  beam.CollectCandidates(&cands);
  const int rare_proper_idx = FindCandidateIndex(cands, "冷门专名");
  EXPECT_TRUE(rare_proper_idx >= 0);
  if (rare_proper_idx >= 0) {
    EXPECT_TRUE(cands[static_cast<size_t>(rare_proper_idx)].bucket ==
                CandidateBucket::kBucket4_FallbackRare);
    EXPECT_TRUE(cands[static_cast<size_t>(rare_proper_idx)].is_fallback);
    EXPECT_TRUE(cands[static_cast<size_t>(rare_proper_idx)].is_full_cover);
  }
}

void TestMinHomophonesFloorAndBeamWidthScaling() {
  using namespace qizi::t9;
  TestFixture fx;
  EXPECT_TRUE(BuildFixture("qizi_test_beam_homophones", &fx));

  EngineConfig cfg{};
  cfg.min_homophones_per_syl = 8;
  cfg.beam_width_short = 16;
  cfg.beam_width_long = 24;
  cfg.typo.enable_1edit_adj_sub = false;
  cfg.typo.enable_1edit_omission = false;

  BeamLayerCache beam(&fx.core_dict, &fx.fallback_dict, &fx.matcher, &fx.kenlm, cfg);

  // Verify dynamic Beam width rule: < 15 -> 16, >= 15 -> 24, soft budget -> 8.
  EXPECT_EQ(beam.EffectiveBeamWidthForPos(1, false), static_cast<uint16_t>(16));
  EXPECT_EQ(beam.EffectiveBeamWidthForPos(14, false), static_cast<uint16_t>(16));
  EXPECT_EQ(beam.EffectiveBeamWidthForPos(15, false), static_cast<uint16_t>(24));
  EXPECT_EQ(beam.EffectiveBeamWidthForPos(36, false), static_cast<uint16_t>(24));
  EXPECT_EQ(beam.EffectiveBeamWidthForPos(15, true), static_cast<uint16_t>(8));

  // D002 pattern: "我在挑外卖" = 96 924 8426 924 624.
  // "挑" is rank #8 in "tiao" postings; with min_homophones_per_syl >= 8 + 3-gram KenLM
  // ("我 在 挑 外卖"), "我在挑外卖" MUST NOT be pruned and MUST rank Top-1!
  const std::string d002_keys = "969248426924624";
  for (char c : d002_keys) {
    EXPECT_TRUE(beam.PushDigit(c));
  }
  std::vector<Candidate> cands;
  beam.CollectCandidates(&cands);
  EXPECT_TRUE(!cands.empty());
  EXPECT_EQ(cands.front().text, std::string("我在挑外卖"));
  EXPECT_EQ(beam.last_telemetry().effective_beam_width, static_cast<uint16_t>(24));
}

void TestIncrementalVsFullConsistency() {
  using namespace qizi::t9;
  TestFixture fx;
  EXPECT_TRUE(BuildFixture("qizi_test_beam_consistency", &fx));

  EngineConfig cfg{};
  cfg.beam_width_short = 16;
  cfg.beam_width_long = 24;
  cfg.typo.enable_1edit_adj_sub = true;
  cfg.typo.enable_1edit_omission = true;

  BeamLayerCache inc(&fx.core_dict, &fx.fallback_dict, &fx.matcher, &fx.kenlm, cfg);
  BeamLayerCache full(&fx.core_dict, &fx.fallback_dict, &fx.matcher, &fx.kenlm, cfg);

  // Push a 20-key sentence (crossing the 14->15 short->long Beam boundary), with separator
  // and zigzag backspaces, verifying 100% bit-identical state & candidates at EVERY step!
  const std::string ops = "54684268426749436426<<<<<<9436426<<<<<<<<94'26<<<<<969248426924624";
  uint64_t expected_layers = 0;

  for (char op : ops) {
    if (op == '<') {
      EXPECT_TRUE(inc.Backspace());
      // Backspace must NOT recompute any layer.
      EXPECT_EQ(inc.stats().layers_computed, expected_layers);
    } else if (op == '\'') {
      inc.PushSeparator();
      ++expected_layers;
      EXPECT_EQ(inc.stats().layers_computed, expected_layers);
    } else {
      EXPECT_TRUE(inc.PushDigit(op));
      ++expected_layers;
      EXPECT_EQ(inc.stats().layers_computed, expected_layers);
    }
    EXPECT_EQ(inc.stats().full_rebuilds, 0u);

    EXPECT_TRUE(full.RebuildFull(inc.keys()));
    EXPECT_TRUE(inc.Equals(full));

    std::vector<Candidate> c_inc;
    std::vector<Candidate> c_full;
    inc.CollectCandidates(&c_inc);
    full.CollectCandidates(&c_full);
    EXPECT_TRUE(CandidatesExactEqual(c_inc, c_full));
  }

  // Verify separator "94'26" ("xi'an") still matches multi-syllable Core word "西安".
  inc.Reset();
  for (char c : std::string_view("94'26")) {
    if (c == '\'') {
      inc.PushSeparator();
    } else {
      EXPECT_TRUE(inc.PushDigit(c));
    }
  }
  std::vector<Candidate> sep_cands;
  inc.CollectCandidates(&sep_cands);
  EXPECT_TRUE(FindCandidateIndex(sep_cands, "西安") >= 0);
}

void TestLeftContextViaBeamAndSessionResetIsolation() {
  using namespace qizi::t9;
  TestFixture fx;
  EXPECT_TRUE(BuildFixture("qizi_test_beam_ctx", &fx));

  ResourcePaths paths{};
  paths.core_dict_path = fx.core_path;
  paths.fallback_dict_path = fx.fallback_path;
  paths.kenlm_path = fx.klm_path;
  std::string err;
  auto res = EngineResources::Load(paths, &err);
  EXPECT_TRUE(res != nullptr);

  EngineConfig cfg{};
  cfg.user_db_mode = UserDbMode::kReadOnlyIsolated;
  cfg.typo.enable_1edit_adj_sub = true;
  cfg.typo.enable_1edit_omission = true;

  // Discipline #4: 100 sequential cases reusing one session (Reset() between cases)
  // vs 100 independent fresh_session instances under kReadOnlyIsolated must match 100%.
  const std::vector<std::string> base_queries = {
      "54684268426749436426",  // 今天天气真好
      "969248426924624",       // 我在挑外卖
      "64426",                 // 你好
      "5468426",               // 今天
      "842674",                // 天气
      "9426924",               // 现在
      "94'26",                 // 西安 (with separator)
      "966369474244326",       // 我们一起吃饭
      "9466498244326",         // 中午吃饭
      "8426",                  // 单音节 (Core + Fallback Bucket 4)
      "5468456842674",         // 1-edit adjacent sub
      "84674",                 // 1-edit omission
      "2426424264",            // Fallback rare proper noun
      "64648426",              // 明天
      "969248426",             // 我在挑/天
      "5468426842674",         // 今天天气
      "9436426",               // 真好
      "924624",                // 外卖
      "96636",                 // 我们
      "9474",                  // 一起
  };

  CompositionSession session_reuse(res, cfg);
  for (size_t case_idx = 0; case_idx < 100; ++case_idx) {
    const std::string& q = base_queries[case_idx % base_queries.size()];
    session_reuse.Reset();
    CompositionSession session_fresh(res, cfg);

    SessionSnapshot snap_reuse{};
    SessionSnapshot snap_fresh{};
    for (char c : q) {
      if (c == '\'') {
        snap_reuse = session_reuse.PushSeparator();
        snap_fresh = session_fresh.PushSeparator();
      } else {
        snap_reuse = session_reuse.PushDigit(c);
        snap_fresh = session_fresh.PushDigit(c);
      }
    }

    // Compare Top-20 candidates (texts, order, buckets, scores) 100% identically.
    const size_t check_n = std::min<size_t>(20, snap_reuse.top_candidates.size());
    EXPECT_EQ(snap_reuse.top_candidates.size(), snap_fresh.top_candidates.size());
    EXPECT_EQ(snap_reuse.total_candidates, snap_fresh.total_candidates);
    std::vector<Candidate> r_top(snap_reuse.top_candidates.begin(),
                                 snap_reuse.top_candidates.begin() +
                                     static_cast<std::ptrdiff_t>(check_n));
    std::vector<Candidate> f_top(snap_fresh.top_candidates.begin(),
                                 snap_fresh.top_candidates.begin() +
                                     static_cast<std::ptrdiff_t>(
                                         std::min(check_n, snap_fresh.top_candidates.size())));
    EXPECT_TRUE(CandidatesExactEqual(r_top, f_top));
  }
}

void TestWordLatticeBackwardAStarExactNBestAndMemoryCap() {
  using namespace qizi::t9;
  const auto dir = MakeTempDir("qizi_test_lattice_astar");
  const std::string core_path = (dir / "core.qdict").string();
  const std::string arpa_path = (dir / "chat.arpa").string();
  const std::string klm_path = (dir / "chat_q8.klm").string();

  // Construct two distinct segmentations yielding the exact same UTF-8 surface string "今天吧":
  // 1) 1-word Core compound "今天吧" (jin tian ba) with weak EOS (<unk> in LM)
  // 2) 2-word composition "今天" + "吧" with strong P(</s> | 吧) = -0.10
  // Backward A* must score EOS BEFORE surface deduplication and emit "今天吧" once with the
  // higher-scoring 2-word segmentation! Also add multiple parallel homophones to verify N-best
  // strictly descending score order and <= 2 MiB cache memory on a 60-key sentence.
  std::vector<DictInputEntry> core_entries = {
      {"今天吧", "jin tian ba", -2.50, kWordFlagCoreWord},
      {"今天", "jin tian", -2.00, kWordFlagCoreWord},
      {"金田", "jin tian", -2.60, kWordFlagCoreWord},
      {"进店", "jin tian", -2.70, kWordFlagCoreWord},
      {"天气", "tian qi", -2.10, kWordFlagCoreWord},
      {"真好", "zhen hao", -2.15, kWordFlagCoreWord},
      {"我们", "wo men", -2.05, kWordFlagCoreWord},
      {"一起", "yi qi", -2.10, kWordFlagCoreWord},
      {"吃饭", "chi fan", -2.15, kWordFlagCoreWord},
      {"吧", "ba", -2.20, kWordFlagSingleL1},
      {"把", "ba", -2.30, kWordFlagSingleL1},
      {"爸", "ba", -2.80, kWordFlagSingleL1},
      {"今", "jin", -2.40, kWordFlagSingleL1},
      {"天", "tian", -2.20, kWordFlagSingleL1},
  };
  std::string err;
  EXPECT_TRUE(CompileQDict(core_entries, QDictKind::kCore, core_path, nullptr, &err));

  {
    std::ofstream out(arpa_path, std::ios::binary);
    out << "\\data\\\n"
        << "ngram 1=12\n"
        << "ngram 2=8\n"
        << "ngram 3=2\n\n"
        << "\\1-grams:\n"
        << "-6.5000\t<unk>\t0.0000\n"
        << "-99.0000\t<s>\t-0.2000\n"
        << "-2.5000\t</s>\t0.0000\n"
        << "-1.1000\t今天\t-0.2000\n"
        << "-1.5000\t金田\t-0.2000\n"
        << "-1.6000\t进店\t-0.2000\n"
        << "-1.2000\t天气\t-0.2000\n"
        << "-1.2000\t真好\t-0.2000\n"
        << "-1.1000\t我们\t-0.2000\n"
        << "-1.1000\t一起\t-0.2000\n"
        << "-1.1000\t吃饭\t-0.2000\n"
        << "-1.3000\t吧\t-0.2000\n\n"
        << "\\2-grams:\n"
        << "-0.3000\t<s> 今天\t-0.1000\n"
        << "-0.3000\t今天 吧\t-0.1000\n"
        << "-0.1000\t吧 </s>\n"
        << "-0.2500\t今天 天气\t-0.1000\n"
        << "-0.2500\t天气 真好\t-0.1000\n"
        << "-0.2500\t真好 我们\t-0.1000\n"
        << "-0.2500\t我们 一起\t-0.1000\n"
        << "-0.2500\t一起 吃饭\t-0.1000\n\n"
        << "\\3-grams:\n"
        << "-0.1000\t今天 吧 </s>\n"
        << "-0.1000\t今天 天气 真好\n\n"
        << "\\end\\\n";
  }
  EXPECT_TRUE(KenLmModel::CompileArpaToQuantizedKlm(arpa_path, klm_path, 8, 8, &err));

  QDictReader core_dict;
  KenLmModel kenlm;
  EXPECT_TRUE(core_dict.Open(core_path, &err));
  EXPECT_TRUE(kenlm.Open(klm_path, &err));
  SyllableMatcher matcher(core_dict.syllable_table(), core_dict.syllable_count());

  EngineConfig cfg{};
  cfg.typo.enable_1edit_adj_sub = false;
  cfg.typo.enable_1edit_omission = false;
  BeamLayerCache beam(&core_dict, nullptr, &matcher, &kenlm, cfg);

  // 1) Post-EOS surface deduplication & exact descending N-best score order on "546842622" (今天吧).
  EXPECT_TRUE(beam.RebuildFull("546842622"));
  RawDecodeBundle bundle{};
  beam.CollectRawCandidates(&bundle, 0);

  int jintianba_count = 0;
  float prev_score = 1e30f;
  size_t exact_full_count = 0;
  for (const auto& r : bundle.candidates) {
    if (r.cand.is_full_cover && !r.cand.used_1edit && !r.cand.used_fuzzy && !r.cand.is_fallback) {
      ++exact_full_count;
      EXPECT_TRUE(r.cand.total_score <= prev_score + 1e-4f);
      prev_score = r.cand.total_score;
      if (r.cand.text == "今天吧") {
        ++jintianba_count;
        // Must have selected the 2-word strong-EOS path "今天"+"吧" over OOV 1-word "今天吧".
        EXPECT_EQ(r.word_count, static_cast<uint16_t>(2));
      }
    }
  }
  EXPECT_EQ(jintianba_count, 1);
  EXPECT_TRUE(exact_full_count >= 3u);

  // 2) Long 60-key sentence cache memory cap <= 2 MiB (Spec Section I.2).
  EngineConfig full_cfg{};
  full_cfg.typo.enable_1edit_adj_sub = true;
  full_cfg.typo.enable_1edit_omission = true;
  BeamLayerCache long_beam(&core_dict, nullptr, &matcher, &kenlm, full_cfg);
  // Repeat "54684268426749436426" (20 keys: 今天天气真好) 3 times -> 60 keys.
  const std::string keys60 =
      "546842684267494364265468426842674943642654684268426749436426";
  EXPECT_EQ(keys60.size(), 60u);
  for (char c : keys60) {
    EXPECT_TRUE(long_beam.PushDigit(c));
  }
  const size_t mem_bytes = long_beam.EstimatedMemoryBytes();
  EXPECT_TRUE(mem_bytes > 0u);
  EXPECT_TRUE(mem_bytes <= 2u * 1024u * 1024u);

  // Reset() must release cache memory cleanly.
  long_beam.Reset();
  EXPECT_TRUE(long_beam.EstimatedMemoryBytes() < mem_bytes);

  std::filesystem::remove_all(dir);
}

void TestPolyphonicBoundFallbackIsolation() {
  using namespace qizi::t9;
  const auto dir = MakeTempDir("qizi_test_polyphonic_fallback");
  const std::string core_path = (dir / "core.qdict").string();
  const std::string fallback_path = (dir / "fallback.qdict").string();
  const std::string arpa_path = (dir / "chat.arpa").string();
  const std::string klm_path = (dir / "chat_q8.klm").string();

  // Mirror PR-9c Stage 2 dict layout:
  // - Multi-char compound "了解" (liao jie) stays in Core.
  // - Main reading single char "了" (le) stays in Core.
  // - Bound secondary single-char reading "了" (liao, T9=5426) is isolated in Fallback.
  // - Core "见" (jian, T9=5426) and "回头" (hui tou, T9=484868) stay in Core.
  std::vector<DictInputEntry> core_entries = {
      {"回头", "hui tou", -2.10, kWordFlagCoreWord},
      {"了解", "liao jie", -2.05, kWordFlagCoreWord},
      {"了", "le", -1.10, kWordFlagSingleL1},
      {"见", "jian", -2.40, kWordFlagSingleL1},
      {"聊", "liao", -2.60, kWordFlagSingleL1},
      {"解", "jie", -2.50, kWordFlagSingleL1},
  };
  std::vector<DictInputEntry> fallback_entries = {
      {"了", "liao", -2.00, kWordFlagFallbackOnly},
  };

  std::string err;
  EXPECT_TRUE(CompileQDict(core_entries, QDictKind::kCore, core_path, nullptr, &err));
  EXPECT_TRUE(CompileQDict(fallback_entries, QDictKind::kFallback, fallback_path, nullptr, &err));

  // Pronunciation-blind KenLM strongly prefers "回头 了 </s>" over "回头 见 </s>"
  // (reproducing the exact PR-9b failure mode where 了(liao) hijacked 5426).
  {
    std::ofstream out(arpa_path, std::ios::binary);
    out << "\\data\\\n"
        << "ngram 1=7\n"
        << "ngram 2=7\n"
        << "ngram 3=2\n\n"
        << "\\1-grams:\n"
        << "-6.0000\t<unk>\t0.0000\n"
        << "-99.0000\t<s>\t-0.2000\n"
        << "-1.5000\t</s>\t0.0000\n"
        << "-1.1000\t回头\t-0.2000\n"
        << "-0.9000\t了\t-0.2000\n"
        << "-1.6000\t见\t-0.2000\n"
        << "-1.1000\t了解\t-0.2000\n\n"
        << "\\2-grams:\n"
        << "-0.3000\t<s> 回头\t-0.1000\n"
        << "-0.1000\t回头 了\t-0.1000\n"
        << "-0.1000\t了 </s>\n"
        << "-0.5000\t回头 见\t-0.1000\n"
        << "-0.3000\t见 </s>\n"
        << "-0.2500\t<s> 了解\t-0.1000\n"
        << "-0.2000\t了解 </s>\n\n"
        << "\\3-grams:\n"
        << "-0.0500\t回头 了 </s>\n"
        << "-0.2500\t回头 见 </s>\n\n"
        << "\\end\\\n";
  }
  EXPECT_TRUE(KenLmModel::CompileArpaToQuantizedKlm(arpa_path, klm_path, 8, 8, &err));

  ResourcePaths paths{};
  paths.core_dict_path = core_path;
  paths.fallback_dict_path = fallback_path;
  paths.kenlm_path = klm_path;
  auto res = EngineResources::Load(paths, &err);
  EXPECT_TRUE(res != nullptr);

  EngineConfig cfg{};
  cfg.user_db_mode = UserDbMode::kReadOnlyIsolated;
  cfg.typo.enable_1edit_adj_sub = false;
  cfg.typo.enable_1edit_omission = false;
  CompositionSession session(res, cfg);

  // 1) Single syllable "5426": paging MUST still surface "了" (liao) in Bucket 4 AFTER Core "见"/"聊".
  SessionSnapshot snap{};
  for (char c : std::string_view("5426")) {
    snap = session.PushDigit(c);
  }
  auto all_5426 = session.FetchCandidates(snap.revision_id, 0, 64);
  const int jian_idx = FindCandidateIndex(all_5426, "见");
  const int liao_le_idx = FindCandidateIndex(all_5426, "了");
  EXPECT_TRUE(jian_idx >= 0);
  EXPECT_TRUE(liao_le_idx >= 0);
  if (jian_idx >= 0 && liao_le_idx >= 0) {
    EXPECT_TRUE(jian_idx < liao_le_idx);
    EXPECT_TRUE(all_5426[static_cast<size_t>(liao_le_idx)].bucket ==
                CandidateBucket::kBucket4_FallbackRare);
    EXPECT_TRUE(all_5426[static_cast<size_t>(liao_le_idx)].is_fallback);
  }

  // 2) Multi-word sentence "4848685426" (回头见): "回头见" MUST be Top-1 and "回头了" MUST NOT appear!
  session.Reset();
  for (char c : std::string_view("4848685426")) {
    snap = session.PushDigit(c);
  }
  auto all_sent = session.FetchCandidates(snap.revision_id, 0, 64);
  EXPECT_TRUE(!all_sent.empty());
  EXPECT_EQ(all_sent.front().text, std::string("回头见"));
  EXPECT_EQ(FindCandidateIndex(all_sent, "回头了"), -1);

  // 3) Multi-char Core compound "5426543" (了解): MUST remain Top-1 in Bucket 0 (Core)!
  session.Reset();
  for (char c : std::string_view("5426543")) {
    snap = session.PushDigit(c);
  }
  EXPECT_TRUE(!snap.top_candidates.empty());
  EXPECT_EQ(snap.top_candidates.front().text, std::string("了解"));
  EXPECT_TRUE(!snap.top_candidates.front().is_fallback);
  EXPECT_TRUE(snap.top_candidates.front().bucket == CandidateBucket::kBucket0_PrimaryFull);

  std::filesystem::remove_all(dir);
}

}  // namespace

int main() {
  TestCoreFallbackHardIsolation();
  TestMinHomophonesFloorAndBeamWidthScaling();
  TestIncrementalVsFullConsistency();
  TestLeftContextViaBeamAndSessionResetIsolation();
  TestWordLatticeBackwardAStarExactNBestAndMemoryCap();
  TestPolyphonicBoundFallbackIsolation();
  if (g_failures > 0) {
    std::cerr << "test_beam_decoder FAILED with " << g_failures << " failure(s).\n";
    return 1;
  }
  std::cout << "test_beam_decoder PASSED.\n";
  return 0;
}

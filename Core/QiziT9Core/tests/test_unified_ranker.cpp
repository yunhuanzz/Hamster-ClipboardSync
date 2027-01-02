#include <cmath>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <unordered_map>
#include <vector>

#include "qizi/unified_ranker.h"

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

qizi::t9::RawDecodedCandidate MakeRaw(std::string text,
                                      uint16_t digit_end,
                                      bool full_cover,
                                      float lm,
                                      float lex,
                                      uint16_t word_count,
                                      uint16_t syl_count,
                                      bool exact_core = false,
                                      bool fuzzy = false,
                                      bool edit1 = false,
                                      bool fallback = false,
                                      uint8_t abbrev = 0) {
  using namespace qizi::t9;
  RawDecodedCandidate r{};
  r.cand.text = std::move(text);
  r.cand.digit_start = 0;
  r.cand.digit_end = digit_end;
  r.cand.char_count = CountUtf8CodePoints(r.cand.text);
  r.cand.is_full_cover = full_cover;
  r.cand.is_fallback = fallback;
  r.cand.used_fuzzy = fuzzy;
  r.cand.used_1edit = edit1;
  r.lm_score = lm;
  r.lex_score = lex;
  r.seg_penalty = static_cast<float>(word_count);
  r.word_count = word_count;
  r.syllable_count = syl_count;
  r.fuzzy_count = fuzzy ? 1 : 0;
  r.edit_count = edit1 ? 1 : 0;
  r.abbrev_count = abbrev;
  r.is_exact_core_word = exact_core;
  return r;
}

void TestJsonWeightLoading() {
  using namespace qizi::t9;
  RankerWeights w{};
  std::string err;

  // Partial override JSON keeps defaults for unspecified fields.
  const std::string partial = R"({
    "w_lm": 1.35,
    "w_1edit_pen": 4.25,
    "exact_core_bonus": 1.10,
    "comment": "wave2 tuning"
  })";
  EXPECT_TRUE(LoadRankerWeightsFromJson(partial, &w, &err));
  EXPECT_NEAR(w.w_lm, 1.35, 1e-5);
  EXPECT_NEAR(w.w_1edit_pen, 4.25, 1e-5);
  EXPECT_NEAR(w.exact_core_bonus, 1.10, 1e-5);
  EXPECT_NEAR(w.w_lex, RankerWeights{}.w_lex, 1e-5);  // preserved default

  // Full serialization round-trip via file.
  const auto tmp = std::filesystem::temp_directory_path() / "qizi_test_weights.json";
  {
    std::ofstream ofs(tmp);
    ofs << SerializeRankerWeightsToJson(w);
  }
  RankerWeights w2{};
  EXPECT_TRUE(LoadRankerWeightsFromJsonFile(tmp.string(), &w2, &err));
  EXPECT_NEAR(w2.w_lm, w.w_lm, 1e-5);
  EXPECT_NEAR(w2.w_lex, w.w_lex, 1e-5);
  EXPECT_NEAR(w2.w_user, w.w_user, 1e-5);
  EXPECT_NEAR(w2.w_word_count_pen, w.w_word_count_pen, 1e-5);
  EXPECT_NEAR(w2.w_fuzzy_pen, w.w_fuzzy_pen, 1e-5);
  EXPECT_NEAR(w2.w_1edit_pen, w.w_1edit_pen, 1e-5);
  EXPECT_NEAR(w2.w_abbrev_pen, w.w_abbrev_pen, 1e-5);
  EXPECT_NEAR(w2.w_context_bias, w.w_context_bias, 1e-5);
  EXPECT_NEAR(w2.exact_core_bonus, w.exact_core_bonus, 1e-5);
  std::filesystem::remove(tmp);

  // Invalid JSON rejected cleanly.
  RankerWeights bad{};
  EXPECT_TRUE(!LoadRankerWeightsFromJson("{ \"w_lm\": \"not_a_number\" }", &bad, &err));
  EXPECT_TRUE(!LoadRankerWeightsFromJson("[1, 2, 3]", &bad, &err));
  EXPECT_TRUE(!LoadRankerWeightsFromJson("{ \"w_lm\": 1.0 ", &bad, &err));
}

void TestRuleASameSkeletonFolding() {
  using namespace qizi::t9;
  EngineConfig cfg{};
  RawDecodeBundle bundle{};
  bundle.has_exact_0edit_full = true;
  bundle.has_multi_syllable_path = true;

  // 5 long candidates (>= 4 chars) differing ONLY in the last char (same prefix skeleton "今天天气真")
  bundle.candidates.push_back(MakeRaw("今天天气真好", 20, true, -2.0f, -2.0f, 3, 6));
  bundle.candidates.push_back(MakeRaw("今天天气真棒", 20, true, -2.1f, -2.0f, 3, 6));
  bundle.candidates.push_back(MakeRaw("今天天气真美", 20, true, -2.2f, -2.0f, 3, 6));
  bundle.candidates.push_back(MakeRaw("今天天气真糟", 20, true, -2.3f, -2.0f, 3, 6));
  bundle.candidates.push_back(MakeRaw("今天天气真差", 20, true, -2.4f, -2.0f, 3, 6));

  // 4 long candidates differing ONLY in the first char (same suffix skeleton "天天气不错")
  bundle.candidates.push_back(MakeRaw("今天天气不错", 20, true, -3.0f, -2.0f, 3, 6));
  bundle.candidates.push_back(MakeRaw("明天天气不错", 20, true, -3.1f, -2.0f, 3, 6));
  bundle.candidates.push_back(MakeRaw("昨天天气不错", 20, true, -3.2f, -2.0f, 3, 6));

  // Distinct skeleton candidate
  bundle.candidates.push_back(MakeRaw("今晚我们去玩", 20, true, -3.5f, -2.0f, 3, 6));

  RankContext ctx{};
  ctx.tail_len = 20;
  const RankResult res = UnifiedRanker::Rank(bundle, cfg, ctx);
  EXPECT_EQ(static_cast<int>(res.state), static_cast<int>(InputState::kSentence));
  EXPECT_EQ(res.candidates.size(), 9u);

  // Check Rule A on Top-5: every prefix & suffix skeleton of len >= 4 has count <= 2.
  std::unordered_map<std::string, size_t> pref_cnt;
  std::unordered_map<std::string, size_t> suff_cnt;
  for (size_t i = 0; i < 5; ++i) {
    std::string p;
    std::string s;
    if (UnifiedRanker::ExtractSkeletons(res.candidates[i].cand.text, &p, &s)) {
      ++pref_cnt[p];
      ++suff_cnt[s];
    }
  }
  for (const auto& kv : pref_cnt) {
    EXPECT_TRUE(kv.second <= 2u);
  }
  for (const auto& kv : suff_cnt) {
    EXPECT_TRUE(kv.second <= 2u);
  }
  // Specifically, Top-5 must include 2 from "今天天气真*", 2 from "*天天气不错", and "今晚我们去玩".
  EXPECT_EQ(pref_cnt["今天天气真"], 2u);
  EXPECT_EQ(suff_cnt["天天气不错"], 2u);
  EXPECT_EQ(res.candidates[4].cand.text, "今晚我们去玩");

  // Folded candidates must NOT be dropped — they appear at index >= 5.
  bool found_mei_after_5 = false;
  bool found_zuo_after_5 = false;
  for (size_t i = 5; i < res.candidates.size(); ++i) {
    if (res.candidates[i].cand.text == "今天天气真美") found_mei_after_5 = true;
    if (res.candidates[i].cand.text == "昨天天气不错") found_zuo_after_5 = true;
  }
  EXPECT_TRUE(found_mei_after_5);
  EXPECT_TRUE(found_zuo_after_5);

  // Verify 3-char candidates are NOT folded (Rule A applies strictly to length >= 4).
  RawDecodeBundle short_bundle{};
  short_bundle.has_exact_0edit_full = true;
  short_bundle.candidates.push_back(MakeRaw("今天好", 10, true, -1.0f, -1.0f, 2, 3));
  short_bundle.candidates.push_back(MakeRaw("今天棒", 10, true, -1.1f, -1.0f, 2, 3));
  short_bundle.candidates.push_back(MakeRaw("今天美", 10, true, -1.2f, -1.0f, 2, 3));
  short_bundle.candidates.push_back(MakeRaw("今天差", 10, true, -1.3f, -1.0f, 2, 3));
  short_bundle.candidates.push_back(MakeRaw("今天糟", 10, true, -1.4f, -1.0f, 2, 3));
  RankContext sctx{};
  sctx.tail_len = 10;
  const RankResult sres = UnifiedRanker::Rank(short_bundle, cfg, sctx);
  EXPECT_EQ(static_cast<int>(sres.state), static_cast<int>(InputState::kPhrase));
  EXPECT_EQ(sres.candidates[0].cand.text, "今天好");
  EXPECT_EQ(sres.candidates[1].cand.text, "今天棒");
  EXPECT_EQ(sres.candidates[2].cand.text, "今天美");
  EXPECT_EQ(sres.candidates[3].cand.text, "今天差");
  EXPECT_EQ(sres.candidates[4].cand.text, "今天糟");
}

void TestRuleBPrefixGuaranteeAndBuckets() {
  using namespace qizi::t9;
  EngineConfig cfg{};
  RawDecodeBundle bundle{};
  bundle.has_exact_0edit_full = true;
  bundle.has_multi_syllable_path = true;

  // Flood with 12 distinct full-cover sentences so without Rule B, Bucket 2 would sit at rank >= 12.
  const std::vector<std::string> full_sents = {
      "今天晚上吃饭", "进店玩耍开心", "金田万象更新", "紧贴望山跑马",
      "尽头万丈光芒", "近来万事如意", "晋唐文史大观", "锦绣河山如画",
      "今朝万物复苏", "金秋晚霞满天", "近郊温泉度假", "精挑细选好物",
  };
  for (size_t i = 0; i < full_sents.size(); ++i) {
    bundle.candidates.push_back(MakeRaw(full_sents[i], 15, true,
                                        -2.0f - 0.1f * static_cast<float>(i), -2.0f, 3, 6));
  }

  // Core prefix anchors (Bucket 2): 2-syllable & 1-syllable prefixes.
  bundle.candidates.push_back(MakeRaw("今天", 7, false, -1.2f, -1.5f, 1, 2));
  bundle.candidates.push_back(MakeRaw("进店", 7, false, -2.5f, -2.5f, 1, 2));
  bundle.candidates.push_back(MakeRaw("金田", 7, false, -3.5f, -3.5f, 1, 2));
  bundle.candidates.push_back(MakeRaw("今", 3, false, -1.0f, -1.5f, 1, 1));

  // Bucket 3 fuzzy & Bucket 4 fallback.
  bundle.candidates.push_back(MakeRaw("今天弯伤", 15, true, -2.0f, -2.0f, 2, 4, false, true));
  bundle.candidates.push_back(MakeRaw("生僻专名", 15, true, -1.0f, -1.0f, 1, 4, false, false, false, true));

  RankContext ctx{};
  ctx.tail_len = 15;
  const RankResult res = UnifiedRanker::Rank(bundle, cfg, ctx);

  // Verify Top-10 contains 1-2 guaranteed Core prefix anchors ("今天", "进店") marked is_prefix_guaranteed.
  int guaranteed_in_top10 = 0;
  int jintian_idx = -1;
  for (size_t i = 0; i < std::min<size_t>(10, res.candidates.size()); ++i) {
    const auto& c = res.candidates[i].cand;
    if (c.is_prefix_guaranteed) {
      ++guaranteed_in_top10;
      EXPECT_EQ(static_cast<int>(c.bucket), static_cast<int>(CandidateBucket::kBucket2_PrefixAnchor));
    }
    if (c.text == "今天") {
      jintian_idx = static_cast<int>(i);
    }
  }
  EXPECT_EQ(guaranteed_in_top10, 2);
  EXPECT_TRUE(jintian_idx >= 0 && jintian_idx < 10);
  EXPECT_TRUE(res.candidates[static_cast<size_t>(jintian_idx)].cand.is_prefix_guaranteed);

  // Verify remaining non-guaranteed Bucket 2 anchors are sorted by digit_end descending ("金田" before "今").
  int jintian2_idx = -1;
  int jin_idx = -1;
  int fuzzy_idx = -1;
  int fallback_idx = -1;
  for (size_t i = 0; i < res.candidates.size(); ++i) {
    const auto& c = res.candidates[i].cand;
    if (c.text == "金田") jintian2_idx = static_cast<int>(i);
    if (c.text == "今") jin_idx = static_cast<int>(i);
    if (c.text == "今天弯伤") fuzzy_idx = static_cast<int>(i);
    if (c.text == "生僻专名") fallback_idx = static_cast<int>(i);
  }
  EXPECT_TRUE(jintian2_idx >= 0 && jin_idx > jintian2_idx);
  EXPECT_TRUE(fuzzy_idx > jin_idx);
  EXPECT_TRUE(fallback_idx > fuzzy_idx);
  EXPECT_EQ(static_cast<int>(res.candidates[static_cast<size_t>(fallback_idx)].cand.bucket),
            static_cast<int>(CandidateBucket::kBucket4_FallbackRare));
}

void TestFourStatesAndBucket0DualSlot() {
  using namespace qizi::t9;
  EngineConfig cfg{};

  // 1. kShortCode (tail_len <= 3)
  {
    RawDecodeBundle b{};
    b.has_exact_0edit_full = true;
    b.has_short_code_hit = true;
    b.candidates.push_back(MakeRaw("你", 2, true, -1.5f, -1.5f, 1, 1, true));
    b.candidates.push_back(MakeRaw("你好", 2, true, -1.6f, -1.6f, 1, 2, false, false, false, false, 1));
    RankContext ctx{};
    ctx.tail_len = 2;
    const RankResult r = UnifiedRanker::Rank(b, cfg, ctx);
    EXPECT_EQ(static_cast<int>(r.state), static_cast<int>(InputState::kShortCode));
    EXPECT_EQ(r.candidates[0].cand.text, "你");  // exact beats abbrev (w_abbrev_pen)
  }

  // 2. kLockedOrFuzzy (syllable lock or separator or weak 0-edit)
  {
    RawDecodeBundle b{};
    b.has_exact_0edit_full = true;
    b.candidates.push_back(MakeRaw("西安", 5, true, -2.0f, -2.0f, 1, 2, true));
    RankContext ctx{};
    ctx.tail_len = 5;
    ctx.has_separator = true;
    const RankResult r = UnifiedRanker::Rank(b, cfg, ctx);
    EXPECT_EQ(static_cast<int>(r.state), static_cast<int>(InputState::kLockedOrFuzzy));

    ctx.has_separator = false;
    ctx.has_syllable_locks = true;
    const RankResult r2 = UnifiedRanker::Rank(b, cfg, ctx);
    EXPECT_EQ(static_cast<int>(r2.state), static_cast<int>(InputState::kLockedOrFuzzy));
  }

  // 3. Bucket 0 dual-slot rule: exact core word vs Top-1 sentence score gap < 0.5 allows 2 slots.
  {
    RawDecodeBundle b{};
    b.has_exact_0edit_full = true;
    // Exact core word score = 1.0*(-2.0) + 0.85*(-2.0) - 1.65*(1.0) + 0.90 = -4.45
    b.candidates.push_back(MakeRaw("计算机", 9, true, -2.0f, -2.0f, 1, 3, /*exact_core=*/true));
    // Multi-word sentence score = 1.0*(-0.5) + 0.85*(-1.0) - 1.65*(2.0) = -4.65 (gap = 0.20 < 0.5!)
    b.candidates.push_back(MakeRaw("计算器", 9, true, -0.5f, -1.0f, 2, 3, /*exact_core=*/false));
    // Third candidate far behind -> Bucket 1
    b.candidates.push_back(MakeRaw("寄蒜鸡", 9, true, -6.0f, -6.0f, 3, 3, /*exact_core=*/false));

    RankContext ctx{};
    ctx.tail_len = 9;
    const RankResult r = UnifiedRanker::Rank(b, cfg, ctx);
    EXPECT_EQ(static_cast<int>(r.state), static_cast<int>(InputState::kPhrase));
    EXPECT_EQ(static_cast<int>(r.candidates[0].cand.bucket),
              static_cast<int>(CandidateBucket::kBucket0_PrimaryFull));
    EXPECT_EQ(static_cast<int>(r.candidates[1].cand.bucket),
              static_cast<int>(CandidateBucket::kBucket0_PrimaryFull));
    EXPECT_EQ(static_cast<int>(r.candidates[2].cand.bucket),
              static_cast<int>(CandidateBucket::kBucket1_AltFull));
  }
  // Verify external context bias honors enable_context_bias and w_context_bias == 0.
  {
    const auto dir = std::filesystem::temp_directory_path() / "qizi_test_ranker_ctx";
    std::filesystem::remove_all(dir);
    std::filesystem::create_directories(dir);
    const std::string arpa = (dir / "ctx.arpa").string();
    const std::string klm = (dir / "ctx.klm").string();
    {
      std::ofstream ofs(arpa);
      ofs << "\\data\\\n"
          << "ngram 1=5\n"
          << "ngram 2=2\n\n"
          << "\\1-grams:\n"
          << "-99.0\t<unk>\t0.0\n"
          << "-99.0\t<s>\t-0.1\n"
          << "-1.5\t</s>\t0.0\n"
          << "-1.5\t版本\t-0.2\n"
          << "-1.5\t上线\t-0.2\n\n"
          << "\\2-grams:\n"
          << "-0.1\t版本 上线\n"
          << "-2.5\t<s> 上线\n\n"
          << "\\end\\\n";
    }
    std::string err;
    EXPECT_TRUE(KenLmModel::CompileArpaToQuantizedKlm(arpa, klm, 8, 8, &err));
    KenLmModel lm;
    EXPECT_TRUE(lm.Open(klm, &err));

    RawDecodeBundle b{};
    b.has_exact_0edit_full = true;
    b.candidates.push_back(MakeRaw("上线", 9, true, -2.0f, -2.0f, 1, 2, true));
    b.candidates.push_back(MakeRaw("伤心", 9, true, -2.0f, -2.0f, 1, 2, true));

    RankContext ctx{};
    ctx.tail_len = 9;
    ctx.kenlm = &lm;
    ctx.external_context_words = {"版本"};

    EngineConfig cfg_on{};
    cfg_on.enable_context_bias = true;
    cfg_on.weights.w_context_bias = 0.65f;
    const RankResult r_on = UnifiedRanker::Rank(b, cfg_on, ctx);
    EXPECT_EQ(r_on.candidates[0].cand.text, "上线");
    EXPECT_TRUE(r_on.candidates[0].cand.total_score > r_on.candidates[1].cand.total_score + 0.5f);

    EngineConfig cfg_off = cfg_on;
    cfg_off.enable_context_bias = false;
    const RankResult r_off = UnifiedRanker::Rank(b, cfg_off, ctx);
    EXPECT_NEAR(r_off.candidates[0].cand.total_score, r_off.candidates[1].cand.total_score, 1e-5);

    EngineConfig cfg_zero = cfg_on;
    cfg_zero.weights.w_context_bias = 0.0f;
    const RankResult r_zero = UnifiedRanker::Rank(b, cfg_zero, ctx);
    EXPECT_NEAR(r_zero.candidates[0].cand.total_score, r_zero.candidates[1].cand.total_score, 1e-5);

    lm.Close();
    std::filesystem::remove_all(dir);
  }
}

void TestRanks11To20SecondaryPrefixQuotaAndFoldedOrder() {
  using namespace qizi::t9;
  EngineConfig cfg{};
  RawDecodeBundle bundle{};
  bundle.has_exact_0edit_full = true;
  bundle.has_multi_syllable_path = true;

  // Emit 25 full-cover sentences including a high-scoring Top-5-folded #3 variant ("今天天气真美")
  // and distinct prefixes so prefix anchors #3..#5 ("需求", "外卖", "奶茶") would be pushed
  // past rank 20 without the ranks 11-20 secondary Bucket 2 quota!
  bundle.candidates.push_back(MakeRaw("无数评审测试", 16, true, -2.00f, -2.0f, 3, 6));
  bundle.candidates.push_back(MakeRaw("无数评审测验", 16, true, -2.05f, -2.0f, 3, 6));
  bundle.candidates.push_back(MakeRaw("无数评审测算", 16, true, -2.10f, -2.0f, 3, 6));  // folded #3!
  bundle.candidates.push_back(MakeRaw("足球评审测试", 16, true, -2.20f, -2.0f, 3, 6));
  bundle.candidates.push_back(MakeRaw("需求评审测试", 16, true, -2.30f, -2.0f, 3, 6));
  bundle.candidates.push_back(MakeRaw("外卖订单测试", 16, true, -2.40f, -2.0f, 3, 6));
  bundle.candidates.push_back(MakeRaw("奶茶好喝测试", 16, true, -2.50f, -2.0f, 3, 6));
  for (int i = 0; i < 20; ++i) {
    bundle.candidates.push_back(
        MakeRaw("备用长句" + std::to_string(i), 16, true, -3.5f - 0.1f * static_cast<float>(i),
                -2.0f, 3, 6));
  }

  // 3 aligned 2-syllable Core prefix anchors: Top-2 ("无数", "足球") go to Top-10 Rule B
  // (is_prefix_guaranteed=true), 3rd distinct Top-5 prefix ("需求") lands in ranks 11..20
  // (secondary quota = 1, reclaiming 2 full-sentence slots for C/D recall).
  bundle.candidates.push_back(MakeRaw("无数", 5, false, -1.5f, -1.5f, 1, 2));
  bundle.candidates.push_back(MakeRaw("无数评", 8, false, -1.55f, -1.55f, 1, 3));  // same #1 sentence!
  bundle.candidates.push_back(MakeRaw("足球", 5, false, -1.6f, -1.6f, 1, 2));
  bundle.candidates.push_back(MakeRaw("需求", 5, false, -1.7f, -1.7f, 1, 2));

  RankContext ctx{};
  ctx.tail_len = 16;
  const RankResult res = UnifiedRanker::Rank(bundle, cfg, ctx);

  // Verify folded #3 ("无数评审测算") is NOT in Top-5, yet appears inside Top-10 (NOT buried at #27!).
  // Verify distinct Top-5 prefixes ("无数", "足球" in Top-10; "需求" in ranks 11..20) beat
  // redundant same-sentence prefix "无数评".
  int folded_idx = -1;
  int wushu_idx = -1;
  int zuqiu_idx = -1;
  int xuqiu_idx = -1;
  int guaranteed_in_top10 = 0;
  for (size_t i = 0; i < res.candidates.size(); ++i) {
    const auto& c = res.candidates[i].cand;
    if (i < 10 && c.is_prefix_guaranteed) ++guaranteed_in_top10;
    if (c.text == "无数评审测算") folded_idx = static_cast<int>(i);
    if (c.text == "无数") wushu_idx = static_cast<int>(i);
    if (c.text == "足球") zuqiu_idx = static_cast<int>(i);
    if (c.text == "需求") xuqiu_idx = static_cast<int>(i);
  }
  EXPECT_EQ(guaranteed_in_top10, 2);
  EXPECT_TRUE(folded_idx >= 5 && folded_idx < 10);
  EXPECT_TRUE(wushu_idx >= 5 && wushu_idx < 10);
  EXPECT_TRUE(zuqiu_idx >= 5 && zuqiu_idx < 10);
  EXPECT_TRUE(xuqiu_idx >= 10 && xuqiu_idx < 20);
  EXPECT_TRUE(!res.candidates[static_cast<size_t>(xuqiu_idx)].cand.is_prefix_guaranteed);
}

void TestDynamicCompetitive1EditTailSlots() {
  using namespace qizi::t9;
  EngineConfig cfg{};

  // Case A: Weak 1-edit (score well below exact Top-1 -> gap < -1.2) MUST NOT steal Top-20 slots!
  {
    RawDecodeBundle b{};
    b.has_exact_0edit_full = true;
    b.has_multi_syllable_path = true;
    for (int i = 0; i < 22; ++i) {
      const std::string tag = std::string(1, static_cast<char>('A' + i));
      b.candidates.push_back(
          MakeRaw(tag + "干" + tag + "净整句" + tag, 16, true, -2.0f - 0.1f * static_cast<float>(i),
                  -2.0f, 2, 4));
    }
    // 1-edit penalized by -3.8 -> total_score much lower than exact Top-1 (gap = -3.8 < -1.2)
    b.candidates.push_back(MakeRaw("弱容错句", 16, true, -2.0f, -2.0f, 2, 4, false, false, true));
    RankContext ctx{};
    ctx.tail_len = 16;
    const RankResult r = UnifiedRanker::Rank(b, cfg, ctx);
    for (size_t i = 0; i < 20 && i < r.candidates.size(); ++i) {
      EXPECT_TRUE(!r.candidates[i].cand.used_1edit);
    }
  }

  // Case B: Strong 1-edit (after -3.8 penalty, still beats exact Top-1 by >= +2.0, while exact
  // Top-1 stays above trigger_exact_score_floor) surfaces in ranks 16..20 WITHOUT touching Top-5!
  {
    RawDecodeBundle b{};
    b.has_exact_0edit_full = true;
    b.has_multi_syllable_path = true;
    for (int i = 0; i < 22; ++i) {
      const std::string tag = std::string(1, static_cast<char>('A' + i));
      b.candidates.push_back(
          MakeRaw(tag + "精" + tag + "确弱句" + tag, 16, true, -10.0f - 0.1f * static_cast<float>(i),
                  -2.0f, 2, 4));
    }
    // Exact Top-1 score = -10.0 + 0.85*(-2.0) - 1.65*2 = -15.0 (above floor -18.5*4/3 = -24.67).
    // Strong 1-edit lm=-3.5 -> score = -3.5 - 1.7 - 3.3 - 3.8 = -12.3 (gap = +2.7 >= +2.0!).
    b.candidates.push_back(MakeRaw("强容错句", 16, true, -3.5f, -2.0f, 2, 4, false, false, true));
    RankContext ctx{};
    ctx.tail_len = 16;
    const RankResult r = UnifiedRanker::Rank(b, cfg, ctx);
    int idx_1e = -1;
    for (size_t i = 0; i < r.candidates.size(); ++i) {
      if (r.candidates[i].cand.text == "强容错句") {
        idx_1e = static_cast<int>(i);
        break;
      }
    }
    EXPECT_TRUE(idx_1e >= 15 && idx_1e < 20);
  }
}

}  // namespace

int main() {
  TestJsonWeightLoading();
  TestRuleASameSkeletonFolding();
  TestRuleBPrefixGuaranteeAndBuckets();
  TestFourStatesAndBucket0DualSlot();
  TestRanks11To20SecondaryPrefixQuotaAndFoldedOrder();
  TestDynamicCompetitive1EditTailSlots();
  if (g_failures > 0) {
    std::cerr << "test_unified_ranker FAILED with " << g_failures << " failure(s).\n";
    return 1;
  }
  std::cout << "test_unified_ranker PASSED.\n";
  return 0;
}

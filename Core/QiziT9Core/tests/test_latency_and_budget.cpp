#include <algorithm>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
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

void BuildDense36KeyFixture(const std::filesystem::path& dir,
                            std::string* core_path,
                            std::string* klm_path) {
  using namespace qizi::t9;
  *core_path = (dir / "dense_core.qdict").string();
  *klm_path = (dir / "dense_q8.klm").string();

  // Target 36-key long sentence:
  // "今天天气真好我们晚上一起去吃饭吧"
  // jin(546) tian(8426) tian(8426) qi(74) zhen(9436) hao(426)
  // wo(96) men(636) wan(926) shang(74264) yi(94) qi(74) -> 36 keys:
  // 546(3) 8426(4) 8426(4) 74(2) 9436(4) 426(3) 96(2) 636(3) 926(3) 74264(5) 78(2) + 2(1)
  // Let's use exact 36-key sentence:
  // "今天天气真好我们晚上一起去吃" =
  // 546 + 8426 + 8426 + 74 + 9436 + 426 + 96 + 636 + 926 + 74264 + 94 + 74 = 37 keys!
  // Or: "今天天气真好我们晚上一起去" = 546(3)+8426(4)+8426(4)+74(2)+9436(4)+426(3)+96(2)+636(3)+926(3)+74264(5)+78(2)+... wait:
  // 546+8426+8426+74+9436+426 = 20 keys ("今天天气真好")
  // 96+636+926+74264+244 = 16 keys ("我们晚上吃") -> 20 + 16 = 36 keys exact!
  std::vector<DictInputEntry> entries = {
      {"今天", "jin tian", -1.90, kWordFlagCoreWord},
      {"天气", "tian qi", -1.95, kWordFlagCoreWord},
      {"真好", "zhen hao", -2.00, kWordFlagCoreWord},
      {"我们", "wo men", -1.85, kWordFlagCoreWord},
      {"晚上", "wan shang", -1.95, kWordFlagCoreWord},
      {"一起", "yi qi", -2.00, kWordFlagCoreWord},
      {"吃饭", "chi fan", -2.05, kWordFlagCoreWord},
      {"今田", "jin tian", -3.40, kWordFlagCoreWord},
      {"天齐", "tian qi", -3.50, kWordFlagCoreWord},
      {"真豪", "zhen hao", -3.60, kWordFlagCoreWord},
      {"完上", "wan shang", -3.60, kWordFlagCoreWord},
      {"万商", "wan shang", -3.50, kWordFlagCoreWord},
      {"我门", "wo men", -3.50, kWordFlagCoreWord},
      {"吃", "chi", -1.80, kWordFlagSingleL1},
  };

  // Add >= 12 competing homophones for EVERY syllable along the 36-key sentence to stress
  // the single-syllable homophone floor (>= 8), multi-syllable Trie, and 1-edit branching!
  const std::vector<std::string> hot_syllables = {
      "jin", "tian", "qi", "zhen", "hao", "wo", "men", "wan", "shang", "chi",
      "yi",  "qu",   "ni", "de",   "zai", "he", "le",  "bu",  "shi",   "you",
      "da",  "xiao", "ge", "ren",  "duo", "ke", "neng","yao", "hui",   "lai",
  };
  for (size_t s = 0; s < hot_syllables.size(); ++s) {
    for (int h = 0; h < 12; ++h) {
      std::string fake_word = "字" + std::to_string(s) + "_" + std::to_string(h);
      entries.push_back(
          {fake_word, hot_syllables[s], -2.60 - 0.08 * static_cast<double>(h), kWordFlagSingleL1});
    }
  }

  std::string err;
  EXPECT_TRUE(CompileQDict(entries, QDictKind::kCore, *core_path, nullptr, &err));

  const std::string arpa_path = (dir / "dense.arpa").string();
  {
    std::ofstream out(arpa_path, std::ios::binary);
    out << "\\data\\\n"
        << "ngram 1=10\n"
        << "ngram 2=8\n"
        << "ngram 3=4\n"
        << "\n"
        << "\\1-grams:\n"
        << "-6.0000\t<unk>\t0.0000\n"
        << "-99.0000\t<s>\t-0.3000\n"
        << "-1.2000\t</s>\t0.0000\n"
        << "-1.0000\t今天\t-0.2000\n"
        << "-1.0500\t天气\t-0.2000\n"
        << "-1.1000\t真好\t-0.2000\n"
        << "-1.0000\t我们\t-0.2000\n"
        << "-1.0500\t晚上\t-0.2000\n"
        << "-1.2000\t吃\t-0.2000\n"
        << "-1.1000\t一起\t-0.2000\n"
        << "\n"
        << "\\2-grams:\n"
        << "-0.2500\t<s> 今天\t-0.1000\n"
        << "-0.2000\t今天 天气\t-0.1000\n"
        << "-0.2000\t天气 真好\t-0.1000\n"
        << "-0.2500\t真好 我们\t-0.1000\n"
        << "-0.2000\t我们 晚上\t-0.1000\n"
        << "-0.2500\t晚上 吃\t-0.1000\n"
        << "-0.2000\t吃 </s>\n"
        << "-0.2000\t真好 </s>\n"
        << "\n"
        << "\\3-grams:\n"
        << "-0.1000\t今天 天气 真好\n"
        << "-0.1000\t天气 真好 我们\n"
        << "-0.1000\t真好 我们 晚上\n"
        << "-0.1000\t我们 晚上 吃\n"
        << "\n"
        << "\\end\\\n";
  }
  EXPECT_TRUE(KenLmModel::CompileArpaToQuantizedKlm(arpa_path, *klm_path, 8, 8, &err));
}

void Test36KeyLatencyBenchmark() {
  using namespace qizi::t9;
  const auto dir = MakeTempDir("qizi_test_latency_36");
  std::string core_path;
  std::string klm_path;
  BuildDense36KeyFixture(dir, &core_path, &klm_path);

  ResourcePaths paths{};
  paths.core_dict_path = core_path;
  paths.kenlm_path = klm_path;
  std::string err;
  auto res = EngineResources::Load(paths, &err);
  EXPECT_TRUE(res != nullptr);

  EngineConfig cfg{};
  cfg.min_homophones_per_syl = 8;
  cfg.beam_width_short = 16;
  cfg.beam_width_long = 24;
  cfg.soft_budget_us = 15000;
  cfg.hard_cutoff_us = 25000;
  cfg.typo.enable_1edit_adj_sub = true;
  cfg.typo.enable_1edit_omission = true;

  CompositionSession session(res, cfg);

  // Exact 36-key sentence: "今天天气真好我们晚上吃"
  const std::string keys36 = "546842684267494364269663692674264244";
  EXPECT_EQ(keys36.size(), static_cast<size_t>(36));

  std::vector<uint32_t> latencies;
  latencies.reserve(keys36.size());
  SessionSnapshot last_snap{};

  for (char c : keys36) {
    last_snap = session.PushDigit(c);
    latencies.push_back(last_snap.decode_cost_us);
    EXPECT_TRUE(!last_snap.hit_soft_budget);
    EXPECT_TRUE(!last_snap.hit_hard_cutoff);
    EXPECT_TRUE(last_snap.decode_cost_us < cfg.soft_budget_us);
  }

  EXPECT_TRUE(!last_snap.top_candidates.empty());
  EXPECT_EQ(last_snap.top_candidates.front().text, std::string("今天天气真好我们晚上吃"));

  std::vector<uint32_t> sorted_lat = latencies;
  std::sort(sorted_lat.begin(), sorted_lat.end());
  const uint32_t p95 = sorted_lat[(sorted_lat.size() * 95) / 100];
  const uint32_t max_us = sorted_lat.back();
  uint64_t sum_us = 0;
  for (uint32_t v : latencies) {
    sum_us += v;
  }
  const uint32_t avg_us = static_cast<uint32_t>(sum_us / latencies.size());
  std::cout << "[BENCH 36-key] avg=" << avg_us << "us p95=" << p95 << "us max=" << max_us
            << "us (soft_budget=15000us hard_cutoff=25000us)\n";

  // Must stay well under Spec P95 < 15ms and max < 30ms.
  EXPECT_TRUE(p95 < 15000u);
  EXPECT_TRUE(max_us < 25000u);

  std::filesystem::remove_all(dir);
}

void TestSoftBudgetAndHardCutoffTriggers() {
  using namespace qizi::t9;
  const auto dir = MakeTempDir("qizi_test_budget_triggers");
  std::string core_path;
  std::string klm_path;
  BuildDense36KeyFixture(dir, &core_path, &klm_path);

  QDictReader core_dict;
  KenLmModel kenlm;
  std::string err;
  EXPECT_TRUE(core_dict.Open(core_path, &err));
  EXPECT_TRUE(kenlm.Open(klm_path, &err));
  SyllableMatcher matcher(core_dict.syllable_table(), core_dict.syllable_count());

  EngineConfig cfg{};
  cfg.min_homophones_per_syl = 8;
  cfg.beam_width_short = 16;
  cfg.beam_width_long = 24;
  cfg.soft_budget_us = 15000;
  cfg.hard_cutoff_us = 25000;
  cfg.typo.enable_1edit_adj_sub = true;
  cfg.typo.enable_1edit_omission = true;

  // --- 1. Soft Budget Trigger (15 ms <= elapsed < 25 ms) ---
  // Use a deterministic fake clock that jumps to 16,000 us right after start_us is sampled,
  // staying below 25,000 us so soft budget trips while hard cutoff does NOT!
  {
    BeamLayerCache beam(&core_dict, nullptr, &matcher, &kenlm, cfg);
    uint64_t ticks = 0;
    beam.SetClockForTesting([&ticks]() -> uint64_t {
      ++ticks;
      if (ticks == 1) {
        return 1000000ULL;  // start_us
      }
      return 1016000ULL;  // +16,000 us (>= 15,000 soft, < 25,000 hard)
    });

    EXPECT_TRUE(beam.RebuildFull("54684268426749436426"));  // 20 keys (>= 15 -> normal beam 24)
    const auto& tel = beam.last_telemetry();
    EXPECT_TRUE(tel.hit_soft_budget);
    EXPECT_TRUE(!tel.hit_hard_cutoff);
    EXPECT_EQ(tel.decode_cost_us, 16000u);
    EXPECT_EQ(tel.effective_beam_width, static_cast<uint16_t>(8));

    // Verify 1-edit expansion was stopped and beam narrowed to <= 8 on subsequent layers!
    for (size_t pos = 1; pos <= beam.length(); ++pos) {
      EXPECT_TRUE(beam.Layer(pos).exact_beam.size() <= 8u);
      EXPECT_TRUE(beam.Layer(pos).typo_beam.empty());
    }

    std::vector<Candidate> cands;
    beam.CollectCandidates(&cands);
    EXPECT_TRUE(!cands.empty());
    EXPECT_EQ(cands.front().text, std::string("今天天气真好"));
  }

  // --- 2. Hard Cutoff Trigger (elapsed >= 25 ms) ---
  // Advance clock by 2,500 us per check so the first few layers complete normally and then
  // hard_cutoff_us (25,000 us) trips mid-sentence, verifying immediate abort + valid result!
  {
    BeamLayerCache beam(&core_dict, nullptr, &matcher, &kenlm, cfg);
    uint64_t now_us = 2000000ULL;
    beam.SetClockForTesting([&now_us]() -> uint64_t {
      const uint64_t cur = now_us;
      now_us += 2500ULL;
      return cur;
    });

    EXPECT_TRUE(beam.RebuildFull("546842684267494364269663692674264244"));
    const auto& tel = beam.last_telemetry();
    EXPECT_TRUE(tel.hit_soft_budget);
    EXPECT_TRUE(tel.hit_hard_cutoff);
    EXPECT_TRUE(tel.decode_cost_us >= 25000u);
    // Must have aborted before computing all 36 layers.
    EXPECT_TRUE(beam.stats().layers_computed < 36u);

    std::vector<Candidate> cands;
    beam.CollectCandidates(&cands);
    EXPECT_TRUE(!cands.empty());
  }

  // --- 3. Real SessionSnapshot telemetry propagation via EngineConfig budgets ---
  {
    ResourcePaths paths{};
    paths.core_dict_path = core_path;
    paths.kenlm_path = klm_path;
    auto res = EngineResources::Load(paths, &err);
    EXPECT_TRUE(res != nullptr);

    EngineConfig tight_cfg = cfg;
    tight_cfg.soft_budget_us = 1;    // 1 us -> guaranteed soft budget trip on multi-syllable step
    tight_cfg.hard_cutoff_us = 5000000;  // 5 s -> no hard cutoff
    CompositionSession session(res, tight_cfg);

    bool saw_soft_budget = false;
    for (char c : std::string_view("54684268426749436426")) {
      auto snap = session.PushDigit(c);
      if (snap.hit_soft_budget) {
        saw_soft_budget = true;
      }
      EXPECT_TRUE(!snap.hit_hard_cutoff);
    }
    EXPECT_TRUE(saw_soft_budget);
  }

  std::filesystem::remove_all(dir);
}

}  // namespace

int main() {
  Test36KeyLatencyBenchmark();
  TestSoftBudgetAndHardCutoffTriggers();
  if (g_failures > 0) {
    std::cerr << "test_latency_and_budget FAILED with " << g_failures << " failure(s).\n";
    return 1;
  }
  std::cout << "test_latency_and_budget PASSED.\n";
  return 0;
}

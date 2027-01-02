#include <cmath>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <thread>
#include <vector>

#include "qizi/kenlm_model.h"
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

std::string WriteSampleArpa(const std::filesystem::path& path) {
  const std::string arpa =
      "\\data\\\n"
      "ngram 1=11\n"
      "ngram 2=9\n"
      "ngram 3=3\n"
      "\n"
      "\\1-grams:\n"
      "-5.0000\t<unk>\t0.0000\n"
      "-99.0000\t<s>\t-0.3000\n"
      "-1.2000\t</s>\t0.0000\n"
      "-1.1000\t今天\t-0.2500\n"
      "-1.4000\t昨天\t-0.2500\n"
      "-1.2000\t天气\t-0.2000\n"
      "-2.8000\t天齐\t-0.1000\n"
      "-1.3000\t真好\t-0.2000\n"
      "-2.2000\t会议\t-0.2000\n"
      "-1.5000\t你好\t-0.2000\n"
      "-2.5000\t呢\t-0.1000\n"
      "\n"
      "\\2-grams:\n"
      "-0.4000\t<s> 今天\t-0.1500\n"
      "-0.7000\t<s> 昨天\t-0.1500\n"
      "-0.3000\t今天 天气\t-0.1000\n"
      "-2.9000\t今天 天齐\t-0.0500\n"
      "-0.4500\t天气 真好\t-0.1000\n"
      "-0.6000\t昨天 会议\t-0.1000\n"
      "-0.2000\t真好 </s>\n"
      "-2.4000\t天齐 </s>\n"
      "-0.3500\t你好 </s>\n"
      "\n"
      "\\3-grams:\n"
      "-0.1500\t<s> 今天 天气\n"
      "-0.1200\t今天 天气 真好\n"
      "-0.1000\t天气 真好 </s>\n"
      "\n"
      "\\end\\\n";
  std::ofstream out(path, std::ios::binary);
  out << arpa;
  out.close();
  return path.string();
}

size_t CountOpenFdsLinux() {
  std::error_code ec;
  const std::filesystem::path fd_dir("/proc/self/fd");
  if (!std::filesystem::exists(fd_dir, ec)) {
    return 0;
  }
  size_t count = 0;
  for (const auto& entry : std::filesystem::directory_iterator(fd_dir, ec)) {
    (void)entry;
    ++count;
  }
  return count;
}

void TestQuantizedMmapLeftContextAndEos() {
  using namespace qizi::t9;
  const auto dir = MakeTempDir("qizi_test_kenlm");
  const std::string arpa_path = WriteSampleArpa(dir / "tiny_chat.arpa");
  const std::string klm_path = (dir / "tiny_chat_q8.klm").string();

  std::string err;
  EXPECT_TRUE(KenLmModel::CompileArpaToQuantizedKlm(arpa_path, klm_path, 8, 8, &err));
  if (!err.empty()) {
    std::cerr << "CompileArpaToQuantizedKlm error: " << err << "\n";
  }
  EXPECT_TRUE(std::filesystem::exists(klm_path));

  const size_t fds_before = CountOpenFdsLinux();
  KenLmModel lm;
  EXPECT_TRUE(lm.Open(klm_path, &err));
  const size_t fds_after = CountOpenFdsLinux();
  EXPECT_TRUE(lm.is_open());
  EXPECT_EQ(lm.order(), static_cast<uint8_t>(3));
  EXPECT_EQ(std::string(lm.model_type_name()), std::string("quant_trie"));
  if (fds_before > 0) {
    // Zero resident fd: backing file descriptor must be closed right after mmap().
    EXPECT_EQ(fds_after, fds_before);
  }

  EXPECT_TRUE(lm.HasWord("今天"));
  EXPECT_TRUE(lm.HasWord("天气"));
  EXPECT_TRUE(!lm.HasWord("不存在的生僻词"));

  // Left-context conditional probability check: P(天气 | <s> 今天) > P(天齐 | <s> 今天)
  const KenLmState bos = lm.BeginSentenceState();
  KenLmState s_jintian{};
  const float p_jintian = lm.Score(bos, "今天", &s_jintian);
  EXPECT_TRUE(p_jintian < 0.0f && p_jintian > -2.0f);

  KenLmState s_tianqi{};
  KenLmState s_tianqi_alt{};
  const float p_tianqi = lm.Score(s_jintian, "天气", &s_tianqi);
  const float p_tianqi_alt = lm.Score(s_jintian, "天齐", &s_tianqi_alt);
  EXPECT_TRUE(p_tianqi > p_tianqi_alt + 1.5f);

  // 3-gram context check: P(真好 | 今天 天气) > P(真好 | 昨天 会议)
  KenLmState s_zhenhao_good{};
  const float p_zhenhao_good = lm.Score(s_tianqi, "真好", &s_zhenhao_good);

  const KenLmState s_zuotian_huiyi =
      lm.AdvanceContext(bos, std::vector<std::string>{"昨天", "会议"});
  KenLmState s_zhenhao_weak{};
  const float p_zhenhao_weak = lm.Score(s_zuotian_huiyi, "真好", &s_zhenhao_weak);
  EXPECT_TRUE(p_zhenhao_good > p_zhenhao_weak + 0.5f);

  // Full-coverage </s> transition check: P(</s> | 天气 真好) > P(</s> | 今天 天齐)
  const float p_eos_good = lm.ScoreEndSentence(s_zhenhao_good);
  const float p_eos_bad = lm.ScoreEndSentence(s_tianqi_alt);
  EXPECT_TRUE(p_eos_good > p_eos_bad + 1.0f);

  // Lock-free concurrent multi-threaded read check.
  std::vector<std::thread> threads;
  std::vector<float> results(4, 0.0f);
  for (size_t t = 0; t < 4; ++t) {
    threads.emplace_back([&lm, &results, t]() {
      float acc = 0.0f;
      for (int iter = 0; iter < 500; ++iter) {
        KenLmState st = lm.BeginSentenceState();
        KenLmState n1{}, n2{}, n3{};
        acc += lm.Score(st, "今天", &n1);
        acc += lm.Score(n1, "天气", &n2);
        acc += lm.Score(n2, "真好", &n3);
        acc += lm.ScoreEndSentence(n3);
      }
      results[t] = acc;
    });
  }
  for (auto& th : threads) {
    th.join();
  }
  for (size_t t = 1; t < results.size(); ++t) {
    EXPECT_TRUE(std::fabs(results[t] - results[0]) < 1e-4f);
  }

  // Test loading via ResourcePaths::kenlm_path AND via QIZI_T9_KENLM_PATH env fallback.
  ResourcePaths paths{};
  paths.kenlm_path = klm_path;
  auto res1 = EngineResources::Load(paths, &err);
  EXPECT_TRUE(res1 != nullptr);

  setenv("QIZI_T9_KENLM_PATH", klm_path.c_str(), 1);
  auto res2 = EngineResources::Load(ResourcePaths{}, &err);
  unsetenv("QIZI_T9_KENLM_PATH");
  EXPECT_TRUE(res2 != nullptr);

  // Invalid path should fail cleanly with error message.
  ResourcePaths bad_paths{};
  bad_paths.kenlm_path = (dir / "does_not_exist.klm").string();
  err.clear();
  auto res_bad = EngineResources::Load(bad_paths, &err);
  EXPECT_TRUE(res_bad == nullptr);
  EXPECT_TRUE(!err.empty());

  std::filesystem::remove_all(dir);
}

}  // namespace

int main() {
  TestQuantizedMmapLeftContextAndEos();
  if (g_failures > 0) {
    std::cerr << "test_kenlm FAILED with " << g_failures << " failure(s).\n";
    return 1;
  }
  std::cout << "test_kenlm PASSED.\n";
  return 0;
}

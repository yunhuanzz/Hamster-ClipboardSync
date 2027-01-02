#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <sstream>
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

struct CorpusCase {
  std::string id;
  std::string group;
  std::string digits;
};

// Minimal JSON string field extractor for corpus_v1.jsonl lines.
bool ExtractJsonStringField(std::string_view line, std::string_view key, std::string* out) {
  std::string needle = "\"";
  needle.append(key);
  needle.append("\"");
  size_t pos = line.find(needle);
  if (pos == std::string_view::npos) {
    return false;
  }
  pos = line.find(':', pos + needle.size());
  if (pos == std::string_view::npos) {
    return false;
  }
  pos = line.find('"', pos + 1);
  if (pos == std::string_view::npos) {
    return false;
  }
  ++pos;
  out->clear();
  while (pos < line.size()) {
    char ch = line[pos++];
    if (ch == '"') {
      return true;
    }
    if (ch == '\\' && pos < line.size()) {
      out->push_back(line[pos++]);
    } else {
      out->push_back(ch);
    }
  }
  return false;
}

bool IsPureT9Query(std::string_view digits) {
  if (digits.empty()) {
    return false;
  }
  for (char c : digits) {
    if (!((c >= '2' && c <= '9') || c == '\'')) {
      return false;
    }
  }
  return true;
}

std::vector<CorpusCase> LoadRealCorpus100(const std::filesystem::path& corpus_path) {
  std::ifstream ifs(corpus_path);
  std::vector<CorpusCase> group_a, group_b, group_c, group_d, group_e;
  std::string line;
  while (std::getline(ifs, line)) {
    CorpusCase c{};
    if (!ExtractJsonStringField(line, "id", &c.id) ||
        !ExtractJsonStringField(line, "group", &c.group) ||
        !ExtractJsonStringField(line, "digits", &c.digits)) {
      continue;
    }
    if (!IsPureT9Query(c.digits)) {
      continue;
    }
    if (c.group == "A" && group_a.size() < 20) group_a.push_back(std::move(c));
    else if (c.group == "B" && group_b.size() < 20) group_b.push_back(std::move(c));
    else if (c.group == "C" && group_c.size() < 20) group_c.push_back(std::move(c));
    else if (c.group == "D" && group_d.size() < 20) group_d.push_back(std::move(c));
    else if (c.group == "E" && group_e.size() < 20) group_e.push_back(std::move(c));
    if (group_a.size() == 20 && group_b.size() == 20 && group_c.size() == 20 &&
        group_d.size() == 20 && group_e.size() == 20) {
      break;
    }
  }
  std::vector<CorpusCase> merged;
  merged.reserve(100);
  // Interleave A, B, C, D, E so sequential reuse crosses short/phrase/sentence/typo boundaries.
  for (size_t i = 0; i < 20; ++i) {
    if (i < group_a.size()) merged.push_back(group_a[i]);
    if (i < group_b.size()) merged.push_back(group_b[i]);
    if (i < group_c.size()) merged.push_back(group_c[i]);
    if (i < group_d.size()) merged.push_back(group_d[i]);
    if (i < group_e.size()) merged.push_back(group_e[i]);
  }
  return merged;
}

void AppendRimeDictYaml(const std::filesystem::path& yaml_path,
                        double min_weight,
                        uint16_t flag,
                        size_t max_entries,
                        std::vector<qizi::t9::DictInputEntry>* out) {
  std::ifstream ifs(yaml_path);
  if (!ifs.is_open()) {
    return;
  }
  std::string line;
  bool in_body = false;
  size_t added = 0;
  while (std::getline(ifs, line)) {
    if (!in_body) {
      if (line == "...") {
        in_body = true;
      }
      continue;
    }
    if (line.empty() || line[0] == '#') {
      continue;
    }
    const size_t t1 = line.find('\t');
    if (t1 == std::string::npos) {
      continue;
    }
    const size_t t2 = line.find('\t', t1 + 1);
    const std::string word = line.substr(0, t1);
    const std::string pinyin =
        (t2 == std::string::npos) ? line.substr(t1 + 1) : line.substr(t1 + 1, t2 - t1 - 1);
    double weight = 100.0;
    if (t2 != std::string::npos) {
      const size_t t3 = line.find('\t', t2 + 1);
      const std::string w_str =
          (t3 == std::string::npos) ? line.substr(t2 + 1) : line.substr(t2 + 1, t3 - t2 - 1);
      char* end_p = nullptr;
      const double parsed = std::strtod(w_str.c_str(), &end_p);
      if (end_p != w_str.c_str() && parsed >= 0.0) {
        weight = parsed;
      }
    }
    if (weight < min_weight) {
      continue;
    }
    const double log10_p = std::log10((weight + 1.0) / 1e8);
    out->push_back(qizi::t9::DictInputEntry{word, pinyin, log10_p, flag});
    if (++added >= max_entries) {
      break;
    }
  }
}

bool Top20StrictlyEqual(const qizi::t9::SessionSnapshot& a,
                        const qizi::t9::SessionSnapshot& b,
                        std::string* diff_out) {
  if (a.state != b.state) {
    *diff_out = "state mismatch";
    return false;
  }
  if (a.total_candidates != b.total_candidates) {
    *diff_out = "total_candidates mismatch: " + std::to_string(a.total_candidates) + " vs " +
                std::to_string(b.total_candidates);
    return false;
  }
  const size_t na = std::min<size_t>(20, a.top_candidates.size());
  const size_t nb = std::min<size_t>(20, b.top_candidates.size());
  if (na != nb) {
    *diff_out = "top20 size mismatch";
    return false;
  }
  for (size_t i = 0; i < na; ++i) {
    const auto& ca = a.top_candidates[i];
    const auto& cb = b.top_candidates[i];
    if (ca.text != cb.text || ca.display_pinyin != cb.display_pinyin ||
        ca.bucket != cb.bucket || ca.digit_start != cb.digit_start ||
        ca.digit_end != cb.digit_end || ca.char_count != cb.char_count ||
        ca.is_full_cover != cb.is_full_cover || ca.is_fallback != cb.is_fallback ||
        ca.used_fuzzy != cb.used_fuzzy || ca.used_1edit != cb.used_1edit ||
        ca.is_prefix_guaranteed != cb.is_prefix_guaranteed ||
        std::fabs(ca.total_score - cb.total_score) > 1e-6f) {
      std::ostringstream oss;
      oss << "rank " << i << " mismatch: (" << ca.text << ", score=" << ca.total_score
          << ", bucket=" << static_cast<int>(ca.bucket) << ") vs (" << cb.text
          << ", score=" << cb.total_score << ", bucket=" << static_cast<int>(cb.bucket) << ")";
      *diff_out = oss.str();
      return false;
    }
  }
  return true;
}

qizi::t9::SessionSnapshot RunQuery(qizi::t9::CompositionSession& session,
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

}  // namespace

int main() {
  using namespace qizi::t9;

#ifdef QIZI_REPO_ROOT
  const std::filesystem::path repo_root(QIZI_REPO_ROOT);
#else
  const std::filesystem::path repo_root = std::filesystem::current_path();
#endif

  const std::filesystem::path corpus_path = repo_root / "Tools/qizi-eval/corpus_v1.jsonl";
  EXPECT_TRUE(std::filesystem::exists(corpus_path));
  const std::vector<CorpusCase> cases = LoadRealCorpus100(corpus_path);
  EXPECT_EQ(cases.size(), 100u);
  if (cases.size() != 100u) {
    std::cerr << "Failed to load 100 real cases from " << corpus_path << "\n";
    return 1;
  }

  // Build real Mandarin Core + Fallback .qdict directly from repo Rime dictionaries
  // (strictly general dictionary entries — zero corpus-specific whitelists).
  const auto tmp_dir = std::filesystem::temp_directory_path() / "qizi_test_zero_cross_talk";
  std::filesystem::remove_all(tmp_dir);
  std::filesystem::create_directories(tmp_dir);

  const std::string core_path = (tmp_dir / "core_real.qdict").string();
  const std::string fb_path = (tmp_dir / "fallback_real.qdict").string();

  std::vector<DictInputEntry> core_entries;
  std::vector<DictInputEntry> fb_entries;
  core_entries.reserve(25000);
  AppendRimeDictYaml(repo_root / "Resources/SharedSupport/8105.dict.yaml", 10.0,
                     kWordFlagSingleL1, 8000, &core_entries);
  AppendRimeDictYaml(repo_root / "Resources/SharedSupport/base.dict.yaml", 20000.0,
                     kWordFlagCoreWord, 18000, &core_entries);
  AppendRimeDictYaml(repo_root / "Resources/SharedSupport/8105.dict.yaml", 0.0,
                     kWordFlagFallbackOnly, 500, &fb_entries);

  EXPECT_TRUE(core_entries.size() >= 5000u);

  std::string err;
  EXPECT_TRUE(CompileQDict(core_entries, QDictKind::kCore, core_path, nullptr, &err));
  EXPECT_TRUE(CompileQDict(fb_entries, QDictKind::kFallback, fb_path, nullptr, &err));

  ResourcePaths paths{};
  paths.core_dict_path = core_path;
  paths.fallback_dict_path = fb_path;
  auto res = EngineResources::Load(paths, &err);
  EXPECT_TRUE(res != nullptr);
  if (!res) {
    std::cerr << "EngineResources::Load failed: " << err << "\n";
    std::filesystem::remove_all(tmp_dir);
    return 1;
  }

  EngineConfig cfg{};
  cfg.user_db_mode = UserDbMode::kReadOnlyIsolated;
  cfg.enable_user_learning = true;  // must still be isolated by kReadOnlyIsolated!
  cfg.typo.enable_1edit_adj_sub = true;
  cfg.typo.enable_1edit_omission = true;
  cfg.soft_budget_us = 0;  // disable timing jitter so budget never varies across runs
  cfg.hard_cutoff_us = 0;

  // Zero-Cross-Talk Gate:
  // Sequential reuse of ONE CompositionSession (Reset() between cases, plus adversarial dirty
  // state mutations before Reset()) vs 100 independent fresh_session instances.
  CompositionSession session_reuse(res, cfg);
  size_t non_empty_cases = 0;

  for (size_t i = 0; i < cases.size(); ++i) {
    const auto& tc = cases[i];

    // On odd cases, intentionally dirty session_reuse before Reset() to verify Reset() wipes 100%.
    if ((i % 2) == 1) {
      session_reuse.SetExternalContext("上一段污染上下文");
      session_reuse.PushLiteralChar('x');
      SessionSnapshot dirty = session_reuse.PushDigit('6');
      if (!dirty.top_candidates.empty()) {
        session_reuse.ForceCommit();
      }
    }

    session_reuse.Reset();
    CompositionSession session_fresh(res, cfg);

    const SessionSnapshot snap_reuse = RunQuery(session_reuse, tc.digits);
    const SessionSnapshot snap_fresh = RunQuery(session_fresh, tc.digits);

    if (!snap_fresh.top_candidates.empty()) {
      ++non_empty_cases;
    }

    std::string diff;
    if (!Top20StrictlyEqual(snap_reuse, snap_fresh, &diff)) {
      std::cerr << "[FAIL] Zero-Cross-Talk mismatch on case #" << i << " (" << tc.id << " ["
                << tc.group << "] digits=" << tc.digits << "): " << diff << "\n";
      ++g_failures;
    }

    // Even if user selects Top-1 inside reused session (kReadOnlyIsolated), UserDB MUST NOT mutate.
    if (!snap_reuse.top_candidates.empty()) {
      session_reuse.SelectCandidate(snap_reuse.top_candidates.front().cand_id,
                                    snap_reuse.revision_id);
    }
  }

  EXPECT_TRUE(non_empty_cases >= 90u);
  std::filesystem::remove_all(tmp_dir);

  if (g_failures > 0) {
    std::cerr << "test_zero_cross_talk FAILED with " << g_failures << " failure(s).\n";
    return 1;
  }
  std::cout << "test_zero_cross_talk PASSED (100/100 real corpus_v1 cases 100% bit-identical; "
            << non_empty_cases << " non-empty).\n";
  return 0;
}

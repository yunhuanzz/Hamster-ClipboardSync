// qizi_t9_core_bridge.cpp
// Persistent stdin/stdout JSONL bridge linking directly to QiziT9Core (C++17).
// Used by Tools/qizi-eval/adapters/qizi_t9_core_adapter.py for authentic
// keystroke-by-keystroke T9 evaluation with microsecond-accurate native C++ latency.

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <memory>
#include <optional>
#include <sstream>
#include <string>
#include <string_view>
#include <vector>

#include "qizi/syllable_table.h"
#include "qizi_t9_core.h"

namespace {

using namespace qizi::t9;

std::string JsonEscape(std::string_view raw) {
  std::string out;
  out.reserve(raw.size() + 8);
  for (unsigned char c : raw) {
    switch (c) {
      case '"':  out += "\\\""; break;
      case '\\': out += "\\\\"; break;
      case '\b': out += "\\b";  break;
      case '\f': out += "\\f";  break;
      case '\n': out += "\\n";  break;
      case '\r': out += "\\r";  break;
      case '\t': out += "\\t";  break;
      default:
        if (c < 0x20u) {
          char buf[8];
          std::snprintf(buf, sizeof(buf), "\\u%04x", static_cast<unsigned>(c));
          out += buf;
        } else {
          out.push_back(static_cast<char>(c));
        }
    }
  }
  return out;
}

std::vector<std::string> SplitTabs(const std::string& line) {
  std::vector<std::string> parts;
  size_t start = 0;
  while (true) {
    size_t pos = line.find('\t', start);
    if (pos == std::string::npos) {
      parts.push_back(line.substr(start));
      break;
    }
    parts.push_back(line.substr(start, pos - start));
    start = pos + 1;
  }
  return parts;
}

const char* EffectName(ActionEffect e) noexcept {
  switch (e) {
    case ActionEffect::kNone: return "none";
    case ActionEffect::kUpdated: return "updated";
    case ActionEffect::kCommitted: return "committed";
    case ActionEffect::kUndoCommitted: return "undo_committed";
    case ActionEffect::kPassThroughBackspace: return "pass_through_backspace";
  }
  return "none";
}

const char* StateName(InputState s) noexcept {
  switch (s) {
    case InputState::kIdle: return "idle";
    case InputState::kShortCode: return "short_code";
    case InputState::kPhrase: return "phrase";
    case InputState::kSentence: return "sentence";
    case InputState::kLockedOrFuzzy: return "locked_or_fuzzy";
  }
  return "idle";
}

struct LockMirror {
  uint16_t digit_start = 0;
  uint16_t digit_end = 0;
  uint16_t syllable_id = 0;
  std::string syllable;
};

struct SegMirror {
  uint16_t digit_start = 0;
  uint16_t digit_end = 0;
};

struct InputMirror {
  std::string literal_prefix;
  std::string raw_keys;
  std::vector<SegMirror> locked_segments;
  uint16_t cursor = 0;
  uint16_t keys_pushed_since_last_lock = 0;
  std::vector<LockMirror> locks;

  void Clear() {
    literal_prefix.clear();
    raw_keys.clear();
    locked_segments.clear();
    cursor = 0;
    keys_pushed_since_last_lock = 0;
    locks.clear();
  }

  std::string RenderInputKeys() const {
    if (literal_prefix.empty() && raw_keys.empty()) {
      return {};
    }
    std::string out = literal_prefix;
    if (locks.empty()) {
      out.append(raw_keys);
      return out;
    }
    size_t pos = 0;
    for (const auto& lk : locks) {
      if (lk.digit_start >= pos && lk.digit_end <= raw_keys.size() &&
          lk.digit_start < lk.digit_end) {
        if (lk.digit_start > pos) {
          out.append(raw_keys.data() + pos, lk.digit_start - pos);
        }
        out.append(lk.syllable);
        pos = lk.digit_end;
      }
    }
    if (pos < raw_keys.size()) {
      out.append(raw_keys.data() + pos, raw_keys.size() - pos);
    }
    return out;
  }
};

struct BridgeState {
  ResourcePaths paths{};
  EngineConfig config{};
  std::shared_ptr<EngineResources> resources;
  std::unique_ptr<CompositionSession> session;
  SyllableMatcher syllable_lookup;

  SessionSnapshot last_snap{};
  std::vector<Candidate> last_candidates;
  InputMirror mirror{};
  std::optional<InputMirror> last_commit_mirror;

  BridgeState() {
    syllable_lookup.Build(DefaultSyllableTable().data(), DefaultSyllableTable().size());
  }

  bool Init(const ResourcePaths& p, const EngineConfig& cfg, std::string* err) {
    auto res = EngineResources::Load(p, err);
    if (!res) {
      return false;
    }
    paths = p;
    config = cfg;
    resources = std::move(res);
    session = std::make_unique<CompositionSession>(resources, config);
    last_snap = SessionSnapshot{};
    last_candidates.clear();
    mirror.Clear();
    last_commit_mirror.reset();
    return true;
  }

  bool FreshSession(bool wipe_userdb, UserDbMode mode, std::string* err) {
    config.user_db_mode = mode;
    if (wipe_userdb) {
      auto res = EngineResources::Load(paths, err);
      if (!res) {
        return false;
      }
      resources = std::move(res);
    }
    session = std::make_unique<CompositionSession>(resources, config);
    last_snap = SessionSnapshot{};
    last_candidates.clear();
    mirror.Clear();
    last_commit_mirror.reset();
    return true;
  }

  uint16_t LookupSyllableId(std::string_view pinyin) const {
    const auto& table = DefaultSyllableTable();
    for (const auto& meta : table) {
      if (std::string_view(meta.pinyin, meta.t9_len) == pinyin) {
        return meta.syllable_id;
      }
    }
    return kInvalidSyllableId;
  }

  std::vector<Candidate> CollectCandidates(const SessionSnapshot& snap, int limit) const {
    if (limit <= 0) {
      return {};
    }
    const size_t want = static_cast<size_t>(limit);
    if (snap.top_candidates.size() >= want || snap.total_candidates <= snap.top_candidates.size()) {
      const size_t n = std::min(want, snap.top_candidates.size());
      return std::vector<Candidate>(snap.top_candidates.begin(),
                                    snap.top_candidates.begin() + static_cast<std::ptrdiff_t>(n));
    }
    if (!session) {
      return snap.top_candidates;
    }
    return session->FetchCandidates(snap.revision_id, 0, static_cast<uint32_t>(want));
  }
};

void WriteSnapshotJson(const SessionSnapshot& snap,
                       const std::vector<Candidate>& cands,
                       const std::string& input_keys,
                       int64_t wall_latency_us,
                       bool handled) {
  std::ostringstream oss;
  oss << std::setprecision(7);
  oss << "{\"ok\":true"
      << ",\"handled\":" << (handled ? "true" : "false")
      << ",\"latency_us\":" << wall_latency_us
      << ",\"decode_cost_us\":" << snap.decode_cost_us
      << ",\"hit_soft_budget\":" << (snap.hit_soft_budget ? "true" : "false")
      << ",\"hit_hard_cutoff\":" << (snap.hit_hard_cutoff ? "true" : "false")
      << ",\"revision_id\":" << snap.revision_id
      << ",\"effect\":\"" << EffectName(snap.effect) << "\""
      << ",\"state\":\"" << StateName(snap.state) << "\""
      << ",\"commit\":\"" << JsonEscape(snap.commit_text) << "\""
      << ",\"input\":\"" << JsonEscape(input_keys) << "\""
      << ",\"preedit\":\"" << JsonEscape(snap.preedit.full_text) << "\""
      << ",\"undo_delete_utf16_len\":" << snap.undo_delete_utf16_len
      << ",\"userdb_rolled_back\":" << (snap.userdb_rolled_back ? "true" : "false")
      << ",\"total_candidates\":" << snap.total_candidates
      << ",\"sel_start\":0"
      << ",\"sel_end\":" << input_keys.size()
      << ",\"cursor_pos\":" << input_keys.size()
      << ",\"highlighted\":0"
      << ",\"candidates\":[";
  for (size_t i = 0; i < cands.size(); ++i) {
    if (i > 0) oss << ",";
    const auto& c = cands[i];
    oss << "{\"index\":" << i
        << ",\"cand_id\":" << c.cand_id
        << ",\"text\":\"" << JsonEscape(c.text) << "\""
        << ",\"comment\":\"" << JsonEscape(c.display_pinyin) << "\""
        << ",\"bucket\":" << static_cast<int>(c.bucket)
        << ",\"score\":" << c.total_score
        << ",\"is_full_cover\":" << (c.is_full_cover ? "true" : "false")
        << ",\"is_fallback\":" << (c.is_fallback ? "true" : "false")
        << ",\"used_fuzzy\":" << (c.used_fuzzy ? "true" : "false")
        << ",\"used_1edit\":" << (c.used_1edit ? "true" : "false")
        << ",\"is_prefix_guaranteed\":" << (c.is_prefix_guaranteed ? "true" : "false")
        << "}";
  }
  oss << "]}\n";
  std::cout << oss.str() << std::flush;
}

void WriteError(const std::string& msg) {
  std::cout << "{\"ok\":false,\"error\":\"" << JsonEscape(msg) << "\"}\n" << std::flush;
}

// Built-in 100-case Zero-Cross-Talk Gate using the exact loaded official resources.
bool ExtractJsonStringField(std::string_view line, std::string_view key, std::string* out) {
  std::string needle = "\"";
  needle.append(key);
  needle.append("\"");
  size_t pos = line.find(needle);
  if (pos == std::string_view::npos) return false;
  pos = line.find(':', pos + needle.size());
  if (pos == std::string_view::npos) return false;
  pos = line.find('"', pos + 1);
  if (pos == std::string_view::npos) return false;
  ++pos;
  out->clear();
  while (pos < line.size()) {
    char ch = line[pos++];
    if (ch == '"') return true;
    if (ch == '\\' && pos < line.size()) {
      out->push_back(line[pos++]);
    } else {
      out->push_back(ch);
    }
  }
  return false;
}

bool IsPureT9Digits(std::string_view s) {
  if (s.empty()) return false;
  for (char c : s) {
    if (!((c >= '2' && c <= '9') || c == '\'')) return false;
  }
  return true;
}

int RunZeroCrossTalkCommand(const std::shared_ptr<EngineResources>& resources,
                            const EngineConfig& base_cfg,
                            const std::string& corpus_path) {
  std::ifstream ifs(corpus_path);
  if (!ifs.is_open()) {
    WriteError("Cannot open corpus: " + corpus_path);
    return 1;
  }
  struct Case {
    std::string id;
    std::string group;
    std::string digits;
  };
  std::vector<Case> ga, gb, gc, gd, ge;
  std::string line;
  while (std::getline(ifs, line)) {
    Case c{};
    if (!ExtractJsonStringField(line, "id", &c.id) ||
        !ExtractJsonStringField(line, "group", &c.group) ||
        !ExtractJsonStringField(line, "digits", &c.digits)) {
      continue;
    }
    if (!IsPureT9Digits(c.digits)) continue;
    if (c.group == "A" && ga.size() < 20) ga.push_back(std::move(c));
    else if (c.group == "B" && gb.size() < 20) gb.push_back(std::move(c));
    else if (c.group == "C" && gc.size() < 20) gc.push_back(std::move(c));
    else if (c.group == "D" && gd.size() < 20) gd.push_back(std::move(c));
    else if (c.group == "E" && ge.size() < 20) ge.push_back(std::move(c));
    if (ga.size() == 20 && gb.size() == 20 && gc.size() == 20 &&
        gd.size() == 20 && ge.size() == 20) {
      break;
    }
  }
  std::vector<Case> cases;
  cases.reserve(100);
  for (size_t i = 0; i < 20; ++i) {
    if (i < ga.size()) cases.push_back(ga[i]);
    if (i < gb.size()) cases.push_back(gb[i]);
    if (i < gc.size()) cases.push_back(gc[i]);
    if (i < gd.size()) cases.push_back(gd[i]);
    if (i < ge.size()) cases.push_back(ge[i]);
  }
  if (cases.size() != 100) {
    WriteError("Expected 100 corpus cases, got " + std::to_string(cases.size()));
    return 1;
  }

  EngineConfig cfg = base_cfg;
  cfg.user_db_mode = UserDbMode::kReadOnlyIsolated;
  cfg.enable_user_learning = true;
  cfg.soft_budget_us = 0;
  cfg.hard_cutoff_us = 0;

  CompositionSession reuse(resources, cfg);
  int mismatches = 0;
  std::string first_mismatch;
  int non_empty = 0;

  for (size_t i = 0; i < cases.size(); ++i) {
    const auto& tc = cases[i];
    if ((i % 2) == 1) {
      reuse.SetExternalContext("上一段污染上下文");
      reuse.PushLiteralChar('x');
      SessionSnapshot dirty = reuse.PushDigit('6');
      if (!dirty.top_candidates.empty()) {
        reuse.ForceCommit();
      }
    }
    reuse.Reset();
    CompositionSession fresh(resources, cfg);

    SessionSnapshot sr{}, sf{};
    for (char ch : tc.digits) {
      if (ch == '\'') {
        sr = reuse.PushSeparator();
        sf = fresh.PushSeparator();
      } else {
        sr = reuse.PushDigit(ch);
        sf = fresh.PushDigit(ch);
      }
    }
    if (!sf.top_candidates.empty()) {
      ++non_empty;
    }

    const size_t na = std::min<size_t>(20, sr.top_candidates.size());
    const size_t nb = std::min<size_t>(20, sf.top_candidates.size());
    bool eq = (sr.state == sf.state && sr.total_candidates == sf.total_candidates && na == nb);
    std::string detail;
    if (!eq) {
      detail = "header mismatch (total " + std::to_string(sr.total_candidates) + " vs " +
               std::to_string(sf.total_candidates) + ")";
    } else {
      for (size_t k = 0; k < na; ++k) {
        const auto& a = sr.top_candidates[k];
        const auto& b = sf.top_candidates[k];
        if (a.text != b.text || a.display_pinyin != b.display_pinyin ||
            a.bucket != b.bucket || a.digit_start != b.digit_start ||
            a.digit_end != b.digit_end || a.char_count != b.char_count ||
            a.is_full_cover != b.is_full_cover || a.is_fallback != b.is_fallback ||
            a.used_fuzzy != b.used_fuzzy || a.used_1edit != b.used_1edit ||
            a.is_prefix_guaranteed != b.is_prefix_guaranteed ||
            std::fabs(a.total_score - b.total_score) > 1e-6f) {
          eq = false;
          std::ostringstream d;
          d << "rank " << k << ": (" << a.text << ", " << a.total_score << ") vs ("
            << b.text << ", " << b.total_score << ")";
          detail = d.str();
          break;
        }
      }
    }
    if (!eq) {
      ++mismatches;
      if (first_mismatch.empty()) {
        first_mismatch = tc.id + " [" + tc.group + "] " + detail;
      }
    }
    if (!sr.top_candidates.empty()) {
      reuse.SelectCandidate(sr.top_candidates.front().cand_id, sr.revision_id);
    }
  }

  std::ostringstream oss;
  oss << "{\"ok\":" << (mismatches == 0 ? "true" : "false")
      << ",\"cases\":" << cases.size()
      << ",\"non_empty\":" << non_empty
      << ",\"mismatches\":" << mismatches
      << ",\"first_mismatch\":\"" << JsonEscape(first_mismatch) << "\"}\n";
  std::cout << oss.str() << std::flush;
  return mismatches == 0 ? 0 : 1;
}

}  // namespace

int main() {
  std::ios::sync_with_stdio(false);
  std::cin.tie(nullptr);

  BridgeState st;
  std::string line;

  while (std::getline(std::cin, line)) {
    if (!line.empty() && line.back() == '\r') line.pop_back();
    if (line.empty()) continue;

    const auto args = SplitTabs(line);
    const std::string& cmd = args[0];

    if (cmd == "INIT") {
      if (args.size() < 4) {
        WriteError("INIT requires core_qdict, fallback_qdict, kenlm_klm");
        continue;
      }
      ResourcePaths paths{};
      paths.core_dict_path = args[1];
      paths.fallback_dict_path = args[2];
      paths.kenlm_path = args[3];

      EngineConfig cfg{};
      cfg.user_db_mode = UserDbMode::kReadOnlyIsolated;
      cfg.enable_context_bias = false;
      cfg.weights.w_context_bias = 0.0f;
      cfg.enable_user_learning = true;

      if (args.size() >= 5 && args[4] == "rw") {
        cfg.user_db_mode = UserDbMode::kReadWrite;
      }
      if (args.size() >= 6) {
        const bool en1 = (std::stoi(args[5]) != 0);
        cfg.typo.enable_1edit_adj_sub = en1;
        cfg.typo.enable_1edit_omission = en1;
      }
      if (args.size() >= 7) {
        cfg.fuzzy_flags = static_cast<uint32_t>(std::stoul(args[6]));
      }

      std::string err;
      if (!st.Init(paths, cfg, &err)) {
        WriteError("EngineResources::Load failed: " + err);
        continue;
      }
      std::cout << "{\"ok\":true,\"engine\":\"qizi-t9-core\""
                << ",\"user_db_mode\":\""
                << (cfg.user_db_mode == UserDbMode::kReadWrite ? "rw" : "ro") << "\""
                << ",\"enable_1edit\":" << (cfg.typo.enable_1edit_adj_sub ? "true" : "false")
                << ",\"fuzzy_flags\":" << cfg.fuzzy_flags
                << "}\n"
                << std::flush;
    } else if (cmd == "RESET") {
      if (!st.session) { WriteError("not initialized"); continue; }
      st.last_snap = st.session->Reset();
      st.last_candidates.clear();
      st.mirror.Clear();
      st.last_commit_mirror.reset();
      std::cout << "{\"ok\":true}\n" << std::flush;
    } else if (cmd == "FRESH_SESSION") {
      if (!st.resources) { WriteError("not initialized"); continue; }
      bool wipe = (args.size() >= 2 && std::stoi(args[1]) != 0);
      UserDbMode mode = st.config.user_db_mode;
      if (args.size() >= 3) {
        mode = (args[2] == "rw") ? UserDbMode::kReadWrite : UserDbMode::kReadOnlyIsolated;
      }
      std::string err;
      if (!st.FreshSession(wipe, mode, &err)) {
        WriteError("FreshSession failed: " + err);
        continue;
      }
      std::cout << "{\"ok\":true}\n" << std::flush;
    } else if (cmd == "SET_OPT") {
      if (!st.session) { WriteError("not initialized"); continue; }
      if (args.size() < 3) { WriteError("SET_OPT requires name and value"); continue; }
      const std::string& name = args[1];
      const std::string& val = args[2];
      if (name == "enable_1edit") {
        const bool en = (std::stoi(val) != 0);
        st.config.typo.enable_1edit_adj_sub = en;
        st.config.typo.enable_1edit_omission = en;
      } else if (name == "fuzzy_flags") {
        st.config.fuzzy_flags = static_cast<uint32_t>(std::stoul(val));
      } else if (name == "fuzzy_all") {
        st.config.fuzzy_flags = (std::stoi(val) != 0)
            ? (kFuzzyZ_Zh | kFuzzyC_Ch | kFuzzyS_Sh | kFuzzyN_L | kFuzzyF_H |
               kFuzzyAn_Ang | kFuzzyEn_Eng | kFuzzyIn_Ing | kFuzzyR_L)
            : kFuzzyNone;
      } else if (name == "user_db_mode_rw") {
        st.config.user_db_mode =
            (std::stoi(val) != 0) ? UserDbMode::kReadWrite : UserDbMode::kReadOnlyIsolated;
      } else if (name == "soft_budget_us") {
        st.config.soft_budget_us = static_cast<uint32_t>(std::stoul(val));
      } else if (name == "hard_cutoff_us") {
        st.config.hard_cutoff_us = static_cast<uint32_t>(std::stoul(val));
      }
      st.session->UpdateConfig(st.config);
      std::cout << "{\"ok\":true}\n" << std::flush;
    } else if (cmd == "DIGIT") {
      if (!st.session) { WriteError("not initialized"); continue; }
      if (args.size() < 2 || args[1].empty()) { WriteError("DIGIT requires char"); continue; }
      const char d = args[1][0];
      const int limit = (args.size() >= 3) ? std::stoi(args[2]) : 20;

      const auto t0 = std::chrono::steady_clock::now();
      SessionSnapshot snap = st.session->PushDigit(d);
      auto cands = st.CollectCandidates(snap, limit);
      const auto t1 = std::chrono::steady_clock::now();
      const int64_t lat_us =
          std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count();

      const bool handled = (snap.effect != ActionEffect::kNone);
      if (handled) {
        st.last_commit_mirror.reset();
        st.mirror.raw_keys.push_back(d);
        ++st.mirror.keys_pushed_since_last_lock;
      }
      st.last_snap = snap;
      st.last_candidates = cands;
      WriteSnapshotJson(snap, cands, st.mirror.RenderInputKeys(), lat_us, handled);
    } else if (cmd == "LITERAL") {
      if (!st.session) { WriteError("not initialized"); continue; }
      if (args.size() < 2 || args[1].empty()) { WriteError("LITERAL requires char"); continue; }
      const char ch = args[1][0];
      const int limit = (args.size() >= 3) ? std::stoi(args[2]) : 20;

      const auto t0 = std::chrono::steady_clock::now();
      SessionSnapshot snap = st.session->PushLiteralChar(ch);
      auto cands = st.CollectCandidates(snap, limit);
      const auto t1 = std::chrono::steady_clock::now();
      const int64_t lat_us =
          std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count();

      const bool handled = (snap.effect != ActionEffect::kNone);
      if (handled) {
        st.last_commit_mirror.reset();
        if (st.mirror.raw_keys.empty()) {
          st.mirror.literal_prefix.push_back(ch);
        }
      }
      st.last_snap = snap;
      st.last_candidates = cands;
      WriteSnapshotJson(snap, cands, st.mirror.RenderInputKeys(), lat_us, handled);
    } else if (cmd == "SEP") {
      if (!st.session) { WriteError("not initialized"); continue; }
      const int limit = (args.size() >= 2) ? std::stoi(args[1]) : 20;

      const auto t0 = std::chrono::steady_clock::now();
      SessionSnapshot snap = st.session->PushSeparator();
      auto cands = st.CollectCandidates(snap, limit);
      const auto t1 = std::chrono::steady_clock::now();
      const int64_t lat_us =
          std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count();

      const bool handled = (snap.effect != ActionEffect::kNone);
      if (handled) {
        st.last_commit_mirror.reset();
        st.mirror.raw_keys.push_back('\'');
        ++st.mirror.keys_pushed_since_last_lock;
      }
      st.last_snap = snap;
      st.last_candidates = cands;
      WriteSnapshotJson(snap, cands, st.mirror.RenderInputKeys(), lat_us, handled);
    } else if (cmd == "BACKSPACE") {
      if (!st.session) { WriteError("not initialized"); continue; }
      const int limit = (args.size() >= 2) ? std::stoi(args[1]) : 20;

      const auto t0 = std::chrono::steady_clock::now();
      SessionSnapshot snap = st.session->Backspace();
      auto cands = st.CollectCandidates(snap, limit);
      const auto t1 = std::chrono::steady_clock::now();
      const int64_t lat_us =
          std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count();

      const bool handled =
          (snap.effect != ActionEffect::kNone && snap.effect != ActionEffect::kPassThroughBackspace);
      if (snap.effect == ActionEffect::kUndoCommitted) {
        if (st.last_commit_mirror.has_value()) {
          st.mirror = std::move(*st.last_commit_mirror);
          st.last_commit_mirror.reset();
        }
      } else if (snap.effect == ActionEffect::kUpdated) {
        if (!st.mirror.raw_keys.empty() && !st.mirror.locked_segments.empty() &&
            st.mirror.keys_pushed_since_last_lock == 0) {
          const SegMirror popped = st.mirror.locked_segments.back();
          st.mirror.locked_segments.pop_back();
          st.mirror.cursor = popped.digit_start;
        } else if (!st.mirror.raw_keys.empty()) {
          st.mirror.raw_keys.pop_back();
          if (st.mirror.keys_pushed_since_last_lock > 0) {
            --st.mirror.keys_pushed_since_last_lock;
          }
          st.mirror.locks.erase(
              std::remove_if(st.mirror.locks.begin(), st.mirror.locks.end(),
                             [n = st.mirror.raw_keys.size()](const LockMirror& lk) {
                               return lk.digit_end > n;
                             }),
              st.mirror.locks.end());
        } else if (!st.mirror.literal_prefix.empty()) {
          st.mirror.literal_prefix.pop_back();
        }
      }
      st.last_snap = snap;
      st.last_candidates = cands;
      WriteSnapshotJson(snap, cands, st.mirror.RenderInputKeys(), lat_us, handled);
    } else if (cmd == "SELECT") {
      if (!st.session) { WriteError("not initialized"); continue; }
      if (args.size() < 2) { WriteError("SELECT requires index"); continue; }
      const size_t index = static_cast<size_t>(std::stoul(args[1]));
      const int limit = (args.size() >= 3) ? std::stoi(args[2]) : 20;

      uint32_t cand_id = 0;
      Candidate chosen_cand{};
      if (index < st.last_candidates.size()) {
        chosen_cand = st.last_candidates[index];
        cand_id = chosen_cand.cand_id;
      } else {
        auto fetched = st.session->FetchCandidates(st.last_snap.revision_id,
                                                   static_cast<uint32_t>(index), 1);
        if (!fetched.empty()) {
          chosen_cand = fetched.front();
          cand_id = chosen_cand.cand_id;
        }
      }

      const auto t0 = std::chrono::steady_clock::now();
      SessionSnapshot snap = st.session->SelectCandidate(cand_id, st.last_snap.revision_id);
      auto cands = st.CollectCandidates(snap, limit);
      const auto t1 = std::chrono::steady_clock::now();
      const int64_t lat_us =
          std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count();

      const bool handled = (snap.effect != ActionEffect::kNone);
      if (snap.effect == ActionEffect::kCommitted) {
        st.last_commit_mirror = st.mirror;
        st.mirror.Clear();
      } else if (snap.effect == ActionEffect::kUpdated) {
        st.mirror.locked_segments.push_back(SegMirror{chosen_cand.digit_start, chosen_cand.digit_end});
        st.mirror.cursor = chosen_cand.digit_end;
        st.mirror.keys_pushed_since_last_lock = 0;
        st.mirror.locks.erase(
            std::remove_if(st.mirror.locks.begin(), st.mirror.locks.end(),
                           [c = st.mirror.cursor](const LockMirror& lk) {
                             return lk.digit_start < c;
                           }),
            st.mirror.locks.end());
      }
      st.last_snap = snap;
      st.last_candidates = cands;
      WriteSnapshotJson(snap, cands, st.mirror.RenderInputKeys(), lat_us, handled);
    } else if (cmd == "LOCK") {
      if (!st.session) { WriteError("not initialized"); continue; }
      if (args.size() < 4) { WriteError("LOCK requires pos, count, syllable"); continue; }
      const uint16_t pos = static_cast<uint16_t>(std::stoul(args[1]));
      const uint16_t count = static_cast<uint16_t>(std::stoul(args[2]));
      const std::string& syl = args[3];
      const int limit = (args.size() >= 5) ? std::stoi(args[4]) : 20;

      const uint16_t syl_id = st.LookupSyllableId(syl);
      const auto t0 = std::chrono::steady_clock::now();
      SessionSnapshot snap{};
      if (syl_id != kInvalidSyllableId) {
        snap = st.session->ToggleSyllableLock(pos, syl_id);
      } else {
        snap.revision_id = st.last_snap.revision_id;
        snap.effect = ActionEffect::kNone;
      }
      auto cands = st.CollectCandidates(snap, limit);
      const auto t1 = std::chrono::steady_clock::now();
      const int64_t lat_us =
          std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count();

      const bool handled = (snap.effect == ActionEffect::kUpdated);
      if (handled) {
        st.last_commit_mirror.reset();
        auto existing = std::find_if(st.mirror.locks.begin(), st.mirror.locks.end(),
                                     [pos, syl_id](const LockMirror& lk) {
                                       return lk.digit_start == pos && lk.syllable_id == syl_id;
                                     });
        if (existing != st.mirror.locks.end()) {
          st.mirror.locks.erase(existing);
        } else {
          const uint16_t end_pos = static_cast<uint16_t>(pos + count);
          st.mirror.locks.erase(
              std::remove_if(st.mirror.locks.begin(), st.mirror.locks.end(),
                             [pos, end_pos](const LockMirror& lk) {
                               return lk.digit_start < end_pos && lk.digit_end > pos;
                             }),
              st.mirror.locks.end());
          st.mirror.locks.push_back(LockMirror{pos, end_pos, syl_id, syl});
          std::sort(st.mirror.locks.begin(), st.mirror.locks.end(),
                    [](const LockMirror& a, const LockMirror& b) {
                      return a.digit_start < b.digit_start;
                    });
        }
      }
      st.last_snap = snap;
      st.last_candidates = cands;
      WriteSnapshotJson(snap, cands, st.mirror.RenderInputKeys(), lat_us, handled);
    } else if (cmd == "REPLACE") {
      if (!st.session) { WriteError("not initialized"); continue; }
      if (args.size() < 2) { WriteError("REPLACE requires text"); continue; }
      const std::string& text = args[1];
      const int limit = (args.size() >= 3) ? std::stoi(args[2]) : 20;

      const auto t0 = std::chrono::steady_clock::now();
      SessionSnapshot snap = st.session->Reset();
      st.mirror.Clear();
      st.last_commit_mirror.reset();
      for (char ch : text) {
        if (ch >= '2' && ch <= '9') {
          snap = st.session->PushDigit(ch);
          if (snap.effect != ActionEffect::kNone) {
            st.mirror.raw_keys.push_back(ch);
            ++st.mirror.keys_pushed_since_last_lock;
          }
        } else if (ch == '\'') {
          snap = st.session->PushSeparator();
          if (snap.effect != ActionEffect::kNone) {
            st.mirror.raw_keys.push_back('\'');
            ++st.mirror.keys_pushed_since_last_lock;
          }
        } else {
          snap = st.session->PushLiteralChar(ch);
          if (snap.effect != ActionEffect::kNone && st.mirror.raw_keys.empty()) {
            st.mirror.literal_prefix.push_back(ch);
          }
        }
      }
      auto cands = st.CollectCandidates(snap, limit);
      const auto t1 = std::chrono::steady_clock::now();
      const int64_t lat_us =
          std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count();

      st.last_snap = snap;
      st.last_candidates = cands;
      WriteSnapshotJson(snap, cands, st.mirror.RenderInputKeys(), lat_us, true);
    } else if (cmd == "COMMIT") {
      if (!st.session) { WriteError("not initialized"); continue; }
      const int limit = (args.size() >= 2) ? std::stoi(args[1]) : 20;

      const auto t0 = std::chrono::steady_clock::now();
      SessionSnapshot snap = st.session->ForceCommit();
      auto cands = st.CollectCandidates(snap, limit);
      const auto t1 = std::chrono::steady_clock::now();
      const int64_t lat_us =
          std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count();

      const bool handled = (snap.effect == ActionEffect::kCommitted);
      if (handled) {
        st.last_commit_mirror = st.mirror;
        st.mirror.Clear();
      }
      st.last_snap = snap;
      st.last_candidates = cands;
      WriteSnapshotJson(snap, cands, st.mirror.RenderInputKeys(), lat_us, handled);
    } else if (cmd == "UNDO") {
      if (!st.session) { WriteError("not initialized"); continue; }
      const int limit = (args.size() >= 2) ? std::stoi(args[1]) : 20;

      const auto t0 = std::chrono::steady_clock::now();
      SessionSnapshot snap = st.session->UndoLastCommit();
      auto cands = st.CollectCandidates(snap, limit);
      const auto t1 = std::chrono::steady_clock::now();
      const int64_t lat_us =
          std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count();

      const bool handled = (snap.effect == ActionEffect::kUndoCommitted);
      if (handled && st.last_commit_mirror.has_value()) {
        st.mirror = std::move(*st.last_commit_mirror);
        st.last_commit_mirror.reset();
      }
      st.last_snap = snap;
      st.last_candidates = cands;
      WriteSnapshotJson(snap, cands, st.mirror.RenderInputKeys(), lat_us, handled);
    } else if (cmd == "STATE") {
      if (!st.session) { WriteError("not initialized"); continue; }
      const int limit = (args.size() >= 2) ? std::stoi(args[1]) : 20;
      auto cands = st.CollectCandidates(st.last_snap, limit);
      WriteSnapshotJson(st.last_snap, cands, st.mirror.RenderInputKeys(), 0, true);
    } else if (cmd == "CHECK_ZERO_CROSS_TALK") {
      if (!st.resources) { WriteError("not initialized"); continue; }
      if (args.size() < 2) { WriteError("CHECK_ZERO_CROSS_TALK requires corpus_path"); continue; }
      RunZeroCrossTalkCommand(st.resources, st.config, args[1]);
    } else if (cmd == "QUIT") {
      break;
    } else {
      WriteError("Unknown command: " + cmd);
    }
  }

  return 0;
}

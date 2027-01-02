#include "qizi/unified_ranker.h"

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdlib>
#include <fstream>
#include <limits>
#include <sstream>
#include <unordered_map>
#include <unordered_set>
#include <utility>

namespace qizi::t9 {

namespace {

inline constexpr size_t kTop5Limit = 5;
inline constexpr size_t kTop20Limit = 20;
inline constexpr size_t kMaxSameSkeletonInTop5 = 2;
inline constexpr size_t kMinSkeletonCharLen = 4;
inline constexpr size_t kMaxGuaranteedPrefixSlots = 2;
inline constexpr size_t kMaxSecondaryPrefixSlots = 1;
inline constexpr float kBucket0DualSlotMargin = 0.5f;
inline constexpr float kTypoTop1MarginMultiWord = 1.0f;
inline constexpr float kTypoTop1MarginExactCore = 2.0f;

void SetError(std::string* error_out, const std::string& msg) {
  if (error_out != nullptr) {
    *error_out = msg;
  }
}

void SkipWs(std::string_view s, size_t* pos) noexcept {
  while (*pos < s.size() && std::isspace(static_cast<unsigned char>(s[*pos])) != 0) {
    ++(*pos);
  }
}

bool ParseJsonString(std::string_view s, size_t* pos, std::string* out, std::string* err) {
  if (*pos >= s.size() || s[*pos] != '"') {
    SetError(err, "Expected '\"' at start of JSON string");
    return false;
  }
  ++(*pos);
  out->clear();
  while (*pos < s.size()) {
    char ch = s[*pos];
    ++(*pos);
    if (ch == '"') {
      return true;
    }
    if (ch == '\\') {
      if (*pos >= s.size()) {
        SetError(err, "Unterminated escape sequence in JSON string");
        return false;
      }
      char esc = s[*pos];
      ++(*pos);
      switch (esc) {
        case '"': out->push_back('"'); break;
        case '\\': out->push_back('\\'); break;
        case '/': out->push_back('/'); break;
        case 'b': out->push_back('\b'); break;
        case 'f': out->push_back('\f'); break;
        case 'n': out->push_back('\n'); break;
        case 'r': out->push_back('\r'); break;
        case 't': out->push_back('\t'); break;
        default:
          SetError(err, "Unsupported escape sequence in JSON string");
          return false;
      }
    } else if (static_cast<unsigned char>(ch) < 0x20u) {
      SetError(err, "Unescaped control character in JSON string");
      return false;
    } else {
      out->push_back(ch);
    }
  }
  SetError(err, "Unterminated JSON string");
  return false;
}

bool ParseJsonNumber(std::string_view s, size_t* pos, float* out, std::string* err) {
  const size_t start = *pos;
  if (*pos < s.size() && s[*pos] == '-') {
    ++(*pos);
  }
  size_t digits = 0;
  while (*pos < s.size() && std::isdigit(static_cast<unsigned char>(s[*pos])) != 0) {
    ++(*pos);
    ++digits;
  }
  if (*pos < s.size() && s[*pos] == '.') {
    ++(*pos);
    size_t frac_digits = 0;
    while (*pos < s.size() && std::isdigit(static_cast<unsigned char>(s[*pos])) != 0) {
      ++(*pos);
      ++frac_digits;
    }
    if (frac_digits == 0) {
      SetError(err, "Invalid fractional JSON number");
      return false;
    }
  }
  if (*pos < s.size() && (s[*pos] == 'e' || s[*pos] == 'E')) {
    ++(*pos);
    if (*pos < s.size() && (s[*pos] == '+' || s[*pos] == '-')) {
      ++(*pos);
    }
    size_t exp_digits = 0;
    while (*pos < s.size() && std::isdigit(static_cast<unsigned char>(s[*pos])) != 0) {
      ++(*pos);
      ++exp_digits;
    }
    if (exp_digits == 0) {
      SetError(err, "Invalid exponent in JSON number");
      return false;
    }
  }
  if (digits == 0) {
    SetError(err, "Expected JSON number");
    return false;
  }

  std::string token(s.substr(start, *pos - start));
  char* end_ptr = nullptr;
  const double val = std::strtod(token.c_str(), &end_ptr);
  if (end_ptr != token.c_str() + token.size() || !std::isfinite(val)) {
    SetError(err, "Non-finite or unparseable JSON number: " + token);
    return false;
  }
  *out = static_cast<float>(val);
  return true;
}

bool SkipJsonValue(std::string_view s, size_t* pos, std::string* err);

bool SkipJsonValue(std::string_view s, size_t* pos, std::string* err) {
  SkipWs(s, pos);
  if (*pos >= s.size()) {
    SetError(err, "Unexpected end of JSON value");
    return false;
  }
  const char ch = s[*pos];
  if (ch == '"') {
    std::string ignored;
    return ParseJsonString(s, pos, &ignored, err);
  }
  if (ch == '-' || std::isdigit(static_cast<unsigned char>(ch)) != 0) {
    float ignored = 0.0f;
    return ParseJsonNumber(s, pos, &ignored, err);
  }
  if (ch == '{') {
    ++(*pos);
    SkipWs(s, pos);
    if (*pos < s.size() && s[*pos] == '}') {
      ++(*pos);
      return true;
    }
    while (true) {
      SkipWs(s, pos);
      std::string k;
      if (!ParseJsonString(s, pos, &k, err)) return false;
      SkipWs(s, pos);
      if (*pos >= s.size() || s[*pos] != ':') {
        SetError(err, "Expected ':' in nested JSON object");
        return false;
      }
      ++(*pos);
      if (!SkipJsonValue(s, pos, err)) return false;
      SkipWs(s, pos);
      if (*pos < s.size() && s[*pos] == ',') {
        ++(*pos);
        continue;
      }
      if (*pos < s.size() && s[*pos] == '}') {
        ++(*pos);
        return true;
      }
      SetError(err, "Expected ',' or '}' in nested JSON object");
      return false;
    }
  }
  if (ch == '[') {
    ++(*pos);
    SkipWs(s, pos);
    if (*pos < s.size() && s[*pos] == ']') {
      ++(*pos);
      return true;
    }
    while (true) {
      if (!SkipJsonValue(s, pos, err)) return false;
      SkipWs(s, pos);
      if (*pos < s.size() && s[*pos] == ',') {
        ++(*pos);
        continue;
      }
      if (*pos < s.size() && s[*pos] == ']') {
        ++(*pos);
        return true;
      }
      SetError(err, "Expected ',' or ']' in JSON array");
      return false;
    }
  }
  if (s.substr(*pos, 4) == "true") {
    *pos += 4;
    return true;
  }
  if (s.substr(*pos, 5) == "false") {
    *pos += 5;
    return true;
  }
  if (s.substr(*pos, 4) == "null") {
    *pos += 4;
    return true;
  }
  SetError(err, "Unexpected token in JSON value");
  return false;
}

bool ApplyWeightField(std::string_view key, float val, RankerWeights* w) noexcept {
  if (key == "w_lm") { w->w_lm = val; return true; }
  if (key == "w_lex") { w->w_lex = val; return true; }
  if (key == "w_user") { w->w_user = val; return true; }
  if (key == "w_word_count_pen") { w->w_word_count_pen = val; return true; }
  if (key == "w_fuzzy_pen") { w->w_fuzzy_pen = val; return true; }
  if (key == "w_1edit_pen") { w->w_1edit_pen = val; return true; }
  if (key == "w_abbrev_pen") { w->w_abbrev_pen = val; return true; }
  if (key == "w_context_bias") { w->w_context_bias = val; return true; }
  if (key == "exact_core_bonus") { w->exact_core_bonus = val; return true; }
  return false;
}

bool IsKnownWeightKey(std::string_view key) noexcept {
  return key == "w_lm" || key == "w_lex" || key == "w_user" || key == "w_word_count_pen" ||
         key == "w_fuzzy_pen" || key == "w_1edit_pen" || key == "w_abbrev_pen" ||
         key == "w_context_bias" || key == "exact_core_bonus";
}

// Internal scored candidate used during ranking and bucketing.
struct ScoredItem {
  Candidate cand;
  uint16_t word_count = 0;
  uint16_t syllable_count = 0;
  uint8_t abbrev_count = 0;
  bool is_exact_core_word = false;
  bool is_short_code_hit = false;
  std::vector<uint16_t> syllable_ids;
  std::vector<BeamHypothesis::WordSpanMeta> word_spans;
};

int PriorityRankForDedup(const ScoredItem& item) noexcept {
  // Higher number = higher priority when deduplicating identical (text, digit_end).
  if (item.cand.is_fallback) return 0;
  if (item.cand.used_1edit) return 1;
  if (item.cand.used_fuzzy) return 2;
  if (item.abbrev_count > 0) return 3;
  if (!item.syllable_ids.empty()) return 5;
  return 4;
}

bool ScoreDesc(const ScoredItem& a, const ScoredItem& b) noexcept {
  if (a.cand.total_score != b.cand.total_score) {
    return a.cand.total_score > b.cand.total_score;
  }
  if (a.cand.char_count != b.cand.char_count) {
    return a.cand.char_count < b.cand.char_count;
  }
  if (a.cand.digit_end != b.cand.digit_end) {
    return a.cand.digit_end > b.cand.digit_end;
  }
  return a.cand.text < b.cand.text;
}

bool PrefixSpanDesc(const ScoredItem& a, const ScoredItem& b) noexcept {
  if (a.cand.digit_end != b.cand.digit_end) {
    return a.cand.digit_end > b.cand.digit_end;
  }
  return ScoreDesc(a, b);
}

bool PrefixGuaranteeBest(const ScoredItem& a, const ScoredItem& b) noexcept {
  // Strongly prefer multi-syllable (>= 2 syllables) Core prefix words over single chars,
  // then rank by total_score desc, then longer digit_end desc, then text asc.
  const bool a_multi = (a.syllable_count >= 2);
  const bool b_multi = (b.syllable_count >= 2);
  if (a_multi != b_multi) {
    return a_multi > b_multi;
  }
  if (a.cand.total_score != b.cand.total_score) {
    return a.cand.total_score > b.cand.total_score;
  }
  if (a.cand.digit_end != b.cand.digit_end) {
    return a.cand.digit_end > b.cand.digit_end;
  }
  return a.cand.text < b.cand.text;
}

RankedCandidate ToRanked(ScoredItem&& item, uint32_t cand_id) {
  item.cand.cand_id = cand_id;
  RankedCandidate rc{};
  rc.cand = std::move(item.cand);
  rc.syllable_ids = std::move(item.syllable_ids);
  rc.word_spans = std::move(item.word_spans);
  return rc;
}

std::vector<uint32_t> DecodeUtf8CodePoints(std::string_view utf8) {
  std::vector<uint32_t> cps;
  cps.reserve(utf8.size() / 3 + 2);
  size_t i = 0;
  while (i < utf8.size()) {
    const auto b0 = static_cast<unsigned char>(utf8[i]);
    if (b0 < 0x80u) {
      cps.push_back(b0);
      i += 1;
    } else if ((b0 & 0xE0u) == 0xC0u && i + 1 < utf8.size()) {
      const uint32_t cp = ((b0 & 0x1Fu) << 6) | (static_cast<unsigned char>(utf8[i + 1]) & 0x3Fu);
      cps.push_back(cp);
      i += 2;
    } else if ((b0 & 0xF0u) == 0xE0u && i + 2 < utf8.size()) {
      const uint32_t cp = ((b0 & 0x0Fu) << 12) |
                          ((static_cast<unsigned char>(utf8[i + 1]) & 0x3Fu) << 6) |
                          (static_cast<unsigned char>(utf8[i + 2]) & 0x3Fu);
      cps.push_back(cp);
      i += 3;
    } else if ((b0 & 0xF8u) == 0xF0u && i + 3 < utf8.size()) {
      const uint32_t cp = ((b0 & 0x07u) << 18) |
                          ((static_cast<unsigned char>(utf8[i + 1]) & 0x3Fu) << 12) |
                          ((static_cast<unsigned char>(utf8[i + 2]) & 0x3Fu) << 6) |
                          (static_cast<unsigned char>(utf8[i + 3]) & 0x3Fu);
      cps.push_back(cp);
      i += 4;
    } else {
      cps.push_back(b0);
      i += 1;
    }
  }
  return cps;
}

bool IsNearDupCodePoints(const std::vector<uint32_t>& a,
                         const std::vector<uint32_t>& b) noexcept {
  if (a == b) {
    return true;
  }
  const size_t la = a.size();
  const size_t lb = b.size();
  if (la < 2 || lb < 2) {
    return false;
  }
  const size_t max_len = std::max(la, lb);
  if ((la > lb ? la - lb : lb - la) > 1) {
    return false;
  }
  const size_t min_len = std::min(la, lb);
  size_t cpl = 0;
  while (cpl < min_len && a[cpl] == b[cpl]) {
    ++cpl;
  }
  // Shared prefix >= 60% of max length.
  if (cpl * 5 < max_len * 3) {
    return false;
  }
  // Check edit distance <= 1 starting from first mismatch at cpl.
  if (la == lb) {
    for (size_t i = cpl + 1; i < la; ++i) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }
  // Lengths differ by 1: skip 1 char in the longer sequence at cpl.
  const auto& longer = (la > lb) ? a : b;
  const auto& shorter = (la > lb) ? b : a;
  for (size_t i = cpl; i < shorter.size(); ++i) {
    if (longer[i + 1] != shorter[i]) {
      return false;
    }
  }
  return true;
}

struct SkeletonTracker {
  std::unordered_map<std::string, size_t> prefix_counts;
  std::unordered_map<std::string, size_t> suffix_counts;
  std::vector<std::vector<uint32_t>> recorded_cps;
  size_t near_dup_slots = 0;

  bool WouldExceedCap(std::string_view text) const {
    std::string pref;
    std::string suff;
    if (UnifiedRanker::ExtractSkeletons(text, &pref, &suff)) {
      auto pit = prefix_counts.find(pref);
      if (pit != prefix_counts.end() && pit->second >= kMaxSameSkeletonInTop5) {
        return true;
      }
      auto sit = suffix_counts.find(suff);
      if (sit != suffix_counts.end() && sit->second >= kMaxSameSkeletonInTop5) {
        return true;
      }
    }
    // General Top-5 near-duplicate diversity cap: allow at most 1 near-duplicate slot
    // (shared prefix >= 60% and Levenshtein <= 1) across Top-5 whenever diverse candidates exist.
    const auto cps = DecodeUtf8CodePoints(text);
    if (cps.size() >= 3 && near_dup_slots >= 1) {
      for (const auto& prev : recorded_cps) {
        if (IsNearDupCodePoints(prev, cps)) {
          return true;
        }
      }
    }
    return false;
  }

  void Record(std::string_view text) {
    std::string pref;
    std::string suff;
    if (UnifiedRanker::ExtractSkeletons(text, &pref, &suff)) {
      ++prefix_counts[std::move(pref)];
      ++suffix_counts[std::move(suff)];
    }
    auto cps = DecodeUtf8CodePoints(text);
    for (const auto& prev : recorded_cps) {
      if (IsNearDupCodePoints(prev, cps)) {
        ++near_dup_slots;
        break;
      }
    }
    recorded_cps.push_back(std::move(cps));
  }
};

}  // namespace

bool LoadRankerWeightsFromJson(std::string_view json,
                               RankerWeights* out_weights,
                               std::string* error_out) {
  if (out_weights == nullptr) {
    SetError(error_out, "out_weights is null");
    return false;
  }
  RankerWeights parsed = *out_weights;
  size_t pos = 0;
  SkipWs(json, &pos);
  if (pos >= json.size() || json[pos] != '{') {
    SetError(error_out, "RankerWeights JSON must be a JSON object");
    return false;
  }
  ++pos;
  SkipWs(json, &pos);
  if (pos < json.size() && json[pos] == '}') {
    ++pos;
    SkipWs(json, &pos);
    if (pos != json.size()) {
      SetError(error_out, "Trailing characters after RankerWeights JSON object");
      return false;
    }
    *out_weights = parsed;
    return true;
  }

  while (true) {
    SkipWs(json, &pos);
    std::string key;
    if (!ParseJsonString(json, &pos, &key, error_out)) {
      return false;
    }
    SkipWs(json, &pos);
    if (pos >= json.size() || json[pos] != ':') {
      SetError(error_out, "Expected ':' after key '" + key + "'");
      return false;
    }
    ++pos;
    SkipWs(json, &pos);

    if (IsKnownWeightKey(key)) {
      float val = 0.0f;
      if (!ParseJsonNumber(json, &pos, &val, error_out)) {
        return false;
      }
      ApplyWeightField(key, val, &parsed);
    } else {
      // Tolerate extra metadata keys (e.g. "version", "comment") cleanly.
      if (!SkipJsonValue(json, &pos, error_out)) {
        return false;
      }
    }

    SkipWs(json, &pos);
    if (pos < json.size() && json[pos] == ',') {
      ++pos;
      continue;
    }
    if (pos < json.size() && json[pos] == '}') {
      ++pos;
      break;
    }
    SetError(error_out, "Expected ',' or '}' in RankerWeights JSON object");
    return false;
  }

  SkipWs(json, &pos);
  if (pos != json.size()) {
    SetError(error_out, "Trailing characters after RankerWeights JSON object");
    return false;
  }

  *out_weights = parsed;
  return true;
}

bool LoadRankerWeightsFromJsonFile(const std::string& path,
                                   RankerWeights* out_weights,
                                   std::string* error_out) {
  std::ifstream ifs(path);
  if (!ifs.is_open()) {
    SetError(error_out, "Failed to open RankerWeights JSON file '" + path + "'");
    return false;
  }
  std::ostringstream oss;
  oss << ifs.rdbuf();
  return LoadRankerWeightsFromJson(oss.str(), out_weights, error_out);
}

std::string SerializeRankerWeightsToJson(const RankerWeights& w) {
  std::ostringstream oss;
  oss << "{"
      << "\"w_lm\":" << w.w_lm << ","
      << "\"w_lex\":" << w.w_lex << ","
      << "\"w_user\":" << w.w_user << ","
      << "\"w_word_count_pen\":" << w.w_word_count_pen << ","
      << "\"w_fuzzy_pen\":" << w.w_fuzzy_pen << ","
      << "\"w_1edit_pen\":" << w.w_1edit_pen << ","
      << "\"w_abbrev_pen\":" << w.w_abbrev_pen << ","
      << "\"w_context_bias\":" << w.w_context_bias << ","
      << "\"exact_core_bonus\":" << w.exact_core_bonus
      << "}";
  return oss.str();
}

bool UnifiedRanker::ExtractSkeletons(std::string_view utf8_text,
                                     std::string* out_prefix_skel,
                                     std::string* out_suffix_skel) {
  // Collect byte start offsets of each UTF-8 code point.
  std::vector<size_t> cp_starts;
  cp_starts.reserve(utf8_text.size() / 3 + 2);
  for (size_t i = 0; i < utf8_text.size(); ++i) {
    const auto b = static_cast<unsigned char>(utf8_text[i]);
    if ((b & 0xC0u) != 0x80u) {
      cp_starts.push_back(i);
    }
  }
  if (cp_starts.size() < kMinSkeletonCharLen) {
    return false;
  }
  // Prefix skeleton: codepoints [0 .. L-2] (omits last codepoint -> detects tail-only diffs).
  const size_t last_cp_start = cp_starts.back();
  // Suffix skeleton: codepoints [1 .. L-1] (omits first codepoint -> detects head-only diffs).
  const size_t second_cp_start = cp_starts[1];

  if (out_prefix_skel != nullptr) {
    out_prefix_skel->assign(utf8_text.data(), last_cp_start);
  }
  if (out_suffix_skel != nullptr) {
    out_suffix_skel->assign(utf8_text.data() + second_cp_start,
                            utf8_text.size() - second_cp_start);
  }
  return true;
}

RankResult UnifiedRanker::Rank(const RawDecodeBundle& bundle,
                               const EngineConfig& config,
                               const RankContext& ctx) {
  RankResult out{};
  if (ctx.tail_len == 0) {
    out.state = InputState::kIdle;
    return out;
  }

  const RankerWeights& w = config.weights;

  // Prepare optional external context KenLM states (disabled when switch off or w_context_bias == 0).
  const bool use_ext_ctx = config.enable_context_bias && (w.w_context_bias != 0.0f) &&
                           !ctx.external_context_words.empty() && (ctx.kenlm != nullptr) &&
                           ctx.kenlm->is_open();
  KenLmState bos_state{};
  KenLmState ext_ctx_state{};
  if (use_ext_ctx) {
    bos_state = ctx.kenlm->BeginSentenceState();
    ext_ctx_state = ctx.kenlm->AdvanceContext(bos_state, ctx.external_context_words);
  }

  // 1. Score every raw candidate via unified configurable formula (Spec Section VI.4)
  //    and deduplicate identical (text, digit_end), keeping highest-priority / highest-score entry.
  std::unordered_map<std::string, ScoredItem> dedup_map;
  dedup_map.reserve(bundle.candidates.size() * 2 + 16);

  for (const auto& raw : bundle.candidates) {
    if (raw.cand.text.empty()) {
      continue;
    }

    float user_total = raw.user_score;
    // If multi-word full-cover phrase was learned as a whole phrase in UserDB, add phrase boost.
    if (ctx.phrase_user_score_fn && raw.cand.is_full_cover && !raw.cand.is_fallback &&
        raw.word_count > 1 && !raw.syllable_ids.empty()) {
      user_total += ctx.phrase_user_score_fn(raw.syllable_ids.data(), raw.syllable_ids.size(),
                                             raw.cand.text);
    }

    float ext_ctx_delta = 0.0f;
    if (use_ext_ctx && !raw.cand.is_fallback) {
      std::string_view first_word = raw.cand.text;
      if (!raw.word_spans.empty()) {
        const auto& sp = raw.word_spans.front();
        if (static_cast<size_t>(sp.text_offset) + sp.text_len <= raw.cand.text.size()) {
          first_word = std::string_view(raw.cand.text.data() + sp.text_offset, sp.text_len);
        }
      }
      KenLmState ignored_a{};
      KenLmState ignored_b{};
      const float p_with_ctx = ctx.kenlm->Score(ext_ctx_state, first_word, &ignored_a);
      const float p_no_ctx = ctx.kenlm->Score(bos_state, first_word, &ignored_b);
      ext_ctx_delta = p_with_ctx - p_no_ctx;
    }

    float score = w.w_lm * raw.lm_score +
                  w.w_lex * raw.lex_score +
                  w.w_user * user_total -
                  w.w_word_count_pen * raw.seg_penalty -
                  w.w_fuzzy_pen * static_cast<float>(raw.fuzzy_count) -
                  w.w_1edit_pen * static_cast<float>(raw.edit_count) -
                  w.w_abbrev_pen * static_cast<float>(raw.abbrev_count);
    if (raw.is_exact_core_word) {
      score += w.exact_core_bonus;
    }
    if (use_ext_ctx) {
      score += w.w_context_bias * ext_ctx_delta;
    }

    ScoredItem item{};
    item.cand = raw.cand;
    item.cand.total_score = score;
    item.cand.is_prefix_guaranteed = false;
    item.word_count = raw.word_count;
    item.syllable_count = raw.syllable_count;
    item.abbrev_count = raw.abbrev_count;
    item.is_exact_core_word = raw.is_exact_core_word;
    item.is_short_code_hit = raw.is_short_code_hit;
    item.syllable_ids = raw.syllable_ids;
    item.word_spans = raw.word_spans;

    std::string dkey;
    dkey.reserve(item.cand.text.size() + 8);
    dkey.append(item.cand.text);
    dkey.push_back('\0');
    dkey.append(std::to_string(item.cand.digit_end));

    auto it = dedup_map.find(dkey);
    if (it == dedup_map.end()) {
      dedup_map.emplace(std::move(dkey), std::move(item));
    } else {
      const int old_prio = PriorityRankForDedup(it->second);
      const int new_prio = PriorityRankForDedup(item);
      if (new_prio > old_prio ||
          (new_prio == old_prio && item.cand.total_score > it->second.cand.total_score)) {
        it->second = std::move(item);
      }
    }
  }

  // 2. Partition into candidate pools for the 5 hard buckets.
  std::vector<ScoredItem> exact_full;
  std::vector<ScoredItem> fuzzy_full;
  std::vector<ScoredItem> typo_full;
  std::vector<ScoredItem> prefix_anchors;
  std::vector<ScoredItem> fallback_items;

  for (auto& kv : dedup_map) {
    ScoredItem& item = kv.second;
    if (item.cand.is_fallback) {
      item.cand.bucket = CandidateBucket::kBucket4_FallbackRare;
      fallback_items.push_back(std::move(item));
    } else if (!item.cand.is_full_cover) {
      item.cand.bucket = CandidateBucket::kBucket2_PrefixAnchor;
      prefix_anchors.push_back(std::move(item));
    } else if (item.cand.used_1edit) {
      item.cand.bucket = CandidateBucket::kBucket3_FuzzyOrTypo;
      typo_full.push_back(std::move(item));
    } else if (item.cand.used_fuzzy) {
      item.cand.bucket = CandidateBucket::kBucket3_FuzzyOrTypo;
      fuzzy_full.push_back(std::move(item));
    } else {
      item.cand.bucket = CandidateBucket::kBucket1_AltFull;
      exact_full.push_back(std::move(item));
    }
  }

  std::sort(exact_full.begin(), exact_full.end(), ScoreDesc);
  std::sort(fuzzy_full.begin(), fuzzy_full.end(), ScoreDesc);
  std::sort(typo_full.begin(), typo_full.end(), ScoreDesc);
  std::sort(fallback_items.begin(), fallback_items.end(), ScoreDesc);

  // Recompute exact-0-edit stats after unified rescoring (respecting non-abbrev full-cover).
  bool has_exact_0edit_full = false;
  bool has_exact_core_word = false;
  float best_exact_0edit_score = -std::numeric_limits<float>::infinity();
  uint16_t best_full_syllable_count = 0;
  for (const auto& item : exact_full) {
    if (item.abbrev_count == 0) {
      has_exact_0edit_full = true;
      if (item.is_exact_core_word) {
        has_exact_core_word = true;
      }
      if (item.cand.total_score > best_exact_0edit_score) {
        best_exact_0edit_score = item.cand.total_score;
        best_full_syllable_count = item.syllable_count;
      }
    }
  }
  const bool has_any_exact_or_sc = !exact_full.empty();

  // 3. Bucket 0 admission (Spec Section V.3 Constraint 4 & Section VI.3):
  //    - 1-edit promotes to Bucket 0 ONLY when no 0-edit exact full-cover exists OR
  //      best_exact_0edit_score < syllable-normalized trigger_exact_score_floor, AND typo top-1
  //      beats exact top-1 by a strict net margin (>= 2.0 when exact Core word exists, else >= 1.0).
  //    - Otherwise Bucket 0 gets Top-1 exact full-cover, plus optional 2nd slot when exact core
  //      word and Top-1 multi-word sentence differ by < 0.5 points.
  const float effective_exact_floor =
      (best_full_syllable_count <= 3)
          ? config.typo.trigger_exact_score_floor
          : (config.typo.trigger_exact_score_floor *
             static_cast<float>(best_full_syllable_count) / 3.0f);

  std::vector<ScoredItem> bucket0;
  const bool allow_1edit_top1 =
      !has_exact_0edit_full || (best_exact_0edit_score < effective_exact_floor);
  bool promoted_typo_top1 = false;
  if (allow_1edit_top1 && !typo_full.empty()) {
    const float exact_bar =
        has_any_exact_or_sc ? exact_full.front().cand.total_score
                            : -std::numeric_limits<float>::infinity();
    const float req_margin =
        has_exact_core_word ? kTypoTop1MarginExactCore : kTypoTop1MarginMultiWord;
    if (!has_exact_0edit_full || typo_full.front().cand.total_score > exact_bar + req_margin) {
      typo_full.front().cand.bucket = CandidateBucket::kBucket0_PrimaryFull;
      bucket0.push_back(std::move(typo_full.front()));
      typo_full.erase(typo_full.begin());
      promoted_typo_top1 = true;
    }
  }

  if (!promoted_typo_top1 && !exact_full.empty()) {
    exact_full.front().cand.bucket = CandidateBucket::kBucket0_PrimaryFull;
    bucket0.push_back(std::move(exact_full.front()));
    exact_full.erase(exact_full.begin());

    // Check dual-slot Bucket 0 rule: exact core word vs Top-1 multi-word sentence within 0.5.
    const bool first_is_core = bucket0.front().is_exact_core_word;
    const bool first_is_sent = (bucket0.front().word_count > 1 && bucket0.front().abbrev_count == 0);
    if (first_is_core || first_is_sent) {
      for (size_t i = 0; i < exact_full.size(); ++i) {
        const bool match_counterpart =
            first_is_core ? (exact_full[i].word_count > 1 && exact_full[i].abbrev_count == 0)
                          : exact_full[i].is_exact_core_word;
        if (!match_counterpart) {
          continue;
        }
        const float gap = bucket0.front().cand.total_score - exact_full[i].cand.total_score;
        if (gap < kBucket0DualSlotMargin) {
          exact_full[i].cand.bucket = CandidateBucket::kBucket0_PrimaryFull;
          bucket0.push_back(std::move(exact_full[i]));
          exact_full.erase(exact_full.begin() + static_cast<std::ptrdiff_t>(i));
        }
        break;  // exact_full is sorted descending, so the first counterpart is the best one.
      }
    }
  }

  // Remaining exact_full forms Bucket 1.
  std::vector<ScoredItem> bucket1 = std::move(exact_full);
  for (auto& item : bucket1) {
    item.cand.bucket = CandidateBucket::kBucket1_AltFull;
  }

  // Merge fuzzy + remaining 1-edit into Bucket 3.
  std::vector<ScoredItem> bucket3;
  bucket3.reserve(fuzzy_full.size() + typo_full.size());
  for (auto& item : fuzzy_full) {
    item.cand.bucket = CandidateBucket::kBucket3_FuzzyOrTypo;
    bucket3.push_back(std::move(item));
  }
  for (auto& item : typo_full) {
    item.cand.bucket = CandidateBucket::kBucket3_FuzzyOrTypo;
    bucket3.push_back(std::move(item));
  }
  std::sort(bucket3.begin(), bucket3.end(), ScoreDesc);

  // 4. Assemble final candidate list enforcing Rule A (same-skeleton <= 2 in Top-5) and
  //    Rule B (1-2 guaranteed Core prefix anchors inside Top-10) simultaneously.
  std::vector<ScoredItem> assembled;
  assembled.reserve(bucket0.size() + bucket1.size() + prefix_anchors.size() +
                    bucket3.size() + fallback_items.size());

  SkeletonTracker top5_skel{};
  std::unordered_set<std::string> emitted_keys;
  emitted_keys.reserve(dedup_map.size() * 2 + 16);

  auto make_emit_key = [](const Candidate& c) {
    std::string k;
    k.reserve(c.text.size() + 8);
    k.append(c.text);
    k.push_back('\0');
    k.append(std::to_string(c.digit_end));
    return k;
  };

  auto try_push = [&](ScoredItem&& item) {
    if (!emitted_keys.insert(make_emit_key(item.cand)).second) {
      return;
    }
    if (assembled.size() < kTop5Limit) {
      top5_skel.Record(item.cand.text);
    }
    assembled.push_back(std::move(item));
  };

  // Emit Bucket 0 first (1-2 slots).
  for (auto& item : bucket0) {
    try_push(std::move(item));
  }

  // Split Bucket 1 into Top-5 accepted (respecting Rule A & Top-5 diversity),
  // remaining post-Top-5 non-folded Bucket 1, and folded Bucket 1 (deferred to index >= 5).
  std::vector<ScoredItem> rest_bucket1;
  std::vector<ScoredItem> folded_bucket1;
  auto feed_primary_full = [&](std::vector<ScoredItem>& src) {
    for (auto& item : src) {
      if (assembled.size() < kTop5Limit) {
        if (top5_skel.WouldExceedCap(item.cand.text)) {
          folded_bucket1.push_back(std::move(item));
        } else {
          try_push(std::move(item));
        }
      } else {
        rest_bucket1.push_back(std::move(item));
      }
    }
  };

  if (promoted_typo_top1) {
    // Already in typo-recovery state (0-edit absent or below floor): keep alternative full-cover
    // typo/fuzzy sentences right behind Bucket 0 instead of burying them after 50+ partial prefixes.
    std::vector<ScoredItem> merged_typo_and_exact;
    merged_typo_and_exact.reserve(bucket3.size() + bucket1.size());
    for (auto& item : bucket3) {
      merged_typo_and_exact.push_back(std::move(item));
    }
    bucket3.clear();
    for (auto& item : bucket1) {
      merged_typo_and_exact.push_back(std::move(item));
    }
    bucket1.clear();
    std::sort(merged_typo_and_exact.begin(), merged_typo_and_exact.end(), ScoreDesc);
    feed_primary_full(merged_typo_and_exact);
  } else {
    feed_primary_full(bucket1);
  }

  // 5. Rule B (Spec Section VI.3): Top-10 guaranteed Core prefix anchor slots (2 slots),
  //    plus compact ranks 11..20 secondary first-segment Core prefix anchor quota (1 slot).
  //    Align prefix anchors against the post-Rule-A diverse Top-5 FIRST (then remaining Bucket 1)
  //    so distinct Top-5 leading words are never masked by near-duplicate tail variants, while
  //    reclaiming Top-20 full-sentence slots for C/D recall.
  const bool rule_b_active =
      bundle.has_multi_syllable_path && !prefix_anchors.empty() &&
      (!bundle.has_single_syllable_exact_full || best_full_syllable_count >= 2);

  constexpr size_t kAlignTopFullLimit = 16;
  std::vector<std::string> top_full_texts;
  top_full_texts.reserve(kAlignTopFullLimit);
  for (const auto& s : assembled) {
    if (s.cand.is_full_cover && top_full_texts.size() < kAlignTopFullLimit) {
      top_full_texts.push_back(s.cand.text);
    }
  }
  for (const auto& s : rest_bucket1) {
    if (top_full_texts.size() < kAlignTopFullLimit) {
      top_full_texts.push_back(s.cand.text);
    }
  }
  for (const auto& s : folded_bucket1) {
    if (top_full_texts.size() < kAlignTopFullLimit) {
      top_full_texts.push_back(s.cand.text);
    }
  }

  auto find_full_prefix_rank = [&top_full_texts](const ScoredItem& item) -> size_t {
    if (item.syllable_count < 2 || item.cand.text.empty()) {
      return 9999;
    }
    for (size_t i = 0; i < top_full_texts.size(); ++i) {
      const std::string& ft = top_full_texts[i];
      if (ft.size() > item.cand.text.size() &&
          ft.compare(0, item.cand.text.size(), item.cand.text) == 0) {
        return i;
      }
    }
    return 9999;
  };

  std::vector<ScoredItem> guaranteed_prefixes;
  std::vector<ScoredItem> secondary_prefixes;
  std::vector<ScoredItem> rest_bucket2;
  if (rule_b_active) {
    std::sort(prefix_anchors.begin(), prefix_anchors.end(),
              [&find_full_prefix_rank](const ScoredItem& a, const ScoredItem& b) {
                const size_t ra = find_full_prefix_rank(a);
                const size_t rb = find_full_prefix_rank(b);
                if (ra != rb) {
                  return ra < rb;
                }
                return PrefixGuaranteeBest(a, b);
              });

    const size_t total_top20_prefix_slots =
        std::min(kMaxGuaranteedPrefixSlots + kMaxSecondaryPrefixSlots, prefix_anchors.size());
    std::vector<bool> picked(prefix_anchors.size(), false);
    std::vector<size_t> selected_indices;
    selected_indices.reserve(total_top20_prefix_slots);

    // Pass 1: pick one best multi-syllable prefix per distinct aligned Top-16 sentence rank
    // so two prefixes of the same #1 sentence (e.g. "足球" & "足球队") don't crowd out distinct
    // leading words of other Top-5 sentences (e.g. "无数", "需求").
    std::unordered_set<size_t> covered_ranks;
    for (size_t i = 0; i < prefix_anchors.size() && selected_indices.size() < total_top20_prefix_slots; ++i) {
      const size_t r = find_full_prefix_rank(prefix_anchors[i]);
      if (r < kAlignTopFullLimit && covered_ranks.insert(r).second) {
        picked[i] = true;
        selected_indices.push_back(i);
      }
    }
    // Pass 2: fill any remaining guaranteed/secondary slots in sorted priority order.
    for (size_t i = 0; i < prefix_anchors.size() && selected_indices.size() < total_top20_prefix_slots; ++i) {
      if (!picked[i]) {
        if (selected_indices.size() >= kMaxGuaranteedPrefixSlots &&
            prefix_anchors[i].syllable_count < 2) {
          continue;
        }
        picked[i] = true;
        selected_indices.push_back(i);
      }
    }

    guaranteed_prefixes.reserve(std::min(kMaxGuaranteedPrefixSlots, selected_indices.size()));
    secondary_prefixes.reserve(kMaxSecondaryPrefixSlots);
    for (size_t pos = 0; pos < selected_indices.size(); ++pos) {
      auto& item = prefix_anchors[selected_indices[pos]];
      item.cand.bucket = CandidateBucket::kBucket2_PrefixAnchor;
      if (pos < kMaxGuaranteedPrefixSlots) {
        item.cand.is_prefix_guaranteed = true;
        guaranteed_prefixes.push_back(std::move(item));
      } else {
        item.cand.is_prefix_guaranteed = false;
        secondary_prefixes.push_back(std::move(item));
      }
    }
    rest_bucket2.reserve(prefix_anchors.size() - selected_indices.size());
    for (size_t i = 0; i < prefix_anchors.size(); ++i) {
      if (!picked[i]) {
        prefix_anchors[i].cand.bucket = CandidateBucket::kBucket2_PrefixAnchor;
        prefix_anchors[i].cand.is_prefix_guaranteed = false;
        rest_bucket2.push_back(std::move(prefix_anchors[i]));
      }
    }
    std::sort(rest_bucket2.begin(), rest_bucket2.end(), PrefixSpanDesc);
  } else {
    rest_bucket2 = std::move(prefix_anchors);
    std::sort(rest_bucket2.begin(), rest_bucket2.end(), PrefixSpanDesc);
  }

  // Emit Rule B guaranteed prefix anchors immediately after Top-5 (or inside Top-5 if
  // Bucket 0 + non-folded Bucket 1 had < 5 items) so they are ALWAYS within Top-10!
  bool guaranteed_emitted = false;
  if (assembled.size() >= kTop5Limit) {
    for (auto& item : guaranteed_prefixes) {
      try_push(std::move(item));
    }
    guaranteed_emitted = true;
  } else {
    // Top-5 still has open slots (< 5): fill with guaranteed prefixes first (still inside Top-10!).
    for (auto& item : guaranteed_prefixes) {
      try_push(std::move(item));
    }
    guaranteed_emitted = true;

    // If Top-5 is STILL < 5 and folded_bucket1 is non-empty, pull non-folded items from
    // secondary_prefixes -> rest_bucket2 -> bucket3 -> fallback_items first so folded variants
    // stay at index >= 5!
    auto fill_top5_from = [&](std::vector<ScoredItem>& src) {
      std::vector<ScoredItem> leftover;
      for (auto& item : src) {
        if (assembled.size() < kTop5Limit && !top5_skel.WouldExceedCap(item.cand.text)) {
          try_push(std::move(item));
        } else {
          leftover.push_back(std::move(item));
        }
      }
      src.swap(leftover);
    };

    if (!folded_bucket1.empty()) {
      fill_top5_from(secondary_prefixes);
      fill_top5_from(rest_bucket2);
      fill_top5_from(bucket3);
      fill_top5_from(fallback_items);
    }
  }
  (void)guaranteed_emitted;

  // Dynamic confidence-tiered competitive 1-edit tail reservation (ranks 16..20):
  // Instead of unconditionally taking 4 slots on every clean sentence, scale the reserved tail
  // budget with the best 1-edit candidate's net margin over exact 0-edit Top-1 (after -w_1edit_pen).
  // Never intrudes into Top-5 or displaces Bucket 0 Top-1.
  std::vector<ScoredItem> competitive_1edit;
  if (!promoted_typo_top1 && !bucket3.empty() && has_exact_0edit_full) {
    float best_1edit_score = -std::numeric_limits<float>::infinity();
    for (const auto& item : bucket3) {
      if (item.cand.used_1edit && !item.cand.used_fuzzy) {
        best_1edit_score = item.cand.total_score;
        break;  // bucket3 is sorted descending by total_score
      }
    }
    const float best_gap = best_1edit_score - best_exact_0edit_score;
    size_t max_comp_1edit = 0;
    float item_gap_floor = -1.2f;
    if (best_gap >= 2.0f) {
      max_comp_1edit = 4;
      item_gap_floor = -1.5f;
    } else if (best_gap >= 0.0f) {
      max_comp_1edit = 2;
      item_gap_floor = -1.2f;
    } else if (best_gap >= -1.2f) {
      max_comp_1edit = 1;
      item_gap_floor = -1.2f;
    }

    if (max_comp_1edit > 0) {
      std::vector<ScoredItem> remaining_b3;
      remaining_b3.reserve(bucket3.size());
      for (auto& item : bucket3) {
        if (item.cand.used_1edit && !item.cand.used_fuzzy &&
            competitive_1edit.size() < max_comp_1edit &&
            item.cand.total_score >= best_exact_0edit_score + item_gap_floor) {
          competitive_1edit.push_back(std::move(item));
        } else {
          remaining_b3.push_back(std::move(item));
        }
      }
      bucket3.swap(remaining_b3);
    }
  }

  // Merge remaining Bucket 1 and Top-5-folded Bucket 1 back in strict score-descending order
  // (Rule A / Top-5 diversity only defers near-duplicates past index 4; once outside Top-5,
  // high-scoring folded #2-#10 sentences MUST NOT be buried behind low-scoring #50-#96 paths!).
  std::vector<ScoredItem> post_top5_bucket1;
  post_top5_bucket1.reserve(rest_bucket1.size() + folded_bucket1.size());
  for (auto& item : rest_bucket1) {
    post_top5_bucket1.push_back(std::move(item));
  }
  for (auto& item : folded_bucket1) {
    post_top5_bucket1.push_back(std::move(item));
  }
  std::sort(post_top5_bucket1.begin(), post_top5_bucket1.end(), ScoreDesc);

  // Emit remaining Bucket 1 up to Top-20 reserve cap so secondary Core prefix anchors (ranks
  // 11..20) and triggered competitive 1-edit recoveries (ranks 16..20) are never pushed past 20.
  const size_t reserved_tail_slots = secondary_prefixes.size() + competitive_1edit.size();
  const size_t b1_top20_cap =
      (reserved_tail_slots == 0)
          ? 1000000u
          : std::max<size_t>(15u, (kTop20Limit > reserved_tail_slots)
                                      ? (kTop20Limit - reserved_tail_slots)
                                      : 15u);
  std::vector<ScoredItem> deferred_bucket1;
  for (auto& item : post_top5_bucket1) {
    if (assembled.size() < b1_top20_cap) {
      try_push(std::move(item));
    } else {
      deferred_bucket1.push_back(std::move(item));
    }
  }
  for (auto& item : secondary_prefixes) {
    try_push(std::move(item));
  }
  for (auto& item : competitive_1edit) {
    try_push(std::move(item));
  }
  for (auto& item : deferred_bucket1) {
    try_push(std::move(item));
  }

  // Emit remaining Bucket 2 (strictly ordered by digit_end desc, total_score desc).
  for (auto& item : rest_bucket2) {
    try_push(std::move(item));
  }

  // Emit Bucket 3 (fuzzy / non-promoted 1-edit).
  for (auto& item : bucket3) {
    try_push(std::move(item));
  }

  // Emit Bucket 4 (Fallback rare chars / proper nouns, strictly sunk to bottom).
  for (auto& item : fallback_items) {
    try_push(std::move(item));
  }

  // Assign deterministic 1-based cand_id.
  out.candidates.reserve(assembled.size());
  uint32_t next_id = 1;
  for (auto& item : assembled) {
    out.candidates.push_back(ToRanked(std::move(item), next_id++));
  }

  // 6. 4-State Automatic Determination (Spec Section VI.2).
  const bool top1_typo_or_fuzzy =
      !out.candidates.empty() &&
      (out.candidates.front().cand.used_1edit || out.candidates.front().cand.used_fuzzy);
  if (ctx.has_syllable_locks || ctx.has_separator || top1_typo_or_fuzzy) {
    out.state = InputState::kLockedOrFuzzy;
  } else if (ctx.tail_len <= 3) {
    if (!has_exact_0edit_full && !bundle.has_short_code_hit) {
      out.state = InputState::kLockedOrFuzzy;
    } else {
      out.state = InputState::kShortCode;
    }
  } else if (!has_exact_0edit_full || best_exact_0edit_score < effective_exact_floor) {
    out.state = InputState::kLockedOrFuzzy;
  } else if (ctx.tail_len <= 10) {
    out.state = InputState::kPhrase;
  } else {
    out.state = InputState::kSentence;
  }

  return out;
}

}  // namespace qizi::t9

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
inline constexpr size_t kMaxSameSkeletonInTop5 = 2;
inline constexpr size_t kMinSkeletonCharLen = 4;
inline constexpr size_t kMaxGuaranteedPrefixSlots = 2;
inline constexpr float kBucket0DualSlotMargin = 0.5f;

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

struct SkeletonTracker {
  std::unordered_map<std::string, size_t> prefix_counts;
  std::unordered_map<std::string, size_t> suffix_counts;

  bool WouldExceedCap(std::string_view text) const {
    std::string pref;
    std::string suff;
    if (!UnifiedRanker::ExtractSkeletons(text, &pref, &suff)) {
      return false;
    }
    auto pit = prefix_counts.find(pref);
    if (pit != prefix_counts.end() && pit->second >= kMaxSameSkeletonInTop5) {
      return true;
    }
    auto sit = suffix_counts.find(suff);
    if (sit != suffix_counts.end() && sit->second >= kMaxSameSkeletonInTop5) {
      return true;
    }
    return false;
  }

  void Record(std::string_view text) {
    std::string pref;
    std::string suff;
    if (!UnifiedRanker::ExtractSkeletons(text, &pref, &suff)) {
      return;
    }
    ++prefix_counts[std::move(pref)];
    ++suffix_counts[std::move(suff)];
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
  float best_exact_0edit_score = -std::numeric_limits<float>::infinity();
  uint16_t best_full_syllable_count = 0;
  for (const auto& item : exact_full) {
    if (item.abbrev_count == 0) {
      has_exact_0edit_full = true;
      if (item.cand.total_score > best_exact_0edit_score) {
        best_exact_0edit_score = item.cand.total_score;
        best_full_syllable_count = item.syllable_count;
      }
    }
  }
  const bool has_any_exact_or_sc = !exact_full.empty();

  // 3. Bucket 0 admission (Spec Section V.3 Constraint 4 & Section VI.3):
  //    - 1-edit promotes to Bucket 0 ONLY when no 0-edit exact full-cover exists OR
  //      best_exact_0edit_score < trigger_exact_score_floor, AND typo top-1 beats exact top-1.
  //    - Otherwise Bucket 0 gets Top-1 exact full-cover, plus optional 2nd slot when exact core
  //      word and Top-1 multi-word sentence differ by < 0.5 points.
  std::vector<ScoredItem> bucket0;
  const bool allow_1edit_top1 =
      !has_exact_0edit_full || (best_exact_0edit_score < config.typo.trigger_exact_score_floor);
  bool promoted_typo_top1 = false;
  if (allow_1edit_top1 && !typo_full.empty()) {
    const float exact_bar =
        has_any_exact_or_sc ? exact_full.front().cand.total_score
                            : -std::numeric_limits<float>::infinity();
    if (!has_exact_0edit_full || typo_full.front().cand.total_score > exact_bar) {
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

  // 4. Rule B (Spec Section VI.3): Top-10 guaranteed Core prefix anchor slots.
  //    Trigger when active T9 tail covers >= 2 syllables (and isn't solely a 1-syllable exact
  //    homophone query) and at least one valid Core prefix anchor exists.
  const bool rule_b_active =
      bundle.has_multi_syllable_path && !prefix_anchors.empty() &&
      (!bundle.has_single_syllable_exact_full || best_full_syllable_count >= 2);

  std::vector<ScoredItem> guaranteed_prefixes;
  std::vector<ScoredItem> rest_bucket2;
  if (rule_b_active) {
    std::sort(prefix_anchors.begin(), prefix_anchors.end(), PrefixGuaranteeBest);
    const size_t take = std::min(kMaxGuaranteedPrefixSlots, prefix_anchors.size());
    guaranteed_prefixes.reserve(take);
    for (size_t i = 0; i < take; ++i) {
      prefix_anchors[i].cand.bucket = CandidateBucket::kBucket2_PrefixAnchor;
      prefix_anchors[i].cand.is_prefix_guaranteed = true;
      guaranteed_prefixes.push_back(std::move(prefix_anchors[i]));
    }
    rest_bucket2.reserve(prefix_anchors.size() - take);
    for (size_t i = take; i < prefix_anchors.size(); ++i) {
      prefix_anchors[i].cand.bucket = CandidateBucket::kBucket2_PrefixAnchor;
      prefix_anchors[i].cand.is_prefix_guaranteed = false;
      rest_bucket2.push_back(std::move(prefix_anchors[i]));
    }
    std::sort(rest_bucket2.begin(), rest_bucket2.end(), PrefixSpanDesc);
  } else {
    rest_bucket2 = std::move(prefix_anchors);
    std::sort(rest_bucket2.begin(), rest_bucket2.end(), PrefixSpanDesc);
  }

  // 5. Assemble final candidate list enforcing Rule A (same-skeleton <= 2 in Top-5) and
  //    Rule B (1-2 guaranteed Core prefix anchors inside Top-10) simultaneously.
  std::vector<ScoredItem> assembled;
  assembled.reserve(bucket0.size() + bucket1.size() + guaranteed_prefixes.size() +
                    rest_bucket2.size() + bucket3.size() + fallback_items.size());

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

  // Split Bucket 1 into Top-5 accepted (respecting Rule A: <= 2 per skeleton in Top-5),
  // remaining post-Top-5 non-folded Bucket 1, and folded Bucket 1 (deferred to index >= 5).
  std::vector<ScoredItem> rest_bucket1;
  std::vector<ScoredItem> folded_bucket1;
  for (auto& item : bucket1) {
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
    // rest_bucket2 -> bucket3 -> fallback_items first so folded variants stay at index >= 5!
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
      fill_top5_from(rest_bucket2);
      fill_top5_from(bucket3);
      fill_top5_from(fallback_items);
    }
  }
  (void)guaranteed_emitted;

  // Emit remaining Bucket 1 (non-folded then folded, all at index >= 5 whenever >= 5 total).
  for (auto& item : rest_bucket1) {
    try_push(std::move(item));
  }
  for (auto& item : folded_bucket1) {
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
  } else if (!has_exact_0edit_full ||
             best_exact_0edit_score < config.typo.trigger_exact_score_floor) {
    out.state = InputState::kLockedOrFuzzy;
  } else if (ctx.tail_len <= 10) {
    out.state = InputState::kPhrase;
  } else {
    out.state = InputState::kSentence;
  }

  return out;
}

}  // namespace qizi::t9

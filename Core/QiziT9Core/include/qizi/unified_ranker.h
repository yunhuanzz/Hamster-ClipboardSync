#pragma once

#include <cstdint>
#include <functional>
#include <string>
#include <string_view>
#include <vector>

#include "qizi/beam_decoder.h"
#include "qizi/kenlm_model.h"
#include "qizi_t9_core.h"

namespace qizi::t9 {

// Parse RankerWeights from a JSON object string (supports partial overrides onto *out_weights).
bool LoadRankerWeightsFromJson(std::string_view json,
                               RankerWeights* out_weights,
                               std::string* error_out = nullptr);

// Load RankerWeights from a JSON file path.
bool LoadRankerWeightsFromJsonFile(const std::string& path,
                                   RankerWeights* out_weights,
                                   std::string* error_out = nullptr);

// Serialize RankerWeights to a canonical JSON string.
std::string SerializeRankerWeightsToJson(const RankerWeights& weights);

// Ranked candidate with preserved word/syllable span metadata for CompositionSession.
struct RankedCandidate {
  Candidate cand;
  std::vector<uint16_t> syllable_ids;
  std::vector<BeamHypothesis::WordSpanMeta> word_spans;
};

struct RankContext {
  uint16_t tail_len = 0;
  bool has_syllable_locks = false;
  bool has_separator = false;
  const KenLmModel* kenlm = nullptr;
  // External left context tokens (only applied when config.enable_context_bias && w_context_bias != 0).
  std::vector<std::string> external_context_words;
  // Optional phrase-level UserDB boost lookup for multi-word full-cover hypotheses.
  BeamLayerCache::UserScoreFn phrase_user_score_fn;
};

struct RankResult {
  InputState state = InputState::kIdle;
  std::vector<RankedCandidate> candidates;
};

// UnifiedRanker (QIZI_T9_CORE_SPEC.md Section VI):
// - 4-state automatic determination (kShortCode, kPhrase, kSentence, kLockedOrFuzzy)
// - 5-level hard bucketing (Bucket 0..4)
// - Unified configurable scoring formula (JSON-loadable RankerWeights)
// - Rule A: Same-skeleton folding for length >= 4 chars differing only in first or last char
//           (max 2 slots per skeleton in Top-5; remaining folded after index 5)
// - Rule B: Top-10 guaranteed Core prefix anchor slots (1-2 optimal Core prefix words marked
//           is_prefix_guaranteed = true whenever active T9 keys span >= 2 syllables)
class UnifiedRanker {
 public:
  static RankResult Rank(const RawDecodeBundle& bundle,
                         const EngineConfig& config,
                         const RankContext& ctx);

  // Extract UTF-8 prefix skeleton (first L-1 codepoints) and suffix skeleton (last L-1 codepoints)
  // for strings with >= 4 Unicode codepoints. Returns false when char_count < 4.
  static bool ExtractSkeletons(std::string_view utf8_text,
                               std::string* out_prefix_skel,
                               std::string* out_suffix_skel);
};

}  // namespace qizi::t9

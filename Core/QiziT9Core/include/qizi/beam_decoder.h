#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <string>
#include <string_view>
#include <vector>

#include "qizi/kenlm_model.h"
#include "qizi/qdict_reader.h"
#include "qizi/syllable_dag.h"
#include "qizi/syllable_table.h"
#include "qizi_t9_core.h"

namespace qizi::t9 {

// Locked syllable span relative to the active tail [0, length()).
struct ActiveSyllableLock {
  uint16_t digit_start = 0;
  uint16_t digit_end = 0;
  uint16_t syllable_id = 0;

  bool operator==(const ActiveSyllableLock& other) const noexcept {
    return digit_start == other.digit_start && digit_end == other.digit_end &&
           syllable_id == other.syllable_id;
  }
  bool operator!=(const ActiveSyllableLock& other) const noexcept { return !(*this == other); }
};

struct BeamHypothesis {
  struct WordSpanMeta {
    uint16_t text_offset = 0;
    uint16_t text_len = 0;
    uint8_t syl_offset = 0;
    uint8_t syl_count = 0;

    bool operator==(const WordSpanMeta& other) const noexcept {
      return text_offset == other.text_offset && text_len == other.text_len &&
             syl_offset == other.syl_offset && syl_count == other.syl_count;
    }
  };

  std::string text;
  std::string display_pinyin;
  KenLmState lm_state{};
  float lm_score = 0.0f;     // cumulative KenLM log10 prob (excluding </s>)
  float lex_score = 0.0f;    // cumulative Core Dict static log10 prob
  float user_score = 0.0f;   // cumulative UserDB boost (hooked in PR-8)
  float seg_penalty = 0.0f;  // cumulative word/char segmentation penalty
  float total_score = 0.0f;  // cumulative partial score (excluding </s> & exact_core_bonus)
  uint16_t digit_end = 0;
  uint16_t char_count = 0;
  uint16_t syllable_count = 0;
  uint16_t word_count = 0;
  uint8_t fuzzy_count = 0;
  uint8_t edit_count = 0;
  uint8_t abbrev_count = 0;
  bool has_edit = false;
  uint16_t last_edit_pos = 0;
  std::vector<uint16_t> syllable_ids;
  std::vector<WordSpanMeta> word_spans;

  bool operator==(const BeamHypothesis& other) const noexcept {
    return text == other.text && display_pinyin == other.display_pinyin &&
           lm_state == other.lm_state && lm_score == other.lm_score &&
           lex_score == other.lex_score && user_score == other.user_score &&
           seg_penalty == other.seg_penalty && total_score == other.total_score &&
           digit_end == other.digit_end && char_count == other.char_count &&
           syllable_count == other.syllable_count && word_count == other.word_count &&
           fuzzy_count == other.fuzzy_count && edit_count == other.edit_count &&
           abbrev_count == other.abbrev_count && has_edit == other.has_edit &&
           last_edit_pos == other.last_edit_pos && syllable_ids == other.syllable_ids &&
           word_spans == other.word_spans;
  }
};

struct RawDecodedCandidate {
  Candidate cand;
  float lm_score = 0.0f;     // cumulative KenLM log10 prob (includes </s> when is_full_cover)
  float lex_score = 0.0f;    // cumulative Core/Fallback Dict static log10 prob
  float user_score = 0.0f;   // cumulative UserDB saturated decay score
  float seg_penalty = 0.0f;  // cumulative word/char segmentation penalty
  uint16_t word_count = 0;
  uint16_t syllable_count = 0;
  uint8_t fuzzy_count = 0;
  uint8_t edit_count = 0;
  uint8_t abbrev_count = 0;
  bool is_exact_core_word = false;
  bool is_short_code_hit = false;
  std::vector<uint16_t> syllable_ids;
  std::vector<BeamHypothesis::WordSpanMeta> word_spans;
};

struct RawDecodeBundle {
  std::vector<RawDecodedCandidate> candidates;
  bool has_exact_0edit_full = false;
  bool has_exact_core_word = false;
  bool has_single_syllable_exact_full = false;
  bool has_short_code_hit = false;
  bool has_multi_syllable_path = false;
  float best_exact_0edit_score = -1e30f;
  uint16_t best_full_syllable_count = 0;
};

inline constexpr uint16_t kSeparatorArcIdx = std::numeric_limits<uint16_t>::max();
inline constexpr uint32_t kSeparatorPostingIdx = std::numeric_limits<uint32_t>::max();

struct LatticeArcMeta {
  uint32_t trie_node = 0;
  uint16_t word_start = 0;
  uint16_t word_end = 0;
  uint16_t first_edit_pos = 0;
  uint16_t last_edit_pos = 0;
  uint8_t syllable_count = 0;
  uint8_t fuzzy_count = 0;
  uint8_t edit_count = 0;
  uint8_t flags = 0;  // bit 0: single-digit omit_1 arc
  uint16_t syllable_ids[8]{};

  bool is_1digit_omit() const noexcept { return (flags & 1u) != 0u; }

  bool operator==(const LatticeArcMeta& o) const noexcept {
    if (trie_node != o.trie_node || word_start != o.word_start || word_end != o.word_end ||
        first_edit_pos != o.first_edit_pos || last_edit_pos != o.last_edit_pos ||
        syllable_count != o.syllable_count || fuzzy_count != o.fuzzy_count ||
        edit_count != o.edit_count || flags != o.flags) {
      return false;
    }
    for (uint8_t i = 0; i < syllable_count; ++i) {
      if (syllable_ids[i] != o.syllable_ids[i]) return false;
    }
    return true;
  }
};

// Compact 20-byte POD incoming edge in the Word Lattice (zero heap allocations).
struct LatticeEdge {
  uint16_t prev_node_and_lane = 0;  // bit 15: prev_is_typo, bits 0..14: prev_node_idx
  uint16_t arc_idx = 0;             // index into layer.arcs, or kSeparatorArcIdx
  uint32_t posting_index = 0;       // index into core_dict_->GetPosting(), or kSeparatorPostingIdx
  float edge_score = 0.0f;          // exact incremental score delta of this transition
  float step_lm = 0.0f;             // KenLM log10 P(word | prev_lm_state)
  float step_user = 0.0f;           // UserDB boost for this word

  static uint16_t PackPrev(uint16_t node_idx, bool is_typo) noexcept {
    return static_cast<uint16_t>((node_idx & 0x7FFFu) | (is_typo ? 0x8000u : 0u));
  }
  uint16_t prev_node_idx() const noexcept { return static_cast<uint16_t>(prev_node_and_lane & 0x7FFFu); }
  bool prev_is_typo() const noexcept { return (prev_node_and_lane & 0x8000u) != 0u; }
  bool is_separator() const noexcept { return arc_idx == kSeparatorArcIdx; }

  bool operator==(const LatticeEdge& o) const noexcept {
    return prev_node_and_lane == o.prev_node_and_lane && arc_idx == o.arc_idx &&
           posting_index == o.posting_index && edge_score == o.edge_score &&
           step_lm == o.step_lm && step_user == o.step_user;
  }
};

// Recombined Viterbi state node in the Word Lattice (zero heap allocations).
struct LatticeNode {
  KenLmState lm_state{};
  uint64_t state_hash = 0;
  float g_best = 0.0f;              // exact max forward score from ROOT to this state
  uint32_t edge_begin = 0;          // start index in layer.{exact,typo}_edges
  uint16_t edge_count = 0;          // number of stored incoming edges (sorted by prev.g_best + edge_score desc)
  uint16_t best_syllable_count = 0; // syllable count of best path reaching this node
  uint16_t best_last_edit_pos = 0;  // last_edit_pos along best path (for consecutive-edit guard)
  uint8_t edit_count = 0;           // edits_used in recombination key
  uint8_t flags = 0;                // bit 0: is_single_exact_word, bit 1: has_fuzzy, bit 2: last_edge_was_edit, bit 3: has_edit

  bool is_single_exact_word() const noexcept { return (flags & (1u << 0)) != 0u; }
  bool has_fuzzy() const noexcept { return (flags & (1u << 1)) != 0u; }
  bool last_edge_was_edit() const noexcept { return (flags & (1u << 2)) != 0u; }
  bool has_edit() const noexcept { return (flags & (1u << 3)) != 0u; }

  bool operator==(const LatticeNode& o) const noexcept {
    return state_hash == o.state_hash && lm_state == o.lm_state && g_best == o.g_best &&
           edge_begin == o.edge_begin && edge_count == o.edge_count &&
           best_syllable_count == o.best_syllable_count &&
           best_last_edit_pos == o.best_last_edit_pos && edit_count == o.edit_count &&
           flags == o.flags;
  }
};

struct BeamLayer {
  std::vector<LatticeNode> exact_beam;   // edit_count == 0 (exact + optional fuzzy)
  std::vector<LatticeNode> typo_beam;    // edit_count >= 1 (1-edit adjacent-key / omission / extra)
  std::vector<LatticeEdge> exact_edges;  // contiguous incoming edge pool for exact_beam
  std::vector<LatticeEdge> typo_edges;   // contiguous incoming edge pool for typo_beam
  std::vector<LatticeArcMeta> arcs;      // deduplicated Core word arcs ending at this pos

  bool operator==(const BeamLayer& other) const noexcept {
    return exact_beam == other.exact_beam && typo_beam == other.typo_beam &&
           exact_edges == other.exact_edges && typo_edges == other.typo_edges &&
           arcs == other.arcs;
  }
};

struct DecodeTelemetry {
  uint32_t decode_cost_us = 0;
  bool hit_soft_budget = false;
  bool hit_hard_cutoff = false;
  uint16_t effective_beam_width = 0;
};

struct BeamDecoderStats {
  uint64_t layers_computed = 0;
  uint64_t full_rebuilds = 0;
  uint64_t backspaces = 0;
};

// Incremental Word Lattice + Terminal Backward A* N-Best decoder (QIZI_T9_CORE_SPEC.md V & VI).
//
// Core invariants enforced here:
// 1. Core / Fallback physical hard isolation: ONLY core_dict enters Lattice & prefix anchors;
//    fallback_dict NEVER participates in multi-word Lattice competition.
// 2. Single-syllable homophone floor: min_homophones_per_syl >= 8 from descending Core PostingTable.
// 3. Dynamic active Lattice state width: short (< 15 keys) / long (>= 15 keys), soft -> <= 8.
// 4. Forward Viterbi state recombination preserving incoming edges + Terminal Backward A* N-Best
//    with exact EOS (</s>) scoring and post-EOS UTF-8 surface deduplication.
// 5. Per-session cache memory hard cap <= 2 MiB (Spec Section I.2).
// 6. Two-tier time budget: 15 ms soft budget & 25 ms hard cutoff.
class BeamLayerCache {
 public:
  // Optional monotonic microsecond clock override for deterministic budget/cutoff tests.
  using ClockUsFn = std::function<uint64_t()>;

  // Optional UserDB word-boost lookup callback (plugged in by PR-8).
  using UserScoreFn = std::function<float(const uint16_t* syllable_ids,
                                          size_t syllable_count,
                                          std::string_view word_text)>;

  BeamLayerCache(const QDictReader* core_dict,
                 const QDictReader* fallback_dict,
                 const SyllableMatcher* matcher,
                 const KenLmModel* kenlm,
                 EngineConfig config);

  // Hot-update config. Triggers rebuild only if decode-relevant config fields changed.
  void SetConfig(const EngineConfig& config);

  // Update KenLM left context words (e.g. locked_segments_). Rebuilds layers if changed.
  void SetLeftContextWords(std::vector<std::string> left_context_words);

  // Update active syllable locks (relative to active tail). Rebuilds layers if changed.
  void SetSyllableLocks(std::vector<ActiveSyllableLock> locks);

  // Optional hooks for PR-8 UserDB integration and deterministic unit tests.
  void SetUserScoreFn(UserScoreFn fn);
  void SetClockForTesting(ClockUsFn clock_fn);

  // Incremental key operations (PushDigit computes ONLY layer N; Backspace pops layer N in O(1)).
  bool PushDigit(char digit);
  void PushSeparator();
  bool Backspace();
  void Reset();

  // Full from-scratch decode for a key sequence ('2'..'9' and '\'').
  bool RebuildFull(std::string_view keys);

  // Collect ranked candidates covering active tail [0, length()), shifted by `digit_offset`
  // (cursor_ in CompositionSession). Includes full-cover (Bucket 0/1/3), Core prefix anchors
  // (Bucket 2), and isolated Fallback hits (Bucket 4).
  void CollectCandidates(std::vector<Candidate>* out_candidates,
                         uint16_t digit_offset = 0) const;

  // Collect unranked raw candidates with full scoring feature components, ShortCodeIndex hits,
  // and word/syllable span metadata for UnifiedRanker and CompositionSession (PR-8).
  void CollectRawCandidates(RawDecodeBundle* out_bundle,
                            uint16_t digit_offset = 0) const;

  // Inspection & diagnostics
  std::string_view keys() const noexcept { return dag_.keys(); }
  size_t length() const noexcept { return dag_.length(); }
  const EngineConfig& config() const noexcept { return config_; }
  const SyllableDagCache& dag() const noexcept { return dag_; }
  const DecodeTelemetry& last_telemetry() const noexcept { return last_telemetry_; }
  const BeamDecoderStats& stats() const noexcept { return stats_; }

  size_t layer_count() const noexcept { return beam_layers_.size(); }
  const BeamLayer& Layer(size_t pos) const;

  // Estimated heap memory currently occupied by this session's DAG, Trie frontiers, and Lattice.
  // Strictly bounded <= 2 MiB (Spec Section I.2).
  size_t EstimatedMemoryBytes() const noexcept;

  // Structural equality across keys, config-relevant layers, and all cached Lattice layers.
  bool Equals(const BeamLayerCache& other) const noexcept;

  // Effective beam width rule (Spec V.2 & V.4): <15 -> short, >=15 -> long, soft -> <=8.
  uint16_t EffectiveBeamWidthForPos(size_t pos, bool soft_budget_hit) const noexcept;

 private:
  struct TriePrefixState {
    uint16_t word_start = 0;
    uint32_t trie_node = 0;
    uint8_t syllable_count = 0;
    uint8_t fuzzy_count = 0;
    uint8_t edit_count = 0;
    uint8_t flags = 0;
    uint16_t first_edit_pos = 0;
    uint16_t last_edit_pos = 0;
    uint16_t syllable_ids[8]{};
  };

  struct ExtractedPath {
    std::string text;
    std::string display_pinyin;
    float lm_score = 0.0f;     // includes </s>
    float lex_score = 0.0f;
    float user_score = 0.0f;
    float seg_penalty = 0.0f;
    float total_score = 0.0f;  // exact total score including </s> and exact_core_bonus
    uint16_t char_count = 0;
    uint16_t syllable_count = 0;
    uint16_t word_count = 0;
    uint8_t fuzzy_count = 0;
    uint8_t edit_count = 0;
    bool is_exact_core_word = false;
    std::vector<uint16_t> syllable_ids;
    std::vector<BeamHypothesis::WordSpanMeta> word_spans;
  };

  uint64_t NowUs() const noexcept;
  void InitLayerZero();
  bool EdgeAllowedByLocks(const SyllableDagEdge& edge) const noexcept;
  bool CheckBudget(uint64_t start_us, bool* hit_soft, bool* hit_hard) const noexcept;
  void ExpandLayer(size_t pos, uint64_t start_us, bool* hit_soft, bool* hit_hard);
  void AppendWordArcsForEdges(size_t pos,
                              const std::vector<SyllableDagEdge>& edges,
                              bool is_1edit_pass,
                              std::vector<TriePrefixState>* out_exact_trie,
                              std::vector<TriePrefixState>* out_typo_trie,
                              std::vector<LatticeArcMeta>* out_arcs,
                              uint64_t start_us,
                              bool* hit_soft,
                              bool* hit_hard) const;
  void SynthesizeGreedyCutoffLayer(size_t target_pos);
  void ExtractNBestFromLattice(size_t target_pos,
                               bool typo_lane,
                               size_t max_k,
                               std::vector<ExtractedPath>* out_paths) const;
  std::string FormatSyllablePinyin(const uint16_t* sids, size_t count) const;

  const QDictReader* core_dict_ = nullptr;
  const QDictReader* fallback_dict_ = nullptr;
  const SyllableMatcher* matcher_ = nullptr;
  const KenLmModel* kenlm_ = nullptr;
  EngineConfig config_{};
  std::vector<std::string> left_context_words_;
  std::vector<ActiveSyllableLock> syllable_locks_;
  UserScoreFn user_score_fn_;
  ClockUsFn clock_us_fn_;

  SyllableDagCache dag_;
  std::vector<std::vector<TriePrefixState>> exact_trie_layers_;  // size == keys.size() + 1
  std::vector<std::vector<TriePrefixState>> typo_trie_layers_;   // size == keys.size() + 1
  std::vector<BeamLayer> beam_layers_;                           // size == keys.size() + 1

  DecodeTelemetry last_telemetry_{};
  BeamDecoderStats stats_{};
};

}  // namespace qizi::t9

#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

#include "qizi/qdict_format.h"
#include "qizi/syllable_table.h"
#include "qizi_t9_core.h"

namespace qizi::t9 {

enum DagEdgeFlags : uint16_t {
  kDagEdgeExact      = 0,
  kDagEdgeFuzzy      = 1u << 0,  // matched dynamically via EngineConfig::fuzzy_flags
  kDagEdgeAbbrev     = 1u << 1,  // reserved for PR-7 initial abbreviation
  kDagEdge1EditSub   = 1u << 2,  // 3x3 1-edit substitution
  kDagEdge1EditOmit  = 1u << 3,  // 1-edit omission (missing key)
  kDagEdge1EditExtra = 1u << 4,  // 1-edit extra key (stray/doubled key)
};

struct SyllableDagEdge {
  uint16_t start = 0;        // inclusive start index in keys_
  uint16_t end = 0;          // exclusive end index in keys_ (== layer index)
  uint16_t syllable_id = 0;  // canonical SyllableId in SyllableTable
  uint16_t cost_flags = 0;   // DagEdgeFlags bitmask
  uint32_t fuzzy_flags = 0;  // subset of FuzzyFlags activated for this edge (0 if exact)
  uint16_t edit_pos = 0;     // key index in keys_ where 1-edit occurred (valid when is_1edit())

  bool is_fuzzy() const noexcept { return (cost_flags & kDagEdgeFuzzy) != 0u; }
  bool is_1edit() const noexcept {
    return (cost_flags & (kDagEdge1EditSub | kDagEdge1EditOmit | kDagEdge1EditExtra)) != 0u;
  }
  bool is_1edit_sub() const noexcept { return (cost_flags & kDagEdge1EditSub) != 0u; }
  bool is_1edit_omit() const noexcept { return (cost_flags & kDagEdge1EditOmit) != 0u; }
  bool is_1edit_extra() const noexcept { return (cost_flags & kDagEdge1EditExtra) != 0u; }

  bool operator==(const SyllableDagEdge& other) const noexcept {
    return start == other.start && end == other.end &&
           syllable_id == other.syllable_id && cost_flags == other.cost_flags &&
           fuzzy_flags == other.fuzzy_flags && edit_pos == other.edit_pos;
  }
  bool operator!=(const SyllableDagEdge& other) const noexcept { return !(*this == other); }
};

struct SyllableDagStats {
  uint64_t layers_computed = 0;  // total individual layers populated
  uint64_t full_rebuilds = 0;    // count of full rebuilds (e.g., on fuzzy_flags change)
  uint64_t backspaces = 0;       // count of O(1) tail layer pops
};

// Incremental per-key syllable DAG cache (QIZI_T9_CORE_SPEC.md Section V.1).
// - PushDigit backtracks at most 6 steps and appends ONLY layer N (layers 0..N-1 zero recompute).
// - PushSeparator inserts an empty boundary layer that blocks syllables from crossing '\''.
// - Backspace pops ONLY layer N in O(1) (zero recompute).
// - Fuzzy rules are applied dynamically from fuzzy_flags (never baked into .qdict).
class SyllableDagCache {
 public:
  // Construct using an externally owned SyllableMatcher (must outlive cache).
  explicit SyllableDagCache(const SyllableMatcher* matcher,
                            uint32_t fuzzy_flags = kFuzzyNone);

  // Append a T9 digit ('2'..'9'). Returns false for invalid digit.
  bool PushDigit(char digit);

  // Append a syllable boundary separator ('\'').
  void PushSeparator();

  // Pop the last key and its corresponding DAG layer in O(1).
  bool Backspace();

  // Hot-switch active FuzzyFlags. Rebuilds active layers ONLY if flags changed.
  void SetFuzzyFlags(uint32_t fuzzy_flags);

  // Clear all keys and layers (keeps matcher and current fuzzy_flags).
  void Reset();

  // Rebuild entire DAG from scratch for the given key sequence ('2'..'9' and '\'').
  bool RebuildFull(std::string_view keys, uint32_t fuzzy_flags);

  // State inspection
  std::string_view keys() const noexcept { return keys_; }
  size_t length() const noexcept { return keys_.size(); }
  uint32_t fuzzy_flags() const noexcept { return fuzzy_flags_; }
  const SyllableDagStats& stats() const noexcept { return stats_; }
  const SyllableMatcher* matcher() const noexcept { return matcher_; }

  // Layer index `pos` is in [0, length()]. Layer 0 is always empty.
  // Layer `pos` contains all valid exact + fuzzy syllable edges with edge.end == pos.
  size_t layer_count() const noexcept { return layers_.size(); }
  const std::vector<SyllableDagEdge>& Layer(size_t pos) const;

  // On-demand 3x3 1-edit substitution and single-key omission edges ending at `pos`.
  // Respects '\'' separator boundaries and omits edges already present as exact/fuzzy in Layer(pos).
  void Collect1EditEdges(size_t pos,
                         bool enable_adj_sub,
                         bool enable_omission,
                         std::vector<SyllableDagEdge>* out_edges) const;

  // Check whether there is at least one valid path covering [start_pos, length()]
  // (skipping separator positions).
  bool HasCompletePath(size_t start_pos = 0) const;

  // Structural equality across keys, fuzzy_flags, and all layers.
  bool Equals(const SyllableDagCache& other) const noexcept;

 private:
  void ComputeLayer(size_t pos);

  const SyllableMatcher* matcher_ = nullptr;
  uint32_t fuzzy_flags_ = kFuzzyNone;
  std::string keys_;
  std::vector<std::vector<SyllableDagEdge>> layers_;  // size == keys_.size() + 1
  SyllableDagStats stats_{};
};

}  // namespace qizi::t9

#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

#include "qizi/qdict_format.h"
#include "qizi_t9_core.h"

namespace qizi::t9 {

// Convert a single lowercase ASCII letter 'a'..'z' to its T9 digit '2'..'9'.
// Returns '\0' for non-lowercase-ASCII input.
char LetterToT9Digit(char ch) noexcept;

// Convert a single pinyin syllable (lowercase ASCII) to its T9 digit string.
// Returns false if any character is not in 'a'..'z'.
bool PinyinToT9Digits(std::string_view pinyin, std::string* out_digits);

// Compute informational bitmask of FuzzyFlags relevant to a canonical syllable.
uint32_t ComputeSyllableFuzzyMask(std::string_view pinyin) noexcept;

// Canonical standard Mandarin syllable table (sorted lexicographically by pinyin,
// 1-based syllable_id = 1..size()). Shared identically between Core & Fallback dicts.
const std::vector<SyllableMeta>& DefaultSyllableTable();

// Look up canonical 1-based SyllableId for a lowercase pinyin syllable.
// Returns kInvalidSyllableId (0) if not found.
uint16_t FindCanonicalSyllableId(std::string_view pinyin) noexcept;

// 3x3 T9 keypad physical 4-adjacency matrix (QIZI_T9_CORE_SPEC.md Section V.3).
// Returns the string of 4-adjacent T9 letter keys ('2'..'9') for `digit`, or empty if invalid.
std::string_view T9AdjacentNeighbors(char digit) noexcept;
bool AreT9KeysAdjacent(char a, char b) noexcept;

// Runtime dynamic syllable-to-T9 matcher built in memory from a SyllableTable.
// Fuzzy expansions and 1-edit indices are NEVER persisted into .qdict; they are computed
// dynamically here and gated strictly by EngineConfig at decode time.
struct SyllableT9Match {
  uint32_t packed_t9 = 0;            // base-10 packed T9 digits of surface spelling
  uint16_t syllable_id = 0;          // canonical dictionary SyllableId
  uint8_t t9_len = 0;                // surface T9 digit length (1..6)
  uint8_t fuzzy_rule_count = 0;      // 0=exact, 1=single fuzzy rule, 2=initial+final
  uint32_t required_fuzzy_flags = 0; // exact subset of FuzzyFlags required to emit
};

struct Syllable1EditMatch {
  uint32_t packed_t9 = 0;    // base-10 packed mistyped surface T9 digits
  uint16_t syllable_id = 0;  // intended canonical dictionary SyllableId
  uint8_t surface_len = 0;   // surface T9 digit length (1..6)
  uint8_t edit_offset = 0;   // local key index [0, surface_len) where edit occurred
  uint8_t is_omission = 0;   // 0 = 3x3 adjacent-key sub, 1 = single-key omission
};

class SyllableMatcher {
 public:
  SyllableMatcher() = default;

  // Build runtime index from any SyllableTable (e.g. mmap'd QDictReader or DefaultSyllableTable).
  explicit SyllableMatcher(const SyllableMeta* metas, size_t count);
  explicit SyllableMatcher(const std::vector<SyllableMeta>& metas);

  void Build(const SyllableMeta* metas, size_t count);

  // Append all matching canonical syllables for a 1..6 digit T9 span under active_fuzzy_flags.
  // Exact matches have required_fuzzy_flags == 0; fuzzy matches require
  // (m.required_fuzzy_flags & active_fuzzy_flags) == m.required_fuzzy_flags.
  void Match(std::string_view t9_span,
             uint32_t active_fuzzy_flags,
             std::vector<SyllableT9Match>* out_matches) const;

  // Returns true iff t9_span has at least one exact (non-fuzzy) canonical syllable match.
  bool HasExactMatch(std::string_view t9_span) const noexcept;

  // Append 3x3 physical 4-adjacent 1-edit substitution matches for t9_span (1..6 digits).
  void Match1EditSub(std::string_view t9_span,
                     std::vector<Syllable1EditMatch>* out_matches) const;

  // Append single-key omission matches (inserting 1 missing digit to recover a canonical syllable).
  void Match1EditOmit(std::string_view t9_span,
                      std::vector<Syllable1EditMatch>* out_matches) const;

  // Append single extra-key deletion matches (dropping 1 stray digit from a 2..7 digit span
  // to recover an exact canonical syllable of length 1..6).
  void Match1EditExtra(std::string_view t9_span,
                       std::vector<Syllable1EditMatch>* out_matches) const;

  const SyllableMeta* GetMeta(uint16_t syllable_id) const noexcept;
  size_t syllable_count() const noexcept { return id_to_meta_.size(); }
  size_t index_entry_count() const noexcept { return entries_.size(); }

 private:
  std::vector<SyllableMeta> id_to_meta_;          // indexed by [syllable_id - 1]
  std::vector<SyllableT9Match> entries_;          // sorted by (packed_t9, fuzzy_rule_count, syllable_id)
  std::vector<Syllable1EditMatch> sub_entries_;   // sorted by (packed_t9, syllable_id)
  std::vector<Syllable1EditMatch> omit_entries_;  // sorted by (packed_t9, syllable_id)
};

}  // namespace qizi::t9

#include "qizi/syllable_dag.h"

#include <algorithm>
#include <stdexcept>

namespace qizi::t9 {

namespace {

bool IsValidT9Digit(char ch) noexcept {
  return ch >= '2' && ch <= '9';
}

}  // namespace

SyllableDagCache::SyllableDagCache(const SyllableMatcher* matcher, uint32_t fuzzy_flags)
    : matcher_(matcher), fuzzy_flags_(fuzzy_flags) {
  layers_.resize(1);  // Layer 0 is always empty.
}

void SyllableDagCache::ComputeLayer(size_t pos) {
  auto& layer = layers_[pos];
  layer.clear();

  if (matcher_ == nullptr || pos == 0 || pos > keys_.size()) {
    return;
  }
  if (keys_[pos - 1] == '\'') {
    return;
  }

  const size_t max_len = std::min<size_t>(kMaxSyllableLen, pos);
  std::vector<SyllableT9Match> matches;
  matches.reserve(16);

  for (size_t len = 1; len <= max_len; ++len) {
    const size_t start = pos - len;
    if (keys_[start] == '\'') {
      // Syllables cannot cross a manual '\'' separator boundary.
      break;
    }

    matches.clear();
    const std::string_view span(keys_.data() + start, len);
    matcher_->Match(span, fuzzy_flags_, &matches);

    for (const auto& m : matches) {
      SyllableDagEdge edge{};
      edge.start = static_cast<uint16_t>(start);
      edge.end = static_cast<uint16_t>(pos);
      edge.syllable_id = m.syllable_id;
      edge.cost_flags =
          (m.required_fuzzy_flags == kFuzzyNone) ? kDagEdgeExact : kDagEdgeFuzzy;
      edge.fuzzy_flags = m.required_fuzzy_flags;
      layer.push_back(edge);
    }
  }

  // Canonical deterministic ordering within each layer.
  std::sort(layer.begin(), layer.end(),
            [](const SyllableDagEdge& a, const SyllableDagEdge& b) {
              if (a.start != b.start) return a.start < b.start;
              if (a.cost_flags != b.cost_flags) return a.cost_flags < b.cost_flags;
              if (a.syllable_id != b.syllable_id) return a.syllable_id < b.syllable_id;
              return a.fuzzy_flags < b.fuzzy_flags;
            });

  ++stats_.layers_computed;
}

bool SyllableDagCache::PushDigit(char digit) {
  if (!IsValidT9Digit(digit)) {
    return false;
  }
  keys_.push_back(digit);
  layers_.emplace_back();
  ComputeLayer(keys_.size());
  return true;
}

void SyllableDagCache::PushSeparator() {
  keys_.push_back('\'');
  layers_.emplace_back();  // Empty boundary layer; zero recomputation.
}

bool SyllableDagCache::Backspace() {
  if (keys_.empty()) {
    return false;
  }
  keys_.pop_back();
  layers_.pop_back();
  ++stats_.backspaces;
  return true;
}

void SyllableDagCache::SetFuzzyFlags(uint32_t fuzzy_flags) {
  if (fuzzy_flags == fuzzy_flags_) {
    return;
  }
  fuzzy_flags_ = fuzzy_flags;
  if (keys_.empty()) {
    return;
  }
  ++stats_.full_rebuilds;
  for (size_t pos = 1; pos <= keys_.size(); ++pos) {
    if (keys_[pos - 1] == '\'') {
      layers_[pos].clear();
    } else {
      ComputeLayer(pos);
    }
  }
}

void SyllableDagCache::Reset() {
  keys_.clear();
  layers_.clear();
  layers_.resize(1);
}

bool SyllableDagCache::RebuildFull(std::string_view keys, uint32_t fuzzy_flags) {
  for (char ch : keys) {
    if (!IsValidT9Digit(ch) && ch != '\'') {
      return false;
    }
  }
  fuzzy_flags_ = fuzzy_flags;
  keys_.assign(keys.data(), keys.size());
  layers_.clear();
  layers_.resize(keys_.size() + 1);
  ++stats_.full_rebuilds;
  for (size_t pos = 1; pos <= keys_.size(); ++pos) {
    if (keys_[pos - 1] != '\'') {
      ComputeLayer(pos);
    }
  }
  return true;
}

const std::vector<SyllableDagEdge>& SyllableDagCache::Layer(size_t pos) const {
  if (pos >= layers_.size()) {
    throw std::out_of_range("SyllableDagCache::Layer index out of range");
  }
  return layers_[pos];
}

void SyllableDagCache::Collect1EditEdges(size_t pos,
                                         bool enable_adj_sub,
                                         bool enable_omission,
                                         std::vector<SyllableDagEdge>* out_edges) const {
  if (out_edges == nullptr) {
    return;
  }
  out_edges->clear();
  if ((!enable_adj_sub && !enable_omission) || matcher_ == nullptr || pos == 0 ||
      pos > keys_.size()) {
    return;
  }
  if (keys_[pos - 1] == '\'') {
    return;
  }

  const auto& base_layer = layers_[pos];
  auto already_in_base = [&base_layer](uint16_t start, uint16_t sid) {
    for (const auto& e : base_layer) {
      if (e.start == start && e.syllable_id == sid) {
        return true;
      }
    }
    return false;
  };

  const size_t max_len = std::min<size_t>(kMaxSyllableLen + 1, pos);
  std::vector<Syllable1EditMatch> matches;
  matches.reserve(32);

  for (size_t len = 1; len <= max_len; ++len) {
    const size_t start = pos - len;
    if (keys_[start] == '\'') {
      break;
    }
    const std::string_view span(keys_.data() + start, len);

    if (enable_adj_sub && len <= kMaxSyllableLen) {
      matches.clear();
      matcher_->Match1EditSub(span, &matches);
      for (const auto& m : matches) {
        if (already_in_base(static_cast<uint16_t>(start), m.syllable_id)) {
          continue;
        }
        SyllableDagEdge edge{};
        edge.start = static_cast<uint16_t>(start);
        edge.end = static_cast<uint16_t>(pos);
        edge.syllable_id = m.syllable_id;
        edge.cost_flags = kDagEdge1EditSub;
        edge.fuzzy_flags = kFuzzyNone;
        edge.edit_pos = static_cast<uint16_t>(start + m.edit_offset);
        out_edges->push_back(edge);
      }
    }

    if (enable_omission && len < kMaxSyllableLen) {
      // Single-key omission: always allow on len >= 2 spans (for multi-key syllables missing a
      // key), and on len == 1 spans only when the 1-digit span has no exact syllable match
      // (digits 4,5,7,8,9) so we avoid noisy 1-key omission fan-out on exact 'a'/'e'/'o'.
      const bool allow_omit = (len >= 2) || !matcher_->HasExactMatch(span);
      if (allow_omit) {
        matches.clear();
        matcher_->Match1EditOmit(span, &matches);
        for (const auto& m : matches) {
          if (already_in_base(static_cast<uint16_t>(start), m.syllable_id)) {
            continue;
          }
          SyllableDagEdge edge{};
          edge.start = static_cast<uint16_t>(start);
          edge.end = static_cast<uint16_t>(pos);
          edge.syllable_id = m.syllable_id;
          edge.cost_flags = kDagEdge1EditOmit;
          edge.fuzzy_flags = kFuzzyNone;
          edge.edit_pos = static_cast<uint16_t>(start + m.edit_offset);
          out_edges->push_back(edge);
        }
      }
    }

    // Single extra-key deletion: drop 1 stray key from a 3..7 digit span (or 2-digit span
    // without an exact match) to recover an exact canonical syllable of length 1..6.
    if (enable_omission && len >= 2) {
      const bool allow_extra = (len >= 3) || !matcher_->HasExactMatch(span);
      if (allow_extra) {
        matches.clear();
        matcher_->Match1EditExtra(span, &matches);
        for (const auto& m : matches) {
          if (already_in_base(static_cast<uint16_t>(start), m.syllable_id)) {
            continue;
          }
          SyllableDagEdge edge{};
          edge.start = static_cast<uint16_t>(start);
          edge.end = static_cast<uint16_t>(pos);
          edge.syllable_id = m.syllable_id;
          edge.cost_flags = kDagEdge1EditExtra;
          edge.fuzzy_flags = kFuzzyNone;
          edge.edit_pos = static_cast<uint16_t>(start + m.edit_offset);
          out_edges->push_back(edge);
        }
      }
    }
  }

  // Deterministic ordering + deduplicate same (start, syllable_id) preferring adj-sub over omit.
  std::sort(out_edges->begin(), out_edges->end(),
            [](const SyllableDagEdge& a, const SyllableDagEdge& b) {
              if (a.start != b.start) return a.start < b.start;
              if (a.syllable_id != b.syllable_id) return a.syllable_id < b.syllable_id;
              if (a.cost_flags != b.cost_flags) return a.cost_flags < b.cost_flags;
              return a.edit_pos < b.edit_pos;
            });

  size_t write_idx = 0;
  for (size_t i = 0; i < out_edges->size(); ++i) {
    if (write_idx > 0 && (*out_edges)[write_idx - 1].start == (*out_edges)[i].start &&
        (*out_edges)[write_idx - 1].syllable_id == (*out_edges)[i].syllable_id) {
      continue;
    }
    if (write_idx != i) {
      (*out_edges)[write_idx] = (*out_edges)[i];
    }
    ++write_idx;
  }
  out_edges->resize(write_idx);
}

bool SyllableDagCache::HasCompletePath(size_t start_pos) const {
  const size_t n = keys_.size();
  if (start_pos > n) {
    return false;
  }
  if (start_pos == n) {
    return true;
  }
  std::vector<uint8_t> reachable(n + 1, 0);
  reachable[start_pos] = 1;
  for (size_t pos = start_pos + 1; pos <= n; ++pos) {
    if (keys_[pos - 1] == '\'') {
      reachable[pos] = reachable[pos - 1];
      continue;
    }
    for (const auto& edge : layers_[pos]) {
      if (edge.start >= start_pos && reachable[edge.start] != 0) {
        reachable[pos] = 1;
        break;
      }
    }
  }
  return reachable[n] != 0;
}

bool SyllableDagCache::Equals(const SyllableDagCache& other) const noexcept {
  return fuzzy_flags_ == other.fuzzy_flags_ && keys_ == other.keys_ &&
         layers_ == other.layers_;
}

}  // namespace qizi::t9

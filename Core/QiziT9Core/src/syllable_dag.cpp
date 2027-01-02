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

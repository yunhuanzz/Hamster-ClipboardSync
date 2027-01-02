#include "qizi/beam_decoder.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <limits>
#include <queue>
#include <stdexcept>
#include <unordered_set>
#include <utility>

namespace qizi::t9 {

namespace {

inline constexpr size_t kLongCodeBeamThreshold = 15;
inline constexpr uint16_t kSoftBudgetNarrowBeam = 8;
inline constexpr uint16_t kMinHomophonesHardFloor = 8;
inline constexpr size_t kMaxTypoBeamWidth = 24;
inline constexpr size_t kTypoExpandPrevCap = 16;
inline constexpr uint32_t kTypoExpandPostingCap = 6;
inline constexpr uint32_t kTypo1DigitOmitPostingCap = 4;
inline constexpr float k1DigitOmitMinTop1Logp = -3.6f;

inline constexpr size_t kDefaultExactInEdges = 8;
inline constexpr size_t kDefaultTypoInEdges = 4;
inline constexpr size_t kMaxExactNBest = 80;
inline constexpr size_t kMaxTypoNBest = 32;
inline constexpr size_t kMaxExactAStarPops = 4096;
inline constexpr size_t kMaxTypoAStarPops = 1536;

// Hard session cache memory budget (Spec Section I.2: <= 2 MiB per session).
inline constexpr size_t kMemSoftTier1Bytes = 1400u * 1024u;
inline constexpr size_t kMemSoftTier2Bytes = 1750u * 1024u;
inline constexpr size_t kMemHardTierBytes = 1920u * 1024u;

inline constexpr uint32_t kMaxSingleSylDirectPostings = 32;
inline constexpr uint32_t kMaxFallbackSinglePostings = 16;
inline constexpr uint32_t kMaxFallbackFullPostings = 8;
inline constexpr uint32_t kInvalidAStarStep = std::numeric_limits<uint32_t>::max();

inline constexpr uint8_t kNodeFlagSingleExactWord = 1u << 0;
inline constexpr uint8_t kNodeFlagHasFuzzy = 1u << 1;
inline constexpr uint8_t kNodeFlagLastEdgeWasEdit = 1u << 2;
inline constexpr uint8_t kNodeFlagHasEdit = 1u << 3;

inline constexpr float kTypoTop1MarginMultiWord = 1.0f;
inline constexpr float kTypoTop1MarginExactCore = 2.0f;

uint64_t DefaultSteadyClockUs() noexcept {
  const auto now = std::chrono::steady_clock::now().time_since_epoch();
  return static_cast<uint64_t>(
      std::chrono::duration_cast<std::chrono::microseconds>(now).count());
}

float WordSegPenalty(uint16_t char_count) noexcept {
  const uint16_t c = (char_count == 0) ? 1 : char_count;
  return 0.85f + 0.15f * static_cast<float>(c);
}

uint64_t SplitMix64(uint64_t x) noexcept {
  x += 0x9E3779B97F4A7C15ULL;
  x = (x ^ (x >> 30)) * 0xBF58476D1CE4E5B9ULL;
  x = (x ^ (x >> 27)) * 0x94D049BB133111EBULL;
  return x ^ (x >> 31);
}

uint64_t HashKenLmState(const KenLmState& st) noexcept {
  uint64_t h = 0x517CC1B727220A95ULL;
  static_assert(sizeof(st.bytes) == 64, "KenLmState must be 64 bytes");
  for (size_t off = 0; off < 64; off += 8) {
    uint64_t chunk = 0;
    std::memcpy(&chunk, st.bytes.data() + off, sizeof(chunk));
    if (chunk != 0) {
      h ^= SplitMix64(chunk + off);
      h *= 0x100000001B3ULL;
    }
  }
  return h;
}

int CompareKenLmState(const KenLmState& a, const KenLmState& b) noexcept {
  return std::memcmp(a.bytes.data(), b.bytes.data(), a.bytes.size());
}

bool DecodeRelevantConfigChanged(const EngineConfig& a, const EngineConfig& b) noexcept {
  return a.fuzzy_flags != b.fuzzy_flags ||
         a.min_homophones_per_syl != b.min_homophones_per_syl ||
         a.beam_width_short != b.beam_width_short ||
         a.beam_width_long != b.beam_width_long ||
         a.max_syllables_span != b.max_syllables_span ||
         a.typo.enable_1edit_adj_sub != b.typo.enable_1edit_adj_sub ||
         a.typo.enable_1edit_omission != b.typo.enable_1edit_omission ||
         a.typo.min_syllables_per_edit != b.typo.min_syllables_per_edit ||
         a.typo.forbid_consecutive_edits != b.typo.forbid_consecutive_edits ||
         a.weights.w_lm != b.weights.w_lm ||
         a.weights.w_lex != b.weights.w_lex ||
         a.weights.w_user != b.weights.w_user ||
         a.weights.w_word_count_pen != b.weights.w_word_count_pen ||
         a.weights.w_fuzzy_pen != b.weights.w_fuzzy_pen ||
         a.weights.w_1edit_pen != b.weights.w_1edit_pen ||
         a.weights.w_abbrev_pen != b.weights.w_abbrev_pen;
}

}  // namespace

BeamLayerCache::BeamLayerCache(const QDictReader* core_dict,
                               const QDictReader* fallback_dict,
                               const SyllableMatcher* matcher,
                               const KenLmModel* kenlm,
                               EngineConfig config)
    : core_dict_(core_dict),
      fallback_dict_(fallback_dict),
      matcher_(matcher),
      kenlm_(kenlm),
      config_(std::move(config)),
      dag_(matcher, config_.fuzzy_flags) {
  InitLayerZero();
}

uint64_t BeamLayerCache::NowUs() const noexcept {
  if (clock_us_fn_) {
    return clock_us_fn_();
  }
  return DefaultSteadyClockUs();
}

void BeamLayerCache::InitLayerZero() {
  exact_trie_layers_.clear();
  typo_trie_layers_.clear();
  beam_layers_.clear();
  exact_trie_layers_.shrink_to_fit();
  typo_trie_layers_.shrink_to_fit();
  beam_layers_.shrink_to_fit();

  exact_trie_layers_.resize(1);
  typo_trie_layers_.resize(1);
  beam_layers_.resize(1);

  LatticeNode root{};
  if (kenlm_ != nullptr && kenlm_->is_open()) {
    KenLmState st = kenlm_->BeginSentenceState();
    if (!left_context_words_.empty()) {
      st = kenlm_->AdvanceContext(st, left_context_words_);
    }
    root.lm_state = st;
  }
  root.state_hash = HashKenLmState(root.lm_state);
  root.g_best = 0.0f;
  beam_layers_[0].exact_beam.push_back(root);
}

void BeamLayerCache::SetConfig(const EngineConfig& config) {
  const bool need_rebuild = DecodeRelevantConfigChanged(config_, config);
  config_ = config;
  dag_.SetFuzzyFlags(config_.fuzzy_flags);
  if (need_rebuild && dag_.length() > 0) {
    const std::string saved_keys(dag_.keys());
    RebuildFull(saved_keys);
  }
}

void BeamLayerCache::SetLeftContextWords(std::vector<std::string> left_context_words) {
  if (left_context_words == left_context_words_) {
    return;
  }
  left_context_words_ = std::move(left_context_words);
  if (dag_.length() == 0) {
    InitLayerZero();
  } else {
    const std::string saved_keys(dag_.keys());
    RebuildFull(saved_keys);
  }
}

void BeamLayerCache::SetSyllableLocks(std::vector<ActiveSyllableLock> locks) {
  if (locks == syllable_locks_) {
    return;
  }
  syllable_locks_ = std::move(locks);
  if (dag_.length() > 0) {
    const std::string saved_keys(dag_.keys());
    RebuildFull(saved_keys);
  }
}

void BeamLayerCache::SetUserScoreFn(UserScoreFn fn) {
  user_score_fn_ = std::move(fn);
}

void BeamLayerCache::SetClockForTesting(ClockUsFn clock_fn) {
  clock_us_fn_ = std::move(clock_fn);
}

uint16_t BeamLayerCache::EffectiveBeamWidthForPos(size_t pos,
                                                  bool soft_budget_hit) const noexcept {
  const uint16_t base =
      (pos < kLongCodeBeamThreshold) ? config_.beam_width_short : config_.beam_width_long;
  const uint16_t clamped_base = std::max<uint16_t>(1, base);
  if (soft_budget_hit) {
    return std::min<uint16_t>(clamped_base, kSoftBudgetNarrowBeam);
  }
  return clamped_base;
}

size_t BeamLayerCache::EstimatedMemoryBytes() const noexcept {
  size_t bytes = sizeof(*this);
  bytes += dag_.keys().size();
  const size_t dag_layers = dag_.layer_count();
  bytes += dag_layers * sizeof(std::vector<SyllableDagEdge>);
  for (size_t i = 0; i < dag_layers; ++i) {
    bytes += dag_.Layer(i).capacity() * sizeof(SyllableDagEdge);
  }
  bytes += exact_trie_layers_.capacity() * sizeof(std::vector<TriePrefixState>);
  for (const auto& v : exact_trie_layers_) {
    bytes += v.capacity() * sizeof(TriePrefixState);
  }
  bytes += typo_trie_layers_.capacity() * sizeof(std::vector<TriePrefixState>);
  for (const auto& v : typo_trie_layers_) {
    bytes += v.capacity() * sizeof(TriePrefixState);
  }
  bytes += beam_layers_.capacity() * sizeof(BeamLayer);
  for (const auto& l : beam_layers_) {
    bytes += l.exact_beam.capacity() * sizeof(LatticeNode);
    bytes += l.typo_beam.capacity() * sizeof(LatticeNode);
    bytes += l.exact_edges.capacity() * sizeof(LatticeEdge);
    bytes += l.typo_edges.capacity() * sizeof(LatticeEdge);
    bytes += l.arcs.capacity() * sizeof(LatticeArcMeta);
  }
  return bytes;
}

bool BeamLayerCache::EdgeAllowedByLocks(const SyllableDagEdge& edge) const noexcept {
  for (const auto& lock : syllable_locks_) {
    const bool overlaps = (edge.start < lock.digit_end) && (edge.end > lock.digit_start);
    if (!overlaps) {
      continue;
    }
    if (edge.start != lock.digit_start || edge.end != lock.digit_end ||
        edge.syllable_id != lock.syllable_id) {
      return false;
    }
  }
  return true;
}

bool BeamLayerCache::CheckBudget(uint64_t start_us,
                                 bool* hit_soft,
                                 bool* hit_hard) const noexcept {
  const uint64_t now = NowUs();
  const uint64_t elapsed = (now >= start_us) ? (now - start_us) : 0;
  if (config_.hard_cutoff_us > 0 && elapsed >= config_.hard_cutoff_us) {
    *hit_soft = true;
    *hit_hard = true;
    return false;
  }
  if (config_.soft_budget_us > 0 && elapsed >= config_.soft_budget_us) {
    *hit_soft = true;
  }
  return true;
}

std::string BeamLayerCache::FormatSyllablePinyin(const uint16_t* sids, size_t count) const {
  std::string out;
  if (matcher_ == nullptr || count == 0) {
    return out;
  }
  out.reserve(count * 5);
  for (size_t i = 0; i < count; ++i) {
    if (i > 0) {
      out.push_back('\'');
    }
    const SyllableMeta* meta = matcher_->GetMeta(sids[i]);
    if (meta != nullptr) {
      out.append(meta->pinyin, meta->t9_len);
    }
  }
  return out;
}

void BeamLayerCache::AppendWordArcsForEdges(size_t pos,
                                            const std::vector<SyllableDagEdge>& edges,
                                            bool is_1edit_pass,
                                            std::vector<TriePrefixState>* out_exact_trie,
                                            std::vector<TriePrefixState>* out_typo_trie,
                                            std::vector<LatticeArcMeta>* out_arcs,
                                            uint64_t start_us,
                                            bool* hit_soft,
                                            bool* hit_hard) const {
  if (core_dict_ == nullptr || !core_dict_->is_open()) {
    return;
  }
  const uint16_t max_span = std::min<uint16_t>(
      static_cast<uint16_t>(8), std::max<uint16_t>(1, config_.max_syllables_span));
  const auto* trie_nodes = core_dict_->trie_nodes();

  size_t check_counter = 0;
  for (const auto& edge : edges) {
    if ((++check_counter & 7u) == 0u) {
      if (!CheckBudget(start_us, hit_soft, hit_hard)) {
        return;
      }
      if (is_1edit_pass && *hit_soft) {
        return;
      }
    }
    if (!EdgeAllowedByLocks(edge)) {
      continue;
    }

    const uint8_t edge_fuzzy = edge.is_fuzzy() ? 1u : 0u;
    const uint8_t edge_edit = edge.is_1edit() ? 1u : 0u;
    const uint8_t edge_1digit_omit =
        (edge.is_1edit_omit() && (edge.end - edge.start == 1)) ? 1u : 0u;

    // 1. Start a new 1-syllable word from Trie root (node 0).
    const uint32_t root_child = core_dict_->FindChild(0, edge.syllable_id);
    if (root_child != kInvalidTrieNode) {
      const TrieNode& node = trie_nodes[root_child];
      bool allow_1digit_omit_syl = true;
      if (edge_1digit_omit != 0u) {
        // Only admit high-frequency 2-key syllables on 1-digit omit_1 so rare 2-key syllables
        // (e.g. lo/fo/ca/yo) do not cause fan-out or typo_trie latency blowup.
        const WordEntry* top1 =
            (node.posting_count > 0) ? core_dict_->GetPosting(node.posting_start) : nullptr;
        allow_1digit_omit_syl =
            (top1 != nullptr) && (DecodeLogpQ8(top1->logp_q8) >= k1DigitOmitMinTop1Logp);
      }
      if (node.posting_count > 0 && allow_1digit_omit_syl) {
        LatticeArcMeta arc{};
        arc.trie_node = root_child;
        arc.word_start = edge.start;
        arc.word_end = static_cast<uint16_t>(pos);
        arc.syllable_count = 1;
        arc.fuzzy_count = edge_fuzzy;
        arc.edit_count = edge_edit;
        arc.flags = edge_1digit_omit;
        arc.first_edit_pos = edge.edit_pos;
        arc.last_edit_pos = edge.edit_pos;
        arc.syllable_ids[0] = edge.syllable_id;
        out_arcs->push_back(arc);
      }
      if (node.child_count > 0 && max_span > 1 && allow_1digit_omit_syl) {
        TriePrefixState st{};
        st.word_start = edge.start;
        st.trie_node = root_child;
        st.syllable_count = 1;
        st.fuzzy_count = edge_fuzzy;
        st.edit_count = edge_edit;
        st.flags = edge_1digit_omit;
        st.first_edit_pos = edge.edit_pos;
        st.last_edit_pos = edge.edit_pos;
        st.syllable_ids[0] = edge.syllable_id;
        if (edge_edit == 0) {
          out_exact_trie->push_back(st);
        } else {
          out_typo_trie->push_back(st);
        }
      }
    }

    // 2. Extend existing exact Trie prefix states from edge.start.
    for (const auto& prev : exact_trie_layers_[edge.start]) {
      if (prev.syllable_count >= max_span) {
        continue;
      }
      const uint32_t child = core_dict_->FindChild(prev.trie_node, edge.syllable_id);
      if (child == kInvalidTrieNode) {
        continue;
      }
      const TrieNode& node = trie_nodes[child];
      const uint8_t new_syls = static_cast<uint8_t>(prev.syllable_count + 1);
      const uint8_t new_fuzzy = static_cast<uint8_t>(prev.fuzzy_count + edge_fuzzy);
      const uint8_t new_edits = edge_edit;  // prev.edit_count == 0

      if (node.posting_count > 0) {
        LatticeArcMeta arc{};
        arc.trie_node = child;
        arc.word_start = prev.word_start;
        arc.word_end = static_cast<uint16_t>(pos);
        arc.syllable_count = new_syls;
        arc.fuzzy_count = new_fuzzy;
        arc.edit_count = new_edits;
        arc.flags = edge_1digit_omit;
        arc.first_edit_pos = edge.edit_pos;
        arc.last_edit_pos = edge.edit_pos;
        for (uint8_t k = 0; k < prev.syllable_count; ++k) {
          arc.syllable_ids[k] = prev.syllable_ids[k];
        }
        arc.syllable_ids[prev.syllable_count] = edge.syllable_id;
        out_arcs->push_back(arc);
      }
      if (node.child_count > 0 && new_syls < max_span) {
        TriePrefixState st = prev;
        st.trie_node = child;
        st.syllable_count = new_syls;
        st.fuzzy_count = new_fuzzy;
        st.edit_count = new_edits;
        st.flags = static_cast<uint8_t>(prev.flags | edge_1digit_omit);
        if (edge_edit > 0) {
          st.first_edit_pos = edge.edit_pos;
          st.last_edit_pos = edge.edit_pos;
        }
        st.syllable_ids[prev.syllable_count] = edge.syllable_id;
        if (new_edits == 0) {
          out_exact_trie->push_back(st);
        } else {
          out_typo_trie->push_back(st);
        }
      }
    }

    // 3. Extend existing 1-edit Trie prefix states from edge.start using ONLY 0-edit edges
    //    (a single word spanning <= 6 syllables contains at most 1 edit).
    if (!is_1edit_pass && !(*hit_soft)) {
      for (const auto& prev : typo_trie_layers_[edge.start]) {
        if (prev.syllable_count >= max_span) {
          continue;
        }
        const uint32_t child = core_dict_->FindChild(prev.trie_node, edge.syllable_id);
        if (child == kInvalidTrieNode) {
          continue;
        }
        const TrieNode& node = trie_nodes[child];
        const uint8_t new_syls = static_cast<uint8_t>(prev.syllable_count + 1);
        const uint8_t new_fuzzy = static_cast<uint8_t>(prev.fuzzy_count + edge_fuzzy);

        if (node.posting_count > 0) {
          LatticeArcMeta arc{};
          arc.trie_node = child;
          arc.word_start = prev.word_start;
          arc.word_end = static_cast<uint16_t>(pos);
          arc.syllable_count = new_syls;
          arc.fuzzy_count = new_fuzzy;
          arc.edit_count = prev.edit_count;
          arc.flags = prev.flags;
          arc.first_edit_pos = prev.first_edit_pos;
          arc.last_edit_pos = prev.last_edit_pos;
          for (uint8_t k = 0; k < prev.syllable_count; ++k) {
            arc.syllable_ids[k] = prev.syllable_ids[k];
          }
          arc.syllable_ids[prev.syllable_count] = edge.syllable_id;
          out_arcs->push_back(arc);
        }
        if (node.child_count > 0 && new_syls < max_span) {
          TriePrefixState st = prev;
          st.trie_node = child;
          st.syllable_count = new_syls;
          st.fuzzy_count = new_fuzzy;
          st.syllable_ids[prev.syllable_count] = edge.syllable_id;
          out_typo_trie->push_back(st);
        }
      }
    }
  }
}

void BeamLayerCache::ExpandLayer(size_t pos,
                                 uint64_t start_us,
                                 bool* hit_soft,
                                 bool* hit_hard) {
  auto& exact_trie = exact_trie_layers_[pos];
  auto& typo_trie = typo_trie_layers_[pos];
  auto& layer = beam_layers_[pos];
  exact_trie.clear();
  typo_trie.clear();
  layer.exact_beam.clear();
  layer.typo_beam.clear();
  layer.exact_edges.clear();
  layer.typo_edges.clear();
  layer.arcs.clear();

  ++stats_.layers_computed;

  if (pos == 0 || pos > dag_.length()) {
    return;
  }

  // Separator boundary '\'' carries Lattice & multi-syllable Trie frontier across the apostrophe
  // while Syllables themselves remain strictly forbidden from crossing '\''.
  if (dag_.keys()[pos - 1] == '\'') {
    exact_trie = exact_trie_layers_[pos - 1];
    typo_trie = typo_trie_layers_[pos - 1];
    const auto& prev_layer = beam_layers_[pos - 1];
    layer.exact_beam.reserve(prev_layer.exact_beam.size());
    layer.exact_edges.reserve(prev_layer.exact_beam.size());
    for (size_t i = 0; i < prev_layer.exact_beam.size(); ++i) {
      LatticeNode node = prev_layer.exact_beam[i];
      node.edge_begin = static_cast<uint32_t>(layer.exact_edges.size());
      node.edge_count = 1;
      layer.exact_beam.push_back(node);
      LatticeEdge edge{};
      edge.prev_node_and_lane = LatticeEdge::PackPrev(static_cast<uint16_t>(i), false);
      edge.arc_idx = kSeparatorArcIdx;
      edge.posting_index = kSeparatorPostingIdx;
      layer.exact_edges.push_back(edge);
    }
    layer.typo_beam.reserve(prev_layer.typo_beam.size());
    layer.typo_edges.reserve(prev_layer.typo_beam.size());
    for (size_t i = 0; i < prev_layer.typo_beam.size(); ++i) {
      LatticeNode node = prev_layer.typo_beam[i];
      node.edge_begin = static_cast<uint32_t>(layer.typo_edges.size());
      node.edge_count = 1;
      layer.typo_beam.push_back(node);
      LatticeEdge edge{};
      edge.prev_node_and_lane = LatticeEdge::PackPrev(static_cast<uint16_t>(i), true);
      edge.arc_idx = kSeparatorArcIdx;
      edge.posting_index = kSeparatorPostingIdx;
      layer.typo_edges.push_back(edge);
    }
    return;
  }

  if (core_dict_ == nullptr || !core_dict_->is_open()) {
    return;
  }

  if (!CheckBudget(start_us, hit_soft, hit_hard)) {
    return;
  }

  std::vector<LatticeArcMeta> exact_arcs;
  std::vector<LatticeArcMeta> typo_arcs;
  exact_arcs.reserve(64);
  typo_arcs.reserve(64);

  // Pass 1: 0-edit (exact + active fuzzy) DAG edges -> Core Dict Trie transitions.
  AppendWordArcsForEdges(pos, dag_.Layer(pos), /*is_1edit_pass=*/false, &exact_trie, &typo_trie,
                         &exact_arcs, start_us, hit_soft, hit_hard);
  if (*hit_hard) {
    return;
  }

  // Move any 1-edit arcs created by extending typo_trie_layers_ with 0-edit edges into typo_arcs.
  {
    size_t write_idx = 0;
    for (size_t i = 0; i < exact_arcs.size(); ++i) {
      if (exact_arcs[i].edit_count > 0) {
        typo_arcs.push_back(exact_arcs[i]);
      } else {
        if (write_idx != i) {
          exact_arcs[write_idx] = exact_arcs[i];
        }
        ++write_idx;
      }
    }
    exact_arcs.resize(write_idx);
  }

  // Pass 2: 3x3 T9 1-edit adjacent-key sub & omission & extra-key deletion.
  const bool want_1edit =
      !(*hit_soft) && (config_.typo.enable_1edit_adj_sub || config_.typo.enable_1edit_omission);
  if (want_1edit) {
    std::vector<SyllableDagEdge> edit_edges;
    dag_.Collect1EditEdges(pos, config_.typo.enable_1edit_adj_sub,
                           config_.typo.enable_1edit_omission, &edit_edges);
    if (!edit_edges.empty()) {
      AppendWordArcsForEdges(pos, edit_edges, /*is_1edit_pass=*/true, &exact_trie, &typo_trie,
                             &typo_arcs, start_us, hit_soft, hit_hard);
      if (*hit_hard) {
        return;
      }
    }
  }

  auto dedup_arcs = [](std::vector<LatticeArcMeta>* arcs) {
    std::sort(arcs->begin(), arcs->end(), [](const LatticeArcMeta& a, const LatticeArcMeta& b) {
      if (a.word_start != b.word_start) return a.word_start < b.word_start;
      if (a.trie_node != b.trie_node) return a.trie_node < b.trie_node;
      if (a.edit_count != b.edit_count) return a.edit_count < b.edit_count;
      if (a.fuzzy_count != b.fuzzy_count) return a.fuzzy_count < b.fuzzy_count;
      if (a.flags != b.flags) return a.flags < b.flags;
      return a.first_edit_pos < b.first_edit_pos;
    });
    size_t w = 0;
    for (size_t i = 0; i < arcs->size(); ++i) {
      if (w > 0 && (*arcs)[w - 1].word_start == (*arcs)[i].word_start &&
          (*arcs)[w - 1].trie_node == (*arcs)[i].trie_node) {
        continue;
      }
      if (w != i) {
        (*arcs)[w] = (*arcs)[i];
      }
      ++w;
    }
    arcs->resize(w);
  };
  dedup_arcs(&exact_arcs);
  dedup_arcs(&typo_arcs);

  auto dedup_trie = [](std::vector<TriePrefixState>* states) {
    std::sort(states->begin(), states->end(),
              [](const TriePrefixState& a, const TriePrefixState& b) {
                if (a.word_start != b.word_start) return a.word_start < b.word_start;
                if (a.trie_node != b.trie_node) return a.trie_node < b.trie_node;
                if (a.edit_count != b.edit_count) return a.edit_count < b.edit_count;
                return a.fuzzy_count < b.fuzzy_count;
              });
    size_t w = 0;
    for (size_t i = 0; i < states->size(); ++i) {
      if (w > 0 && (*states)[w - 1].word_start == (*states)[i].word_start &&
          (*states)[w - 1].trie_node == (*states)[i].trie_node) {
        continue;
      }
      if (w != i) {
        (*states)[w] = (*states)[i];
      }
      ++w;
    }
    states->resize(w);
    states->shrink_to_fit();
  };
  dedup_trie(&exact_trie);
  dedup_trie(&typo_trie);

  // Store combined arcs in layer.arcs: [0, exact_arc_count) = exact, [exact_arc_count, total) = typo.
  const size_t exact_arc_count = std::min<size_t>(exact_arcs.size(), kSeparatorArcIdx);
  const size_t typo_arc_count =
      std::min<size_t>(typo_arcs.size(), kSeparatorArcIdx - exact_arc_count);
  layer.arcs.reserve(exact_arc_count + typo_arc_count);
  for (size_t i = 0; i < exact_arc_count; ++i) {
    layer.arcs.push_back(exact_arcs[i]);
  }
  for (size_t i = 0; i < typo_arc_count; ++i) {
    layer.arcs.push_back(typo_arcs[i]);
  }

  const uint32_t single_syl_homophones =
      std::max<uint32_t>(kMinHomophonesHardFloor, config_.min_homophones_per_syl);
  const uint32_t multi_syl_top_k =
      std::max<uint32_t>(kMinHomophonesHardFloor, config_.min_homophones_per_syl);
  const RankerWeights& w = config_.weights;
  const uint16_t min_syl_per_edit =
      std::max<uint16_t>(1, static_cast<uint16_t>(config_.typo.min_syllables_per_edit));

  // Enforce per-session <= 2 MiB hard memory cap dynamically when inputs are very long.
  const size_t current_mem_bytes = EstimatedMemoryBytes();
  size_t max_exact_in_edges = kDefaultExactInEdges;
  size_t max_typo_in_edges = kDefaultTypoInEdges;
  uint16_t active_beam_width = EffectiveBeamWidthForPos(pos, *hit_soft);
  size_t max_typo_width = std::min<size_t>(active_beam_width, kMaxTypoBeamWidth);
  if (current_mem_bytes >= kMemHardTierBytes) {
    max_exact_in_edges = 1;
    max_typo_in_edges = 0;
    active_beam_width = std::min<uint16_t>(active_beam_width, 8);
    max_typo_width = 0;
  } else if (current_mem_bytes >= kMemSoftTier2Bytes) {
    max_exact_in_edges = 2;
    max_typo_in_edges = 1;
    active_beam_width = std::min<uint16_t>(active_beam_width, 24);
    max_typo_width = std::min<size_t>(max_typo_width, 8);
  } else if (current_mem_bytes >= kMemSoftTier1Bytes) {
    max_exact_in_edges = 4;
    max_typo_in_edges = 2;
  }

  struct PendingTransition {
    uint64_t state_hash = 0;
    KenLmState next_lm{};
    float cand_g = 0.0f;
    float edge_score = 0.0f;
    float step_lm = 0.0f;
    float step_user = 0.0f;
    uint32_t posting_index = 0;
    uint16_t prev_node_and_lane = 0;
    uint16_t arc_idx = 0;
    uint16_t new_syls = 0;
    uint16_t new_last_edit_pos = 0;
    uint8_t key_flags = 0;   // part of Viterbi recombination key
    uint8_t node_flags = 0;  // LatticeNode::flags
    uint8_t edit_count = 0;
  };

  std::vector<PendingTransition> exact_trans;
  std::vector<PendingTransition> typo_trans;
  exact_trans.reserve(256);
  typo_trans.reserve(256);

  auto expand_arc = [&](const std::vector<LatticeNode>& prev_nodes,
                        bool prev_is_typo,
                        uint16_t arc_idx,
                        std::vector<PendingTransition>* out_trans,
                        bool is_typo_target) {
    if (prev_nodes.empty()) {
      return;
    }
    const LatticeArcMeta& arc = layer.arcs[arc_idx];
    const PostingRange range = core_dict_->NodePostings(arc.trie_node);
    const uint32_t base_limit = (arc.syllable_count == 1) ? single_syl_homophones : multi_syl_top_k;
    uint32_t limit = base_limit;
    if (is_typo_target) {
      const uint32_t cap =
          (arc.is_1digit_omit() && arc.syllable_count == 1) ? kTypo1DigitOmitPostingCap
                                                            : kTypoExpandPostingCap;
      limit = std::min(base_limit, cap);
    }
    const WordEntrySlice postings = core_dict_->SlicePostings(range, limit);
    if (postings.empty()) {
      return;
    }

    const size_t prev_limit =
        is_typo_target ? std::min(prev_nodes.size(), kTypoExpandPrevCap) : prev_nodes.size();
    size_t inner_checks = 0;

    for (size_t pi = 0; pi < prev_limit; ++pi) {
      const LatticeNode& prev = prev_nodes[pi];
      if ((++inner_checks & 3u) == 0u) {
        if (!CheckBudget(start_us, hit_soft, hit_hard)) {
          return;
        }
        if (is_typo_target && *hit_soft) {
          return;
        }
      }

      const uint16_t new_syls = static_cast<uint16_t>(prev.best_syllable_count + arc.syllable_count);
      const uint8_t new_edits = static_cast<uint8_t>(prev.edit_count + arc.edit_count);

      if (new_edits > 0) {
        // Hard Constraint 1: edits <= max(1, syl / min_syl_per_edit).
        const uint16_t max_allowed_edits =
            std::max<uint16_t>(1, static_cast<uint16_t>(new_syls / min_syl_per_edit));
        if (new_edits > max_allowed_edits) {
          continue;
        }
        // Hard Constraint 2: forbid consecutive-key 1-edit tolerance.
        if (config_.typo.forbid_consecutive_edits && prev.has_edit() && arc.edit_count > 0) {
          if (arc.first_edit_pos <= prev.best_last_edit_pos + 1) {
            continue;
          }
        }
      }

      const bool is_single_exact_word =
          (!is_typo_target && arc.word_start == 0 && !prev_is_typo && arc.fuzzy_count == 0 &&
           arc.edit_count == 0);
      const bool has_fuzzy = prev.has_fuzzy() || (arc.fuzzy_count > 0);
      const bool last_edge_was_edit = (arc.edit_count > 0);
      const bool has_edit = prev.has_edit() || last_edge_was_edit;
      const uint16_t new_last_edit_pos = last_edge_was_edit ? arc.last_edit_pos : prev.best_last_edit_pos;

      uint8_t node_flags = 0;
      if (is_single_exact_word) node_flags |= kNodeFlagSingleExactWord;
      if (has_fuzzy) node_flags |= kNodeFlagHasFuzzy;
      if (last_edge_was_edit) node_flags |= kNodeFlagLastEdgeWasEdit;
      if (has_edit) node_flags |= kNodeFlagHasEdit;

      // Exact recombination key:
      // - Exact lane: (KenLmState, is_single_exact_word, has_fuzzy)
      // - Typo lane:  (KenLmState, edits_used, last_edge_was_edit)
      const uint8_t key_flags =
          is_typo_target
              ? static_cast<uint8_t>((new_edits & 0x0Fu) | (last_edge_was_edit ? 0x10u : 0u))
              : static_cast<uint8_t>((is_single_exact_word ? 1u : 0u) | (has_fuzzy ? 2u : 0u));

      const uint16_t packed_prev = LatticeEdge::PackPrev(static_cast<uint16_t>(pi), prev_is_typo);
      const float arc_penalties =
          w.w_fuzzy_pen * static_cast<float>(arc.fuzzy_count) +
          w.w_1edit_pen * static_cast<float>(arc.edit_count);

      for (uint32_t j = 0; j < postings.size; ++j) {
        const WordEntry& entry = postings[j];
        const std::string_view word_text = core_dict_->GetWordText(entry);
        if (word_text.empty()) {
          continue;
        }
        const float logp_lex = DecodeLogpQ8(entry.logp_q8);
        const uint16_t w_chars = UnpackCharCount(entry.meta);
        const float step_seg = WordSegPenalty(w_chars);

        KenLmState next_lm = prev.lm_state;
        const float step_lm = (kenlm_ != nullptr && kenlm_->is_open())
                                  ? kenlm_->Score(prev.lm_state, word_text, &next_lm)
                                  : 0.0f;
        const float step_user = user_score_fn_
                                    ? user_score_fn_(arc.syllable_ids, arc.syllable_count, word_text)
                                    : 0.0f;

        const float edge_score =
            w.w_lm * step_lm +
            w.w_lex * logp_lex +
            w.w_user * step_user -
            w.w_word_count_pen * step_seg -
            arc_penalties;

        PendingTransition tr{};
        tr.state_hash = HashKenLmState(next_lm);
        tr.next_lm = next_lm;
        tr.cand_g = prev.g_best + edge_score;
        tr.edge_score = edge_score;
        tr.step_lm = step_lm;
        tr.step_user = step_user;
        tr.posting_index = range.start + j;
        tr.prev_node_and_lane = packed_prev;
        tr.arc_idx = arc_idx;
        tr.new_syls = new_syls;
        tr.new_last_edit_pos = new_last_edit_pos;
        tr.key_flags = key_flags;
        tr.node_flags = node_flags;
        tr.edit_count = new_edits;
        out_trans->push_back(tr);
      }
    }
  };

  auto recombine_and_store = [](std::vector<PendingTransition>* trans,
                                size_t max_nodes,
                                size_t max_in_edges,
                                std::vector<LatticeNode>* out_nodes,
                                std::vector<LatticeEdge>* out_edges) {
    out_nodes->clear();
    out_edges->clear();
    if (trans->empty() || max_nodes == 0 || max_in_edges == 0) {
      return;
    }

    // Group transitions by exact Viterbi state key (state_hash, key_flags, next_lm),
    // sorting within each group by cand_g descending for exact g_best & top incoming edges.
    std::sort(trans->begin(), trans->end(),
              [](const PendingTransition& a, const PendingTransition& b) {
                if (a.state_hash != b.state_hash) return a.state_hash < b.state_hash;
                if (a.key_flags != b.key_flags) return a.key_flags < b.key_flags;
                const int cmp = CompareKenLmState(a.next_lm, b.next_lm);
                if (cmp != 0) return cmp < 0;
                if (a.cand_g != b.cand_g) return a.cand_g > b.cand_g;
                if (a.posting_index != b.posting_index) return a.posting_index < b.posting_index;
                if (a.prev_node_and_lane != b.prev_node_and_lane) {
                  return a.prev_node_and_lane < b.prev_node_and_lane;
                }
                return a.arc_idx < b.arc_idx;
              });

    struct StateRun {
      size_t begin = 0;
      size_t end = 0;
      float g_best = 0.0f;
      uint64_t state_hash = 0;
      uint8_t key_flags = 0;
      uint32_t best_posting = 0;
    };

    std::vector<StateRun> runs;
    runs.reserve(std::min<size_t>(trans->size(), max_nodes * 4));
    size_t i = 0;
    while (i < trans->size()) {
      size_t j = i + 1;
      const auto& head = (*trans)[i];
      while (j < trans->size() && (*trans)[j].state_hash == head.state_hash &&
             (*trans)[j].key_flags == head.key_flags &&
             CompareKenLmState((*trans)[j].next_lm, head.next_lm) == 0) {
        ++j;
      }
      runs.push_back(StateRun{i, j, head.cand_g, head.state_hash, head.key_flags,
                              head.posting_index});
      i = j;
    }

    auto run_better = [](const StateRun& a, const StateRun& b) {
      if (a.g_best != b.g_best) return a.g_best > b.g_best;
      if (a.key_flags != b.key_flags) return a.key_flags < b.key_flags;
      if (a.best_posting != b.best_posting) return a.best_posting < b.best_posting;
      return a.state_hash < b.state_hash;
    };

    const size_t keep_nodes = std::min(runs.size(), max_nodes);
    if (keep_nodes < runs.size()) {
      std::partial_sort(runs.begin(), runs.begin() + static_cast<std::ptrdiff_t>(keep_nodes),
                        runs.end(), run_better);
      runs.resize(keep_nodes);
    } else {
      std::sort(runs.begin(), runs.end(), run_better);
    }

    size_t total_edges_est = 0;
    for (const auto& run : runs) {
      total_edges_est += std::min(run.end - run.begin, max_in_edges);
    }
    out_nodes->reserve(keep_nodes);
    out_edges->reserve(total_edges_est);

    for (const auto& run : runs) {
      const auto& best = (*trans)[run.begin];
      LatticeNode node{};
      node.lm_state = best.next_lm;
      node.state_hash = best.state_hash;
      node.g_best = best.cand_g;
      node.edge_begin = static_cast<uint32_t>(out_edges->size());
      node.best_syllable_count = best.new_syls;
      node.best_last_edit_pos = best.new_last_edit_pos;
      node.edit_count = best.edit_count;
      node.flags = best.node_flags;

      uint16_t added = 0;
      for (size_t k = run.begin; k < run.end && added < max_in_edges; ++k) {
        const auto& tr = (*trans)[k];
        bool dup = false;
        for (size_t e = node.edge_begin; e < out_edges->size(); ++e) {
          const auto& ex = (*out_edges)[e];
          if (ex.prev_node_and_lane == tr.prev_node_and_lane && ex.arc_idx == tr.arc_idx &&
              ex.posting_index == tr.posting_index) {
            dup = true;
            break;
          }
        }
        if (dup) {
          continue;
        }
        LatticeEdge edge{};
        edge.prev_node_and_lane = tr.prev_node_and_lane;
        edge.arc_idx = tr.arc_idx;
        edge.posting_index = tr.posting_index;
        edge.edge_score = tr.edge_score;
        edge.step_lm = tr.step_lm;
        edge.step_user = tr.step_user;
        out_edges->push_back(edge);
        ++added;
      }
      node.edge_count = added;
      out_nodes->push_back(node);
    }
  };

  // Lane A: exact_beam[prev] + 0-edit arc -> exact_beam[pos] (100% isolated from 1-edit noise).
  for (size_t ai = 0; ai < exact_arc_count; ++ai) {
    if (!CheckBudget(start_us, hit_soft, hit_hard)) {
      break;
    }
    const auto& arc = layer.arcs[ai];
    expand_arc(beam_layers_[arc.word_start].exact_beam, /*prev_is_typo=*/false,
               static_cast<uint16_t>(ai), &exact_trans, /*is_typo_target=*/false);
    if (*hit_hard) {
      break;
    }
  }

  // Lane B: typo_beam[pos] (only when 1-edit is enabled, memory allows, and soft budget NOT tripped).
  if (!(*hit_hard) && want_1edit && !(*hit_soft) && max_typo_width > 0 && max_typo_in_edges > 0) {
    // B1: exact_beam[prev] + 1-edit arc -> typo_beam[pos]
    for (size_t ti = 0; ti < typo_arc_count; ++ti) {
      if (!CheckBudget(start_us, hit_soft, hit_hard) || *hit_soft) {
        break;
      }
      const uint16_t arc_idx = static_cast<uint16_t>(exact_arc_count + ti);
      const auto& arc = layer.arcs[arc_idx];
      expand_arc(beam_layers_[arc.word_start].exact_beam, /*prev_is_typo=*/false,
                 arc_idx, &typo_trans, /*is_typo_target=*/true);
    }
    // B2: typo_beam[prev] + 0-edit arc -> typo_beam[pos]
    if (!(*hit_hard) && !(*hit_soft)) {
      for (size_t ai = 0; ai < exact_arc_count; ++ai) {
        if (!CheckBudget(start_us, hit_soft, hit_hard) || *hit_soft) {
          break;
        }
        const auto& arc = layer.arcs[ai];
        expand_arc(beam_layers_[arc.word_start].typo_beam, /*prev_is_typo=*/true,
                   static_cast<uint16_t>(ai), &typo_trans, /*is_typo_target=*/true);
      }
    }
    // B3: typo_beam[prev] + 1-edit arc -> typo_beam[pos] (only when multi-edit is feasible)
    if (!(*hit_hard) && !(*hit_soft) && pos >= static_cast<size_t>(min_syl_per_edit) * 3) {
      for (size_t ti = 0; ti < typo_arc_count; ++ti) {
        if (!CheckBudget(start_us, hit_soft, hit_hard) || *hit_soft) {
          break;
        }
        const uint16_t arc_idx = static_cast<uint16_t>(exact_arc_count + ti);
        const auto& arc = layer.arcs[arc_idx];
        expand_arc(beam_layers_[arc.word_start].typo_beam, /*prev_is_typo=*/true,
                   arc_idx, &typo_trans, /*is_typo_target=*/true);
      }
    }
  }

  // Re-evaluate narrowed width in case soft budget tripped during expansion.
  active_beam_width = std::min(active_beam_width, EffectiveBeamWidthForPos(pos, *hit_soft));
  recombine_and_store(&exact_trans, active_beam_width, max_exact_in_edges,
                      &layer.exact_beam, &layer.exact_edges);

  if (!(*hit_soft) && want_1edit && max_typo_width > 0 && max_typo_in_edges > 0) {
    const size_t typo_width = std::min<size_t>(active_beam_width, max_typo_width);
    recombine_and_store(&typo_trans, typo_width, max_typo_in_edges,
                        &layer.typo_beam, &layer.typo_edges);
  }
}

void BeamLayerCache::SynthesizeGreedyCutoffLayer(size_t target_pos) {
  if (target_pos == 0 || target_pos >= beam_layers_.size()) {
    return;
  }
  if (!beam_layers_[target_pos].exact_beam.empty() ||
      !beam_layers_[target_pos].typo_beam.empty()) {
    return;
  }
  size_t best_pos = 0;
  for (size_t p = target_pos; p > 0; --p) {
    if (!beam_layers_[p - 1].exact_beam.empty()) {
      best_pos = p - 1;
      break;
    }
  }
  if (beam_layers_[best_pos].exact_beam.empty() || core_dict_ == nullptr || !core_dict_->is_open()) {
    return;
  }

  size_t p = best_pos;
  uint16_t cur_node_idx = 0;
  const RankerWeights& w = config_.weights;
  while (p < target_pos) {
    if (dag_.keys()[p] == '\'') {
      const size_t next_p = p + 1;
      auto& dst = beam_layers_[next_p];
      if (dst.exact_beam.empty()) {
        LatticeNode node = beam_layers_[p].exact_beam[cur_node_idx];
        node.edge_begin = static_cast<uint32_t>(dst.exact_edges.size());
        node.edge_count = 1;
        dst.exact_beam.push_back(node);
        LatticeEdge edge{};
        edge.prev_node_and_lane = LatticeEdge::PackPrev(cur_node_idx, false);
        edge.arc_idx = kSeparatorArcIdx;
        edge.posting_index = kSeparatorPostingIdx;
        dst.exact_edges.push_back(edge);
        cur_node_idx = 0;
      }
      p = next_p;
      continue;
    }

    bool advanced = false;
    const size_t max_end = std::min(target_pos, p + kMaxSyllableLen);
    for (size_t end = max_end; end > p; --end) {
      for (const auto& edge : dag_.Layer(end)) {
        if (edge.start != p || edge.is_fuzzy() || !EdgeAllowedByLocks(edge)) {
          continue;
        }
        const uint32_t node_idx_trie = core_dict_->FindChild(0, edge.syllable_id);
        if (node_idx_trie == kInvalidTrieNode) {
          continue;
        }
        const PostingRange range = core_dict_->NodePostings(node_idx_trie);
        const WordEntrySlice slice = core_dict_->SlicePostings(range, 1);
        if (slice.empty()) {
          continue;
        }
        const WordEntry& entry = slice[0];
        const std::string_view word_text = core_dict_->GetWordText(entry);
        const float logp_lex = DecodeLogpQ8(entry.logp_q8);
        const uint16_t w_chars = UnpackCharCount(entry.meta);
        const LatticeNode& prev = beam_layers_[p].exact_beam[cur_node_idx];

        KenLmState next_lm = prev.lm_state;
        const float step_lm = (kenlm_ != nullptr && kenlm_->is_open())
                                  ? kenlm_->Score(prev.lm_state, word_text, &next_lm)
                                  : 0.0f;
        const float edge_score =
            w.w_lm * step_lm + w.w_lex * logp_lex - w.w_word_count_pen * WordSegPenalty(w_chars);

        auto& dst = beam_layers_[end];
        const uint16_t arc_idx = static_cast<uint16_t>(dst.arcs.size());
        LatticeArcMeta arc{};
        arc.trie_node = node_idx_trie;
        arc.word_start = static_cast<uint16_t>(p);
        arc.word_end = static_cast<uint16_t>(end);
        arc.syllable_count = 1;
        arc.syllable_ids[0] = edge.syllable_id;
        dst.arcs.push_back(arc);

        LatticeNode next{};
        next.lm_state = next_lm;
        next.state_hash = HashKenLmState(next_lm);
        next.g_best = prev.g_best + edge_score;
        next.edge_begin = static_cast<uint32_t>(dst.exact_edges.size());
        next.edge_count = 1;
        next.best_syllable_count = static_cast<uint16_t>(prev.best_syllable_count + 1);
        next.flags = (p == 0) ? kNodeFlagSingleExactWord : 0u;

        LatticeEdge le{};
        le.prev_node_and_lane = LatticeEdge::PackPrev(cur_node_idx, false);
        le.arc_idx = arc_idx;
        le.posting_index = range.start;
        le.edge_score = edge_score;
        le.step_lm = step_lm;
        le.step_user = 0.0f;

        cur_node_idx = static_cast<uint16_t>(dst.exact_beam.size());
        dst.exact_beam.push_back(next);
        dst.exact_edges.push_back(le);

        p = end;
        advanced = true;
        break;
      }
      if (advanced) {
        break;
      }
    }
    if (!advanced) {
      break;
    }
  }
}

void BeamLayerCache::ExtractNBestFromLattice(size_t target_pos,
                                             bool typo_lane,
                                             size_t max_k,
                                             std::vector<ExtractedPath>* out_paths) const {
  out_paths->clear();
  if (target_pos == 0 || target_pos >= beam_layers_.size() || max_k == 0 ||
      core_dict_ == nullptr || !core_dict_->is_open()) {
    return;
  }

  const auto& terminal_nodes =
      typo_lane ? beam_layers_[target_pos].typo_beam : beam_layers_[target_pos].exact_beam;
  if (terminal_nodes.empty()) {
    return;
  }

  const RankerWeights& w = config_.weights;
  const uint16_t min_syl_per_edit =
      std::max<uint16_t>(1, static_cast<uint16_t>(config_.typo.min_syllables_per_edit));

  struct AStarStep {
    uint32_t next_step = kInvalidAStarStep;  // forward link toward target_pos
    uint16_t edge_pos = 0;
    uint32_t edge_idx = 0;
    uint8_t edge_is_typo = 0;
  };

  struct AStarItem {
    float f_score = 0.0f;
    float g_back = 0.0f;
    uint32_t step_idx = kInvalidAStarStep;
    uint32_t order_seq = 0;
    uint16_t cur_pos = 0;
    uint16_t cur_node_idx = 0;
    uint16_t terminal_node_idx = 0;
    uint16_t suffix_first_edit_pos = 0;
    uint8_t cur_is_typo = 0;
    uint8_t suffix_has_edit = 0;
  };

  struct AStarItemLess {
    bool operator()(const AStarItem& a, const AStarItem& b) const noexcept {
      // std::priority_queue is a max-heap: return true if `a` has LOWER priority than `b`.
      if (a.f_score != b.f_score) return a.f_score < b.f_score;
      if (a.g_back != b.g_back) return a.g_back < b.g_back;
      if (a.cur_pos != b.cur_pos) return a.cur_pos > b.cur_pos;
      if (a.cur_node_idx != b.cur_node_idx) return a.cur_node_idx > b.cur_node_idx;
      return a.order_seq > b.order_seq;
    }
  };

  std::vector<float> terminal_eos(terminal_nodes.size(), 0.0f);
  std::priority_queue<AStarItem, std::vector<AStarItem>, AStarItemLess> heap;
  std::vector<AStarStep> steps;
  steps.reserve(typo_lane ? 512 : 1024);

  uint32_t seq_counter = 0;
  for (size_t ni = 0; ni < terminal_nodes.size(); ++ni) {
    const LatticeNode& node = terminal_nodes[ni];
    const float eos_lm = (kenlm_ != nullptr && kenlm_->is_open())
                             ? kenlm_->ScoreEndSentence(node.lm_state)
                             : 0.0f;
    terminal_eos[ni] = eos_lm;
    const float exact_bonus = (!typo_lane && node.is_single_exact_word()) ? w.exact_core_bonus : 0.0f;
    const float g_back = w.w_lm * eos_lm + exact_bonus;

    AStarItem item{};
    item.f_score = node.g_best + g_back;
    item.g_back = g_back;
    item.step_idx = kInvalidAStarStep;
    item.order_seq = seq_counter++;
    item.cur_pos = static_cast<uint16_t>(target_pos);
    item.cur_node_idx = static_cast<uint16_t>(ni);
    item.terminal_node_idx = static_cast<uint16_t>(ni);
    item.cur_is_typo = typo_lane ? 1u : 0u;
    heap.push(item);
  }

  std::unordered_set<std::string> seen_texts;
  seen_texts.reserve(max_k * 2);
  out_paths->reserve(max_k);

  const size_t max_pops = typo_lane ? kMaxTypoAStarPops : kMaxExactAStarPops;
  size_t pops = 0;

  while (!heap.empty() && out_paths->size() < max_k && pops < max_pops) {
    const AStarItem item = heap.top();
    heap.pop();
    ++pops;

    if (item.cur_pos == 0) {
      // Reconstruct complete path in left-to-right forward order (step_idx -> next_step).
      ExtractedPath path{};
      const float eos_lm = terminal_eos[item.terminal_node_idx];
      float sum_lm = 0.0f;
      float sum_lex = 0.0f;
      float sum_user = 0.0f;
      float sum_seg = 0.0f;
      uint16_t chars = 0;
      uint16_t syls = 0;
      uint16_t words = 0;
      uint8_t fuzzies = 0;
      uint8_t edits = 0;
      bool prev_had_edit = false;
      uint16_t prev_last_edit_pos = 0;
      bool edit_constraint_ok = true;

      for (uint32_t s = item.step_idx; s != kInvalidAStarStep; s = steps[s].next_step) {
        const AStarStep& st = steps[s];
        const auto& lay = beam_layers_[st.edge_pos];
        const auto& edges_vec = (st.edge_is_typo != 0u) ? lay.typo_edges : lay.exact_edges;
        const LatticeEdge& e = edges_vec[st.edge_idx];
        const LatticeArcMeta& arc = lay.arcs[e.arc_idx];
        const WordEntry* entry = core_dict_->GetPosting(e.posting_index);
        if (entry == nullptr) {
          edit_constraint_ok = false;
          break;
        }
        const std::string_view word_text = core_dict_->GetWordText(*entry);
        if (word_text.empty()) {
          edit_constraint_ok = false;
          break;
        }
        if (arc.edit_count > 0) {
          if (config_.typo.forbid_consecutive_edits && prev_had_edit &&
              arc.first_edit_pos <= prev_last_edit_pos + 1) {
            edit_constraint_ok = false;
            break;
          }
          prev_had_edit = true;
          prev_last_edit_pos = arc.last_edit_pos;
        }

        const uint16_t w_chars = UnpackCharCount(entry->meta);
        BeamHypothesis::WordSpanMeta span{};
        span.text_offset = static_cast<uint16_t>(path.text.size());
        span.text_len = static_cast<uint16_t>(word_text.size());
        span.syl_offset = static_cast<uint8_t>(path.syllable_ids.size());
        span.syl_count = arc.syllable_count;
        path.word_spans.push_back(span);

        path.text.append(word_text.data(), word_text.size());
        for (uint8_t si = 0; si < arc.syllable_count; ++si) {
          path.syllable_ids.push_back(arc.syllable_ids[si]);
        }

        sum_lm += e.step_lm;
        sum_lex += DecodeLogpQ8(entry->logp_q8);
        sum_user += e.step_user;
        sum_seg += WordSegPenalty(w_chars);
        chars = static_cast<uint16_t>(chars + w_chars);
        syls = static_cast<uint16_t>(syls + arc.syllable_count);
        words = static_cast<uint16_t>(words + 1);
        fuzzies = static_cast<uint8_t>(fuzzies + arc.fuzzy_count);
        edits = static_cast<uint8_t>(edits + arc.edit_count);
      }

      if (!edit_constraint_ok || path.text.empty()) {
        continue;
      }
      if (edits > 0) {
        const uint16_t max_allowed_edits =
            std::max<uint16_t>(1, static_cast<uint16_t>(syls / min_syl_per_edit));
        if (edits > max_allowed_edits) {
          continue;
        }
      }
      if (!seen_texts.insert(path.text).second) {
        continue;
      }

      path.display_pinyin = FormatSyllablePinyin(path.syllable_ids.data(), path.syllable_ids.size());
      path.lm_score = sum_lm + eos_lm;
      path.lex_score = sum_lex;
      path.user_score = sum_user;
      path.seg_penalty = sum_seg;
      path.char_count = chars;
      path.syllable_count = syls;
      path.word_count = words;
      path.fuzzy_count = fuzzies;
      path.edit_count = edits;
      path.is_exact_core_word = (words == 1 && fuzzies == 0 && edits == 0);

      float total =
          w.w_lm * path.lm_score +
          w.w_lex * path.lex_score +
          w.w_user * path.user_score -
          w.w_word_count_pen * path.seg_penalty -
          w.w_fuzzy_pen * static_cast<float>(fuzzies) -
          w.w_1edit_pen * static_cast<float>(edits);
      if (path.is_exact_core_word) {
        total += w.exact_core_bonus;
      }
      path.total_score = total;
      out_paths->push_back(std::move(path));
      continue;
    }

    const auto& cur_layer = beam_layers_[item.cur_pos];
    const auto& cur_nodes =
        (item.cur_is_typo != 0u) ? cur_layer.typo_beam : cur_layer.exact_beam;
    const auto& cur_edges =
        (item.cur_is_typo != 0u) ? cur_layer.typo_edges : cur_layer.exact_edges;
    const LatticeNode& cur_node = cur_nodes[item.cur_node_idx];

    for (uint16_t ei = 0; ei < cur_node.edge_count; ++ei) {
      const uint32_t edge_idx = cur_node.edge_begin + ei;
      const LatticeEdge& e = cur_edges[edge_idx];
      const uint16_t prev_node_idx = e.prev_node_idx();
      const bool prev_is_typo = e.prev_is_typo();

      if (e.is_separator()) {
        const uint16_t prev_pos = static_cast<uint16_t>(item.cur_pos - 1);
        const auto& prev_nodes =
            prev_is_typo ? beam_layers_[prev_pos].typo_beam : beam_layers_[prev_pos].exact_beam;
        if (prev_node_idx >= prev_nodes.size()) {
          continue;
        }
        AStarItem nxt = item;
        nxt.cur_pos = prev_pos;
        nxt.cur_node_idx = prev_node_idx;
        nxt.cur_is_typo = prev_is_typo ? 1u : 0u;
        nxt.f_score = prev_nodes[prev_node_idx].g_best + item.g_back;
        nxt.order_seq = seq_counter++;
        heap.push(nxt);
        continue;
      }

      const LatticeArcMeta& arc = cur_layer.arcs[e.arc_idx];
      if (item.suffix_has_edit != 0u && arc.edit_count > 0 &&
          config_.typo.forbid_consecutive_edits) {
        if (item.suffix_first_edit_pos <= arc.last_edit_pos + 1) {
          continue;
        }
      }

      const uint16_t prev_pos = arc.word_start;
      const auto& prev_nodes =
          prev_is_typo ? beam_layers_[prev_pos].typo_beam : beam_layers_[prev_pos].exact_beam;
      if (prev_node_idx >= prev_nodes.size()) {
        continue;
      }

      const uint32_t new_step_idx = static_cast<uint32_t>(steps.size());
      steps.push_back(AStarStep{item.step_idx, item.cur_pos, edge_idx, item.cur_is_typo});

      AStarItem nxt{};
      nxt.g_back = item.g_back + e.edge_score;
      nxt.f_score = prev_nodes[prev_node_idx].g_best + nxt.g_back;
      nxt.step_idx = new_step_idx;
      nxt.order_seq = seq_counter++;
      nxt.cur_pos = prev_pos;
      nxt.cur_node_idx = prev_node_idx;
      nxt.terminal_node_idx = item.terminal_node_idx;
      nxt.cur_is_typo = prev_is_typo ? 1u : 0u;
      if (arc.edit_count > 0) {
        nxt.suffix_has_edit = 1u;
        nxt.suffix_first_edit_pos = arc.first_edit_pos;
      } else {
        nxt.suffix_has_edit = item.suffix_has_edit;
        nxt.suffix_first_edit_pos = item.suffix_first_edit_pos;
      }
      heap.push(nxt);
    }
  }
}

bool BeamLayerCache::PushDigit(char digit) {
  const uint64_t start_us = NowUs();
  if (!dag_.PushDigit(digit)) {
    return false;
  }

  exact_trie_layers_.emplace_back();
  typo_trie_layers_.emplace_back();
  beam_layers_.emplace_back();

  const size_t pos = dag_.length();
  bool hit_soft = false;
  bool hit_hard = false;
  ExpandLayer(pos, start_us, &hit_soft, &hit_hard);
  if (hit_hard) {
    SynthesizeGreedyCutoffLayer(pos);
  }

  const uint64_t end_us = NowUs();
  last_telemetry_.decode_cost_us =
      static_cast<uint32_t>((end_us >= start_us) ? (end_us - start_us) : 0);
  last_telemetry_.hit_soft_budget = hit_soft;
  last_telemetry_.hit_hard_cutoff = hit_hard;
  last_telemetry_.effective_beam_width = EffectiveBeamWidthForPos(pos, hit_soft);
  return true;
}

void BeamLayerCache::PushSeparator() {
  const uint64_t start_us = NowUs();
  dag_.PushSeparator();
  exact_trie_layers_.emplace_back();
  typo_trie_layers_.emplace_back();
  beam_layers_.emplace_back();

  const size_t pos = dag_.length();
  bool hit_soft = false;
  bool hit_hard = false;
  ExpandLayer(pos, start_us, &hit_soft, &hit_hard);

  const uint64_t end_us = NowUs();
  last_telemetry_.decode_cost_us =
      static_cast<uint32_t>((end_us >= start_us) ? (end_us - start_us) : 0);
  last_telemetry_.hit_soft_budget = hit_soft;
  last_telemetry_.hit_hard_cutoff = hit_hard;
  last_telemetry_.effective_beam_width = EffectiveBeamWidthForPos(pos, hit_soft);
}

bool BeamLayerCache::Backspace() {
  const uint64_t start_us = NowUs();
  if (!dag_.Backspace()) {
    return false;
  }
  exact_trie_layers_.pop_back();
  typo_trie_layers_.pop_back();
  beam_layers_.pop_back();
  ++stats_.backspaces;

  const uint64_t end_us = NowUs();
  last_telemetry_.decode_cost_us =
      static_cast<uint32_t>((end_us >= start_us) ? (end_us - start_us) : 0);
  last_telemetry_.hit_soft_budget = false;
  last_telemetry_.hit_hard_cutoff = false;
  last_telemetry_.effective_beam_width = EffectiveBeamWidthForPos(dag_.length(), false);
  return true;
}

void BeamLayerCache::Reset() {
  dag_.Reset();
  InitLayerZero();
  last_telemetry_ = DecodeTelemetry{};
}

bool BeamLayerCache::RebuildFull(std::string_view keys) {
  const uint64_t start_us = NowUs();
  if (!dag_.RebuildFull(keys, config_.fuzzy_flags)) {
    return false;
  }

  InitLayerZero();
  exact_trie_layers_.resize(keys.size() + 1);
  typo_trie_layers_.resize(keys.size() + 1);
  beam_layers_.resize(keys.size() + 1);
  ++stats_.full_rebuilds;

  bool hit_soft = false;
  bool hit_hard = false;
  for (size_t pos = 1; pos <= keys.size(); ++pos) {
    if (!CheckBudget(start_us, &hit_soft, &hit_hard)) {
      break;
    }
    ExpandLayer(pos, start_us, &hit_soft, &hit_hard);
    if (hit_hard) {
      break;
    }
  }
  if (hit_hard && !keys.empty()) {
    SynthesizeGreedyCutoffLayer(keys.size());
  }

  const uint64_t end_us = NowUs();
  last_telemetry_.decode_cost_us =
      static_cast<uint32_t>((end_us >= start_us) ? (end_us - start_us) : 0);
  last_telemetry_.hit_soft_budget = hit_soft;
  last_telemetry_.hit_hard_cutoff = hit_hard;
  last_telemetry_.effective_beam_width = EffectiveBeamWidthForPos(keys.size(), hit_soft);
  return true;
}

const BeamLayer& BeamLayerCache::Layer(size_t pos) const {
  if (pos >= beam_layers_.size()) {
    throw std::out_of_range("BeamLayerCache::Layer index out of range");
  }
  return beam_layers_[pos];
}

bool BeamLayerCache::Equals(const BeamLayerCache& other) const noexcept {
  return dag_.Equals(other.dag_) && beam_layers_ == other.beam_layers_;
}

void BeamLayerCache::CollectCandidates(std::vector<Candidate>* out_candidates,
                                       uint16_t digit_offset) const {
  if (out_candidates == nullptr) {
    return;
  }
  out_candidates->clear();
  const size_t n = dag_.length();
  if (n == 0) {
    return;
  }

  const RankerWeights& w = config_.weights;

  std::vector<ExtractedPath> exact_paths;
  std::vector<ExtractedPath> typo_paths;
  ExtractNBestFromLattice(n, /*typo_lane=*/false, kMaxExactNBest, &exact_paths);
  ExtractNBestFromLattice(n, /*typo_lane=*/true, kMaxTypoNBest, &typo_paths);

  auto path_to_candidate = [&](const ExtractedPath& p) -> Candidate {
    Candidate c{};
    c.text = p.text;
    c.display_pinyin = p.display_pinyin;
    c.digit_start = digit_offset;
    c.digit_end = static_cast<uint16_t>(digit_offset + n);
    c.char_count = p.char_count;
    c.total_score = p.total_score;
    c.is_full_cover = true;
    c.is_fallback = false;
    c.used_fuzzy = (p.fuzzy_count > 0);
    c.used_1edit = (p.edit_count > 0);
    return c;
  };

  std::vector<Candidate> exact_full;
  std::vector<Candidate> fuzzy_full;
  bool has_exact_core_word = false;
  for (const auto& p : exact_paths) {
    Candidate c = path_to_candidate(p);
    if (c.used_fuzzy) {
      c.bucket = CandidateBucket::kBucket3_FuzzyOrTypo;
      fuzzy_full.push_back(std::move(c));
    } else {
      c.bucket = CandidateBucket::kBucket1_AltFull;
      if (p.is_exact_core_word) {
        has_exact_core_word = true;
      }
      exact_full.push_back(std::move(c));
    }
  }

  auto cand_score_desc = [](const Candidate& a, const Candidate& b) {
    if (a.total_score != b.total_score) return a.total_score > b.total_score;
    if (a.char_count != b.char_count) return a.char_count < b.char_count;
    return a.text < b.text;
  };
  std::sort(exact_full.begin(), exact_full.end(), cand_score_desc);
  std::sort(fuzzy_full.begin(), fuzzy_full.end(), cand_score_desc);

  std::vector<Candidate> typo_full;
  for (const auto& p : typo_paths) {
    Candidate c = path_to_candidate(p);
    c.bucket = CandidateBucket::kBucket3_FuzzyOrTypo;
    typo_full.push_back(std::move(c));
  }
  std::sort(typo_full.begin(), typo_full.end(), cand_score_desc);

  const bool has_exact_0edit_full = !exact_full.empty();
  const float best_exact_0edit_score =
      has_exact_0edit_full ? exact_full.front().total_score
                           : -std::numeric_limits<float>::infinity();
  uint16_t best_exact_syls = 1;
  if (has_exact_0edit_full) {
    best_exact_syls = std::max<uint16_t>(1, exact_full.front().char_count);
  }
  const float effective_exact_floor =
      (best_exact_syls <= 3)
          ? config_.typo.trigger_exact_score_floor
          : (config_.typo.trigger_exact_score_floor *
             static_cast<float>(best_exact_syls) / 3.0f);
  const bool allow_1edit_top1 =
      !has_exact_0edit_full || (best_exact_0edit_score < effective_exact_floor);

  std::vector<Candidate> bucket0;
  std::vector<Candidate> bucket1;
  std::vector<Candidate> bucket2;
  std::vector<Candidate> bucket3;
  std::vector<Candidate> bucket4;

  bool promoted_typo_top1 = false;
  if (allow_1edit_top1 && !typo_full.empty()) {
    const float req_margin =
        has_exact_core_word ? kTypoTop1MarginExactCore : kTypoTop1MarginMultiWord;
    if (!has_exact_0edit_full ||
        typo_full.front().total_score > best_exact_0edit_score + req_margin) {
      typo_full.front().bucket = CandidateBucket::kBucket0_PrimaryFull;
      bucket0.push_back(std::move(typo_full.front()));
      typo_full.erase(typo_full.begin());
      promoted_typo_top1 = true;
    }
  }

  if (!promoted_typo_top1 && !exact_full.empty()) {
    exact_full.front().bucket = CandidateBucket::kBucket0_PrimaryFull;
    bucket0.push_back(std::move(exact_full.front()));
    exact_full.erase(exact_full.begin());
  }

  for (auto& c : exact_full) {
    c.bucket = CandidateBucket::kBucket1_AltFull;
    bucket1.push_back(std::move(c));
  }

  for (auto& c : fuzzy_full) {
    bucket3.push_back(std::move(c));
  }
  for (auto& c : typo_full) {
    bucket3.push_back(std::move(c));
  }
  std::sort(bucket3.begin(), bucket3.end(), cand_score_desc);

  // Collect Core Dict prefix anchor words covering [0, end) with end < n directly from layer arcs.
  if (core_dict_ != nullptr && core_dict_->is_open()) {
    const KenLmState root_lm = beam_layers_[0].exact_beam.empty()
                                   ? KenLmState{}
                                   : beam_layers_[0].exact_beam.front().lm_state;
    const uint32_t prefix_top_k =
        std::max<uint32_t>(kMinHomophonesHardFloor, config_.min_homophones_per_syl);

    for (size_t end = n; end-- > 1;) {
      if (dag_.keys()[end - 1] == '\'') {
        continue;
      }
      std::vector<Candidate> span_prefixes;
      for (const auto& arc : beam_layers_[end].arcs) {
        if (arc.word_start != 0 || arc.fuzzy_count > 0 || arc.edit_count > 0) {
          continue;
        }
        const PostingRange range = core_dict_->NodePostings(arc.trie_node);
        const WordEntrySlice slice = core_dict_->SlicePostings(range, prefix_top_k);
        if (slice.empty()) {
          continue;
        }
        const std::string py = FormatSyllablePinyin(arc.syllable_ids, arc.syllable_count);
        for (const auto& entry : slice) {
          const std::string_view word_text = core_dict_->GetWordText(entry);
          if (word_text.empty()) {
            continue;
          }
          KenLmState ignored{};
          const float lm = (kenlm_ != nullptr && kenlm_->is_open())
                               ? kenlm_->Score(root_lm, word_text, &ignored)
                               : 0.0f;
          const float lex = DecodeLogpQ8(entry.logp_q8);
          const uint16_t chars = UnpackCharCount(entry.meta);
          Candidate c{};
          c.text.assign(word_text.data(), word_text.size());
          c.display_pinyin = py;
          c.digit_start = digit_offset;
          c.digit_end = static_cast<uint16_t>(digit_offset + end);
          c.char_count = chars;
          c.bucket = CandidateBucket::kBucket2_PrefixAnchor;
          c.total_score = w.w_lm * lm + w.w_lex * lex - w.w_word_count_pen * WordSegPenalty(chars);
          c.is_full_cover = false;
          c.is_fallback = false;
          span_prefixes.push_back(std::move(c));
        }
      }

      std::sort(span_prefixes.begin(), span_prefixes.end(), cand_score_desc);
      std::unordered_set<std::string> seen_span;
      seen_span.reserve(span_prefixes.size() * 2);
      for (auto& c : span_prefixes) {
        if (!seen_span.insert(c.text).second) {
          continue;
        }
        bucket2.push_back(std::move(c));
      }
    }
  }

  // Core / Fallback Physical Hard Isolation (Spec Section IV.1).
  if (fallback_dict_ != nullptr && fallback_dict_->is_open()) {
    const KenLmState root_lm = beam_layers_[0].exact_beam.empty()
                                   ? KenLmState{}
                                   : beam_layers_[0].exact_beam.front().lm_state;

    for (const auto& edge : dag_.Layer(n)) {
      if (edge.start != 0 || edge.is_fuzzy() || !EdgeAllowedByLocks(edge)) {
        continue;
      }
      const PostingRange range = fallback_dict_->LookupSingle(edge.syllable_id);
      const WordEntrySlice slice = fallback_dict_->SlicePostings(range, kMaxFallbackSinglePostings);
      if (slice.empty()) {
        continue;
      }
      const std::string py = FormatSyllablePinyin(&edge.syllable_id, 1);
      for (const auto& entry : slice) {
        const std::string_view word_text = fallback_dict_->GetWordText(entry);
        if (word_text.empty()) {
          continue;
        }
        KenLmState ignored{};
        const float lm = (kenlm_ != nullptr && kenlm_->is_open())
                             ? kenlm_->Score(root_lm, word_text, &ignored)
                             : 0.0f;
        const float lex = DecodeLogpQ8(entry.logp_q8);
        const uint16_t chars = UnpackCharCount(entry.meta);
        Candidate c{};
        c.text.assign(word_text.data(), word_text.size());
        c.display_pinyin = py;
        c.digit_start = digit_offset;
        c.digit_end = static_cast<uint16_t>(digit_offset + n);
        c.char_count = chars;
        c.bucket = CandidateBucket::kBucket4_FallbackRare;
        c.total_score = w.w_lm * lm + w.w_lex * lex - w.w_word_count_pen * WordSegPenalty(chars);
        c.is_full_cover = true;
        c.is_fallback = true;
        bucket4.push_back(std::move(c));
      }
    }

    const bool allow_full_proper_fallback =
        !has_exact_core_word &&
        (!has_exact_0edit_full || best_exact_0edit_score < effective_exact_floor);
    if (allow_full_proper_fallback) {
      std::vector<std::vector<TriePrefixState>> fb_layers(n + 1);
      const auto* fb_nodes = fallback_dict_->trie_nodes();
      const uint16_t max_span = std::min<uint16_t>(
          static_cast<uint16_t>(8), std::max<uint16_t>(1, config_.max_syllables_span));

      for (size_t pos = 1; pos <= n; ++pos) {
        if (dag_.keys()[pos - 1] == '\'') {
          fb_layers[pos] = fb_layers[pos - 1];
          continue;
        }
        for (const auto& edge : dag_.Layer(pos)) {
          if (edge.is_fuzzy() || !EdgeAllowedByLocks(edge)) {
            continue;
          }
          if (edge.start == 0) {
            const uint32_t child = fallback_dict_->FindChild(0, edge.syllable_id);
            if (child != kInvalidTrieNode && fb_nodes[child].child_count > 0 && max_span > 1) {
              TriePrefixState st{};
              st.word_start = 0;
              st.trie_node = child;
              st.syllable_count = 1;
              st.syllable_ids[0] = edge.syllable_id;
              fb_layers[pos].push_back(st);
            }
          } else {
            for (const auto& prev : fb_layers[edge.start]) {
              if (prev.syllable_count >= max_span) {
                continue;
              }
              const uint32_t child = fallback_dict_->FindChild(prev.trie_node, edge.syllable_id);
              if (child == kInvalidTrieNode) {
                continue;
              }
              TriePrefixState st = prev;
              st.trie_node = child;
              st.syllable_count = static_cast<uint8_t>(prev.syllable_count + 1);
              st.syllable_ids[prev.syllable_count] = edge.syllable_id;
              if (pos == n) {
                const PostingRange range = fallback_dict_->NodePostings(child);
                const WordEntrySlice slice =
                    fallback_dict_->SlicePostings(range, kMaxFallbackFullPostings);
                const std::string py = FormatSyllablePinyin(st.syllable_ids, st.syllable_count);
                for (const auto& entry : slice) {
                  const std::string_view word_text = fallback_dict_->GetWordText(entry);
                  if (word_text.empty()) {
                    continue;
                  }
                  KenLmState next_lm{};
                  const float lm = (kenlm_ != nullptr && kenlm_->is_open())
                                       ? kenlm_->Score(root_lm, word_text, &next_lm)
                                       : 0.0f;
                  const float eos = (kenlm_ != nullptr && kenlm_->is_open())
                                        ? kenlm_->ScoreEndSentence(next_lm)
                                        : 0.0f;
                  const float lex = DecodeLogpQ8(entry.logp_q8);
                  const uint16_t chars = UnpackCharCount(entry.meta);
                  Candidate c{};
                  c.text.assign(word_text.data(), word_text.size());
                  c.display_pinyin = py;
                  c.digit_start = digit_offset;
                  c.digit_end = static_cast<uint16_t>(digit_offset + n);
                  c.char_count = chars;
                  c.bucket = CandidateBucket::kBucket4_FallbackRare;
                  c.total_score = w.w_lm * (lm + eos) + w.w_lex * lex -
                                  w.w_word_count_pen * WordSegPenalty(chars);
                  c.is_full_cover = true;
                  c.is_fallback = true;
                  bucket4.push_back(std::move(c));
                }
              } else if (fb_nodes[child].child_count > 0 && st.syllable_count < max_span) {
                fb_layers[pos].push_back(st);
              }
            }
          }
        }
      }
    }

    std::sort(bucket4.begin(), bucket4.end(), cand_score_desc);
  }

  std::unordered_set<std::string> seen_text_span;
  uint32_t next_cand_id = 1;
  auto emit_bucket = [&](std::vector<Candidate>& bucket) {
    for (auto& c : bucket) {
      std::string key;
      key.reserve(c.text.size() + 8);
      key.append(c.text);
      key.push_back('\0');
      key.append(std::to_string(c.digit_end));
      if (!seen_text_span.insert(std::move(key)).second) {
        continue;
      }
      c.cand_id = next_cand_id++;
      out_candidates->push_back(std::move(c));
    }
  };

  emit_bucket(bucket0);
  emit_bucket(bucket1);
  emit_bucket(bucket2);
  emit_bucket(bucket3);
  emit_bucket(bucket4);
}

void BeamLayerCache::CollectRawCandidates(RawDecodeBundle* out_bundle,
                                          uint16_t digit_offset) const {
  if (out_bundle == nullptr) {
    return;
  }
  *out_bundle = RawDecodeBundle{};
  out_bundle->best_exact_0edit_score = -std::numeric_limits<float>::infinity();

  const size_t n = dag_.length();
  if (n == 0) {
    return;
  }

  const RankerWeights& w = config_.weights;
  const KenLmState root_lm = beam_layers_[0].exact_beam.empty()
                                 ? KenLmState{}
                                 : beam_layers_[0].exact_beam.front().lm_state;

  bool has_single_syl_exact_full = false;
  for (const auto& edge : dag_.Layer(n)) {
    if (edge.start == 0 && !edge.is_fuzzy() && EdgeAllowedByLocks(edge)) {
      has_single_syl_exact_full = true;
      break;
    }
  }
  out_bundle->has_single_syllable_exact_full = has_single_syl_exact_full;

  bool has_multi_syl_path = (dag_.keys().find('\'') != std::string_view::npos);
  if (!has_multi_syl_path) {
    std::vector<uint8_t> reachable(n + 1, 0);
    reachable[0] = 1;
    for (size_t p = 1; p <= n; ++p) {
      if (dag_.keys()[p - 1] == '\'') {
        reachable[p] = reachable[p - 1];
        continue;
      }
      for (const auto& edge : dag_.Layer(p)) {
        if (!EdgeAllowedByLocks(edge)) {
          continue;
        }
        if (edge.start == 0) {
          if (reachable[p] == 0) {
            reachable[p] = 1;
          }
          if (p < n) {
            bool has_digit_after = false;
            for (size_t q = p; q < n; ++q) {
              if (dag_.keys()[q] != '\'') {
                has_digit_after = true;
                break;
              }
            }
            if (has_digit_after && !has_single_syl_exact_full) {
              has_multi_syl_path = true;
            }
          }
        } else if (reachable[edge.start] >= 1) {
          reachable[p] = 2;
          has_multi_syl_path = true;
        }
      }
    }
  }

  // 1 & 2. Exact Backward A* N-Best extraction from terminal Word Lattice (0-edit & 1-edit lanes).
  std::vector<ExtractedPath> exact_paths;
  std::vector<ExtractedPath> typo_paths;
  ExtractNBestFromLattice(n, /*typo_lane=*/false, kMaxExactNBest, &exact_paths);
  ExtractNBestFromLattice(n, /*typo_lane=*/true, kMaxTypoNBest, &typo_paths);

  auto path_to_raw = [&](ExtractedPath&& p) -> RawDecodedCandidate {
    RawDecodedCandidate r{};
    r.cand.text = std::move(p.text);
    r.cand.display_pinyin = std::move(p.display_pinyin);
    r.cand.digit_start = digit_offset;
    r.cand.digit_end = static_cast<uint16_t>(digit_offset + n);
    r.cand.char_count = p.char_count;
    r.cand.total_score = p.total_score;
    r.cand.is_full_cover = true;
    r.cand.is_fallback = false;
    r.cand.used_fuzzy = (p.fuzzy_count > 0);
    r.cand.used_1edit = (p.edit_count > 0);
    r.lm_score = p.lm_score;
    r.lex_score = p.lex_score;
    r.user_score = p.user_score;
    r.seg_penalty = p.seg_penalty;
    r.word_count = p.word_count;
    r.syllable_count = p.syllable_count;
    r.fuzzy_count = p.fuzzy_count;
    r.edit_count = p.edit_count;
    r.is_exact_core_word = p.is_exact_core_word;
    r.syllable_ids = std::move(p.syllable_ids);
    r.word_spans = std::move(p.word_spans);
    return r;
  };

  for (auto& p : exact_paths) {
    RawDecodedCandidate r = path_to_raw(std::move(p));
    if (r.syllable_count >= 2) {
      has_multi_syl_path = true;
    }
    if (!r.cand.used_fuzzy && !r.cand.used_1edit) {
      out_bundle->has_exact_0edit_full = true;
      if (r.is_exact_core_word) {
        out_bundle->has_exact_core_word = true;
      }
      if (r.cand.total_score > out_bundle->best_exact_0edit_score) {
        out_bundle->best_exact_0edit_score = r.cand.total_score;
        out_bundle->best_full_syllable_count = r.syllable_count;
      }
    }
    out_bundle->candidates.push_back(std::move(r));
  }

  for (auto& p : typo_paths) {
    RawDecodedCandidate r = path_to_raw(std::move(p));
    if (r.syllable_count >= 2) {
      has_multi_syl_path = true;
    }
    out_bundle->candidates.push_back(std::move(r));
  }

  // 3. ShortCodeIndex hits (Core Dict only, 2..4 keys, no separator/locks).
  if (core_dict_ != nullptr && core_dict_->is_open() && core_dict_->has_short_code_index() &&
      n >= kShortCodeMinLen && n <= kShortCodeMaxLen && syllable_locks_.empty() &&
      dag_.keys().find('\'') == std::string_view::npos) {
    std::vector<ShortCodeHit> sc_hits;
    core_dict_->LookupShortCode(dag_.keys(), &sc_hits, /*include_abbrev=*/true);
    for (const auto& hit : sc_hits) {
      if (hit.entry == nullptr || hit.text.empty()) {
        continue;
      }
      out_bundle->has_short_code_hit = true;
      KenLmState next_lm{};
      const float lm = (kenlm_ != nullptr && kenlm_->is_open())
                           ? kenlm_->Score(root_lm, hit.text, &next_lm)
                           : 0.0f;
      const float eos = (kenlm_ != nullptr && kenlm_->is_open())
                            ? kenlm_->ScoreEndSentence(next_lm)
                            : 0.0f;
      const float lex = DecodeLogpQ8(hit.entry->logp_q8);
      const uint16_t chars = UnpackCharCount(hit.entry->meta);
      const uint16_t syls = UnpackSyllableCount(hit.entry->meta);
      const float seg_pen = WordSegPenalty(chars);

      RawDecodedCandidate r{};
      r.cand.text.assign(hit.text.data(), hit.text.size());
      r.cand.display_pinyin.assign(dag_.keys().data(), dag_.keys().size());
      r.cand.digit_start = digit_offset;
      r.cand.digit_end = static_cast<uint16_t>(digit_offset + n);
      r.cand.char_count = chars;
      r.cand.is_full_cover = true;
      r.cand.is_fallback = false;
      r.lm_score = lm + eos;
      r.lex_score = lex;
      r.user_score = 0.0f;
      r.seg_penalty = seg_pen;
      r.word_count = 1;
      r.syllable_count = syls;
      r.abbrev_count = hit.is_abbrev ? 1 : 0;
      r.is_exact_core_word = !hit.is_abbrev;
      r.is_short_code_hit = true;

      float score = w.w_lm * r.lm_score + w.w_lex * r.lex_score -
                    w.w_word_count_pen * r.seg_penalty -
                    w.w_abbrev_pen * static_cast<float>(r.abbrev_count);
      if (r.is_exact_core_word) {
        score += w.exact_core_bonus;
      }
      r.cand.total_score = score;

      if (!hit.is_abbrev) {
        out_bundle->has_exact_0edit_full = true;
        out_bundle->has_exact_core_word = true;
        if (score > out_bundle->best_exact_0edit_score) {
          out_bundle->best_exact_0edit_score = score;
          out_bundle->best_full_syllable_count = syls;
        }
      }
      out_bundle->candidates.push_back(std::move(r));
    }
  }

  // 3b. Direct single-syllable full-cover lookup (up to 32 Core postings per exact syllable).
  if (core_dict_ != nullptr && core_dict_->is_open() && has_single_syl_exact_full) {
    for (const auto& edge : dag_.Layer(n)) {
      if (edge.start != 0 || edge.is_fuzzy() || !EdgeAllowedByLocks(edge)) {
        continue;
      }
      const PostingRange range = core_dict_->LookupSingle(edge.syllable_id);
      const WordEntrySlice slice = core_dict_->SlicePostings(range, kMaxSingleSylDirectPostings);
      if (slice.empty()) {
        continue;
      }
      const std::string py = FormatSyllablePinyin(&edge.syllable_id, 1);
      for (const auto& entry : slice) {
        const std::string_view word_text = core_dict_->GetWordText(entry);
        if (word_text.empty()) {
          continue;
        }
        KenLmState next_lm{};
        const float lm = (kenlm_ != nullptr && kenlm_->is_open())
                             ? kenlm_->Score(root_lm, word_text, &next_lm)
                             : 0.0f;
        const float eos = (kenlm_ != nullptr && kenlm_->is_open())
                              ? kenlm_->ScoreEndSentence(next_lm)
                              : 0.0f;
        const float lex = DecodeLogpQ8(entry.logp_q8);
        const float usr =
            user_score_fn_ ? user_score_fn_(&edge.syllable_id, 1, word_text) : 0.0f;
        const uint16_t chars = UnpackCharCount(entry.meta);
        const float seg_pen = WordSegPenalty(chars);

        RawDecodedCandidate r{};
        r.cand.text.assign(word_text.data(), word_text.size());
        r.cand.display_pinyin = py;
        r.cand.digit_start = digit_offset;
        r.cand.digit_end = static_cast<uint16_t>(digit_offset + n);
        r.cand.char_count = chars;
        r.cand.is_full_cover = true;
        r.cand.is_fallback = false;
        r.lm_score = lm + eos;
        r.lex_score = lex;
        r.user_score = usr;
        r.seg_penalty = seg_pen;
        r.word_count = 1;
        r.syllable_count = 1;
        r.is_exact_core_word = true;
        r.syllable_ids.push_back(edge.syllable_id);
        BeamHypothesis::WordSpanMeta span{0, static_cast<uint16_t>(word_text.size()), 0, 1};
        r.word_spans.push_back(span);
        r.cand.total_score = w.w_lm * r.lm_score + w.w_lex * lex + w.w_user * usr -
                             w.w_word_count_pen * seg_pen + w.exact_core_bonus;
        out_bundle->candidates.push_back(std::move(r));
      }
    }
  }

  // 3c. Single-key T9 initial lookup (n == 1, '2'..'9').
  if (core_dict_ != nullptr && core_dict_->is_open() && n == 1 && syllable_locks_.empty() &&
      dag_.keys()[0] >= '2' && dag_.keys()[0] <= '9') {
    const uint8_t target_digit = static_cast<uint8_t>(dag_.keys()[0]);
    struct InitCharCand {
      const WordEntry* entry = nullptr;
      uint16_t syl_id = 0;
      int16_t logp_q8 = 0;
    };
    std::vector<InitCharCand> pool;
    pool.reserve(128);
    const SyllableMeta* metas = core_dict_->syllable_table();
    const size_t meta_cnt = core_dict_->syllable_count();
    for (size_t i = 0; i < meta_cnt; ++i) {
      const SyllableMeta& meta = metas[i];
      if (meta.initial_digit != target_digit || meta.t9_len <= 1) {
        continue;
      }
      const PostingRange range = core_dict_->LookupSingle(meta.syllable_id);
      const WordEntrySlice slice = core_dict_->SlicePostings(range, 3);
      for (const auto& entry : slice) {
        pool.push_back(InitCharCand{&entry, meta.syllable_id, entry.logp_q8});
      }
    }
    const size_t keep = std::min<size_t>(pool.size(), 24);
    if (keep < pool.size()) {
      std::partial_sort(pool.begin(), pool.begin() + static_cast<std::ptrdiff_t>(keep), pool.end(),
                        [](const InitCharCand& a, const InitCharCand& b) {
                          if (a.logp_q8 != b.logp_q8) return a.logp_q8 > b.logp_q8;
                          return a.syl_id < b.syl_id;
                        });
      pool.resize(keep);
    }
    for (const auto& item : pool) {
      const std::string_view word_text = core_dict_->GetWordText(*item.entry);
      if (word_text.empty()) {
        continue;
      }
      KenLmState next_lm{};
      const float lm = (kenlm_ != nullptr && kenlm_->is_open())
                           ? kenlm_->Score(root_lm, word_text, &next_lm)
                           : 0.0f;
      const float eos = (kenlm_ != nullptr && kenlm_->is_open())
                            ? kenlm_->ScoreEndSentence(next_lm)
                            : 0.0f;
      const float lex = DecodeLogpQ8(item.entry->logp_q8);
      const float usr = user_score_fn_ ? user_score_fn_(&item.syl_id, 1, word_text) : 0.0f;
      const uint16_t chars = UnpackCharCount(item.entry->meta);
      const float seg_pen = WordSegPenalty(chars);

      RawDecodedCandidate r{};
      r.cand.text.assign(word_text.data(), word_text.size());
      r.cand.display_pinyin = FormatSyllablePinyin(&item.syl_id, 1);
      r.cand.digit_start = digit_offset;
      r.cand.digit_end = static_cast<uint16_t>(digit_offset + 1);
      r.cand.char_count = chars;
      r.cand.is_full_cover = true;
      r.cand.is_fallback = false;
      r.lm_score = lm + eos;
      r.lex_score = lex;
      r.user_score = usr;
      r.seg_penalty = seg_pen;
      r.word_count = 1;
      r.syllable_count = 1;
      r.abbrev_count = 0;
      r.is_exact_core_word = false;
      r.is_short_code_hit = true;
      r.syllable_ids.push_back(item.syl_id);
      BeamHypothesis::WordSpanMeta span{0, static_cast<uint16_t>(word_text.size()), 0, 1};
      r.word_spans.push_back(span);
      r.cand.total_score = w.w_lm * r.lm_score + w.w_lex * lex + w.w_user * usr -
                           w.w_word_count_pen * seg_pen;
      out_bundle->has_short_code_hit = true;
      out_bundle->candidates.push_back(std::move(r));
    }
  }

  out_bundle->has_multi_syllable_path = has_multi_syl_path;

  // 4. Core Dict prefix anchor words covering [0, end) with end < n (Bucket 2 input).
  //    Reading directly from layer.arcs guarantees 100% coverage of both leaf and non-leaf
  //    Core prefix words (never truncated by intermediate beam pruning).
  if (core_dict_ != nullptr && core_dict_->is_open()) {
    const uint32_t prefix_top_k =
        std::max<uint32_t>(kMinHomophonesHardFloor, config_.min_homophones_per_syl);

    for (size_t end = n; end-- > 1;) {
      if (dag_.keys()[end - 1] == '\'') {
        continue;
      }
      for (const auto& arc : beam_layers_[end].arcs) {
        if (arc.word_start != 0 || arc.fuzzy_count > 0 || arc.edit_count > 0) {
          continue;
        }
        const PostingRange range = core_dict_->NodePostings(arc.trie_node);
        const WordEntrySlice slice = core_dict_->SlicePostings(range, prefix_top_k);
        if (slice.empty()) {
          continue;
        }
        const std::string py = FormatSyllablePinyin(arc.syllable_ids, arc.syllable_count);
        for (const auto& entry : slice) {
          const std::string_view word_text = core_dict_->GetWordText(entry);
          if (word_text.empty()) {
            continue;
          }
          KenLmState ignored{};
          const float lm = (kenlm_ != nullptr && kenlm_->is_open())
                               ? kenlm_->Score(root_lm, word_text, &ignored)
                               : 0.0f;
          const float lex = DecodeLogpQ8(entry.logp_q8);
          const float usr =
              user_score_fn_ ? user_score_fn_(arc.syllable_ids, arc.syllable_count, word_text)
                             : 0.0f;
          const uint16_t chars = UnpackCharCount(entry.meta);
          const float seg_pen = WordSegPenalty(chars);

          RawDecodedCandidate r{};
          r.cand.text.assign(word_text.data(), word_text.size());
          r.cand.display_pinyin = py;
          r.cand.digit_start = digit_offset;
          r.cand.digit_end = static_cast<uint16_t>(digit_offset + end);
          r.cand.char_count = chars;
          r.cand.bucket = CandidateBucket::kBucket2_PrefixAnchor;
          r.cand.is_full_cover = false;
          r.cand.is_fallback = false;
          r.lm_score = lm;
          r.lex_score = lex;
          r.user_score = usr;
          r.seg_penalty = seg_pen;
          r.word_count = 1;
          r.syllable_count = arc.syllable_count;
          r.is_exact_core_word = false;
          r.syllable_ids.assign(arc.syllable_ids, arc.syllable_ids + arc.syllable_count);
          BeamHypothesis::WordSpanMeta span{};
          span.text_offset = 0;
          span.text_len = static_cast<uint16_t>(word_text.size());
          span.syl_offset = 0;
          span.syl_count = arc.syllable_count;
          r.word_spans.push_back(span);
          r.cand.total_score = w.w_lm * lm + w.w_lex * lex + w.w_user * usr -
                               w.w_word_count_pen * seg_pen;
          out_bundle->candidates.push_back(std::move(r));
        }
      }
    }
  }

  // 5. Isolated Fallback Dict hits (Bucket 4 input; strictly never enters multi-word Lattice).
  if (fallback_dict_ != nullptr && fallback_dict_->is_open()) {
    for (const auto& edge : dag_.Layer(n)) {
      if (edge.start != 0 || edge.is_fuzzy() || !EdgeAllowedByLocks(edge)) {
        continue;
      }
      const PostingRange range = fallback_dict_->LookupSingle(edge.syllable_id);
      const WordEntrySlice slice =
          fallback_dict_->SlicePostings(range, kMaxFallbackSinglePostings);
      if (slice.empty()) {
        continue;
      }
      const std::string py = FormatSyllablePinyin(&edge.syllable_id, 1);
      for (const auto& entry : slice) {
        const std::string_view word_text = fallback_dict_->GetWordText(entry);
        if (word_text.empty()) {
          continue;
        }
        KenLmState ignored{};
        const float lm = (kenlm_ != nullptr && kenlm_->is_open())
                             ? kenlm_->Score(root_lm, word_text, &ignored)
                             : 0.0f;
        const float lex = DecodeLogpQ8(entry.logp_q8);
        const uint16_t chars = UnpackCharCount(entry.meta);
        const float seg_pen = WordSegPenalty(chars);

        RawDecodedCandidate r{};
        r.cand.text.assign(word_text.data(), word_text.size());
        r.cand.display_pinyin = py;
        r.cand.digit_start = digit_offset;
        r.cand.digit_end = static_cast<uint16_t>(digit_offset + n);
        r.cand.char_count = chars;
        r.cand.bucket = CandidateBucket::kBucket4_FallbackRare;
        r.cand.is_full_cover = true;
        r.cand.is_fallback = true;
        r.lm_score = lm;
        r.lex_score = lex;
        r.seg_penalty = seg_pen;
        r.word_count = 1;
        r.syllable_count = 1;
        r.syllable_ids.push_back(edge.syllable_id);
        BeamHypothesis::WordSpanMeta span{0, static_cast<uint16_t>(word_text.size()), 0, 1};
        r.word_spans.push_back(span);
        r.cand.total_score = w.w_lm * lm + w.w_lex * lex - w.w_word_count_pen * seg_pen;
        out_bundle->candidates.push_back(std::move(r));
      }
    }

    const uint16_t eff_syls = std::max<uint16_t>(1, out_bundle->best_full_syllable_count);
    const float effective_exact_floor =
        (eff_syls <= 3)
            ? config_.typo.trigger_exact_score_floor
            : (config_.typo.trigger_exact_score_floor * static_cast<float>(eff_syls) / 3.0f);
    const bool allow_full_proper_fallback =
        !out_bundle->has_exact_core_word &&
        (!out_bundle->has_exact_0edit_full ||
         out_bundle->best_exact_0edit_score < effective_exact_floor);
    if (allow_full_proper_fallback) {
      std::vector<std::vector<TriePrefixState>> fb_layers(n + 1);
      const auto* fb_nodes = fallback_dict_->trie_nodes();
      const uint16_t max_span = std::min<uint16_t>(
          static_cast<uint16_t>(8), std::max<uint16_t>(1, config_.max_syllables_span));

      for (size_t pos = 1; pos <= n; ++pos) {
        if (dag_.keys()[pos - 1] == '\'') {
          fb_layers[pos] = fb_layers[pos - 1];
          continue;
        }
        for (const auto& edge : dag_.Layer(pos)) {
          if (edge.is_fuzzy() || !EdgeAllowedByLocks(edge)) {
            continue;
          }
          if (edge.start == 0) {
            const uint32_t child = fallback_dict_->FindChild(0, edge.syllable_id);
            if (child != kInvalidTrieNode && fb_nodes[child].child_count > 0 && max_span > 1) {
              TriePrefixState st{};
              st.word_start = 0;
              st.trie_node = child;
              st.syllable_count = 1;
              st.syllable_ids[0] = edge.syllable_id;
              fb_layers[pos].push_back(st);
            }
          } else {
            for (const auto& prev : fb_layers[edge.start]) {
              if (prev.syllable_count >= max_span) {
                continue;
              }
              const uint32_t child = fallback_dict_->FindChild(prev.trie_node, edge.syllable_id);
              if (child == kInvalidTrieNode) {
                continue;
              }
              TriePrefixState st = prev;
              st.trie_node = child;
              st.syllable_count = static_cast<uint8_t>(prev.syllable_count + 1);
              st.syllable_ids[prev.syllable_count] = edge.syllable_id;
              if (pos == n) {
                const PostingRange range = fallback_dict_->NodePostings(child);
                const WordEntrySlice slice =
                    fallback_dict_->SlicePostings(range, kMaxFallbackFullPostings);
                const std::string py = FormatSyllablePinyin(st.syllable_ids, st.syllable_count);
                for (const auto& entry : slice) {
                  const std::string_view word_text = fallback_dict_->GetWordText(entry);
                  if (word_text.empty()) {
                    continue;
                  }
                  KenLmState next_lm{};
                  const float lm = (kenlm_ != nullptr && kenlm_->is_open())
                                       ? kenlm_->Score(root_lm, word_text, &next_lm)
                                       : 0.0f;
                  const float eos = (kenlm_ != nullptr && kenlm_->is_open())
                                        ? kenlm_->ScoreEndSentence(next_lm)
                                        : 0.0f;
                  const float lex = DecodeLogpQ8(entry.logp_q8);
                  const uint16_t chars = UnpackCharCount(entry.meta);
                  const float seg_pen = WordSegPenalty(chars);

                  RawDecodedCandidate r{};
                  r.cand.text.assign(word_text.data(), word_text.size());
                  r.cand.display_pinyin = py;
                  r.cand.digit_start = digit_offset;
                  r.cand.digit_end = static_cast<uint16_t>(digit_offset + n);
                  r.cand.char_count = chars;
                  r.cand.bucket = CandidateBucket::kBucket4_FallbackRare;
                  r.cand.is_full_cover = true;
                  r.cand.is_fallback = true;
                  r.lm_score = lm + eos;
                  r.lex_score = lex;
                  r.seg_penalty = seg_pen;
                  r.word_count = 1;
                  r.syllable_count = st.syllable_count;
                  r.syllable_ids.assign(st.syllable_ids, st.syllable_ids + st.syllable_count);
                  BeamHypothesis::WordSpanMeta span{
                      0, static_cast<uint16_t>(word_text.size()), 0, st.syllable_count};
                  r.word_spans.push_back(span);
                  r.cand.total_score =
                      w.w_lm * (lm + eos) + w.w_lex * lex - w.w_word_count_pen * seg_pen;
                  out_bundle->candidates.push_back(std::move(r));
                }
              } else if (fb_nodes[child].child_count > 0 && st.syllable_count < max_span) {
                fb_layers[pos].push_back(st);
              }
            }
          }
        }
      }
    }
  }
}

}  // namespace qizi::t9

#include "qizi/beam_decoder.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <limits>
#include <stdexcept>
#include <unordered_set>
#include <utility>

namespace qizi::t9 {

namespace {

inline constexpr size_t kLongCodeBeamThreshold = 15;
inline constexpr uint16_t kSoftBudgetNarrowBeam = 8;
inline constexpr uint16_t kMinHomophonesHardFloor = 8;
inline constexpr size_t kMaxTypoBeamWidth = 20;
inline constexpr size_t kTypoExpandPrevCap = 12;
inline constexpr uint32_t kTypoExpandPostingCap = 6;
inline constexpr uint32_t kMaxSingleSylDirectPostings = 32;
inline constexpr uint32_t kMaxFallbackSinglePostings = 16;
inline constexpr uint32_t kMaxFallbackFullPostings = 8;

uint64_t DefaultSteadyClockUs() noexcept {
  const auto now = std::chrono::steady_clock::now().time_since_epoch();
  return static_cast<uint64_t>(
      std::chrono::duration_cast<std::chrono::microseconds>(now).count());
}

float WordSegPenalty(uint16_t char_count) noexcept {
  const uint16_t c = (char_count == 0) ? 1 : char_count;
  return 0.85f + 0.15f * static_cast<float>(c);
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

  exact_trie_layers_.resize(1);
  typo_trie_layers_.resize(1);
  beam_layers_.resize(1);

  BeamHypothesis root{};
  root.digit_end = 0;
  if (kenlm_ != nullptr && kenlm_->is_open()) {
    KenLmState st = kenlm_->BeginSentenceState();
    if (!left_context_words_.empty()) {
      st = kenlm_->AdvanceContext(st, left_context_words_);
    }
    root.lm_state = st;
  }
  beam_layers_[0].exact_beam.push_back(std::move(root));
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
                                            std::vector<LatticeWordArc>* out_arcs,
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

    // 1. Start a new 1-syllable word from Trie root (node 0).
    const uint32_t root_child = core_dict_->FindChild(0, edge.syllable_id);
    if (root_child != kInvalidTrieNode) {
      const TrieNode& node = trie_nodes[root_child];
      if (node.posting_count > 0) {
        LatticeWordArc arc{};
        arc.word_start = edge.start;
        arc.word_end = static_cast<uint16_t>(pos);
        arc.trie_node = root_child;
        arc.syllable_count = 1;
        arc.fuzzy_count = edge_fuzzy;
        arc.edit_count = edge_edit;
        arc.first_edit_pos = edge.edit_pos;
        arc.last_edit_pos = edge.edit_pos;
        arc.syllable_ids[0] = edge.syllable_id;
        out_arcs->push_back(arc);
      }
      if (node.child_count > 0 && max_span > 1) {
        TriePrefixState st{};
        st.word_start = edge.start;
        st.trie_node = root_child;
        st.syllable_count = 1;
        st.fuzzy_count = edge_fuzzy;
        st.edit_count = edge_edit;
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
        LatticeWordArc arc{};
        arc.word_start = prev.word_start;
        arc.word_end = static_cast<uint16_t>(pos);
        arc.trie_node = child;
        arc.syllable_count = new_syls;
        arc.fuzzy_count = new_fuzzy;
        arc.edit_count = new_edits;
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
          LatticeWordArc arc{};
          arc.word_start = prev.word_start;
          arc.word_end = static_cast<uint16_t>(pos);
          arc.trie_node = child;
          arc.syllable_count = new_syls;
          arc.fuzzy_count = new_fuzzy;
          arc.edit_count = prev.edit_count;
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

  ++stats_.layers_computed;

  if (pos == 0 || pos > dag_.length()) {
    return;
  }

  // Separator boundary '\'' carries Beam & multi-syllable Trie frontier across the apostrophe
  // while Syllables themselves remain strictly forbidden from crossing '\''.
  if (dag_.keys()[pos - 1] == '\'') {
    exact_trie = exact_trie_layers_[pos - 1];
    typo_trie = typo_trie_layers_[pos - 1];
    layer = beam_layers_[pos - 1];
    for (auto& h : layer.exact_beam) {
      h.digit_end = static_cast<uint16_t>(pos);
    }
    for (auto& h : layer.typo_beam) {
      h.digit_end = static_cast<uint16_t>(pos);
    }
    return;
  }

  if (core_dict_ == nullptr || !core_dict_->is_open()) {
    return;
  }

  if (!CheckBudget(start_us, hit_soft, hit_hard)) {
    return;
  }

  std::vector<LatticeWordArc> exact_arcs;
  std::vector<LatticeWordArc> typo_arcs;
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

  // Pass 2: 3x3 T9 1-edit adjacent-key sub & omission (disabled automatically on soft budget).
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

  auto dedup_arcs = [](std::vector<LatticeWordArc>* arcs) {
    std::sort(arcs->begin(), arcs->end(), [](const LatticeWordArc& a, const LatticeWordArc& b) {
      if (a.word_start != b.word_start) return a.word_start < b.word_start;
      if (a.trie_node != b.trie_node) return a.trie_node < b.trie_node;
      if (a.edit_count != b.edit_count) return a.edit_count < b.edit_count;
      if (a.fuzzy_count != b.fuzzy_count) return a.fuzzy_count < b.fuzzy_count;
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
  };
  dedup_trie(&exact_trie);
  dedup_trie(&typo_trie);

  const uint32_t single_syl_homophones =
      std::max<uint32_t>(kMinHomophonesHardFloor, config_.min_homophones_per_syl);
  const uint32_t multi_syl_top_k =
      std::max<uint32_t>(kMinHomophonesHardFloor, config_.min_homophones_per_syl);
  const RankerWeights& w = config_.weights;
  const uint16_t min_syl_per_edit =
      std::max<uint16_t>(1, static_cast<uint16_t>(config_.typo.min_syllables_per_edit));

  struct PendingHyp {
    const BeamHypothesis* prev = nullptr;
    const LatticeWordArc* arc = nullptr;
    const WordEntry* entry = nullptr;
    KenLmState next_lm{};
    float lm_score = 0.0f;
    float lex_score = 0.0f;
    float user_score = 0.0f;
    float seg_penalty = 0.0f;
    float total_score = 0.0f;
    uint16_t char_count = 0;
    uint16_t syllable_count = 0;
    uint16_t word_count = 0;
    uint16_t last_edit_pos = 0;
    uint8_t fuzzy_count = 0;
    uint8_t edit_count = 0;
    uint8_t abbrev_count = 0;
    bool has_edit = false;
  };

  std::vector<PendingHyp> cand_exact_refs;
  std::vector<PendingHyp> cand_typo_refs;
  cand_exact_refs.reserve(256);
  cand_typo_refs.reserve(256);

  auto expand_from_beam = [&](const std::vector<BeamHypothesis>& prev_beam,
                              const LatticeWordArc& arc,
                              std::vector<PendingHyp>* out_refs,
                              bool is_typo_target) {
    if (prev_beam.empty()) {
      return;
    }
    const PostingRange range = core_dict_->NodePostings(arc.trie_node);
    const uint32_t base_limit = (arc.syllable_count == 1) ? single_syl_homophones : multi_syl_top_k;
    const uint32_t limit = is_typo_target ? std::min(base_limit, kTypoExpandPostingCap) : base_limit;
    const WordEntrySlice postings = core_dict_->SlicePostings(range, limit);
    if (postings.empty()) {
      return;
    }

    const size_t prev_limit =
        is_typo_target ? std::min(prev_beam.size(), kTypoExpandPrevCap) : prev_beam.size();
    size_t inner_checks = 0;

    for (size_t pi = 0; pi < prev_limit; ++pi) {
      const auto& prev = prev_beam[pi];
      if ((++inner_checks & 3u) == 0u) {
        if (!CheckBudget(start_us, hit_soft, hit_hard)) {
          return;
        }
        if (is_typo_target && *hit_soft) {
          return;
        }
      }

      const uint16_t new_syls = static_cast<uint16_t>(prev.syllable_count + arc.syllable_count);
      const uint8_t new_edits = static_cast<uint8_t>(prev.edit_count + arc.edit_count);

      if (new_edits > 0) {
        // Hard Constraint 1: at most 1 edit per 4-6 syllables: edits <= max(1, syl / min_syl).
        const uint16_t max_allowed_edits =
            std::max<uint16_t>(1, static_cast<uint16_t>(new_syls / min_syl_per_edit));
        if (new_edits > max_allowed_edits) {
          continue;
        }
        // Hard Constraint 2: forbid consecutive-key 1-edit tolerance.
        if (config_.typo.forbid_consecutive_edits && prev.has_edit && arc.edit_count > 0) {
          if (arc.first_edit_pos <= prev.last_edit_pos + 1) {
            continue;
          }
        }
      }

      for (const auto& entry : postings) {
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

        PendingHyp ref{};
        ref.prev = &prev;
        ref.arc = &arc;
        ref.entry = &entry;
        ref.next_lm = next_lm;
        ref.lm_score = prev.lm_score + step_lm;
        ref.lex_score = prev.lex_score + logp_lex;
        ref.user_score = prev.user_score + step_user;
        ref.seg_penalty = prev.seg_penalty + step_seg;
        ref.char_count = static_cast<uint16_t>(prev.char_count + w_chars);
        ref.syllable_count = new_syls;
        ref.word_count = static_cast<uint16_t>(prev.word_count + 1);
        ref.fuzzy_count = static_cast<uint8_t>(prev.fuzzy_count + arc.fuzzy_count);
        ref.edit_count = new_edits;
        ref.abbrev_count = prev.abbrev_count;
        ref.has_edit = prev.has_edit || (arc.edit_count > 0);
        ref.last_edit_pos = (arc.edit_count > 0) ? arc.last_edit_pos : prev.last_edit_pos;

        // Unified scoring formula (Spec Section VI.4; </s> & exact_core_bonus added at full cover).
        ref.total_score =
            w.w_lm * ref.lm_score +
            w.w_lex * ref.lex_score +
            w.w_user * ref.user_score -
            w.w_word_count_pen * ref.seg_penalty -
            w.w_fuzzy_pen * static_cast<float>(ref.fuzzy_count) -
            w.w_1edit_pen * static_cast<float>(ref.edit_count) -
            w.w_abbrev_pen * static_cast<float>(ref.abbrev_count);

        out_refs->push_back(ref);
      }
    }
  };

  auto materialize_top_beam = [&](std::vector<PendingHyp>* refs,
                                  size_t max_width,
                                  std::vector<BeamHypothesis>* out_beam) {
    out_beam->clear();
    if (refs->empty() || max_width == 0) {
      return;
    }
    auto ref_better = [this](const PendingHyp& a, const PendingHyp& b) {
      if (a.total_score != b.total_score) return a.total_score > b.total_score;
      if (a.edit_count != b.edit_count) return a.edit_count < b.edit_count;
      if (a.fuzzy_count != b.fuzzy_count) return a.fuzzy_count < b.fuzzy_count;
      if (a.word_count != b.word_count) return a.word_count < b.word_count;
      if (a.char_count != b.char_count) return a.char_count < b.char_count;
      if (a.prev->text != b.prev->text) return a.prev->text < b.prev->text;
      return core_dict_->GetWordText(*a.entry) < core_dict_->GetWordText(*b.entry);
    };
    const size_t sort_limit = std::min(refs->size(), max_width * 4);
    if (sort_limit < refs->size()) {
      std::partial_sort(refs->begin(), refs->begin() + static_cast<std::ptrdiff_t>(sort_limit),
                        refs->end(), ref_better);
    } else {
      std::sort(refs->begin(), refs->end(), ref_better);
    }

    std::unordered_set<std::string> seen_text;
    seen_text.reserve(max_width * 2);
    out_beam->reserve(max_width);

    const size_t scan_limit = std::min(refs->size(), sort_limit);
    for (size_t i = 0; i < scan_limit && out_beam->size() < max_width; ++i) {
      const PendingHyp& ref = (*refs)[i];
      const BeamHypothesis& prev = *ref.prev;
      const LatticeWordArc& arc = *ref.arc;
      const std::string_view word_text = core_dict_->GetWordText(*ref.entry);

      std::string full_text;
      full_text.reserve(prev.text.size() + word_text.size());
      full_text.append(prev.text);
      full_text.append(word_text.data(), word_text.size());
      if (!seen_text.insert(full_text).second) {
        continue;
      }

      BeamHypothesis next{};
      next.text = std::move(full_text);
      next.syllable_ids.reserve(prev.syllable_ids.size() + arc.syllable_count);
      next.syllable_ids.assign(prev.syllable_ids.begin(), prev.syllable_ids.end());
      for (uint8_t si = 0; si < arc.syllable_count; ++si) {
        next.syllable_ids.push_back(arc.syllable_ids[si]);
      }

      next.word_spans.reserve(prev.word_spans.size() + 1);
      next.word_spans = prev.word_spans;
      BeamHypothesis::WordSpanMeta span{};
      span.text_offset = static_cast<uint16_t>(prev.text.size());
      span.text_len = static_cast<uint16_t>(word_text.size());
      span.syl_offset = static_cast<uint8_t>(prev.syllable_ids.size());
      span.syl_count = arc.syllable_count;
      next.word_spans.push_back(span);

      const std::string arc_pinyin = FormatSyllablePinyin(arc.syllable_ids, arc.syllable_count);
      next.display_pinyin.reserve(prev.display_pinyin.size() + arc_pinyin.size() + 1);
      next.display_pinyin.append(prev.display_pinyin);
      if (!next.display_pinyin.empty() && !arc_pinyin.empty()) {
        next.display_pinyin.push_back('\'');
      }
      next.display_pinyin.append(arc_pinyin);

      next.lm_state = ref.next_lm;
      next.lm_score = ref.lm_score;
      next.lex_score = ref.lex_score;
      next.user_score = ref.user_score;
      next.seg_penalty = ref.seg_penalty;
      next.digit_end = static_cast<uint16_t>(pos);
      next.char_count = ref.char_count;
      next.syllable_count = ref.syllable_count;
      next.word_count = ref.word_count;
      next.fuzzy_count = ref.fuzzy_count;
      next.edit_count = ref.edit_count;
      next.abbrev_count = ref.abbrev_count;
      next.has_edit = ref.has_edit;
      next.last_edit_pos = ref.last_edit_pos;
      next.total_score = ref.total_score;
      out_beam->push_back(std::move(next));
    }
  };

  // Lane A: exact_beam[prev] + 0-edit arc -> exact_beam[pos] (100% isolated from 1-edit noise).
  for (const auto& arc : exact_arcs) {
    if (!CheckBudget(start_us, hit_soft, hit_hard)) {
      break;
    }
    expand_from_beam(beam_layers_[arc.word_start].exact_beam, arc, &cand_exact_refs, false);
    if (*hit_hard) {
      break;
    }
  }

  // Lane B: typo_beam[pos] (only when 1-edit is enabled and soft budget has NOT tripped).
  if (!(*hit_hard) && want_1edit && !(*hit_soft)) {
    // B1: exact_beam[prev] + 1-edit arc -> typo_beam[pos]
    for (const auto& arc : typo_arcs) {
      if (!CheckBudget(start_us, hit_soft, hit_hard) || *hit_soft) {
        break;
      }
      expand_from_beam(beam_layers_[arc.word_start].exact_beam, arc, &cand_typo_refs, true);
    }
    // B2: typo_beam[prev] + 0-edit arc -> typo_beam[pos]
    if (!(*hit_hard) && !(*hit_soft)) {
      for (const auto& arc : exact_arcs) {
        if (!CheckBudget(start_us, hit_soft, hit_hard) || *hit_soft) {
          break;
        }
        expand_from_beam(beam_layers_[arc.word_start].typo_beam, arc, &cand_typo_refs, true);
      }
    }
    // B3: typo_beam[prev] + 1-edit arc -> typo_beam[pos] (only when multi-edit is feasible)
    if (!(*hit_hard) && !(*hit_soft) && pos >= static_cast<size_t>(min_syl_per_edit) * 3) {
      for (const auto& arc : typo_arcs) {
        if (!CheckBudget(start_us, hit_soft, hit_hard) || *hit_soft) {
          break;
        }
        expand_from_beam(beam_layers_[arc.word_start].typo_beam, arc, &cand_typo_refs, true);
      }
    }
  }

  const uint16_t active_beam_width = EffectiveBeamWidthForPos(pos, *hit_soft);
  materialize_top_beam(&cand_exact_refs, active_beam_width, &layer.exact_beam);

  if (!(*hit_soft) && want_1edit) {
    const size_t typo_width = std::min<size_t>(active_beam_width, kMaxTypoBeamWidth);
    materialize_top_beam(&cand_typo_refs, typo_width, &layer.typo_beam);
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
  // Find the furthest already-populated layer and perform a fast greedy single-syllable
  // completion using only Top-1 Core postings so hard cutoff still returns a usable hypothesis.
  size_t best_pos = 0;
  for (size_t p = target_pos; p > 0; --p) {
    if (!beam_layers_[p - 1].exact_beam.empty()) {
      best_pos = p - 1;
      break;
    }
  }
  if (beam_layers_[best_pos].exact_beam.empty()) {
    return;
  }

  BeamHypothesis cur = beam_layers_[best_pos].exact_beam.front();
  if (core_dict_ == nullptr || !core_dict_->is_open()) {
    beam_layers_[target_pos].exact_beam.push_back(std::move(cur));
    return;
  }

  size_t p = best_pos;
  const RankerWeights& w = config_.weights;
  while (p < target_pos) {
    if (dag_.keys()[p] == '\'') {
      ++p;
      cur.digit_end = static_cast<uint16_t>(p);
      continue;
    }
    // Greedily pick the longest exact edge starting at p with a Core Dict posting.
    bool advanced = false;
    const size_t max_end = std::min(target_pos, p + kMaxSyllableLen);
    for (size_t end = max_end; end > p; --end) {
      for (const auto& edge : dag_.Layer(end)) {
        if (edge.start != p || edge.is_fuzzy() || !EdgeAllowedByLocks(edge)) {
          continue;
        }
        const PostingRange range = core_dict_->LookupSingle(edge.syllable_id);
        const WordEntrySlice slice = core_dict_->SlicePostings(range, 1);
        if (slice.empty()) {
          continue;
        }
        const WordEntry& entry = slice[0];
        const std::string_view word_text = core_dict_->GetWordText(entry);
        const float logp_lex = DecodeLogpQ8(entry.logp_q8);
        const uint16_t w_chars = UnpackCharCount(entry.meta);
        KenLmState next_lm = cur.lm_state;
        const float step_lm = (kenlm_ != nullptr && kenlm_->is_open())
                                  ? kenlm_->Score(cur.lm_state, word_text, &next_lm)
                                  : 0.0f;
        BeamHypothesis::WordSpanMeta span{};
        span.text_offset = static_cast<uint16_t>(cur.text.size());
        span.text_len = static_cast<uint16_t>(word_text.size());
        span.syl_offset = static_cast<uint8_t>(cur.syllable_ids.size());
        span.syl_count = 1;
        cur.word_spans.push_back(span);
        cur.syllable_ids.push_back(edge.syllable_id);
        cur.text.append(word_text.data(), word_text.size());
        const std::string py = FormatSyllablePinyin(&edge.syllable_id, 1);
        if (!cur.display_pinyin.empty() && !py.empty()) {
          cur.display_pinyin.push_back('\'');
        }
        cur.display_pinyin.append(py);
        cur.lm_state = next_lm;
        cur.lm_score += step_lm;
        cur.lex_score += logp_lex;
        cur.seg_penalty += WordSegPenalty(w_chars);
        cur.char_count = static_cast<uint16_t>(cur.char_count + w_chars);
        cur.syllable_count = static_cast<uint16_t>(cur.syllable_count + 1);
        cur.word_count = static_cast<uint16_t>(cur.word_count + 1);
        cur.digit_end = static_cast<uint16_t>(end);
        cur.total_score = w.w_lm * cur.lm_score + w.w_lex * cur.lex_score +
                          w.w_user * cur.user_score - w.w_word_count_pen * cur.seg_penalty;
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

  if (cur.digit_end == target_pos) {
    beam_layers_[target_pos].exact_beam.push_back(std::move(cur));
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
  const auto& top_layer = beam_layers_[n];

  auto finalize_full_hyp = [&](const BeamHypothesis& h) -> Candidate {
    Candidate c{};
    c.text = h.text;
    c.display_pinyin = h.display_pinyin;
    c.digit_start = digit_offset;
    c.digit_end = static_cast<uint16_t>(digit_offset + n);
    c.char_count = h.char_count;
    c.is_full_cover = true;
    c.is_fallback = false;
    c.used_fuzzy = (h.fuzzy_count > 0);
    c.used_1edit = (h.edit_count > 0);

    const float eos_lm = (kenlm_ != nullptr && kenlm_->is_open())
                             ? kenlm_->ScoreEndSentence(h.lm_state)
                             : 0.0f;
    float score = h.total_score + w.w_lm * eos_lm;
    if (h.word_count == 1 && !c.used_fuzzy && !c.used_1edit && h.abbrev_count == 0) {
      score += w.exact_core_bonus;
    }
    c.total_score = score;
    return c;
  };

  // 1. Collect full-cover 0-edit (exact and fuzzy) hypotheses from exact_beam[n].
  std::vector<Candidate> exact_full;
  std::vector<Candidate> fuzzy_full;
  bool has_exact_core_word = false;
  for (const auto& h : top_layer.exact_beam) {
    Candidate c = finalize_full_hyp(h);
    if (c.used_fuzzy) {
      c.bucket = CandidateBucket::kBucket3_FuzzyOrTypo;
      fuzzy_full.push_back(std::move(c));
    } else {
      c.bucket = CandidateBucket::kBucket1_AltFull;
      if (h.word_count == 1) {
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

  // 2. Collect full-cover 1-edit hypotheses from typo_beam[n].
  std::vector<Candidate> typo_full;
  for (const auto& h : top_layer.typo_beam) {
    Candidate c = finalize_full_hyp(h);
    c.bucket = CandidateBucket::kBucket3_FuzzyOrTypo;
    typo_full.push_back(std::move(c));
  }
  std::sort(typo_full.begin(), typo_full.end(), cand_score_desc);

  // 3. Enforce Anti-False-Positive Hard Constraint 4 (Spec Section V.3):
  //    1-edit may promote to Bucket 0 (Top-1) ONLY IF no 0-edit exact full-cover path exists
  //    OR its best score is below syllable-normalized `trigger_exact_score_floor`.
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
    if (!has_exact_0edit_full || typo_full.front().total_score > best_exact_0edit_score) {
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

  // Merge fuzzy and non-promoted 1-edit into Bucket 3.
  for (auto& c : fuzzy_full) {
    bucket3.push_back(std::move(c));
  }
  for (auto& c : typo_full) {
    bucket3.push_back(std::move(c));
  }
  std::sort(bucket3.begin(), bucket3.end(), cand_score_desc);

  // 4. Collect Core Dict prefix anchor words covering [0, end) with end < n into Bucket 2.
  //    Ordered by digit_end descending, then static/LM score descending.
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
      // Single-word Core Dict matches starting at 0 and ending at `end` exist in exact_beam[end]
      // with word_count == 1 && fuzzy_count == 0, AND directly in exact_trie_layers_[end] / root
      // single-syllable edges. Collect from beam_layers_[end].exact_beam where word_count == 1,
      // plus any exact Trie node ending at `end` starting at 0.
      std::vector<Candidate> span_prefixes;
      for (const auto& st : exact_trie_layers_[end]) {
        if (st.word_start != 0 || st.fuzzy_count > 0 || st.edit_count > 0) {
          continue;
        }
        const PostingRange range = core_dict_->NodePostings(st.trie_node);
        const WordEntrySlice slice = core_dict_->SlicePostings(range, prefix_top_k);
        if (slice.empty()) {
          continue;
        }
        const std::string py = FormatSyllablePinyin(st.syllable_ids, st.syllable_count);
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

      // Also include 1-syllable exact Core words at [0, end) whose Trie node is a leaf
      // (child_count == 0 nodes are not pushed to exact_trie_layers_).
      for (const auto& edge : dag_.Layer(end)) {
        if (edge.start != 0 || edge.is_fuzzy() || !EdgeAllowedByLocks(edge)) {
          continue;
        }
        const uint32_t node_idx = core_dict_->FindChild(0, edge.syllable_id);
        if (node_idx == kInvalidTrieNode) {
          continue;
        }
        const PostingRange range = core_dict_->NodePostings(node_idx);
        const WordEntrySlice slice = core_dict_->SlicePostings(range, prefix_top_k);
        if (slice.empty()) {
          continue;
        }
        const std::string py = FormatSyllablePinyin(&edge.syllable_id, 1);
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

      // Also include multi-syllable leaf Core words covering [0, end) via exact_beam[end].
      for (const auto& h : beam_layers_[end].exact_beam) {
        if (h.word_count != 1 || h.fuzzy_count > 0 || h.edit_count > 0) {
          continue;
        }
        Candidate c{};
        c.text = h.text;
        c.display_pinyin = h.display_pinyin;
        c.digit_start = digit_offset;
        c.digit_end = static_cast<uint16_t>(digit_offset + end);
        c.char_count = h.char_count;
        c.bucket = CandidateBucket::kBucket2_PrefixAnchor;
        c.total_score = h.total_score;
        c.is_full_cover = false;
        c.is_fallback = false;
        span_prefixes.push_back(std::move(c));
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

  // 5. Core / Fallback Physical Hard Isolation (Spec Section IV.1):
  //    fallback_dict_ NEVER participates in multi-word Beam. It is queried read-only ONLY in:
  //    (a) Exact single-syllable full span [0, n) -> Bucket 4;
  //    (b) Exact multi-syllable proper-noun full span [0, n) ONLY when Core Dict has no exact
  //        full-cover word AND no high-score exact 0-edit full-cover sentence -> Bucket 4.
  if (fallback_dict_ != nullptr && fallback_dict_->is_open()) {
    const KenLmState root_lm = beam_layers_[0].exact_beam.empty()
                                   ? KenLmState{}
                                   : beam_layers_[0].exact_beam.front().lm_state;

    // (a) Single-syllable exact span [0, n).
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

    // (b) Full-span rare proper noun fallback ONLY when Core has no exact full word AND
    //     no high-score exact 0-edit full-cover sentence.
    const bool allow_full_proper_fallback =
        !has_exact_core_word &&
        (!has_exact_0edit_full || best_exact_0edit_score < config_.typo.trigger_exact_score_floor);
    if (allow_full_proper_fallback) {
      // Forward Trie walk on fallback_dict_ over exact 0-edit DAG edges only (single entry only).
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

  // Assemble buckets in strict order (Bucket 0 -> 1 -> 2 -> 3 -> 4), deduplicating identical
  // (text, digit_end) while keeping the highest-priority bucket.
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
  const auto& top_layer = beam_layers_[n];
  const KenLmState root_lm = beam_layers_[0].exact_beam.empty()
                                 ? KenLmState{}
                                 : beam_layers_[0].exact_beam.front().lm_state;

  // Determine whether the active tail covers >= 2 syllables (used by Rule B).
  // True if there is a multi-syllable path in exact_beam[n], OR a separator '\'' exists,
  // OR there is a valid prefix syllable ending strictly inside [1, n) with further digits after it.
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
    // Check reachability of >= 2 exact syllables in the DAG.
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
            // Even mid-typing after a complete first syllable (e.g. "jintian" + "t"),
            // the input spans >= 2 syllables (first syllable complete + trailing digit(s)).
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

  auto make_full_raw = [&](const BeamHypothesis& h) -> RawDecodedCandidate {
    RawDecodedCandidate r{};
    r.cand.text = h.text;
    r.cand.display_pinyin = h.display_pinyin;
    r.cand.digit_start = digit_offset;
    r.cand.digit_end = static_cast<uint16_t>(digit_offset + n);
    r.cand.char_count = h.char_count;
    r.cand.is_full_cover = true;
    r.cand.is_fallback = false;
    r.cand.used_fuzzy = (h.fuzzy_count > 0);
    r.cand.used_1edit = (h.edit_count > 0);

    const float eos_lm = (kenlm_ != nullptr && kenlm_->is_open())
                             ? kenlm_->ScoreEndSentence(h.lm_state)
                             : 0.0f;
    r.lm_score = h.lm_score + eos_lm;
    r.lex_score = h.lex_score;
    r.user_score = h.user_score;
    r.seg_penalty = h.seg_penalty;
    r.word_count = h.word_count;
    r.syllable_count = h.syllable_count;
    r.fuzzy_count = h.fuzzy_count;
    r.edit_count = h.edit_count;
    r.abbrev_count = h.abbrev_count;
    r.is_exact_core_word =
        (h.word_count == 1 && !r.cand.used_fuzzy && !r.cand.used_1edit && h.abbrev_count == 0);
    r.syllable_ids = h.syllable_ids;
    r.word_spans = h.word_spans;

    float score = w.w_lm * r.lm_score + w.w_lex * r.lex_score + w.w_user * r.user_score -
                  w.w_word_count_pen * r.seg_penalty -
                  w.w_fuzzy_pen * static_cast<float>(r.fuzzy_count) -
                  w.w_1edit_pen * static_cast<float>(r.edit_count) -
                  w.w_abbrev_pen * static_cast<float>(r.abbrev_count);
    if (r.is_exact_core_word) {
      score += w.exact_core_bonus;
    }
    r.cand.total_score = score;
    return r;
  };

  // 1. Full-cover 0-edit (exact + fuzzy) hypotheses from exact_beam[n].
  for (const auto& h : top_layer.exact_beam) {
    RawDecodedCandidate r = make_full_raw(h);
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

  // 2. Full-cover 1-edit hypotheses from typo_beam[n].
  for (const auto& h : top_layer.typo_beam) {
    RawDecodedCandidate r = make_full_raw(h);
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

  // 3b. Direct single-syllable full-cover lookup (up to 32 Core postings per exact syllable
  //     so single-character T9 queries never truncate common L1 homophones like '兆'/'例').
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

  // 3c. Single-key T9 initial lookup (n == 1, e.g. '2'..'9'): emit top high-frequency Core
  //     single-char words whose initial digit matches the pressed key (e.g. '3'->'的', '7'->'是').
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
  if (core_dict_ != nullptr && core_dict_->is_open()) {
    const uint32_t prefix_top_k =
        std::max<uint32_t>(kMinHomophonesHardFloor, config_.min_homophones_per_syl);

    auto emit_prefix_word = [&](const WordEntry& entry, const uint16_t* sids, size_t syl_cnt,
                                size_t end, const std::string& py) {
      const std::string_view word_text = core_dict_->GetWordText(entry);
      if (word_text.empty()) {
        return;
      }
      KenLmState ignored{};
      const float lm = (kenlm_ != nullptr && kenlm_->is_open())
                           ? kenlm_->Score(root_lm, word_text, &ignored)
                           : 0.0f;
      const float lex = DecodeLogpQ8(entry.logp_q8);
      const float usr = user_score_fn_ ? user_score_fn_(sids, syl_cnt, word_text) : 0.0f;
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
      r.syllable_count = static_cast<uint16_t>(syl_cnt);
      r.is_exact_core_word = false;
      r.syllable_ids.assign(sids, sids + syl_cnt);
      BeamHypothesis::WordSpanMeta span{};
      span.text_offset = 0;
      span.text_len = static_cast<uint16_t>(word_text.size());
      span.syl_offset = 0;
      span.syl_count = static_cast<uint8_t>(syl_cnt);
      r.word_spans.push_back(span);
      r.cand.total_score = w.w_lm * lm + w.w_lex * lex + w.w_user * usr -
                           w.w_word_count_pen * seg_pen;
      out_bundle->candidates.push_back(std::move(r));
    };

    for (size_t end = n; end-- > 1;) {
      if (dag_.keys()[end - 1] == '\'') {
        continue;
      }
      // (a) Non-leaf exact Trie prefixes starting at 0 ending at `end`.
      for (const auto& st : exact_trie_layers_[end]) {
        if (st.word_start != 0 || st.fuzzy_count > 0 || st.edit_count > 0) {
          continue;
        }
        const PostingRange range = core_dict_->NodePostings(st.trie_node);
        const WordEntrySlice slice = core_dict_->SlicePostings(range, prefix_top_k);
        if (slice.empty()) {
          continue;
        }
        const std::string py = FormatSyllablePinyin(st.syllable_ids, st.syllable_count);
        for (const auto& entry : slice) {
          emit_prefix_word(entry, st.syllable_ids, st.syllable_count, end, py);
        }
      }

      // (b) 1-syllable exact Core words at [0, end) (covers leaf nodes too).
      for (const auto& edge : dag_.Layer(end)) {
        if (edge.start != 0 || edge.is_fuzzy() || !EdgeAllowedByLocks(edge)) {
          continue;
        }
        const uint32_t node_idx = core_dict_->FindChild(0, edge.syllable_id);
        if (node_idx == kInvalidTrieNode) {
          continue;
        }
        const PostingRange range = core_dict_->NodePostings(node_idx);
        const WordEntrySlice slice = core_dict_->SlicePostings(range, prefix_top_k);
        if (slice.empty()) {
          continue;
        }
        const std::string py = FormatSyllablePinyin(&edge.syllable_id, 1);
        for (const auto& entry : slice) {
          emit_prefix_word(entry, &edge.syllable_id, 1, end, py);
        }
      }

      // (c) Multi-syllable leaf Core words covering [0, end) via exact_beam[end].
      for (const auto& h : beam_layers_[end].exact_beam) {
        if (h.word_count != 1 || h.fuzzy_count > 0 || h.edit_count > 0) {
          continue;
        }
        RawDecodedCandidate r{};
        r.cand.text = h.text;
        r.cand.display_pinyin = h.display_pinyin;
        r.cand.digit_start = digit_offset;
        r.cand.digit_end = static_cast<uint16_t>(digit_offset + end);
        r.cand.char_count = h.char_count;
        r.cand.bucket = CandidateBucket::kBucket2_PrefixAnchor;
        r.cand.is_full_cover = false;
        r.cand.is_fallback = false;
        r.lm_score = h.lm_score;
        r.lex_score = h.lex_score;
        r.user_score = h.user_score;
        r.seg_penalty = h.seg_penalty;
        r.word_count = 1;
        r.syllable_count = h.syllable_count;
        r.syllable_ids = h.syllable_ids;
        r.word_spans = h.word_spans;
        r.cand.total_score = h.total_score;
        out_bundle->candidates.push_back(std::move(r));
      }
    }
  }

  // 5. Isolated Fallback Dict hits (Bucket 4 input; strictly never enters multi-word Beam).
  if (fallback_dict_ != nullptr && fallback_dict_->is_open()) {
    // (a) Single-syllable exact span [0, n).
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

    // (b) Exact full-span rare proper noun fallback ONLY when Core has no exact full word AND
    //     no high-score exact 0-edit full-cover sentence.
    const bool allow_full_proper_fallback =
        !out_bundle->has_exact_core_word &&
        (!out_bundle->has_exact_0edit_full ||
         out_bundle->best_exact_0edit_score < config_.typo.trigger_exact_score_floor);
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

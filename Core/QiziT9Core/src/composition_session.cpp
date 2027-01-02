#include "qizi_t9_core.h"

#include <algorithm>
#include <cstdlib>
#include <memory>
#include <optional>
#include <sstream>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

#include "qizi/beam_decoder.h"
#include "qizi/kenlm_model.h"
#include "qizi/qdict_reader.h"
#include "qizi/syllable_dag.h"
#include "qizi/syllable_table.h"
#include "qizi/unified_ranker.h"
#include "qizi/user_db.h"

namespace qizi::t9 {

namespace {

inline constexpr size_t kDefaultFirstPageCandidates = 24;
inline constexpr size_t kMaxExternalContextCodePoints = 8;

// Compute exact UTF-16 code unit length of a UTF-8 string (BMP = 1 unit, non-BMP = 2 units).
uint32_t CountUtf16CodeUnits(std::string_view utf8) noexcept {
  uint32_t units = 0;
  size_t i = 0;
  while (i < utf8.size()) {
    const auto b0 = static_cast<unsigned char>(utf8[i]);
    if (b0 < 0x80u) {
      units += 1;
      i += 1;
    } else if ((b0 & 0xE0u) == 0xC0u) {
      units += 1;
      i += (i + 2 <= utf8.size()) ? 2 : (utf8.size() - i);
    } else if ((b0 & 0xF0u) == 0xE0u) {
      units += 1;
      i += (i + 3 <= utf8.size()) ? 3 : (utf8.size() - i);
    } else if ((b0 & 0xF8u) == 0xF0u) {
      units += 2;  // Supplementary plane code point -> UTF-16 surrogate pair
      i += (i + 4 <= utf8.size()) ? 4 : (utf8.size() - i);
    } else {
      // Malformed stray byte: count conservatively as 1 unit and advance 1 byte.
      units += 1;
      i += 1;
    }
  }
  return units;
}

// Keep at most the trailing `max_codepoints` Unicode code points of `utf8`.
std::string TailUtf8CodePoints(std::string_view utf8, size_t max_codepoints) {
  if (utf8.empty() || max_codepoints == 0) {
    return {};
  }
  std::vector<size_t> starts;
  starts.reserve(utf8.size());
  for (size_t i = 0; i < utf8.size(); ++i) {
    const auto b = static_cast<unsigned char>(utf8[i]);
    if ((b & 0xC0u) != 0x80u) {
      starts.push_back(i);
    }
  }
  if (starts.size() <= max_codepoints) {
    return std::string(utf8);
  }
  const size_t cut = starts[starts.size() - max_codepoints];
  return std::string(utf8.substr(cut));
}

// Segment UTF-8 external left context into KenLM tokens (greedy longest in-vocab up to 4 chars,
// falling back to single code points).
std::vector<std::string> TokenizeExternalContext(std::string_view utf8,
                                                 const KenLmModel* kenlm) {
  std::vector<std::string> tokens;
  if (utf8.empty()) {
    return tokens;
  }
  std::vector<size_t> starts;
  starts.reserve(10);
  for (size_t i = 0; i < utf8.size(); ++i) {
    const auto b = static_cast<unsigned char>(utf8[i]);
    if ((b & 0xC0u) != 0x80u) {
      starts.push_back(i);
    }
  }
  starts.push_back(utf8.size());
  const size_t n_cp = starts.size() - 1;

  size_t idx = 0;
  while (idx < n_cp) {
    // Skip ASCII whitespace.
    const std::string_view cp0 = utf8.substr(starts[idx], starts[idx + 1] - starts[idx]);
    if (cp0.size() == 1 && (cp0[0] == ' ' || cp0[0] == '\t' || cp0[0] == '\n' || cp0[0] == '\r')) {
      ++idx;
      continue;
    }

    size_t best_len = 1;
    if (kenlm != nullptr && kenlm->is_open()) {
      const size_t max_try = std::min<size_t>(4, n_cp - idx);
      for (size_t len = max_try; len >= 2; --len) {
        const std::string_view slice =
            utf8.substr(starts[idx], starts[idx + len] - starts[idx]);
        if (kenlm->HasWord(slice)) {
          best_len = len;
          break;
        }
      }
    }
    tokens.emplace_back(utf8.substr(starts[idx], starts[idx + best_len] - starts[idx]));
    idx += best_len;
  }
  return tokens;
}

std::vector<UserLearnWord> ExtractLearnWords(const RankedCandidate& rc,
                                             uint16_t max_syllables_span) {
  std::vector<UserLearnWord> words;
  if (rc.cand.text.empty() || rc.syllable_ids.empty()) {
    return words;
  }
  if (!rc.word_spans.empty()) {
    for (const auto& sp : rc.word_spans) {
      if (sp.text_len == 0 || sp.syl_count == 0) {
        continue;
      }
      if (static_cast<size_t>(sp.text_offset) + sp.text_len > rc.cand.text.size() ||
          static_cast<size_t>(sp.syl_offset) + sp.syl_count > rc.syllable_ids.size()) {
        continue;
      }
      UserLearnWord lw{};
      lw.text = rc.cand.text.substr(sp.text_offset, sp.text_len);
      lw.syllable_ids.assign(rc.syllable_ids.begin() + sp.syl_offset,
                             rc.syllable_ids.begin() + sp.syl_offset + sp.syl_count);
      words.push_back(std::move(lw));
    }
    // Also record the multi-word combined phrase when within max_syllables_span so multi-word
    // commitments gain phrase-level UserDB recall and roll back atomically in the same tx_id.
    if (rc.word_spans.size() > 1 && rc.syllable_ids.size() <= max_syllables_span) {
      UserLearnWord phrase{};
      phrase.text = rc.cand.text;
      phrase.syllable_ids = rc.syllable_ids;
      words.push_back(std::move(phrase));
    }
  } else {
    UserLearnWord lw{};
    lw.text = rc.cand.text;
    lw.syllable_ids = rc.syllable_ids;
    words.push_back(std::move(lw));
  }
  return words;
}

struct ConfirmedSeg {
  uint16_t digit_start = 0;
  uint16_t digit_end = 0;
  std::string text;
  std::vector<uint16_t> syllable_ids;
  std::vector<UserLearnWord> learn_words;
};

struct SyllableLock {
  uint16_t digit_start = 0;
  uint16_t digit_end = 0;
  uint16_t syllable_id = 0;
};

struct CommitUndoRecord {
  std::string literal_prefix;
  std::string raw_keys;
  std::vector<ConfirmedSeg> locked_segments;
  uint16_t cursor = 0;
  uint16_t keys_pushed_since_last_lock = 0;
  std::vector<SyllableLock> syllable_locks;
  uint32_t committed_utf16_len = 0;
  uint64_t userdb_tx_id = 0;
};

}  // namespace

// ---------------------------------------------------------------------------
// EngineResources
// ---------------------------------------------------------------------------

struct EngineResources::Impl {
  QDictReader core_dict;
  QDictReader fallback_dict;
  SyllableMatcher syllable_matcher;
  KenLmModel kenlm;
  UserDB user_db;
  std::string user_db_path;
};

EngineResources::EngineResources(std::unique_ptr<Impl> impl) : impl_(std::move(impl)) {}

EngineResources::~EngineResources() = default;

std::shared_ptr<EngineResources> EngineResources::Load(const ResourcePaths& paths,
                                                       std::string* error_out) {
  auto impl = std::make_unique<Impl>();

  if (!paths.core_dict_path.empty()) {
    if (!impl->core_dict.Open(paths.core_dict_path, error_out)) {
      return nullptr;
    }
    if (impl->core_dict.kind() != QDictKind::kCore) {
      if (error_out != nullptr) {
        *error_out = "core_dict_path does not contain a Core .qdict (dict_kind != 0)";
      }
      return nullptr;
    }
    impl->syllable_matcher.Build(impl->core_dict.syllable_table(),
                                 impl->core_dict.syllable_count());
  } else {
    impl->syllable_matcher.Build(DefaultSyllableTable().data(),
                                 DefaultSyllableTable().size());
  }

  if (!paths.fallback_dict_path.empty()) {
    if (!impl->fallback_dict.Open(paths.fallback_dict_path, error_out)) {
      return nullptr;
    }
    if (impl->fallback_dict.kind() != QDictKind::kFallback) {
      if (error_out != nullptr) {
        *error_out = "fallback_dict_path does not contain a Fallback .qdict (dict_kind != 1)";
      }
      return nullptr;
    }
  }

  std::string resolved_kenlm_path = paths.kenlm_path;
  if (resolved_kenlm_path.empty()) {
    const char* env_path = std::getenv("QIZI_T9_KENLM_PATH");
    if (env_path != nullptr && env_path[0] != '\0') {
      resolved_kenlm_path = env_path;
    }
  }
  if (!resolved_kenlm_path.empty()) {
    if (!impl->kenlm.Open(resolved_kenlm_path, error_out)) {
      return nullptr;
    }
  }

  impl->user_db_path = paths.user_db_path;
  if (!paths.user_db_path.empty()) {
    if (!impl->user_db.Load(paths.user_db_path, error_out)) {
      return nullptr;
    }
  }

  return std::shared_ptr<EngineResources>(new EngineResources(std::move(impl)));
}

bool EngineResources::FlushAndCloseUserDB(std::string* error_out) {
  if (!impl_) {
    return true;
  }
  return impl_->user_db.FlushAndClose(impl_->user_db_path, error_out);
}

void EngineResources::TrimMemory() {
  if (impl_) {
    impl_->user_db.TrimMemory();
  }
}

// ---------------------------------------------------------------------------
// CompositionSession::Impl (7 Interlocked Source-of-Truth Fields, Spec III.1)
// ---------------------------------------------------------------------------

struct CompositionSession::Impl {
  std::shared_ptr<EngineResources> resources;
  EngineConfig config;

  // --- The 7 interlocked source-of-truth fields (Spec Section III.1) ---
  std::string literal_prefix_;
  std::string raw_keys_;
  std::vector<ConfirmedSeg> locked_segments_;
  uint16_t cursor_ = 0;
  uint16_t keys_pushed_since_last_lock_ = 0;
  std::vector<SyllableLock> syllable_locks_;
  std::optional<CommitUndoRecord> last_commit_record_;

  // --- External context & ephemeral decode/snapshot caches ---
  std::string external_context_;
  std::vector<std::string> external_context_tokens_;
  BeamLayerCache beam_;
  uint64_t revision_id_ = 0;
  std::vector<RankedCandidate> cached_ranked_;

  Impl(std::shared_ptr<EngineResources> res, EngineConfig cfg)
      : resources(std::move(res)),
        config(std::move(cfg)),
        beam_(resources && resources->impl() ? &resources->impl()->core_dict : nullptr,
              resources && resources->impl() ? &resources->impl()->fallback_dict : nullptr,
              resources && resources->impl() ? &resources->impl()->syllable_matcher : nullptr,
              resources && resources->impl() ? &resources->impl()->kenlm : nullptr,
              config) {
    InstallUserScoreHook();
  }

  void InstallUserScoreHook() {
    if (!resources || !resources->impl()) {
      beam_.SetUserScoreFn(nullptr);
      return;
    }
    const bool read_only_frozen = (config.user_db_mode == UserDbMode::kReadOnlyIsolated);
    EngineResources::Impl* res_impl = resources->impl();
    beam_.SetUserScoreFn([res_impl, read_only_frozen](const uint16_t* sids,
                                                      size_t cnt,
                                                      std::string_view word_text) -> float {
      return res_impl->user_db.QueryScore(sids, cnt, word_text, read_only_frozen);
    });
  }

  std::vector<std::string> LockedContextWords() const {
    std::vector<std::string> words;
    words.reserve(locked_segments_.size());
    for (const auto& seg : locked_segments_) {
      if (!seg.text.empty()) {
        words.push_back(seg.text);
      }
    }
    return words;
  }

  std::vector<ActiveSyllableLock> RelativeSyllableLocks() const {
    std::vector<ActiveSyllableLock> rel;
    rel.reserve(syllable_locks_.size());
    for (const auto& lk : syllable_locks_) {
      if (lk.digit_start >= cursor_ && lk.digit_end <= raw_keys_.size()) {
        ActiveSyllableLock a{};
        a.digit_start = static_cast<uint16_t>(lk.digit_start - cursor_);
        a.digit_end = static_cast<uint16_t>(lk.digit_end - cursor_);
        a.syllable_id = lk.syllable_id;
        rel.push_back(a);
      }
    }
    return rel;
  }

  void RebuildBeamForActiveTail() {
    beam_.SetLeftContextWords(LockedContextWords());
    beam_.SetSyllableLocks(RelativeSyllableLocks());
    const std::string_view tail =
        (cursor_ < raw_keys_.size())
            ? std::string_view(raw_keys_.data() + cursor_, raw_keys_.size() - cursor_)
            : std::string_view{};
    if (tail.empty()) {
      beam_.Reset();
    } else {
      beam_.RebuildFull(tail);
    }
  }

  bool IsSyllableLocked(uint16_t digit_start, uint16_t syllable_id) const noexcept {
    for (const auto& lk : syllable_locks_) {
      if (lk.digit_start == digit_start && lk.syllable_id == syllable_id) {
        return true;
      }
    }
    return false;
  }

  void CollectLeftSyllables(std::vector<SyllableChip>* out_chips) const {
    out_chips->clear();
    const auto& dag = beam_.dag();
    const SyllableMatcher* matcher = dag.matcher();
    if (matcher == nullptr || dag.length() == 0) {
      return;
    }

    std::vector<uint32_t> seen_keys;
    auto push_chip = [&](uint16_t syl_id, uint16_t rel_start, uint16_t rel_end) {
      const uint32_t key =
          (static_cast<uint32_t>(rel_end) << 16) | static_cast<uint32_t>(syl_id);
      if (std::find(seen_keys.begin(), seen_keys.end(), key) != seen_keys.end()) {
        return;
      }
      const SyllableMeta* meta = matcher->GetMeta(syl_id);
      if (meta == nullptr) {
        return;
      }
      seen_keys.push_back(key);
      SyllableChip chip{};
      chip.syllable_id = syl_id;
      chip.text.assign(meta->pinyin, meta->t9_len);
      chip.digit_start = static_cast<uint16_t>(cursor_ + rel_start);
      chip.digit_end = static_cast<uint16_t>(cursor_ + rel_end);
      chip.is_locked = IsSyllableLocked(chip.digit_start, chip.syllable_id);
      out_chips->push_back(std::move(chip));
    };

    const size_t max_end = std::min<size_t>(kMaxSyllableLen, dag.length());
    // Exact syllables starting at cursor_ (relative 0), longest span first.
    for (size_t end = max_end; end >= 1; --end) {
      for (const auto& edge : dag.Layer(end)) {
        if (edge.start != 0 || edge.is_fuzzy()) {
          continue;
        }
        push_chip(edge.syllable_id, edge.start, edge.end);
      }
    }
    // Also ensure any manually locked syllable at cursor_ (e.g. fuzzy) is always shown.
    for (const auto& lk : syllable_locks_) {
      if (lk.digit_start == cursor_ && lk.digit_end <= raw_keys_.size()) {
        push_chip(lk.syllable_id, 0, static_cast<uint16_t>(lk.digit_end - cursor_));
      }
    }
  }

  PreeditView BuildPreeditView(bool force_clear_marked) const {
    PreeditView view{};
    if (force_clear_marked || (literal_prefix_.empty() && raw_keys_.empty())) {
      view.clear_marked_text = true;
      return view;
    }

    uint32_t utf16_cursor = 0;

    // Segment 1: frozen ASCII literal prefix (never sent to T9 decoder).
    if (!literal_prefix_.empty()) {
      PreeditSegment seg{};
      seg.text = literal_prefix_;
      seg.digit_start = 0;
      seg.digit_end = 0;
      seg.utf16_offset = static_cast<uint16_t>(utf16_cursor);
      const uint32_t len16 = CountUtf16CodeUnits(seg.text);
      seg.utf16_length = static_cast<uint16_t>(len16);
      seg.is_literal_prefix = true;
      seg.is_confirmed_hanzi = false;
      utf16_cursor += len16;
      view.full_text.append(seg.text);
      view.segments.push_back(std::move(seg));
    }

    // Segment 2..k: confirmed Hanzi segments in composition area.
    for (const auto& locked : locked_segments_) {
      PreeditSegment seg{};
      seg.text = locked.text;
      seg.digit_start = locked.digit_start;
      seg.digit_end = locked.digit_end;
      seg.utf16_offset = static_cast<uint16_t>(utf16_cursor);
      const uint32_t len16 = CountUtf16CodeUnits(seg.text);
      seg.utf16_length = static_cast<uint16_t>(len16);
      seg.is_literal_prefix = false;
      seg.is_confirmed_hanzi = true;
      utf16_cursor += len16;
      view.full_text.append(seg.text);
      view.segments.push_back(std::move(seg));
    }

    // Trailing unconfirmed T9 pinyin segment [cursor_, raw_keys_.size()).
    if (cursor_ < raw_keys_.size()) {
      std::string tail_display;
      if (!cached_ranked_.empty()) {
        const Candidate& top = cached_ranked_.front().cand;
        if (!top.display_pinyin.empty()) {
          tail_display = top.display_pinyin;
          if (top.digit_end < raw_keys_.size()) {
            tail_display.push_back('\'');
            tail_display.append(raw_keys_.data() + top.digit_end,
                                raw_keys_.size() - top.digit_end);
          }
        }
      }
      if (tail_display.empty()) {
        tail_display.assign(raw_keys_.data() + cursor_, raw_keys_.size() - cursor_);
      }

      PreeditSegment seg{};
      seg.text = std::move(tail_display);
      seg.digit_start = cursor_;
      seg.digit_end = static_cast<uint16_t>(raw_keys_.size());
      seg.utf16_offset = static_cast<uint16_t>(utf16_cursor);
      const uint32_t len16 = CountUtf16CodeUnits(seg.text);
      seg.utf16_length = static_cast<uint16_t>(len16);
      seg.is_literal_prefix = false;
      seg.is_confirmed_hanzi = false;
      utf16_cursor += len16;
      view.full_text.append(seg.text);
      view.segments.push_back(std::move(seg));
    }

    view.full_utf16_len = utf16_cursor;
    view.caret_utf16_pos = utf16_cursor;
    view.clear_marked_text = false;
    return view;
  }

  SessionSnapshot BuildActiveSnapshot(ActionEffect effect,
                                      bool force_clear_marked = false,
                                      uint32_t undo_delete_utf16_len = 0,
                                      bool userdb_rolled_back = false) {
    SessionSnapshot snap{};
    snap.revision_id = ++revision_id_;
    snap.effect = effect;
    snap.undo_delete_utf16_len = undo_delete_utf16_len;
    snap.userdb_rolled_back = userdb_rolled_back;

    cached_ranked_.clear();

    const uint16_t tail_len =
        (cursor_ < raw_keys_.size()) ? static_cast<uint16_t>(raw_keys_.size() - cursor_) : 0;
    if (tail_len > 0) {
      RawDecodeBundle raw_bundle{};
      beam_.CollectRawCandidates(&raw_bundle, cursor_);

      RankContext rctx{};
      rctx.tail_len = tail_len;
      rctx.has_syllable_locks = !syllable_locks_.empty();
      rctx.has_separator = (beam_.keys().find('\'') != std::string_view::npos);
      rctx.kenlm = (resources && resources->impl()) ? &resources->impl()->kenlm : nullptr;
      if (locked_segments_.empty()) {
        rctx.external_context_words = external_context_tokens_;
      }
      if (resources && resources->impl()) {
        const bool read_only_frozen = (config.user_db_mode == UserDbMode::kReadOnlyIsolated);
        EngineResources::Impl* res_impl = resources->impl();
        rctx.phrase_user_score_fn = [res_impl, read_only_frozen](const uint16_t* sids,
                                                                 size_t cnt,
                                                                 std::string_view word_text) {
          return res_impl->user_db.QueryScore(sids, cnt, word_text, read_only_frozen);
        };
      }

      RankResult ranked = UnifiedRanker::Rank(raw_bundle, config, rctx);
      snap.state = ranked.state;
      cached_ranked_ = std::move(ranked.candidates);
    } else {
      snap.state = InputState::kIdle;
    }

    snap.total_candidates = static_cast<uint32_t>(cached_ranked_.size());
    const size_t top_n = std::min(cached_ranked_.size(), kDefaultFirstPageCandidates);
    snap.top_candidates.reserve(top_n);
    for (size_t i = 0; i < top_n; ++i) {
      snap.top_candidates.push_back(cached_ranked_[i].cand);
    }

    CollectLeftSyllables(&snap.left_syllables);

    const auto& tel = beam_.last_telemetry();
    snap.decode_cost_us = tel.decode_cost_us;
    snap.hit_soft_budget = tel.hit_soft_budget;
    snap.hit_hard_cutoff = tel.hit_hard_cutoff;
    snap.preedit = BuildPreeditView(force_clear_marked);
    return snap;
  }

  void ClearActiveCompositionOnly() {
    literal_prefix_.clear();
    raw_keys_.clear();
    locked_segments_.clear();
    cursor_ = 0;
    keys_pushed_since_last_lock_ = 0;
    syllable_locks_.clear();
    beam_.SetLeftContextWords({});
    beam_.SetSyllableLocks({});
    beam_.Reset();
    cached_ranked_.clear();
  }

  SessionSnapshot CommitWithTail(const std::string& tail_text,
                                 const std::vector<UserLearnWord>& tail_learn_words,
                                 bool allow_userdb_learn) {
    // 1. Capture full pre-commit state for instant UndoLastCommit() (Spec Section III.2).
    CommitUndoRecord undo{};
    undo.literal_prefix = literal_prefix_;
    undo.raw_keys = raw_keys_;
    undo.locked_segments = locked_segments_;
    undo.cursor = cursor_;
    undo.keys_pushed_since_last_lock = keys_pushed_since_last_lock_;
    undo.syllable_locks = syllable_locks_;

    // 2. Assemble final commit text: literal_prefix_ + locked_segments_ + tail_text.
    std::string chinese_text;
    for (const auto& seg : locked_segments_) {
      chinese_text.append(seg.text);
    }
    chinese_text.append(tail_text);

    std::string full_commit = literal_prefix_;
    full_commit.append(chinese_text);
    undo.committed_utf16_len = CountUtf16CodeUnits(full_commit);

    // 3. Learn pure Chinese segments into in-memory UserDB as a single atomic transaction
    //    (strictly skipped in kReadOnlyIsolated mode or when enable_user_learning == false).
    if (allow_userdb_learn && config.user_db_mode == UserDbMode::kReadWrite &&
        config.enable_user_learning && resources && resources->impl()) {
      std::vector<UserLearnWord> batch;
      std::vector<uint16_t> combined_syls;
      for (const auto& seg : locked_segments_) {
        for (const auto& lw : seg.learn_words) {
          batch.push_back(lw);
        }
        combined_syls.insert(combined_syls.end(), seg.syllable_ids.begin(),
                             seg.syllable_ids.end());
      }
      for (const auto& lw : tail_learn_words) {
        batch.push_back(lw);
      }
      // If locked_segments_ + tail formed a multi-segment phrase within max_syllables_span,
      // also include the combined phrase if not already equal to the last tail word.
      if (!locked_segments_.empty() && !tail_learn_words.empty()) {
        std::vector<uint16_t> tail_syls;
        if (tail_learn_words.back().text == tail_text) {
          tail_syls = tail_learn_words.back().syllable_ids;
        } else {
          for (const auto& lw : tail_learn_words) {
            tail_syls.insert(tail_syls.end(), lw.syllable_ids.begin(), lw.syllable_ids.end());
          }
        }
        combined_syls.insert(combined_syls.end(), tail_syls.begin(), tail_syls.end());
        if (!combined_syls.empty() && combined_syls.size() <= config.max_syllables_span &&
            !chinese_text.empty()) {
          UserLearnWord whole{};
          whole.text = chinese_text;
          whole.syllable_ids = std::move(combined_syls);
          batch.push_back(std::move(whole));
        }
      }

      if (!batch.empty()) {
        undo.userdb_tx_id = resources->impl()->user_db.CommitLearn(batch);
      }
    }

    last_commit_record_ = std::move(undo);

    // 4. Clear active composition (keeping last_commit_record_ alive for immediate Backspace undo).
    ClearActiveCompositionOnly();

    SessionSnapshot snap{};
    snap.revision_id = ++revision_id_;
    snap.effect = ActionEffect::kCommitted;
    snap.state = InputState::kIdle;
    snap.commit_text = std::move(full_commit);
    snap.preedit.clear_marked_text = true;
    return snap;
  }
};

// ---------------------------------------------------------------------------
// CompositionSession Public API
// ---------------------------------------------------------------------------

CompositionSession::CompositionSession(std::shared_ptr<EngineResources> resources,
                                       EngineConfig config)
    : impl_(std::make_unique<Impl>(std::move(resources), std::move(config))) {}

CompositionSession::~CompositionSession() = default;

void CompositionSession::UpdateConfig(const EngineConfig& config) {
  const bool mode_changed = (impl_->config.user_db_mode != config.user_db_mode);
  impl_->config = config;
  if (mode_changed) {
    impl_->InstallUserScoreHook();
  }
  impl_->beam_.SetConfig(config);
  if (mode_changed && !impl_->raw_keys_.empty()) {
    impl_->RebuildBeamForActiveTail();
  }
}

void CompositionSession::SetExternalContext(std::string_view utf8_left_context) {
  impl_->external_context_ =
      TailUtf8CodePoints(utf8_left_context, kMaxExternalContextCodePoints);
  const KenLmModel* kenlm =
      (impl_->resources && impl_->resources->impl()) ? &impl_->resources->impl()->kenlm : nullptr;
  impl_->external_context_tokens_ = TokenizeExternalContext(impl_->external_context_, kenlm);
}

void CompositionSession::ClearUndoHistory() {
  impl_->last_commit_record_.reset();
}

SessionSnapshot CompositionSession::PushDigit(char digit) {
  if (digit < '2' || digit > '9') {
    SessionSnapshot snap{};
    snap.revision_id = impl_->revision_id_;
    snap.effect = ActionEffect::kNone;
    return snap;
  }

  impl_->last_commit_record_.reset();
  impl_->raw_keys_.push_back(digit);
  ++impl_->keys_pushed_since_last_lock_;
  impl_->beam_.PushDigit(digit);
  return impl_->BuildActiveSnapshot(ActionEffect::kUpdated);
}

SessionSnapshot CompositionSession::PushLiteralChar(char ascii_char) {
  if (ascii_char == '\0') {
    SessionSnapshot snap{};
    snap.revision_id = impl_->revision_id_;
    snap.effect = ActionEffect::kNone;
    return snap;
  }

  impl_->last_commit_record_.reset();
  // Spec Section III.1 & III.2: literal_prefix_ only accepts ASCII when raw_keys_ is empty
  // (never fed into the T9 decoder; prepended at commit time).
  if (impl_->raw_keys_.empty()) {
    impl_->literal_prefix_.push_back(ascii_char);
    return impl_->BuildActiveSnapshot(ActionEffect::kUpdated);
  }

  SessionSnapshot snap{};
  snap.revision_id = impl_->revision_id_;
  snap.effect = ActionEffect::kNone;
  return snap;
}

SessionSnapshot CompositionSession::PushSeparator() {
  impl_->last_commit_record_.reset();
  impl_->raw_keys_.push_back('\'');
  ++impl_->keys_pushed_since_last_lock_;
  impl_->beam_.PushSeparator();
  return impl_->BuildActiveSnapshot(ActionEffect::kUpdated);
}

SessionSnapshot CompositionSession::SelectCandidate(uint32_t cand_id, uint64_t revision_id) {
  if (revision_id != impl_->revision_id_ || cand_id == 0) {
    SessionSnapshot snap{};
    snap.revision_id = impl_->revision_id_;
    snap.effect = ActionEffect::kNone;
    return snap;
  }

  auto it = std::find_if(impl_->cached_ranked_.begin(), impl_->cached_ranked_.end(),
                         [cand_id](const RankedCandidate& rc) {
                           return rc.cand.cand_id == cand_id;
                         });
  if (it == impl_->cached_ranked_.end()) {
    SessionSnapshot snap{};
    snap.revision_id = impl_->revision_id_;
    snap.effect = ActionEffect::kNone;
    return snap;
  }

  const RankedCandidate chosen = *it;
  const uint16_t total_keys = static_cast<uint16_t>(impl_->raw_keys_.size());

  // Branch A: Partial cover (digit_end < N) -> push ConfirmedSeg onto locked_segments_,
  // stay inside composition area, preserve tail keys losslessly, reset keys_pushed_since_last_lock_.
  if (chosen.cand.digit_end < total_keys) {
    ConfirmedSeg seg{};
    seg.digit_start = chosen.cand.digit_start;
    seg.digit_end = chosen.cand.digit_end;
    seg.text = chosen.cand.text;
    seg.syllable_ids = chosen.syllable_ids;
    seg.learn_words = ExtractLearnWords(chosen, impl_->config.max_syllables_span);

    impl_->locked_segments_.push_back(std::move(seg));
    impl_->cursor_ = chosen.cand.digit_end;
    impl_->keys_pushed_since_last_lock_ = 0;

    // Drop any syllable locks that fall inside [0, cursor_).
    impl_->syllable_locks_.erase(
        std::remove_if(impl_->syllable_locks_.begin(), impl_->syllable_locks_.end(),
                       [cursor = impl_->cursor_](const SyllableLock& lk) {
                         return lk.digit_start < cursor;
                       }),
        impl_->syllable_locks_.end());

    impl_->RebuildBeamForActiveTail();
    return impl_->BuildActiveSnapshot(ActionEffect::kUpdated);
  }

  // Branch B: Full cover (digit_end == N) -> commit full string and record atomic UserDB tx.
  const std::vector<UserLearnWord> tail_words =
      ExtractLearnWords(chosen, impl_->config.max_syllables_span);
  const bool allow_learn = !chosen.cand.is_fallback;
  return impl_->CommitWithTail(chosen.cand.text, tail_words, allow_learn);
}

SessionSnapshot CompositionSession::ToggleSyllableLock(uint16_t digit_start,
                                                       uint16_t syllable_id) {
  if (syllable_id == kInvalidSyllableId || digit_start < impl_->cursor_ ||
      digit_start >= impl_->raw_keys_.size()) {
    SessionSnapshot snap{};
    snap.revision_id = impl_->revision_id_;
    snap.effect = ActionEffect::kNone;
    return snap;
  }

  impl_->last_commit_record_.reset();

  // If already locked on exact (digit_start, syllable_id), toggle OFF.
  auto existing = std::find_if(impl_->syllable_locks_.begin(), impl_->syllable_locks_.end(),
                               [digit_start, syllable_id](const SyllableLock& lk) {
                                 return lk.digit_start == digit_start &&
                                        lk.syllable_id == syllable_id;
                               });
  if (existing != impl_->syllable_locks_.end()) {
    impl_->syllable_locks_.erase(existing);
    impl_->RebuildBeamForActiveTail();
    return impl_->BuildActiveSnapshot(ActionEffect::kUpdated);
  }

  // Find digit_end from active DAG edge (handles fuzzy spans as well as exact spans).
  uint16_t digit_end = 0;
  const uint16_t rel_start = static_cast<uint16_t>(digit_start - impl_->cursor_);
  const auto& dag = impl_->beam_.dag();
  const size_t max_end = std::min<size_t>(dag.length(), static_cast<size_t>(rel_start) + kMaxSyllableLen);
  for (size_t end = max_end; end > rel_start; --end) {
    for (const auto& edge : dag.Layer(end)) {
      if (edge.start == rel_start && edge.syllable_id == syllable_id) {
        digit_end = static_cast<uint16_t>(impl_->cursor_ + edge.end);
        break;
      }
    }
    if (digit_end != 0) {
      break;
    }
  }
  if (digit_end == 0 && impl_->resources && impl_->resources->impl()) {
    const SyllableMeta* meta = impl_->resources->impl()->syllable_matcher.GetMeta(syllable_id);
    if (meta != nullptr && digit_start + meta->t9_len <= impl_->raw_keys_.size()) {
      digit_end = static_cast<uint16_t>(digit_start + meta->t9_len);
    }
  }
  if (digit_end == 0 || digit_end > impl_->raw_keys_.size()) {
    SessionSnapshot snap{};
    snap.revision_id = impl_->revision_id_;
    snap.effect = ActionEffect::kNone;
    return snap;
  }

  // Remove any overlapping locks before inserting the new lock.
  impl_->syllable_locks_.erase(
      std::remove_if(impl_->syllable_locks_.begin(), impl_->syllable_locks_.end(),
                     [digit_start, digit_end](const SyllableLock& lk) {
                       return lk.digit_start < digit_end && lk.digit_end > digit_start;
                     }),
      impl_->syllable_locks_.end());

  SyllableLock lk{};
  lk.digit_start = digit_start;
  lk.digit_end = digit_end;
  lk.syllable_id = syllable_id;
  impl_->syllable_locks_.push_back(lk);
  std::sort(impl_->syllable_locks_.begin(), impl_->syllable_locks_.end(),
            [](const SyllableLock& a, const SyllableLock& b) {
              return a.digit_start < b.digit_start;
            });

  impl_->RebuildBeamForActiveTail();
  return impl_->BuildActiveSnapshot(ActionEffect::kUpdated);
}

SessionSnapshot CompositionSession::Backspace() {
  // Branch 1 (Spec Section III.2): Undo top locked_segment back to pinyin without deleting tail keys.
  if (!impl_->raw_keys_.empty() && !impl_->locked_segments_.empty() &&
      impl_->keys_pushed_since_last_lock_ == 0) {
    const ConfirmedSeg popped = impl_->locked_segments_.back();
    impl_->locked_segments_.pop_back();
    impl_->cursor_ = popped.digit_start;
    // raw_keys_ length & content remain 100% identical; keys_pushed_since_last_lock_ stays 0
    // so repeated Backspace performs strict LIFO segment unlock (k -> k-1 -> ... -> 0).
    impl_->RebuildBeamForActiveTail();
    return impl_->BuildActiveSnapshot(ActionEffect::kUpdated);
  }

  // Branch 2 (Spec Section III.2): Delete trailing T9 key.
  if (!impl_->raw_keys_.empty()) {
    impl_->raw_keys_.pop_back();
    if (impl_->keys_pushed_since_last_lock_ > 0) {
      --impl_->keys_pushed_since_last_lock_;
    }

    const size_t prev_lock_count = impl_->syllable_locks_.size();
    impl_->syllable_locks_.erase(
        std::remove_if(impl_->syllable_locks_.begin(), impl_->syllable_locks_.end(),
                       [n = impl_->raw_keys_.size()](const SyllableLock& lk) {
                         return lk.digit_end > n;
                       }),
        impl_->syllable_locks_.end());

    if (impl_->syllable_locks_.size() != prev_lock_count) {
      impl_->RebuildBeamForActiveTail();
    } else {
      impl_->beam_.Backspace();
    }
    return impl_->BuildActiveSnapshot(ActionEffect::kUpdated);
  }

  // Branch 3 (Spec Section III.2): Post-commit immediate Backspace -> UndoLastCommit().
  if (impl_->raw_keys_.empty() && impl_->literal_prefix_.empty() &&
      impl_->last_commit_record_.has_value()) {
    return UndoLastCommit();
  }

  // Branch 4 (Spec Section III.2): Pop literal prefix char or pass through to host.
  if (!impl_->literal_prefix_.empty()) {
    impl_->literal_prefix_.pop_back();
    return impl_->BuildActiveSnapshot(ActionEffect::kUpdated);
  }

  SessionSnapshot snap{};
  snap.revision_id = ++impl_->revision_id_;
  snap.effect = ActionEffect::kPassThroughBackspace;
  snap.state = InputState::kIdle;
  snap.preedit.clear_marked_text = true;
  return snap;
}

SessionSnapshot CompositionSession::UndoLastCommit() {
  if (!impl_->last_commit_record_.has_value()) {
    SessionSnapshot snap{};
    snap.revision_id = impl_->revision_id_;
    snap.effect = ActionEffect::kNone;
    return snap;
  }

  CommitUndoRecord rec = std::move(*impl_->last_commit_record_);
  impl_->last_commit_record_.reset();

  bool rolled_back = false;
  if (rec.userdb_tx_id != 0 && impl_->resources && impl_->resources->impl()) {
    rolled_back = impl_->resources->impl()->user_db.RollbackTx(rec.userdb_tx_id);
  }

  impl_->literal_prefix_ = std::move(rec.literal_prefix);
  impl_->raw_keys_ = std::move(rec.raw_keys);
  impl_->locked_segments_ = std::move(rec.locked_segments);
  impl_->cursor_ = rec.cursor;
  impl_->keys_pushed_since_last_lock_ = rec.keys_pushed_since_last_lock;
  impl_->syllable_locks_ = std::move(rec.syllable_locks);

  impl_->RebuildBeamForActiveTail();
  return impl_->BuildActiveSnapshot(ActionEffect::kUndoCommitted,
                                    /*force_clear_marked=*/false,
                                    rec.committed_utf16_len,
                                    rolled_back);
}

SessionSnapshot CompositionSession::Reset() {
  // Spec Section III.2 & VII.1: 100% wipe of all 7 state fields + external context + all caches.
  impl_->ClearActiveCompositionOnly();
  impl_->last_commit_record_.reset();
  impl_->external_context_.clear();
  impl_->external_context_tokens_.clear();

  SessionSnapshot snap{};
  snap.revision_id = ++impl_->revision_id_;
  snap.effect = ActionEffect::kUpdated;
  snap.state = InputState::kIdle;
  snap.preedit.clear_marked_text = true;
  return snap;
}

SessionSnapshot CompositionSession::ForceCommit() {
  if (impl_->raw_keys_.empty() && impl_->literal_prefix_.empty()) {
    SessionSnapshot snap{};
    snap.revision_id = ++impl_->revision_id_;
    snap.effect = ActionEffect::kNone;
    snap.state = InputState::kIdle;
    snap.preedit.clear_marked_text = true;
    return snap;
  }

  if (impl_->raw_keys_.empty()) {
    return impl_->CommitWithTail({}, {}, /*allow_userdb_learn=*/false);
  }

  // Prefer best full-cover candidate, else top candidate, else raw active tail digits.
  const RankedCandidate* best = nullptr;
  for (const auto& rc : impl_->cached_ranked_) {
    if (rc.cand.is_full_cover) {
      best = &rc;
      break;
    }
  }
  if (best == nullptr && !impl_->cached_ranked_.empty()) {
    best = &impl_->cached_ranked_.front();
  }

  if (best != nullptr) {
    const std::vector<UserLearnWord> tail_words =
        ExtractLearnWords(*best, impl_->config.max_syllables_span);
    return impl_->CommitWithTail(best->cand.text, tail_words, !best->cand.is_fallback);
  }

  const std::string fallback_raw(impl_->raw_keys_.data() + impl_->cursor_,
                                 impl_->raw_keys_.size() - impl_->cursor_);
  return impl_->CommitWithTail(fallback_raw, {}, /*allow_userdb_learn=*/false);
}

std::vector<Candidate> CompositionSession::FetchCandidates(uint64_t revision_id,
                                                           uint32_t offset,
                                                           uint32_t limit) const {
  if (revision_id != impl_->revision_id_ || limit == 0 ||
      offset >= impl_->cached_ranked_.size()) {
    return {};
  }
  const size_t end =
      std::min<size_t>(impl_->cached_ranked_.size(), static_cast<size_t>(offset) + limit);
  std::vector<Candidate> page;
  page.reserve(end - offset);
  for (size_t i = offset; i < end; ++i) {
    page.push_back(impl_->cached_ranked_[i].cand);
  }
  return page;
}

bool CompositionSession::CanUndoLastCommit() const {
  return impl_->last_commit_record_.has_value();
}

std::string CompositionSession::DumpDebugTrace() const {
  const auto& tel = impl_->beam_.last_telemetry();
  std::ostringstream oss;
  oss << "rev=" << impl_->revision_id_
      << " lit=\"" << impl_->literal_prefix_ << "\""
      << " keys=\"" << impl_->raw_keys_ << "\""
      << " cursor=" << impl_->cursor_
      << " locked=" << impl_->locked_segments_.size()
      << " pushed_since_lock=" << impl_->keys_pushed_since_last_lock_
      << " syl_locks=" << impl_->syllable_locks_.size()
      << " can_undo=" << (impl_->last_commit_record_.has_value() ? 1 : 0)
      << " cands=" << impl_->cached_ranked_.size()
      << " cost_us=" << tel.decode_cost_us
      << " soft=" << (tel.hit_soft_budget ? 1 : 0)
      << " hard=" << (tel.hit_hard_cutoff ? 1 : 0);
  return oss.str();
}

}  // namespace qizi::t9

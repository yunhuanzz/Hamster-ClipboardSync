#include "qizi_t9_core.h"

#include <algorithm>
#include <cstdlib>
#include <memory>
#include <string>
#include <utility>
#include <vector>

#include "qizi/beam_decoder.h"
#include "qizi/kenlm_model.h"
#include "qizi/qdict_reader.h"
#include "qizi/syllable_dag.h"
#include "qizi/syllable_table.h"

namespace qizi::t9 {

namespace {

inline constexpr size_t kDefaultFirstPageCandidates = 24;

InputState InferInputState(const BeamLayerCache& beam,
                           const std::vector<Candidate>& candidates) noexcept {
  const size_t len = beam.length();
  if (len == 0) {
    return InputState::kIdle;
  }
  const bool has_sep = beam.keys().find('\'') != std::string_view::npos;
  const bool top1_typo_or_fuzzy =
      !candidates.empty() && (candidates.front().used_1edit || candidates.front().used_fuzzy);
  if (has_sep || top1_typo_or_fuzzy) {
    return InputState::kLockedOrFuzzy;
  }
  if (len <= 3) {
    return InputState::kShortCode;
  }
  if (len <= 10) {
    return InputState::kPhrase;
  }
  return InputState::kSentence;
}

void CollectLeftSyllables(const BeamLayerCache& beam,
                          std::vector<SyllableChip>* out_chips) {
  out_chips->clear();
  const auto& dag = beam.dag();
  const SyllableMatcher* matcher = dag.matcher();
  if (matcher == nullptr || dag.length() == 0) {
    return;
  }
  const size_t max_end = std::min<size_t>(kMaxSyllableLen, dag.length());
  for (size_t end = max_end; end >= 1; --end) {
    for (const auto& edge : dag.Layer(end)) {
      if (edge.start != 0 || edge.is_fuzzy()) {
        continue;
      }
      const SyllableMeta* meta = matcher->GetMeta(edge.syllable_id);
      if (meta == nullptr) {
        continue;
      }
      SyllableChip chip{};
      chip.syllable_id = edge.syllable_id;
      chip.text.assign(meta->pinyin, meta->t9_len);
      chip.digit_start = edge.start;
      chip.digit_end = edge.end;
      chip.is_locked = false;
      out_chips->push_back(std::move(chip));
    }
  }
}

}  // namespace

struct EngineResources::Impl {
  QDictReader core_dict;
  QDictReader fallback_dict;
  SyllableMatcher syllable_matcher;
  KenLmModel kenlm;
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

  // Load 8-bit quantized KenLM via explicit ResourcePaths::kenlm_path or QIZI_T9_KENLM_PATH env.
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

  // PR-8 will load paths.user_db_path.
  return std::shared_ptr<EngineResources>(new EngineResources(std::move(impl)));
}

bool EngineResources::FlushAndCloseUserDB(std::string* /*error_out*/) {
  // UserDB persistence arrives in PR-8.
  return true;
}

void EngineResources::TrimMemory() {
  // Read-only mmap mappings (.qdict and .klm) stay mapped; UserDB temporary caches trimmed in PR-8.
}

struct CompositionSession::Impl {
  std::shared_ptr<EngineResources> resources;
  EngineConfig config;
  BeamLayerCache beam;
  uint64_t revision_id = 0;
  std::vector<Candidate> cached_candidates;

  Impl(std::shared_ptr<EngineResources> res, EngineConfig cfg)
      : resources(std::move(res)),
        config(std::move(cfg)),
        beam(resources && resources->impl() ? &resources->impl()->core_dict : nullptr,
             resources && resources->impl() ? &resources->impl()->fallback_dict : nullptr,
             resources && resources->impl() ? &resources->impl()->syllable_matcher : nullptr,
             resources && resources->impl() ? &resources->impl()->kenlm : nullptr,
             config) {}

  SessionSnapshot BuildSnapshot(ActionEffect effect, bool clear_marked_text = false) {
    SessionSnapshot snap{};
    snap.revision_id = ++revision_id;
    snap.effect = effect;

    cached_candidates.clear();
    if (beam.length() > 0) {
      beam.CollectCandidates(&cached_candidates, 0);
    }

    snap.state = InferInputState(beam, cached_candidates);
    snap.total_candidates = static_cast<uint32_t>(cached_candidates.size());
    const size_t top_n = std::min(cached_candidates.size(), kDefaultFirstPageCandidates);
    snap.top_candidates.assign(cached_candidates.begin(),
                               cached_candidates.begin() + static_cast<std::ptrdiff_t>(top_n));
    CollectLeftSyllables(beam, &snap.left_syllables);

    const auto& tel = beam.last_telemetry();
    snap.decode_cost_us = tel.decode_cost_us;
    snap.hit_soft_budget = tel.hit_soft_budget;
    snap.hit_hard_cutoff = tel.hit_hard_cutoff;
    snap.preedit.clear_marked_text = clear_marked_text || (beam.length() == 0);
    if (!cached_candidates.empty()) {
      snap.preedit.full_text = cached_candidates.front().display_pinyin;
    } else {
      snap.preedit.full_text.assign(beam.keys().data(), beam.keys().size());
    }
    return snap;
  }
};

CompositionSession::CompositionSession(std::shared_ptr<EngineResources> resources,
                                       EngineConfig config)
    : impl_(std::make_unique<Impl>(std::move(resources), std::move(config))) {}

CompositionSession::~CompositionSession() = default;

void CompositionSession::UpdateConfig(const EngineConfig& config) {
  impl_->config = config;
  impl_->beam.SetConfig(config);
}

void CompositionSession::SetExternalContext(std::string_view /*utf8_left_context*/) {}

void CompositionSession::ClearUndoHistory() {}

SessionSnapshot CompositionSession::PushDigit(char digit) {
  if (!impl_->beam.PushDigit(digit)) {
    SessionSnapshot snap{};
    snap.revision_id = ++impl_->revision_id;
    snap.effect = ActionEffect::kNone;
    return snap;
  }
  return impl_->BuildSnapshot(ActionEffect::kUpdated);
}

SessionSnapshot CompositionSession::PushLiteralChar(char /*ascii_char*/) {
  SessionSnapshot snap{};
  snap.revision_id = ++impl_->revision_id;
  snap.effect = ActionEffect::kUpdated;
  return snap;
}

SessionSnapshot CompositionSession::PushSeparator() {
  impl_->beam.PushSeparator();
  return impl_->BuildSnapshot(ActionEffect::kUpdated);
}

SessionSnapshot CompositionSession::SelectCandidate(uint32_t /*cand_id*/,
                                                    uint64_t /*revision_id*/) {
  SessionSnapshot snap{};
  snap.revision_id = impl_->revision_id;
  return snap;
}

SessionSnapshot CompositionSession::ToggleSyllableLock(uint16_t /*digit_start*/,
                                                       uint16_t /*syllable_id*/) {
  SessionSnapshot snap{};
  snap.revision_id = ++impl_->revision_id;
  return snap;
}

SessionSnapshot CompositionSession::Backspace() {
  if (!impl_->beam.Backspace()) {
    SessionSnapshot snap{};
    snap.revision_id = ++impl_->revision_id;
    snap.effect = ActionEffect::kPassThroughBackspace;
    snap.state = InputState::kIdle;
    snap.preedit.clear_marked_text = true;
    return snap;
  }
  return impl_->BuildSnapshot(ActionEffect::kUpdated);
}

SessionSnapshot CompositionSession::UndoLastCommit() {
  SessionSnapshot snap{};
  snap.revision_id = impl_->revision_id;
  return snap;
}

SessionSnapshot CompositionSession::Reset() {
  impl_->beam.Reset();
  impl_->cached_candidates.clear();
  return impl_->BuildSnapshot(ActionEffect::kUpdated, /*clear_marked_text=*/true);
}

SessionSnapshot CompositionSession::ForceCommit() {
  SessionSnapshot snap{};
  snap.revision_id = ++impl_->revision_id;
  snap.preedit.clear_marked_text = true;
  return snap;
}

std::vector<Candidate> CompositionSession::FetchCandidates(uint64_t revision_id,
                                                           uint32_t offset,
                                                           uint32_t limit) const {
  if (revision_id != impl_->revision_id || limit == 0 ||
      offset >= impl_->cached_candidates.size()) {
    return {};
  }
  const size_t end =
      std::min<size_t>(impl_->cached_candidates.size(), static_cast<size_t>(offset) + limit);
  return std::vector<Candidate>(
      impl_->cached_candidates.begin() + static_cast<std::ptrdiff_t>(offset),
      impl_->cached_candidates.begin() + static_cast<std::ptrdiff_t>(end));
}

bool CompositionSession::CanUndoLastCommit() const {
  return false;
}

std::string CompositionSession::DumpDebugTrace() const {
  const auto& tel = impl_->beam.last_telemetry();
  return "keys=" + std::string(impl_->beam.keys()) +
         " cost_us=" + std::to_string(tel.decode_cost_us) +
         " soft=" + std::to_string(tel.hit_soft_budget ? 1 : 0) +
         " hard=" + std::to_string(tel.hit_hard_cutoff ? 1 : 0);
}

}  // namespace qizi::t9

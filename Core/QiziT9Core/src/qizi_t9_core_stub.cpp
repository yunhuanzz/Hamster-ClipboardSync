#include "qizi_t9_core.h"

#include <memory>
#include <string>
#include <utility>

#include "qizi/qdict_reader.h"
#include "qizi/syllable_dag.h"
#include "qizi/syllable_table.h"

namespace qizi::t9 {

struct EngineResources::Impl {
  QDictReader core_dict;
  QDictReader fallback_dict;
  SyllableMatcher syllable_matcher;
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

  // PR-7 will load paths.kenlm_path; PR-8 will load paths.user_db_path.
  return std::shared_ptr<EngineResources>(new EngineResources(std::move(impl)));
}

bool EngineResources::FlushAndCloseUserDB(std::string* /*error_out*/) {
  // UserDB persistence arrives in PR-8.
  return true;
}

void EngineResources::TrimMemory() {
  // Read-only mmap mappings stay mapped; temporary caches will be trimmed here in PR-7/PR-8.
}

struct CompositionSession::Impl {
  std::shared_ptr<EngineResources> resources;
  EngineConfig config;
  SyllableDagCache dag;
  uint64_t revision_id = 0;

  Impl(std::shared_ptr<EngineResources> res, EngineConfig cfg)
      : resources(std::move(res)),
        config(std::move(cfg)),
        dag(resources && resources->impl() ? &resources->impl()->syllable_matcher : nullptr,
            config.fuzzy_flags) {}
};

CompositionSession::CompositionSession(std::shared_ptr<EngineResources> resources,
                                       EngineConfig config)
    : impl_(std::make_unique<Impl>(std::move(resources), std::move(config))) {}

CompositionSession::~CompositionSession() = default;

void CompositionSession::UpdateConfig(const EngineConfig& config) {
  impl_->config = config;
  impl_->dag.SetFuzzyFlags(config.fuzzy_flags);
}

void CompositionSession::SetExternalContext(std::string_view /*utf8_left_context*/) {}

void CompositionSession::ClearUndoHistory() {}

SessionSnapshot CompositionSession::PushDigit(char digit) {
  SessionSnapshot snap{};
  snap.revision_id = ++impl_->revision_id;
  if (impl_->dag.PushDigit(digit)) {
    snap.effect = ActionEffect::kUpdated;
  }
  return snap;
}

SessionSnapshot CompositionSession::PushLiteralChar(char /*ascii_char*/) {
  SessionSnapshot snap{};
  snap.revision_id = ++impl_->revision_id;
  snap.effect = ActionEffect::kUpdated;
  return snap;
}

SessionSnapshot CompositionSession::PushSeparator() {
  SessionSnapshot snap{};
  snap.revision_id = ++impl_->revision_id;
  impl_->dag.PushSeparator();
  snap.effect = ActionEffect::kUpdated;
  return snap;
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
  SessionSnapshot snap{};
  snap.revision_id = ++impl_->revision_id;
  if (impl_->dag.Backspace()) {
    snap.effect = ActionEffect::kUpdated;
  } else {
    snap.effect = ActionEffect::kPassThroughBackspace;
  }
  return snap;
}

SessionSnapshot CompositionSession::UndoLastCommit() {
  SessionSnapshot snap{};
  snap.revision_id = impl_->revision_id;
  return snap;
}

SessionSnapshot CompositionSession::Reset() {
  SessionSnapshot snap{};
  impl_->dag.Reset();
  snap.revision_id = ++impl_->revision_id;
  snap.effect = ActionEffect::kUpdated;
  snap.state = InputState::kIdle;
  snap.preedit.clear_marked_text = true;
  return snap;
}

SessionSnapshot CompositionSession::ForceCommit() {
  SessionSnapshot snap{};
  snap.revision_id = ++impl_->revision_id;
  snap.preedit.clear_marked_text = true;
  return snap;
}

std::vector<Candidate> CompositionSession::FetchCandidates(uint64_t /*revision_id*/,
                                                           uint32_t /*offset*/,
                                                           uint32_t /*limit*/) const {
  return {};
}

bool CompositionSession::CanUndoLastCommit() const {
  return false;
}

std::string CompositionSession::DumpDebugTrace() const {
  return "keys=" + std::string(impl_->dag.keys());
}

}  // namespace qizi::t9

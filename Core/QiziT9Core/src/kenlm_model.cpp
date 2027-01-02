#include "qizi/kenlm_model.h"

#include <cstring>
#include <exception>
#include <memory>
#include <string>
#include <utility>

#include "lm/config.hh"
#include "lm/model.hh"
#include "lm/virtual_interface.hh"

namespace qizi::t9 {

namespace {

static_assert(sizeof(KenLmState) >= sizeof(lm::ngram::State),
              "KenLmState storage is too small for lm::ngram::State");
static_assert(alignof(KenLmState) >= alignof(lm::ngram::State),
              "KenLmState alignment is insufficient for lm::ngram::State");

const char* ModelTypeToName(lm::ngram::ModelType type) noexcept {
  switch (type) {
    case lm::ngram::PROBING: return "probing";
    case lm::ngram::REST_PROBING: return "rest_probing";
    case lm::ngram::TRIE: return "trie";
    case lm::ngram::QUANT_TRIE: return "quant_trie";
    case lm::ngram::ARRAY_TRIE: return "array_trie";
    case lm::ngram::QUANT_ARRAY_TRIE: return "quant_array_trie";
    default: return "unknown";
  }
}

void PackState(const lm::ngram::State& src, KenLmState* dst) noexcept {
  dst->bytes.fill(0);
  lm::ngram::State normalized = src;
  normalized.ZeroRemaining();
  std::memcpy(dst->bytes.data(), &normalized, sizeof(lm::ngram::State));
}

void UnpackState(const KenLmState& src, lm::ngram::State* dst) noexcept {
  std::memcpy(dst, src.bytes.data(), sizeof(lm::ngram::State));
}

}  // namespace

struct KenLmModel::Impl {
  std::unique_ptr<lm::base::Model> model;
  lm::ngram::ModelType model_type = lm::ngram::QUANT_TRIE;
  KenLmState bos_state{};
  KenLmState null_state{};
  lm::WordIndex eos_index = 0;
  lm::WordIndex unk_index = 0;
  uint8_t order = 0;
};

KenLmModel::KenLmModel() = default;
KenLmModel::~KenLmModel() = default;
KenLmModel::KenLmModel(KenLmModel&& other) noexcept = default;
KenLmModel& KenLmModel::operator=(KenLmModel&& other) noexcept = default;

bool KenLmModel::Open(const std::string& path, std::string* error_out) {
  Close();
  if (path.empty()) {
    if (error_out != nullptr) {
      *error_out = "kenlm_path is empty";
    }
    return false;
  }

  try {
    lm::ngram::Config config;
    config.show_progress = false;
    config.messages = nullptr;
    config.arpa_complain = lm::ngram::Config::NONE;
    config.load_method = util::LAZY;
    config.unknown_missing = lm::SILENT;

    lm::ngram::ModelType recognized_type = lm::ngram::PROBING;
    const bool is_binary = lm::ngram::RecognizeBinary(path.c_str(), recognized_type);

    std::unique_ptr<lm::base::Model> loaded;
    if (is_binary) {
      loaded.reset(lm::ngram::LoadVirtual(path.c_str(), config, recognized_type));
    } else {
      recognized_type = lm::ngram::PROBING;
      loaded.reset(new lm::ngram::ProbingModel(path.c_str(), config));
    }

    if (!loaded) {
      if (error_out != nullptr) {
        *error_out = "KenLM LoadVirtual returned null for: " + path;
      }
      return false;
    }

    auto impl = std::make_unique<Impl>();
    impl->model = std::move(loaded);
    impl->model_type = recognized_type;
    impl->order = static_cast<uint8_t>(impl->model->Order());

    const auto& vocab = impl->model->BaseVocabulary();
    impl->eos_index = vocab.EndSentence();
    impl->unk_index = vocab.NotFound();

    lm::ngram::State bos{};
    lm::ngram::State null_ctx{};
    impl->model->BeginSentenceWrite(&bos);
    impl->model->NullContextWrite(&null_ctx);
    PackState(bos, &impl->bos_state);
    PackState(null_ctx, &impl->null_state);

    impl_ = std::move(impl);
    return true;
  } catch (const std::exception& ex) {
    if (error_out != nullptr) {
      *error_out = std::string("KenLM Open failed (") + path + "): " + ex.what();
    }
    Close();
    return false;
  } catch (...) {
    if (error_out != nullptr) {
      *error_out = "KenLM Open failed with unknown exception: " + path;
    }
    Close();
    return false;
  }
}

void KenLmModel::Close() noexcept {
  impl_.reset();
}

bool KenLmModel::is_open() const noexcept {
  return impl_ != nullptr && impl_->model != nullptr;
}

uint8_t KenLmModel::order() const noexcept {
  return is_open() ? impl_->order : 0;
}

std::string_view KenLmModel::model_type_name() const noexcept {
  return is_open() ? std::string_view(ModelTypeToName(impl_->model_type))
                   : std::string_view("unloaded");
}

KenLmState KenLmModel::BeginSentenceState() const noexcept {
  if (!is_open()) {
    return KenLmState{};
  }
  return impl_->bos_state;
}

KenLmState KenLmModel::NullContextState() const noexcept {
  if (!is_open()) {
    return KenLmState{};
  }
  return impl_->null_state;
}

KenLmState KenLmModel::AdvanceContext(const KenLmState& initial_state,
                                      const std::vector<std::string_view>& words) const noexcept {
  KenLmState state = initial_state;
  if (!is_open()) {
    return state;
  }
  for (std::string_view w : words) {
    if (w.empty()) {
      continue;
    }
    KenLmState next{};
    (void)Score(state, w, &next);
    state = next;
  }
  return state;
}

KenLmState KenLmModel::AdvanceContext(const KenLmState& initial_state,
                                      const std::vector<std::string>& words) const noexcept {
  KenLmState state = initial_state;
  if (!is_open()) {
    return state;
  }
  for (const std::string& w : words) {
    if (w.empty()) {
      continue;
    }
    KenLmState next{};
    (void)Score(state, w, &next);
    state = next;
  }
  return state;
}

float KenLmModel::Score(const KenLmState& in_state,
                        std::string_view word,
                        KenLmState* out_state) const noexcept {
  if (!is_open()) {
    if (out_state != nullptr) {
      *out_state = in_state;
    }
    return 0.0f;
  }
  const auto& vocab = impl_->model->BaseVocabulary();
  const lm::WordIndex idx =
      vocab.Index(StringPiece(word.data(), static_cast<StringPiece::size_type>(word.size())));

  lm::ngram::State in_raw{};
  lm::ngram::State out_raw{};
  UnpackState(in_state, &in_raw);
  const float log10_p = impl_->model->BaseScore(&in_raw, idx, &out_raw);
  if (out_state != nullptr) {
    PackState(out_raw, out_state);
  }
  return log10_p;
}

float KenLmModel::ScoreEndSentence(const KenLmState& in_state) const noexcept {
  if (!is_open()) {
    return 0.0f;
  }
  lm::ngram::State in_raw{};
  lm::ngram::State ignored_out{};
  UnpackState(in_state, &in_raw);
  return impl_->model->BaseScore(&in_raw, impl_->eos_index, &ignored_out);
}

bool KenLmModel::HasWord(std::string_view word) const noexcept {
  if (!is_open() || word.empty()) {
    return false;
  }
  const auto& vocab = impl_->model->BaseVocabulary();
  const lm::WordIndex idx =
      vocab.Index(StringPiece(word.data(), static_cast<StringPiece::size_type>(word.size())));
  return idx != impl_->unk_index;
}

bool KenLmModel::CompileArpaToQuantizedKlm(const std::string& arpa_path,
                                           const std::string& output_klm_path,
                                           uint8_t q_bits,
                                           uint8_t b_bits,
                                           std::string* error_out) {
  if (arpa_path.empty() || output_klm_path.empty()) {
    if (error_out != nullptr) {
      *error_out = "arpa_path and output_klm_path must be non-empty";
    }
    return false;
  }
  try {
    lm::ngram::Config config;
    config.show_progress = false;
    config.messages = nullptr;
    config.arpa_complain = lm::ngram::Config::NONE;
    config.unknown_missing = lm::SILENT;
    config.prob_bits = q_bits;
    config.backoff_bits = b_bits;
    config.write_mmap = output_klm_path.c_str();
    config.write_method = lm::ngram::Config::WRITE_AFTER;
    config.include_vocab = false;
    config.pointer_bhiksha_bits = 22;
    config.building_memory = 16u * 1024u * 1024u;

    lm::ngram::QuantTrieModel builder(arpa_path.c_str(), config);
    (void)builder;
    return true;
  } catch (const std::exception& ex) {
    if (error_out != nullptr) {
      *error_out = std::string("CompileArpaToQuantizedKlm failed: ") + ex.what();
    }
    return false;
  } catch (...) {
    if (error_out != nullptr) {
      *error_out = "CompileArpaToQuantizedKlm failed with unknown exception";
    }
    return false;
  }
}

}  // namespace qizi::t9

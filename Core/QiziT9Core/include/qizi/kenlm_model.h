#pragma once

#include <array>
#include <cstdint>
#include <memory>
#include <string>
#include <string_view>
#include <vector>

namespace qizi::t9 {

// Opaque, trivially copyable POD storage for lm::ngram::State (zero heap allocation).
struct alignas(8) KenLmState {
  std::array<uint8_t, 64> bytes{};

  bool operator==(const KenLmState& other) const noexcept { return bytes == other.bytes; }
  bool operator!=(const KenLmState& other) const noexcept { return bytes != other.bytes; }
};

// Read-only mmap wrapper around embedded KenLM (8-bit quantized trie / trie / probing).
// Completely immutable after Open() — supports lock-free concurrent queries across threads.
class KenLmModel {
 public:
  KenLmModel();
  ~KenLmModel();

  KenLmModel(const KenLmModel&) = delete;
  KenLmModel& operator=(const KenLmModel&) = delete;

  KenLmModel(KenLmModel&& other) noexcept;
  KenLmModel& operator=(KenLmModel&& other) noexcept;

  // Map a KenLM binary (.klm) or ARPA file read-only via util::LAZY mmap.
  // On POSIX (Linux / iOS), the backing file descriptor is closed immediately after mmap.
  bool Open(const std::string& path, std::string* error_out = nullptr);
  void Close() noexcept;

  bool is_open() const noexcept;
  uint8_t order() const noexcept;
  std::string_view model_type_name() const noexcept;

  // Initial context states.
  KenLmState BeginSentenceState() const noexcept;
  KenLmState NullContextState() const noexcept;

  // Advance state sequentially over UTF-8 left-context tokens (e.g. locked segments).
  KenLmState AdvanceContext(const KenLmState& initial_state,
                            const std::vector<std::string_view>& words) const noexcept;
  KenLmState AdvanceContext(const KenLmState& initial_state,
                            const std::vector<std::string>& words) const noexcept;

  // Return log10 P(word | in_state) and write updated context into out_state.
  // Returns 0.0f when model is not loaded.
  float Score(const KenLmState& in_state,
              std::string_view word,
              KenLmState* out_state) const noexcept;

  // Return full-coverage end-of-sentence transition log10 P(</s> | in_state).
  // Returns 0.0f when model is not loaded.
  float ScoreEndSentence(const KenLmState& in_state) const noexcept;

  // Returns true iff `word` exists in the LM vocabulary (not mapped to <unk>).
  bool HasWord(std::string_view word) const noexcept;

  // Compile an ARPA file into an 8-bit quantized KenLM trie binary (.klm)
  // using embedded pure C++17 KenLM (zero external binary / Boost dependencies).
  static bool CompileArpaToQuantizedKlm(const std::string& arpa_path,
                                        const std::string& output_klm_path,
                                        uint8_t q_bits = 8,
                                        uint8_t b_bits = 8,
                                        std::string* error_out = nullptr);

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

}  // namespace qizi::t9

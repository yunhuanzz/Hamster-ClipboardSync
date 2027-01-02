#pragma once

#include <cstddef>
#include <cstdint>
#include <limits>
#include <string>
#include <string_view>
#include <vector>

#include "qizi/qdict_format.h"

namespace qizi::t9 {

inline constexpr uint32_t kInvalidTrieNode = std::numeric_limits<uint32_t>::max();

struct WordEntrySlice {
  const WordEntry* data = nullptr;
  uint32_t size = 0;

  bool empty() const noexcept { return size == 0 || data == nullptr; }
  const WordEntry* begin() const noexcept { return data; }
  const WordEntry* end() const noexcept { return data + size; }
  const WordEntry& operator[](uint32_t idx) const noexcept { return data[idx]; }
};

struct ShortCodeHit {
  uint32_t posting_index = 0;
  const WordEntry* entry = nullptr;
  std::string_view text;
  bool is_abbrev = false;
};

// Zero-copy read-only mmap reader for .qdict binary dictionaries.
// Closes its file descriptor immediately after mmap() succeeds (zero resident fd).
class QDictReader {
 public:
  QDictReader() = default;
  ~QDictReader();

  QDictReader(const QDictReader&) = delete;
  QDictReader& operator=(const QDictReader&) = delete;

  QDictReader(QDictReader&& other) noexcept;
  QDictReader& operator=(QDictReader&& other) noexcept;

  // Map and validate a .qdict file read-only.
  bool Open(const std::string& path,
            std::string* error_out = nullptr,
            bool verify_crc = true);

  void Close() noexcept;

  bool is_open() const noexcept { return mapped_base_ != nullptr; }
  size_t mapped_size() const noexcept { return mapped_size_; }

  const QDictHeader& header() const noexcept { return *header_; }
  QDictKind kind() const noexcept { return static_cast<QDictKind>(header_->dict_kind); }
  bool has_short_code_index() const noexcept {
    return short_codes_ != nullptr && header_->short_code_count > 0;
  }

  // SyllableTable access
  const SyllableMeta* syllable_table() const noexcept { return syllables_; }
  uint32_t syllable_count() const noexcept { return header_ ? header_->syllable_count : 0; }
  const SyllableMeta* GetSyllable(uint16_t syllable_id) const noexcept;

  // SyllableTrie navigation
  const TrieNode* trie_nodes() const noexcept { return trie_nodes_; }
  uint32_t trie_node_count() const noexcept { return header_ ? header_->trie_node_count : 0; }

  // Find direct child of `node_idx` labeled with `syllable_id`.
  // Returns kInvalidTrieNode if not found.
  uint32_t FindChild(uint32_t node_idx, uint16_t syllable_id) const noexcept;

  // Lookup full syllable sequence starting from root (node 0).
  PostingRange Lookup(const uint16_t* syllable_ids, size_t count) const noexcept;
  PostingRange Lookup(const std::vector<uint16_t>& syllable_ids) const noexcept;
  PostingRange LookupSingle(uint16_t syllable_id) const noexcept;

  // Direct posting range for a known Trie node index.
  PostingRange NodePostings(uint32_t node_idx) const noexcept;

  // O(1) top-K slice from pre-sorted descending PostingTable.
  WordEntrySlice SlicePostings(PostingRange range, uint32_t max_k) const noexcept;
  WordEntrySlice AllPostings(PostingRange range) const noexcept;

  const WordEntry* GetPosting(uint32_t posting_idx) const noexcept;
  uint32_t entry_count() const noexcept { return header_ ? header_->entry_count : 0; }

  // Zero-copy UTF-8 string view into mmap'd StringPool.
  std::string_view GetWordText(const WordEntry& entry) const noexcept;

  // Core Dict only: O(log M) binary search on 2..4 digit T9 key.
  // Returns nullptr for Fallback dicts or missing keys.
  const ShortCodeEntry* LookupShortCodeRaw(std::string_view t9_digits) const noexcept;
  void LookupShortCode(std::string_view t9_digits,
                       std::vector<ShortCodeHit>* out_hits,
                       bool include_abbrev = true) const;

 private:
  void* mapped_base_ = nullptr;
  size_t mapped_size_ = 0;

  const QDictHeader* header_ = nullptr;
  const SyllableMeta* syllables_ = nullptr;
  const TrieNode* trie_nodes_ = nullptr;
  const WordEntry* postings_ = nullptr;
  const ShortCodeEntry* short_codes_ = nullptr;
  const char* string_pool_ = nullptr;
  size_t string_pool_size_ = 0;
};

}  // namespace qizi::t9

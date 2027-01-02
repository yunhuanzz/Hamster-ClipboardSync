#include "qizi/qdict_reader.h"

#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cstring>

namespace qizi::t9 {

namespace {

void SetError(std::string* error_out, const std::string& msg) {
  if (error_out != nullptr) {
    *error_out = msg;
  }
}

bool ValidateSection(uint64_t offset,
                     uint64_t size,
                     uint64_t total_size,
                     const char* name,
                     std::string* error_out) {
  if (size == 0) {
    if (offset != 0 && (offset % kQDictSectionAlign) != 0) {
      SetError(error_out, std::string("Section ") + name + " offset not 64-byte aligned");
      return false;
    }
    if (offset > total_size) {
      SetError(error_out, std::string("Section ") + name + " offset out of bounds");
      return false;
    }
    return true;
  }
  if ((offset % kQDictSectionAlign) != 0) {
    SetError(error_out, std::string("Section ") + name + " offset is not 64-byte aligned");
    return false;
  }
  if (offset < sizeof(QDictHeader) || offset > total_size || size > total_size - offset) {
    SetError(error_out, std::string("Section ") + name + " exceeds file bounds");
    return false;
  }
  return true;
}

}  // namespace

QDictReader::~QDictReader() {
  Close();
}

QDictReader::QDictReader(QDictReader&& other) noexcept
    : mapped_base_(other.mapped_base_),
      mapped_size_(other.mapped_size_),
      header_(other.header_),
      syllables_(other.syllables_),
      trie_nodes_(other.trie_nodes_),
      postings_(other.postings_),
      short_codes_(other.short_codes_),
      string_pool_(other.string_pool_),
      string_pool_size_(other.string_pool_size_) {
  other.mapped_base_ = nullptr;
  other.mapped_size_ = 0;
  other.header_ = nullptr;
  other.syllables_ = nullptr;
  other.trie_nodes_ = nullptr;
  other.postings_ = nullptr;
  other.short_codes_ = nullptr;
  other.string_pool_ = nullptr;
  other.string_pool_size_ = 0;
}

QDictReader& QDictReader::operator=(QDictReader&& other) noexcept {
  if (this != &other) {
    Close();
    mapped_base_ = other.mapped_base_;
    mapped_size_ = other.mapped_size_;
    header_ = other.header_;
    syllables_ = other.syllables_;
    trie_nodes_ = other.trie_nodes_;
    postings_ = other.postings_;
    short_codes_ = other.short_codes_;
    string_pool_ = other.string_pool_;
    string_pool_size_ = other.string_pool_size_;

    other.mapped_base_ = nullptr;
    other.mapped_size_ = 0;
    other.header_ = nullptr;
    other.syllables_ = nullptr;
    other.trie_nodes_ = nullptr;
    other.postings_ = nullptr;
    other.short_codes_ = nullptr;
    other.string_pool_ = nullptr;
    other.string_pool_size_ = 0;
  }
  return *this;
}

void QDictReader::Close() noexcept {
  if (mapped_base_ != nullptr && mapped_size_ > 0) {
    ::munmap(mapped_base_, mapped_size_);
  }
  mapped_base_ = nullptr;
  mapped_size_ = 0;
  header_ = nullptr;
  syllables_ = nullptr;
  trie_nodes_ = nullptr;
  postings_ = nullptr;
  short_codes_ = nullptr;
  string_pool_ = nullptr;
  string_pool_size_ = 0;
}

bool QDictReader::Open(const std::string& path,
                       std::string* error_out,
                       bool verify_crc) {
  Close();

  const int fd = ::open(path.c_str(), O_RDONLY);
  if (fd < 0) {
    SetError(error_out, "Failed to open .qdict file '" + path + "': " + std::strerror(errno));
    return false;
  }

  struct stat st {};
  if (::fstat(fd, &st) != 0) {
    const int err = errno;
    ::close(fd);
    SetError(error_out, "Failed to fstat .qdict file '" + path + "': " + std::strerror(err));
    return false;
  }

  if (st.st_size < static_cast<off_t>(sizeof(QDictHeader))) {
    ::close(fd);
    SetError(error_out, ".qdict file too small for header");
    return false;
  }

  const auto file_size = static_cast<size_t>(st.st_size);
  void* mapped = ::mmap(nullptr, file_size, PROT_READ, MAP_PRIVATE, fd, 0);
  const int mmap_err = errno;
  // Close fd immediately: mmap remains valid and we retain zero open file descriptors.
  ::close(fd);

  if (mapped == MAP_FAILED) {
    SetError(error_out, "mmap failed for '" + path + "': " + std::strerror(mmap_err));
    return false;
  }

  mapped_base_ = mapped;
  mapped_size_ = file_size;

  const auto* base = static_cast<const uint8_t*>(mapped_base_);
  header_ = reinterpret_cast<const QDictHeader*>(base);

  if (std::memcmp(header_->magic, kQDictMagic, sizeof(kQDictMagic)) != 0) {
    Close();
    SetError(error_out, "Invalid .qdict magic header");
    return false;
  }
  if (header_->version != kQDictFormatVersion) {
    Close();
    SetError(error_out, "Unsupported .qdict format version");
    return false;
  }
  if (header_->dict_kind > static_cast<uint16_t>(QDictKind::kFallback)) {
    Close();
    SetError(error_out, "Invalid .qdict dict_kind");
    return false;
  }
  if (header_->total_file_size != file_size) {
    Close();
    SetError(error_out, ".qdict total_file_size mismatch with mapped file size");
    return false;
  }

  if (!ValidateSection(header_->syllable_table_offset, header_->syllable_table_size,
                       file_size, "SyllableTable", error_out) ||
      !ValidateSection(header_->trie_offset, header_->trie_size,
                       file_size, "SyllableTrie", error_out) ||
      !ValidateSection(header_->posting_offset, header_->posting_size,
                       file_size, "PostingTable", error_out) ||
      !ValidateSection(header_->short_code_offset, header_->short_code_size,
                       file_size, "ShortCodeIndex", error_out) ||
      !ValidateSection(header_->string_pool_offset, header_->string_pool_size,
                       file_size, "StringPool", error_out)) {
    Close();
    return false;
  }

  if (header_->syllable_table_size <
      static_cast<uint64_t>(header_->syllable_count) * sizeof(SyllableMeta)) {
    Close();
    SetError(error_out, "SyllableTable size smaller than syllable_count");
    return false;
  }
  if (header_->trie_node_count == 0 ||
      header_->trie_size < static_cast<uint64_t>(header_->trie_node_count) * sizeof(TrieNode)) {
    Close();
    SetError(error_out, "SyllableTrie size invalid or missing root node");
    return false;
  }
  if (header_->posting_size <
      static_cast<uint64_t>(header_->entry_count) * sizeof(WordEntry)) {
    Close();
    SetError(error_out, "PostingTable size smaller than entry_count");
    return false;
  }
  if (header_->short_code_size <
      static_cast<uint64_t>(header_->short_code_count) * sizeof(ShortCodeEntry)) {
    Close();
    SetError(error_out, "ShortCodeIndex size smaller than short_code_count");
    return false;
  }
  if (header_->dict_kind == static_cast<uint16_t>(QDictKind::kFallback) &&
      (header_->short_code_count != 0 || header_->short_code_size != 0)) {
    Close();
    SetError(error_out, "Fallback .qdict must not contain ShortCodeIndex");
    return false;
  }

  if (verify_crc) {
    const uint32_t actual_crc = ComputeQDictCrc32(base, file_size);
    if (actual_crc != header_->crc32) {
      Close();
      SetError(error_out, ".qdict CRC32 checksum mismatch");
      return false;
    }
  }

  syllables_ = header_->syllable_count > 0
                   ? reinterpret_cast<const SyllableMeta*>(base + header_->syllable_table_offset)
                   : nullptr;
  trie_nodes_ = reinterpret_cast<const TrieNode*>(base + header_->trie_offset);
  postings_ = header_->entry_count > 0
                  ? reinterpret_cast<const WordEntry*>(base + header_->posting_offset)
                  : nullptr;
  short_codes_ = header_->short_code_count > 0
                     ? reinterpret_cast<const ShortCodeEntry*>(base + header_->short_code_offset)
                     : nullptr;
  string_pool_ = header_->string_pool_size > 0
                     ? reinterpret_cast<const char*>(base + header_->string_pool_offset)
                     : nullptr;
  string_pool_size_ = static_cast<size_t>(header_->string_pool_size);

  return true;
}

const SyllableMeta* QDictReader::GetSyllable(uint16_t syllable_id) const noexcept {
  if (syllables_ == nullptr || syllable_id == kInvalidSyllableId ||
      syllable_id > header_->syllable_count) {
    return nullptr;
  }
  const SyllableMeta& meta = syllables_[syllable_id - 1];
  return meta.syllable_id == syllable_id ? &meta : nullptr;
}

uint32_t QDictReader::FindChild(uint32_t node_idx, uint16_t syllable_id) const noexcept {
  if (trie_nodes_ == nullptr || node_idx >= header_->trie_node_count ||
      syllable_id == kInvalidSyllableId) {
    return kInvalidTrieNode;
  }
  const TrieNode& node = trie_nodes_[node_idx];
  if (node.child_count == 0) {
    return kInvalidTrieNode;
  }
  if (node.child_start >= header_->trie_node_count ||
      node.child_count > header_->trie_node_count - node.child_start) {
    return kInvalidTrieNode;
  }

  const uint32_t lo_base = node.child_start;
  const uint32_t count = node.child_count;
  if (count <= 8) {
    for (uint32_t i = 0; i < count; ++i) {
      const uint16_t cid = trie_nodes_[lo_base + i].syllable_id;
      if (cid == syllable_id) {
        return lo_base + i;
      }
      if (cid > syllable_id) {
        break;
      }
    }
    return kInvalidTrieNode;
  }

  uint32_t lo = 0;
  uint32_t hi = count;
  while (lo < hi) {
    const uint32_t mid = lo + (hi - lo) / 2u;
    const uint16_t cid = trie_nodes_[lo_base + mid].syllable_id;
    if (cid < syllable_id) {
      lo = mid + 1u;
    } else if (cid > syllable_id) {
      hi = mid;
    } else {
      return lo_base + mid;
    }
  }
  return kInvalidTrieNode;
}

PostingRange QDictReader::Lookup(const uint16_t* syllable_ids, size_t count) const noexcept {
  if (trie_nodes_ == nullptr || syllable_ids == nullptr || count == 0) {
    return PostingRange{};
  }
  uint32_t cur = 0;
  for (size_t i = 0; i < count; ++i) {
    cur = FindChild(cur, syllable_ids[i]);
    if (cur == kInvalidTrieNode) {
      return PostingRange{};
    }
  }
  return NodePostings(cur);
}

PostingRange QDictReader::Lookup(const std::vector<uint16_t>& syllable_ids) const noexcept {
  return Lookup(syllable_ids.data(), syllable_ids.size());
}

PostingRange QDictReader::LookupSingle(uint16_t syllable_id) const noexcept {
  return Lookup(&syllable_id, 1);
}

PostingRange QDictReader::NodePostings(uint32_t node_idx) const noexcept {
  if (trie_nodes_ == nullptr || node_idx >= header_->trie_node_count) {
    return PostingRange{};
  }
  const TrieNode& node = trie_nodes_[node_idx];
  return PostingRange{node.posting_start, node.posting_count};
}

WordEntrySlice QDictReader::SlicePostings(PostingRange range, uint32_t max_k) const noexcept {
  if (postings_ == nullptr || range.count == 0 || max_k == 0 ||
      range.start >= header_->entry_count) {
    return WordEntrySlice{};
  }
  const uint32_t avail = std::min<uint32_t>(range.count, header_->entry_count - range.start);
  const uint32_t take = std::min<uint32_t>(avail, max_k);
  return WordEntrySlice{postings_ + range.start, take};
}

WordEntrySlice QDictReader::AllPostings(PostingRange range) const noexcept {
  return SlicePostings(range, range.count);
}

const WordEntry* QDictReader::GetPosting(uint32_t posting_idx) const noexcept {
  if (postings_ == nullptr || posting_idx >= header_->entry_count) {
    return nullptr;
  }
  return &postings_[posting_idx];
}

std::string_view QDictReader::GetWordText(const WordEntry& entry) const noexcept {
  if (string_pool_ == nullptr || entry.str_offset > string_pool_size_ ||
      entry.str_len > string_pool_size_ - entry.str_offset) {
    return {};
  }
  return std::string_view(string_pool_ + entry.str_offset, entry.str_len);
}

const ShortCodeEntry* QDictReader::LookupShortCodeRaw(std::string_view t9_digits) const noexcept {
  if (short_codes_ == nullptr || header_->short_code_count == 0) {
    return nullptr;
  }
  if (t9_digits.size() < kShortCodeMinLen || t9_digits.size() > kShortCodeMaxLen) {
    return nullptr;
  }
  const uint32_t key = PackT9Digits(t9_digits);
  if (key == 0) {
    return nullptr;
  }
  const ShortCodeEntry* begin = short_codes_;
  const ShortCodeEntry* end = short_codes_ + header_->short_code_count;
  const ShortCodeEntry* it = std::lower_bound(
      begin, end, key, [](const ShortCodeEntry& e, uint32_t k) { return e.key < k; });
  if (it == end || it->key != key) {
    return nullptr;
  }
  return it;
}

void QDictReader::LookupShortCode(std::string_view t9_digits,
                                  std::vector<ShortCodeHit>* out_hits,
                                  bool include_abbrev) const {
  if (out_hits == nullptr) {
    return;
  }
  const ShortCodeEntry* bucket = LookupShortCodeRaw(t9_digits);
  if (bucket == nullptr) {
    return;
  }
  const uint8_t n = std::min<uint8_t>(bucket->count, static_cast<uint8_t>(kShortCodeMaxSlots));
  for (uint8_t i = 0; i < n; ++i) {
    const bool is_abbrev = ((bucket->abbrev_mask & (1u << i)) != 0u);
    if (is_abbrev && !include_abbrev) {
      continue;
    }
    const uint32_t idx = bucket->posting_indices[i];
    const WordEntry* entry = GetPosting(idx);
    if (entry == nullptr) {
      continue;
    }
    ShortCodeHit hit{};
    hit.posting_index = idx;
    hit.entry = entry;
    hit.text = GetWordText(*entry);
    hit.is_abbrev = is_abbrev;
    out_hits->push_back(hit);
  }
}

}  // namespace qizi::t9

#pragma once

#include <cstddef>
#include <cstdint>
#include <string_view>

namespace qizi::t9 {

// ---------------------------------------------------------------------------
// .qdict Binary Format Constants & Structs (64-byte aligned, little-endian)
// Strictly conforms to QIZI_T9_CORE_SPEC.md Section IV.2
// ---------------------------------------------------------------------------

inline constexpr char kQDictMagic[4] = {'Q', 'Z', 'T', 'D'};
inline constexpr uint16_t kQDictFormatVersion = 1;
inline constexpr uint64_t kQDictSectionAlign = 64;
inline constexpr uint16_t kInvalidSyllableId = 0;
inline constexpr uint32_t kShortCodeMaxSlots = 12;
inline constexpr uint8_t kShortCodeMinLen = 2;
inline constexpr uint8_t kShortCodeMaxLen = 4;
inline constexpr uint8_t kMaxSyllableLen = 6;
inline constexpr float kLogpQ8Scale = 256.0f;

enum class QDictKind : uint16_t {
  kCore = 0,
  kFallback = 1,
};

enum QDictHeaderFlags : uint32_t {
  kQDictFlagNone = 0,
  kQDictFlagHasShortCode = 1u << 0,
};

enum WordEntryFlags : uint16_t {
  kWordFlagNone = 0,
  kWordFlagSingleL1 = 1u << 0,
  kWordFlagSingleL2 = 1u << 1,
  kWordFlagSingleNonBmp = 1u << 2,
  kWordFlagCoreWord = 1u << 3,
  kWordFlagFallbackWord = 1u << 4,
  kWordFlagFallbackOnly = 1u << 5,
  kWordFlagProWhitelist = 1u << 6,
  kWordFlagProMatch = 1u << 7,
  kWordFlagColloquialBackfill = 1u << 8,
  kWordFlagTolerantReading = 1u << 9,
  kWordFlagHasRareChar = 1u << 10,
};

// 128-byte (2 x 64B cache-line aligned) file header.
struct alignas(64) QDictHeader {
  char magic[4];                  // "QZTD"
  uint16_t version;               // kQDictFormatVersion (1)
  uint16_t dict_kind;             // 0 = Core, 1 = Fallback
  uint32_t flags;                 // QDictHeaderFlags
  uint32_t entry_count;           // total entries in PostingTable
  uint32_t trie_node_count;       // total nodes in SyllableTrie
  uint32_t crc32;                 // IEEE 802.3 CRC32 (header with crc32=0 + body)

  uint64_t syllable_table_offset; // 64B aligned
  uint64_t syllable_table_size;   // bytes
  uint64_t trie_offset;           // 64B aligned
  uint64_t trie_size;             // bytes
  uint64_t posting_offset;        // 64B aligned
  uint64_t posting_size;          // bytes
  uint64_t short_code_offset;     // 64B aligned (0 for Fallback)
  uint64_t short_code_size;       // bytes (0 for Fallback)
  uint64_t string_pool_offset;    // 64B aligned
  uint64_t string_pool_size;      // bytes

  uint32_t syllable_count;        // number of SyllableMeta entries
  uint32_t short_code_count;      // number of ShortCodeEntry entries (0 for Fallback)
  uint64_t total_file_size;       // exact total file size (64B aligned)
  uint64_t reserved;              // 0
};
static_assert(sizeof(QDictHeader) == 128, "QDictHeader must be 128 bytes");
static_assert(alignof(QDictHeader) == 64, "QDictHeader must be 64-byte aligned");

// Fixed standard Mandarin syllable metadata (~414 entries, 24 bytes each).
struct SyllableMeta {
  uint16_t syllable_id;    // 1-based canonical ID (0 = invalid)
  uint8_t t9_len;          // length of pinyin / t9_digits (1..6)
  uint8_t initial_digit;   // ASCII '2'..'9' of first letter
  uint32_t fuzzy_mask;     // bitmask of FuzzyFlags relevant to this syllable
  char pinyin[8];          // NUL-terminated lowercase ASCII pinyin
  char t9_digits[8];       // NUL-terminated ASCII '2'..'9'
};
static_assert(sizeof(SyllableMeta) == 24, "SyllableMeta must be 24 bytes");

// Direct O(1) posting range returned by SyllableTrie lookup.
struct PostingRange {
  uint32_t start = 0;
  uint16_t count = 0;
};

// Flat sorted-children Trie node (16 bytes).
// Node 0 is root. Children of node u live contiguously at
// [u.child_start, u.child_start + u.child_count) sorted ascending by syllable_id.
struct TrieNode {
  uint32_t child_start;    // first child index in SyllableTrie
  uint32_t posting_start;  // first entry index in PostingTable
  uint16_t syllable_id;    // edge label from parent (0 for root)
  uint16_t child_count;    // number of direct children
  uint16_t posting_count;  // number of WordEntry items ending at this node
  uint16_t max_sub_depth;  // max remaining syllables below this node
};
static_assert(sizeof(TrieNode) == 16, "TrieNode must be 16 bytes");

// Fixed 12-byte PostingTable record, pre-sorted strictly descending by logp_q8.
struct WordEntry {
  uint32_t str_offset;     // byte offset in StringPool
  uint16_t str_len;        // UTF-8 byte length
  int16_t logp_q8;         // round(log10_prob * 256)
  uint16_t flags;          // WordEntryFlags bitmask
  uint16_t meta;           // low 8 bits: char_count, high 8 bits: syllable_count
};
static_assert(sizeof(WordEntry) == 12, "WordEntry must be exactly 12 bytes");

// ShortCodeIndex bucket (Core Dict only): 2..4 digit T9 key -> Top-12 PostingTable indices.
// Sorted ascending by `key` for O(log M) binary search with zero heap allocations.
struct ShortCodeEntry {
  uint32_t key;                               // base-10 packed T9 key (e.g. "426" -> 426)
  uint8_t key_len;                            // 2, 3, or 4
  uint8_t count;                              // valid slots in posting_indices (1..12)
  uint16_t abbrev_mask;                       // bit i = 1 iff slot i is initial-abbreviation match
  uint32_t posting_indices[kShortCodeMaxSlots];  // direct indices into PostingTable
};
static_assert(sizeof(ShortCodeEntry) == 56, "ShortCodeEntry must be 56 bytes");

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

constexpr uint64_t AlignUp64(uint64_t value) noexcept {
  return (value + (kQDictSectionAlign - 1)) & ~(kQDictSectionAlign - 1);
}

constexpr uint16_t PackWordMeta(uint8_t char_count, uint8_t syllable_count) noexcept {
  return static_cast<uint16_t>(char_count) |
         static_cast<uint16_t>(static_cast<uint16_t>(syllable_count) << 8);
}

constexpr uint8_t UnpackCharCount(uint16_t meta) noexcept {
  return static_cast<uint8_t>(meta & 0xFFu);
}

constexpr uint8_t UnpackSyllableCount(uint16_t meta) noexcept {
  return static_cast<uint8_t>((meta >> 8) & 0xFFu);
}

int16_t EncodeLogpQ8(double log10_prob) noexcept;

inline float DecodeLogpQ8(int16_t logp_q8) noexcept {
  return static_cast<float>(logp_q8) / kLogpQ8Scale;
}

uint32_t ComputeCrc32(const void* data, size_t size, uint32_t seed = 0) noexcept;
uint32_t ComputeQDictCrc32(const uint8_t* image, size_t size) noexcept;

// Pack a T9 digit string ('2'..'9', len 1..6) into a unique base-10 uint32_t key.
// Returns 0 on invalid input.
uint32_t PackT9Digits(std::string_view digits) noexcept;

// Count UTF-8 Unicode code points.
uint16_t CountUtf8CodePoints(std::string_view utf8) noexcept;

}  // namespace qizi::t9

#pragma once

#include <cstdint>
#include <string>
#include <vector>

#include "qizi/qdict_format.h"

namespace qizi::t9 {

struct DictInputEntry {
  std::string word;        // UTF-8 word text
  std::string pinyin;      // space-separated lowercase syllables (e.g. "ni hao")
  double log10_prob = -6.0;
  uint16_t flags = kWordFlagNone;
};

struct QDictBuildStats {
  QDictKind kind = QDictKind::kCore;
  uint32_t input_rows = 0;
  uint32_t deduplicated_entries = 0;
  uint32_t syllable_count = 0;
  uint32_t trie_node_count = 0;
  uint32_t short_code_count = 0;
  uint64_t string_pool_bytes = 0;
  uint64_t total_file_bytes = 0;
  uint32_t crc32 = 0;
};

// Parse PR-5 intermediate TSV (word\tpinyin\tt9_code\tweight\tlog10_prob[\tflags[\tsource]]).
bool LoadEntriesFromTsv(const std::string& tsv_path,
                        std::vector<DictInputEntry>* out_entries,
                        std::string* error_out = nullptr);

// Parse comma-separated PR-5 flag names into WordEntryFlags bitmask.
uint16_t ParseWordFlagsCsv(std::string_view flags_csv) noexcept;

// Compile entries into a 64-byte aligned .qdict binary file.
// Core (kCore) builds ShortCodeIndex; Fallback (kFallback) omits ShortCodeIndex.
bool CompileQDict(const std::vector<DictInputEntry>& entries,
                  QDictKind kind,
                  const std::string& output_path,
                  QDictBuildStats* stats_out = nullptr,
                  std::string* error_out = nullptr);

// Convenience: load PR-5 TSV and compile directly to .qdict.
bool CompileQDictFromTsv(const std::string& tsv_path,
                         QDictKind kind,
                         const std::string& output_path,
                         QDictBuildStats* stats_out = nullptr,
                         std::string* error_out = nullptr);

}  // namespace qizi::t9

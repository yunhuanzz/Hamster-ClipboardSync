#include "qizi/qdict_writer.h"

#include <algorithm>
#include <cerrno>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <limits>
#include <map>
#include <queue>
#include <unordered_map>
#include <unordered_set>
#include <utility>

#include "qizi/qdict_reader.h"
#include "qizi/syllable_table.h"

namespace qizi::t9 {

namespace {

void SetError(std::string* error_out, const std::string& msg) {
  if (error_out != nullptr) {
    *error_out = msg;
  }
}

std::string_view TrimCR(std::string_view s) noexcept {
  while (!s.empty() && (s.back() == '\r' || s.back() == '\n')) {
    s.remove_suffix(1);
  }
  return s;
}

std::vector<std::string_view> SplitByChar(std::string_view s, char delim) {
  std::vector<std::string_view> parts;
  size_t pos = 0;
  while (pos <= s.size()) {
    const size_t next = s.find(delim, pos);
    if (next == std::string_view::npos) {
      parts.push_back(s.substr(pos));
      break;
    }
    parts.push_back(s.substr(pos, next - pos));
    pos = next + 1;
  }
  return parts;
}

struct ParsedWord {
  std::string word;
  std::vector<uint16_t> syllable_ids;
  double raw_log10_prob = -6.0;
  int16_t logp_q8 = 0;
  uint16_t flags = kWordFlagNone;
  uint8_t char_count = 0;
};

struct BuilderTrieNode {
  uint16_t syllable_id = 0;
  uint16_t max_sub_depth = 0;
  std::vector<std::pair<uint16_t, uint32_t>> children;  // (syllable_id, builder_node_idx)
  std::vector<ParsedWord> postings;
};

struct ShortCodeCandidate {
  uint32_t posting_idx = 0;
  int16_t logp_q8 = 0;
  double raw_log10_prob = 0.0;
  std::string word;
  bool is_abbrev = false;
};

uint16_t ComputeSubDepth(std::vector<BuilderTrieNode>& nodes, uint32_t idx) {
  uint16_t best = 0;
  for (const auto& [syl, child_idx] : nodes[idx].children) {
    (void)syl;
    const uint16_t d = static_cast<uint16_t>(1u + ComputeSubDepth(nodes, child_idx));
    if (d > best) {
      best = d;
    }
  }
  nodes[idx].max_sub_depth = best;
  return best;
}

bool ParseSyllableSequence(std::string_view pinyin,
                           std::vector<uint16_t>* out_ids,
                           std::string* bad_syl) {
  out_ids->clear();
  size_t i = 0;
  while (i < pinyin.size()) {
    while (i < pinyin.size() && (pinyin[i] == ' ' || pinyin[i] == '\t')) {
      ++i;
    }
    if (i >= pinyin.size()) {
      break;
    }
    const size_t start = i;
    while (i < pinyin.size() && pinyin[i] != ' ' && pinyin[i] != '\t') {
      ++i;
    }
    const std::string_view syl = pinyin.substr(start, i - start);
    const uint16_t id = FindCanonicalSyllableId(syl);
    if (id == kInvalidSyllableId) {
      if (bad_syl != nullptr) {
        *bad_syl = std::string(syl);
      }
      return false;
    }
    out_ids->push_back(id);
  }
  return !out_ids->empty();
}

}  // namespace

uint16_t ParseWordFlagsCsv(std::string_view flags_csv) noexcept {
  uint16_t flags = kWordFlagNone;
  size_t pos = 0;
  while (pos < flags_csv.size()) {
    size_t comma = flags_csv.find(',', pos);
    if (comma == std::string_view::npos) {
      comma = flags_csv.size();
    }
    const std::string_view tok = flags_csv.substr(pos, comma - pos);
    if (tok == "SINGLE_L1") {
      flags |= kWordFlagSingleL1;
    } else if (tok == "SINGLE_L2" || tok == "SINGLE_L1_RARE_READING") {
      flags |= kWordFlagSingleL2;
    } else if (tok == "SINGLE_NONBMP") {
      flags |= kWordFlagSingleNonBmp;
    } else if (tok == "CORE_WORD") {
      flags |= kWordFlagCoreWord;
    } else if (tok == "FALLBACK_WORD") {
      flags |= kWordFlagFallbackWord;
    } else if (tok == "FALLBACK_ONLY") {
      flags |= kWordFlagFallbackOnly;
    } else if (tok == "PRO_WHITELIST") {
      flags |= kWordFlagProWhitelist;
    } else if (tok == "PRO_MATCH") {
      flags |= kWordFlagProMatch;
    } else if (tok == "COLLOQUIAL_BACKFILL") {
      flags |= kWordFlagColloquialBackfill;
    } else if (tok == "TOLERANT_READING") {
      flags |= kWordFlagTolerantReading;
    } else if (tok == "HAS_RARE_CHAR") {
      flags |= kWordFlagHasRareChar;
    }
    pos = comma + 1;
  }
  return flags;
}

bool LoadEntriesFromTsv(const std::string& tsv_path,
                        std::vector<DictInputEntry>* out_entries,
                        std::string* error_out) {
  if (out_entries == nullptr) {
    SetError(error_out, "out_entries is null");
    return false;
  }
  out_entries->clear();

  std::ifstream ifs(tsv_path);
  if (!ifs.is_open()) {
    SetError(error_out, "Failed to open TSV file: " + tsv_path);
    return false;
  }

  std::string line;
  size_t lineno = 0;
  while (std::getline(ifs, line)) {
    ++lineno;
    const std::string_view sv = TrimCR(line);
    if (sv.empty() || sv[0] == '#') {
      continue;
    }
    const auto cols = SplitByChar(sv, '\t');
    if (cols.size() < 5) {
      SetError(error_out, tsv_path + ":" + std::to_string(lineno) +
                              ": expected at least 5 tab-separated columns");
      return false;
    }
    DictInputEntry entry{};
    entry.word = std::string(cols[0]);
    entry.pinyin = std::string(cols[1]);
    if (entry.word.empty() || entry.pinyin.empty()) {
      SetError(error_out, tsv_path + ":" + std::to_string(lineno) +
                              ": empty word or pinyin");
      return false;
    }
    try {
      entry.log10_prob = std::stod(std::string(cols[4]));
    } catch (...) {
      SetError(error_out, tsv_path + ":" + std::to_string(lineno) +
                              ": invalid log10_prob '" + std::string(cols[4]) + "'");
      return false;
    }
    if (cols.size() >= 6) {
      entry.flags = ParseWordFlagsCsv(cols[5]);
    }
    out_entries->push_back(std::move(entry));
  }
  return true;
}

bool CompileQDict(const std::vector<DictInputEntry>& entries,
                  QDictKind kind,
                  const std::string& output_path,
                  QDictBuildStats* stats_out,
                  std::string* error_out) {
  const auto& syl_table = DefaultSyllableTable();

  // 1. Parse and build in-memory Trie, deduplicating identical (syllable_ids, word).
  std::vector<BuilderTrieNode> builder_nodes;
  builder_nodes.emplace_back();  // root node 0

  std::vector<uint16_t> syl_ids;
  std::string bad_syl;

  for (size_t i = 0; i < entries.size(); ++i) {
    const auto& in = entries[i];
    if (in.word.empty()) {
      SetError(error_out, "Entry #" + std::to_string(i) + " has empty word");
      return false;
    }
    if (in.word.size() > std::numeric_limits<uint16_t>::max()) {
      SetError(error_out, "Word byte length exceeds uint16_t limit");
      return false;
    }
    if (!ParseSyllableSequence(in.pinyin, &syl_ids, &bad_syl)) {
      SetError(error_out, "Entry #" + std::to_string(i) + " ('" + in.word +
                              "'): invalid or unknown pinyin syllable '" + bad_syl + "'");
      return false;
    }
    if (syl_ids.size() > 255) {
      SetError(error_out, "Word syllable count exceeds 255");
      return false;
    }

    uint32_t cur = 0;
    for (uint16_t sid : syl_ids) {
      uint32_t next = kInvalidTrieNode;
      for (const auto& [child_sid, child_idx] : builder_nodes[cur].children) {
        if (child_sid == sid) {
          next = child_idx;
          break;
        }
      }
      if (next == kInvalidTrieNode) {
        next = static_cast<uint32_t>(builder_nodes.size());
        builder_nodes[cur].children.emplace_back(sid, next);
        BuilderTrieNode child{};
        child.syllable_id = sid;
        builder_nodes.push_back(std::move(child));
      }
      cur = next;
    }

    uint16_t eff_flags = in.flags;
    if (kind == QDictKind::kFallback) {
      eff_flags |= kWordFlagFallbackOnly;
    }

    const int16_t q8 = EncodeLogpQ8(in.log10_prob);
    const uint16_t cp = CountUtf8CodePoints(in.word);
    const uint8_t char_cnt = static_cast<uint8_t>(std::min<uint16_t>(cp, 255));

    // Check duplicate word within this exact Trie node.
    auto& vec = builder_nodes[cur].postings;
    bool merged = false;
    for (auto& existing : vec) {
      if (existing.word == in.word) {
        if (in.log10_prob > existing.raw_log10_prob) {
          existing.raw_log10_prob = in.log10_prob;
          existing.logp_q8 = q8;
        }
        existing.flags |= eff_flags;
        merged = true;
        break;
      }
    }
    if (!merged) {
      ParsedWord pw{};
      pw.word = in.word;
      pw.syllable_ids = syl_ids;
      pw.raw_log10_prob = in.log10_prob;
      pw.logp_q8 = q8;
      pw.flags = eff_flags;
      pw.char_count = char_cnt;
      vec.push_back(std::move(pw));
    }
  }

  // Sort every node's child list ascending by syllable_id and compute max_sub_depth.
  for (auto& node : builder_nodes) {
    std::sort(node.children.begin(), node.children.end(),
              [](const auto& a, const auto& b) { return a.first < b.first; });
  }
  ComputeSubDepth(builder_nodes, 0);

  // 2. Flatten Trie in BFS order so each node's children are contiguous & sorted.
  std::vector<TrieNode> flat_trie;
  flat_trie.resize(builder_nodes.size());

  std::vector<uint32_t> builder_to_flat(builder_nodes.size(), kInvalidTrieNode);
  std::vector<uint32_t> bfs_order;
  bfs_order.reserve(builder_nodes.size());

  builder_to_flat[0] = 0;
  bfs_order.push_back(0);
  uint32_t next_flat_idx = 1;

  for (size_t qi = 0; qi < bfs_order.size(); ++qi) {
    const uint32_t b_idx = bfs_order[qi];
    const uint32_t f_idx = builder_to_flat[b_idx];
    const auto& bnode = builder_nodes[b_idx];

    TrieNode& fnode = flat_trie[f_idx];
    fnode.syllable_id = bnode.syllable_id;
    fnode.max_sub_depth = bnode.max_sub_depth;
    fnode.child_count = static_cast<uint16_t>(bnode.children.size());
    fnode.child_start = bnode.children.empty() ? 0u : next_flat_idx;

    for (const auto& [child_sid, child_b_idx] : bnode.children) {
      (void)child_sid;
      builder_to_flat[child_b_idx] = next_flat_idx++;
      bfs_order.push_back(child_b_idx);
    }
  }

  // 3. Emit PostingTable (strictly descending by logp_q8 per node) and deduplicated StringPool.
  std::vector<WordEntry> posting_table;
  posting_table.reserve(entries.size());

  std::string string_pool;
  std::unordered_map<std::string, uint32_t> string_offsets;
  string_offsets.reserve(entries.size());

  // For Core Dict ShortCodeIndex construction:
  std::map<uint32_t, std::vector<ShortCodeCandidate>> short_code_exact;
  std::map<uint32_t, std::vector<ShortCodeCandidate>> short_code_abbrev;

  for (uint32_t b_idx : bfs_order) {
    const uint32_t f_idx = builder_to_flat[b_idx];
    auto& pvec = builder_nodes[b_idx].postings;
    if (pvec.empty()) {
      flat_trie[f_idx].posting_start = 0;
      flat_trie[f_idx].posting_count = 0;
      continue;
    }

    if (pvec.size() > std::numeric_limits<uint16_t>::max()) {
      SetError(error_out, "Single Trie node posting count exceeds uint16_t max");
      return false;
    }

    // Strict descending static log-probability order; deterministic UTF-8 tie-breaker.
    std::sort(pvec.begin(), pvec.end(), [](const ParsedWord& a, const ParsedWord& b) {
      if (a.logp_q8 != b.logp_q8) return a.logp_q8 > b.logp_q8;
      if (a.raw_log10_prob != b.raw_log10_prob) return a.raw_log10_prob > b.raw_log10_prob;
      return a.word < b.word;
    });

    const uint32_t start_idx = static_cast<uint32_t>(posting_table.size());
    flat_trie[f_idx].posting_start = start_idx;
    flat_trie[f_idx].posting_count = static_cast<uint16_t>(pvec.size());

    // Precompute exact T9 code and initial-abbrev T9 code for this Trie node (all postings share syllables).
    std::string exact_t9;
    std::string abbrev_t9;
    if (kind == QDictKind::kCore) {
      const auto& sids = pvec[0].syllable_ids;
      for (uint16_t sid : sids) {
        const SyllableMeta& meta = syl_table[sid - 1];
        exact_t9.append(meta.t9_digits, meta.t9_len);
        abbrev_t9.push_back(static_cast<char>(meta.initial_digit));
      }
    }
    const uint32_t exact_key =
        (kind == QDictKind::kCore && exact_t9.size() >= kShortCodeMinLen &&
         exact_t9.size() <= kShortCodeMaxLen)
            ? PackT9Digits(exact_t9)
            : 0u;
    const uint32_t abbrev_key =
        (kind == QDictKind::kCore && abbrev_t9.size() >= kShortCodeMinLen &&
         abbrev_t9.size() <= kShortCodeMaxLen && abbrev_t9 != exact_t9)
            ? PackT9Digits(abbrev_t9)
            : 0u;

    for (const auto& pw : pvec) {
      auto it = string_offsets.find(pw.word);
      uint32_t str_off = 0;
      if (it != string_offsets.end()) {
        str_off = it->second;
      } else {
        if (string_pool.size() > std::numeric_limits<uint32_t>::max() - pw.word.size()) {
          SetError(error_out, "StringPool exceeds 4 GiB uint32_t offset limit");
          return false;
        }
        str_off = static_cast<uint32_t>(string_pool.size());
        string_pool.append(pw.word);
        string_offsets.emplace(pw.word, str_off);
      }

      WordEntry we{};
      we.str_offset = str_off;
      we.str_len = static_cast<uint16_t>(pw.word.size());
      we.logp_q8 = pw.logp_q8;
      we.flags = pw.flags;
      we.meta = PackWordMeta(pw.char_count, static_cast<uint8_t>(pw.syllable_ids.size()));

      const uint32_t posting_idx = static_cast<uint32_t>(posting_table.size());
      posting_table.push_back(we);

      if (exact_key != 0u) {
        short_code_exact[exact_key].push_back(
            ShortCodeCandidate{posting_idx, pw.logp_q8, pw.raw_log10_prob, pw.word, false});
      }
      if (abbrev_key != 0u) {
        short_code_abbrev[abbrev_key].push_back(
            ShortCodeCandidate{posting_idx, pw.logp_q8, pw.raw_log10_prob, pw.word, true});
      }
    }
  }

  // 4. Build ShortCodeIndex (Core Dict ONLY).
  std::vector<ShortCodeEntry> short_code_table;
  if (kind == QDictKind::kCore) {
    // Union of all keys in exact and abbrev maps (already sorted ascending).
    std::vector<uint32_t> all_keys;
    all_keys.reserve(short_code_exact.size() + short_code_abbrev.size());
    for (const auto& [k, _] : short_code_exact) all_keys.push_back(k);
    for (const auto& [k, _] : short_code_abbrev) all_keys.push_back(k);
    std::sort(all_keys.begin(), all_keys.end());
    all_keys.erase(std::unique(all_keys.begin(), all_keys.end()), all_keys.end());

    auto cmp_sc = [](const ShortCodeCandidate& a, const ShortCodeCandidate& b) {
      if (a.logp_q8 != b.logp_q8) return a.logp_q8 > b.logp_q8;
      if (a.raw_log10_prob != b.raw_log10_prob) return a.raw_log10_prob > b.raw_log10_prob;
      return a.word < b.word;
    };

    short_code_table.reserve(all_keys.size());
    for (uint32_t key : all_keys) {
      std::vector<ShortCodeCandidate> exact_dedup;
      auto ex_it = short_code_exact.find(key);
      if (ex_it != short_code_exact.end()) {
        auto& vec = ex_it->second;
        std::sort(vec.begin(), vec.end(), cmp_sc);
        std::unordered_set<std::string> seen;
        for (const auto& c : vec) {
          if (seen.insert(c.word).second) {
            exact_dedup.push_back(c);
            if (exact_dedup.size() >= kShortCodeMaxSlots) break;
          }
        }
      }

      std::vector<ShortCodeCandidate> abbrev_dedup;
      auto ab_it = short_code_abbrev.find(key);
      if (ab_it != short_code_abbrev.end()) {
        auto& vec = ab_it->second;
        std::sort(vec.begin(), vec.end(), cmp_sc);
        std::unordered_set<std::string> seen;
        for (const auto& c : exact_dedup) seen.insert(c.word);
        for (const auto& c : vec) {
          if (seen.insert(c.word).second) {
            abbrev_dedup.push_back(c);
            if (abbrev_dedup.size() >= kShortCodeMaxSlots) break;
          }
        }
      }

      // Allocate up to 12 slots: prioritize exact (up to 8 if abbrev present, else up to 12),
      // reserving up to 4 slots for high-frequency initial-abbreviation words.
      constexpr size_t kReservedAbbrevSlots = 4;
      const size_t want_abbrev = std::min<size_t>(abbrev_dedup.size(), kReservedAbbrevSlots);
      const size_t take_exact =
          std::min<size_t>(exact_dedup.size(), kShortCodeMaxSlots - want_abbrev);
      const size_t take_abbrev =
          std::min<size_t>(abbrev_dedup.size(), kShortCodeMaxSlots - take_exact);

      if (take_exact + take_abbrev == 0) {
        continue;
      }

      ShortCodeEntry sce{};
      sce.key = key;
      if (key >= 1000u) {
        sce.key_len = 4;
      } else if (key >= 100u) {
        sce.key_len = 3;
      } else {
        sce.key_len = 2;
      }
      sce.count = static_cast<uint8_t>(take_exact + take_abbrev);
      sce.abbrev_mask = 0;

      size_t slot = 0;
      for (size_t i = 0; i < take_exact; ++i) {
        sce.posting_indices[slot++] = exact_dedup[i].posting_idx;
      }
      for (size_t i = 0; i < take_abbrev; ++i) {
        sce.abbrev_mask |= static_cast<uint16_t>(1u << slot);
        sce.posting_indices[slot++] = abbrev_dedup[i].posting_idx;
      }
      short_code_table.push_back(sce);
    }
  }

  // 5. Compute 64-byte aligned layout offsets and assemble binary image.
  const uint64_t syl_bytes = syl_table.size() * sizeof(SyllableMeta);
  const uint64_t trie_bytes = flat_trie.size() * sizeof(TrieNode);
  const uint64_t posting_bytes = posting_table.size() * sizeof(WordEntry);
  const uint64_t short_code_bytes = short_code_table.size() * sizeof(ShortCodeEntry);
  const uint64_t string_pool_bytes = string_pool.size();

  uint64_t cursor = sizeof(QDictHeader);  // 128, already 64B aligned.
  const uint64_t syl_offset = AlignUp64(cursor);
  cursor = syl_offset + syl_bytes;

  const uint64_t trie_offset = AlignUp64(cursor);
  cursor = trie_offset + trie_bytes;

  const uint64_t posting_offset = AlignUp64(cursor);
  cursor = posting_offset + posting_bytes;

  uint64_t short_code_offset = 0;
  if (short_code_bytes > 0) {
    short_code_offset = AlignUp64(cursor);
    cursor = short_code_offset + short_code_bytes;
  }

  const uint64_t string_pool_offset = (string_pool_bytes > 0) ? AlignUp64(cursor) : 0;
  if (string_pool_bytes > 0) {
    cursor = string_pool_offset + string_pool_bytes;
  }

  const uint64_t total_file_size = AlignUp64(cursor);

  std::vector<uint8_t> image(static_cast<size_t>(total_file_size), 0u);

  QDictHeader hdr{};
  std::memcpy(hdr.magic, kQDictMagic, sizeof(kQDictMagic));
  hdr.version = kQDictFormatVersion;
  hdr.dict_kind = static_cast<uint16_t>(kind);
  hdr.flags = (short_code_bytes > 0) ? kQDictFlagHasShortCode : kQDictFlagNone;
  hdr.entry_count = static_cast<uint32_t>(posting_table.size());
  hdr.trie_node_count = static_cast<uint32_t>(flat_trie.size());
  hdr.crc32 = 0;

  hdr.syllable_table_offset = syl_offset;
  hdr.syllable_table_size = syl_bytes;
  hdr.trie_offset = trie_offset;
  hdr.trie_size = trie_bytes;
  hdr.posting_offset = posting_offset;
  hdr.posting_size = posting_bytes;
  hdr.short_code_offset = short_code_offset;
  hdr.short_code_size = short_code_bytes;
  hdr.string_pool_offset = string_pool_offset;
  hdr.string_pool_size = string_pool_bytes;

  hdr.syllable_count = static_cast<uint32_t>(syl_table.size());
  hdr.short_code_count = static_cast<uint32_t>(short_code_table.size());
  hdr.total_file_size = total_file_size;
  hdr.reserved = 0;

  std::memcpy(image.data(), &hdr, sizeof(hdr));
  if (syl_bytes > 0) {
    std::memcpy(image.data() + syl_offset, syl_table.data(), static_cast<size_t>(syl_bytes));
  }
  if (trie_bytes > 0) {
    std::memcpy(image.data() + trie_offset, flat_trie.data(), static_cast<size_t>(trie_bytes));
  }
  if (posting_bytes > 0) {
    std::memcpy(image.data() + posting_offset, posting_table.data(),
                static_cast<size_t>(posting_bytes));
  }
  if (short_code_bytes > 0) {
    std::memcpy(image.data() + short_code_offset, short_code_table.data(),
                static_cast<size_t>(short_code_bytes));
  }
  if (string_pool_bytes > 0) {
    std::memcpy(image.data() + string_pool_offset, string_pool.data(),
                static_cast<size_t>(string_pool_bytes));
  }

  // Finalize CRC32 over entire image (with header.crc32 == 0).
  const uint32_t crc = ComputeQDictCrc32(image.data(), image.size());
  std::memcpy(image.data() + offsetof(QDictHeader, crc32), &crc, sizeof(crc));

  // Write atomically via temp file + rename.
  const std::string tmp_path = output_path + ".tmp";
  {
    std::ofstream ofs(tmp_path, std::ios::binary | std::ios::trunc);
    if (!ofs.is_open()) {
      SetError(error_out, "Failed to open output file for writing: " + tmp_path);
      return false;
    }
    ofs.write(reinterpret_cast<const char*>(image.data()),
              static_cast<std::streamsize>(image.size()));
    if (!ofs.good()) {
      SetError(error_out, "Failed while writing .qdict image to: " + tmp_path);
      return false;
    }
  }
  if (std::rename(tmp_path.c_str(), output_path.c_str()) != 0) {
    const int err = errno;
    std::remove(tmp_path.c_str());
    SetError(error_out, "Failed to rename '" + tmp_path + "' to '" + output_path +
                            "': " + std::strerror(err));
    return false;
  }

  if (stats_out != nullptr) {
    stats_out->kind = kind;
    stats_out->input_rows = static_cast<uint32_t>(entries.size());
    stats_out->deduplicated_entries = static_cast<uint32_t>(posting_table.size());
    stats_out->syllable_count = static_cast<uint32_t>(syl_table.size());
    stats_out->trie_node_count = static_cast<uint32_t>(flat_trie.size());
    stats_out->short_code_count = static_cast<uint32_t>(short_code_table.size());
    stats_out->string_pool_bytes = string_pool_bytes;
    stats_out->total_file_bytes = total_file_size;
    stats_out->crc32 = crc;
  }
  return true;
}

bool CompileQDictFromTsv(const std::string& tsv_path,
                         QDictKind kind,
                         const std::string& output_path,
                         QDictBuildStats* stats_out,
                         std::string* error_out) {
  std::vector<DictInputEntry> entries;
  if (!LoadEntriesFromTsv(tsv_path, &entries, error_out)) {
    return false;
  }
  return CompileQDict(entries, kind, output_path, stats_out, error_out);
}

}  // namespace qizi::t9

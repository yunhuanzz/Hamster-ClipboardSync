#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

#include "qizi/qdict_format.h"
#include "qizi/qdict_reader.h"
#include "qizi/qdict_writer.h"
#include "qizi/syllable_table.h"
#include "qizi_t9_core.h"

namespace {

int g_failures = 0;

#define EXPECT_TRUE(cond)                                                              \
  do {                                                                                 \
    if (!(cond)) {                                                                     \
      std::cerr << "[FAIL] " << __FILE__ << ":" << __LINE__ << " EXPECT_TRUE(" #cond   \
                << ")\n";                                                              \
      ++g_failures;                                                                    \
    }                                                                                  \
  } while (0)

#define EXPECT_EQ(a, b)                                                                \
  do {                                                                                 \
    const auto _va = (a);                                                              \
    const auto _vb = (b);                                                              \
    if (!(_va == _vb)) {                                                               \
      std::cerr << "[FAIL] " << __FILE__ << ":" << __LINE__ << " EXPECT_EQ(" #a ", "   \
                << #b << ") got " << _va << " vs " << _vb << "\n";                     \
      ++g_failures;                                                                    \
    }                                                                                  \
  } while (0)

void TestCanonicalSyllableTable() {
  using namespace qizi::t9;
  const auto& table = DefaultSyllableTable();
  EXPECT_EQ(table.size(), static_cast<size_t>(414));
  for (size_t i = 0; i < table.size(); ++i) {
    EXPECT_EQ(table[i].syllable_id, static_cast<uint16_t>(i + 1));
    EXPECT_TRUE(table[i].t9_len >= 1 && table[i].t9_len <= kMaxSyllableLen);
    EXPECT_EQ(table[i].initial_digit, static_cast<uint8_t>(table[i].t9_digits[0]));
    if (i > 0) {
      std::string_view prev(table[i - 1].pinyin, table[i - 1].t9_len);
      std::string_view curr(table[i].pinyin, table[i].t9_len);
      EXPECT_TRUE(prev < curr);
    }
    EXPECT_EQ(FindCanonicalSyllableId(std::string_view(table[i].pinyin, table[i].t9_len)),
              table[i].syllable_id);
  }
  EXPECT_EQ(FindCanonicalSyllableId("notasyllable"), kInvalidSyllableId);
}

void TestCompileMmapCoreAndFallback() {
  using namespace qizi::t9;

  const std::string core_tsv = "/tmp/qizi_test_core.tsv";
  const std::string fb_tsv = "/tmp/qizi_test_fallback.tsv";
  const std::string core_qdict = "/tmp/qizi_test_core.qdict";
  const std::string fb_qdict = "/tmp/qizi_test_fallback.qdict";

  // Write synthetic Core TSV with unsorted weights to verify descending sort in PostingTable.
  {
    std::ofstream ofs(core_tsv);
    ofs << "# word\tpinyin\tt9_code\tweight\tlog10_prob\tflags\tsource\n";
    // Single syllable "hao" (426) with 10 homophones in scrambled weight order
    ofs << "浩\thao\t426\t10000\t-4.100000\tSINGLE_L1\t8105\n";
    ofs << "好\thao\t426\t5000000\t-2.400000\tSINGLE_L1\t8105\n";
    ofs << "号\thao\t426\t800000\t-3.200000\tSINGLE_L1\t8105\n";
    ofs << "豪\thao\t426\t90000\t-3.850000\tSINGLE_L1\t8105\n";
    ofs << "耗\thao\t426\t50000\t-3.950000\tSINGLE_L1\t8105\n";
    ofs << "毫\thao\t426\t40000\t-4.000000\tSINGLE_L1\t8105\n";
    ofs << "昊\thao\t426\t5000\t-4.500000\tSINGLE_L1\t8105\n";
    ofs << "嚎\thao\t426\t4000\t-4.600000\tSINGLE_L1\t8105\n";
    ofs << "皓\thao\t426\t3000\t-4.700000\tSINGLE_L1\t8105\n";
    ofs << "壕\thao\t426\t2000\t-4.900000\tSINGLE_L1\t8105\n";
    // Exact 2-4 digit words and multi-syllable words
    ofs << "你\tni\t64\t4000000\t-2.500000\tSINGLE_L1\t8105\n";
    ofs << "你好\tni hao\t64426\t900000\t-3.100000\tCORE_WORD\tbase\n";
    ofs << "可以\tke yi\t5394\t1200000\t-2.900000\tCORE_WORD\tbase\n";
    ofs << "今天\tjin tian\t5468426\t800000\t-3.150000\tCORE_WORD\tbase\n";
    ofs << "张\tzhang\t94264\t700000\t-3.250000\tSINGLE_L1\t8105\n";
    // Polyphone sharing identical UTF-8 text in StringPool
    ofs << "行\txing\t9464\t600000\t-3.300000\tSINGLE_L1\t8105\n";
    ofs << "行\thang\t4264\t300000\t-3.600000\tSINGLE_L1\t8105\n";
  }

  // Write synthetic Fallback TSV including 4-byte non-BMP UTF-8 char.
  {
    std::ofstream ofs(fb_tsv);
    ofs << "# word\tpinyin\tt9_code\tweight\tlog10_prob\tflags\tsource\n";
    ofs << "鲃\tba\t22\t10\t-8.185908\tSINGLE_L2,FALLBACK_ONLY\t8105\n";
    ofs << "\xF0\xA0\x80\x80\tqiu\t748\t1\t-9.185908\tSINGLE_NONBMP,FALLBACK_ONLY\t8105\n";
    ofs << "冷门专名\tleng men zhuan ming\t5364636948266464\t120\t-6.500000\tFALLBACK_WORD,FALLBACK_ONLY\tbase\n";
  }

  QDictBuildStats core_stats{};
  QDictBuildStats fb_stats{};
  std::string err;
  EXPECT_TRUE(CompileQDictFromTsv(core_tsv, QDictKind::kCore, core_qdict, &core_stats, &err));
  EXPECT_TRUE(CompileQDictFromTsv(fb_tsv, QDictKind::kFallback, fb_qdict, &fb_stats, &err));

  // Verify Core mmap reader.
  QDictReader core;
  EXPECT_TRUE(core.Open(core_qdict, &err, /*verify_crc=*/true));
  EXPECT_EQ(static_cast<uint16_t>(core.kind()), static_cast<uint16_t>(QDictKind::kCore));
  EXPECT_TRUE(core.has_short_code_index());
  EXPECT_EQ(core.header().syllable_table_offset % 64u, 0u);
  EXPECT_EQ(core.header().trie_offset % 64u, 0u);
  EXPECT_EQ(core.header().posting_offset % 64u, 0u);
  EXPECT_EQ(core.header().short_code_offset % 64u, 0u);
  EXPECT_EQ(core.header().string_pool_offset % 64u, 0u);
  EXPECT_EQ(core.header().total_file_size % 64u, 0u);

  // Check strict descending logp_q8 and O(1) top-K slicing for "hao".
  const uint16_t hao_id = FindCanonicalSyllableId("hao");
  const PostingRange hao_range = core.LookupSingle(hao_id);
  EXPECT_EQ(hao_range.count, static_cast<uint16_t>(10));
  const WordEntrySlice top8 = core.SlicePostings(hao_range, 8);
  EXPECT_EQ(top8.size, 8u);
  EXPECT_EQ(core.GetWordText(top8[0]), std::string_view("好"));
  EXPECT_EQ(core.GetWordText(top8[1]), std::string_view("号"));
  EXPECT_EQ(core.GetWordText(top8[2]), std::string_view("豪"));
  for (uint32_t i = 1; i < top8.size; ++i) {
    EXPECT_TRUE(top8[i - 1].logp_q8 >= top8[i].logp_q8);
  }

  // Verify polyphone string deduplication (zero-copy same str_offset).
  const auto xing_slice = core.AllPostings(core.LookupSingle(FindCanonicalSyllableId("xing")));
  const auto hang_slice = core.AllPostings(core.LookupSingle(FindCanonicalSyllableId("hang")));
  EXPECT_EQ(xing_slice.size, 1u);
  EXPECT_EQ(hang_slice.size, 1u);
  EXPECT_EQ(core.GetWordText(xing_slice[0]), std::string_view("行"));
  EXPECT_EQ(core.GetWordText(hang_slice[0]), std::string_view("行"));
  EXPECT_EQ(xing_slice[0].str_offset, hang_slice[0].str_offset);

  // Multi-syllable Trie lookup: "ni hao" -> "你好".
  const std::vector<uint16_t> nihao_ids = {FindCanonicalSyllableId("ni"),
                                           FindCanonicalSyllableId("hao")};
  const auto nihao_slice = core.AllPostings(core.Lookup(nihao_ids));
  EXPECT_EQ(nihao_slice.size, 1u);
  EXPECT_EQ(core.GetWordText(nihao_slice[0]), std::string_view("你好"));
  EXPECT_EQ(UnpackCharCount(nihao_slice[0].meta), 2u);
  EXPECT_EQ(UnpackSyllableCount(nihao_slice[0].meta), 2u);

  // Verify .qdict does NOT bake fuzzy variants: looking up "zang" must NOT return "张" (zhang).
  const auto zang_range = core.LookupSingle(FindCanonicalSyllableId("zang"));
  EXPECT_EQ(zang_range.count, 0u);

  // Verify ShortCodeIndex hits on Core:
  // 1) "426" (exact 3-digit) -> "好" at slot 0, is_abbrev=false
  std::vector<ShortCodeHit> sc_hits;
  core.LookupShortCode("426", &sc_hits, /*include_abbrev=*/true);
  EXPECT_TRUE(!sc_hits.empty());
  EXPECT_EQ(sc_hits[0].text, std::string_view("好"));
  EXPECT_TRUE(!sc_hits[0].is_abbrev);

  // 2) "5394" (exact 4-digit "ke yi") -> "可以" at slot 0, is_abbrev=false
  sc_hits.clear();
  core.LookupShortCode("5394", &sc_hits, /*include_abbrev=*/true);
  EXPECT_EQ(sc_hits.size(), static_cast<size_t>(1));
  EXPECT_EQ(sc_hits[0].text, std::string_view("可以"));
  EXPECT_TRUE(!sc_hits[0].is_abbrev);

  // 3) "64" -> exact "你" (is_abbrev=false) AND initial-abbrev "你好" (is_abbrev=true)
  sc_hits.clear();
  core.LookupShortCode("64", &sc_hits, /*include_abbrev=*/true);
  EXPECT_EQ(sc_hits.size(), static_cast<size_t>(2));
  EXPECT_EQ(sc_hits[0].text, std::string_view("你"));
  EXPECT_TRUE(!sc_hits[0].is_abbrev);
  EXPECT_EQ(sc_hits[1].text, std::string_view("你好"));
  EXPECT_TRUE(sc_hits[1].is_abbrev);

  // 4) "58" (initial-abbrev for "jin tian") -> "今天" with include_abbrev=true, empty when false
  sc_hits.clear();
  core.LookupShortCode("58", &sc_hits, /*include_abbrev=*/false);
  EXPECT_TRUE(sc_hits.empty());
  core.LookupShortCode("58", &sc_hits, /*include_abbrev=*/true);
  EXPECT_EQ(sc_hits.size(), static_cast<size_t>(1));
  EXPECT_EQ(sc_hits[0].text, std::string_view("今天"));
  EXPECT_TRUE(sc_hits[0].is_abbrev);

  // Verify Fallback mmap reader & physical isolation.
  QDictReader fb;
  EXPECT_TRUE(fb.Open(fb_qdict, &err, /*verify_crc=*/true));
  EXPECT_EQ(static_cast<uint16_t>(fb.kind()), static_cast<uint16_t>(QDictKind::kFallback));
  EXPECT_TRUE(!fb.has_short_code_index());
  EXPECT_EQ(fb.header().short_code_count, 0u);
  EXPECT_EQ(fb.header().short_code_size, 0u);
  EXPECT_EQ(fb.header().short_code_offset, 0u);
  EXPECT_TRUE(fb.LookupShortCodeRaw("22") == nullptr);

  // Non-BMP 4-byte UTF-8 char in Fallback has char_count == 1 and str_len == 4.
  const auto qiu_slice = fb.AllPostings(fb.LookupSingle(FindCanonicalSyllableId("qiu")));
  EXPECT_EQ(qiu_slice.size, 1u);
  EXPECT_EQ(qiu_slice[0].str_len, 4u);
  EXPECT_EQ(UnpackCharCount(qiu_slice[0].meta), 1u);
  EXPECT_TRUE((qiu_slice[0].flags & kWordFlagFallbackOnly) != 0u);
  EXPECT_TRUE((qiu_slice[0].flags & kWordFlagSingleNonBmp) != 0u);

  // Verify EngineResources::Load accepts matching Core+Fallback and rejects swapped kinds.
  ResourcePaths ok_paths{};
  ok_paths.core_dict_path = core_qdict;
  ok_paths.fallback_dict_path = fb_qdict;
  auto res = EngineResources::Load(ok_paths, &err);
  EXPECT_TRUE(res != nullptr);

  ResourcePaths swapped_paths{};
  swapped_paths.core_dict_path = fb_qdict;
  EXPECT_TRUE(EngineResources::Load(swapped_paths, &err) == nullptr);

  ResourcePaths swapped_paths2{};
  swapped_paths2.core_dict_path = core_qdict;
  swapped_paths2.fallback_dict_path = core_qdict;
  EXPECT_TRUE(EngineResources::Load(swapped_paths2, &err) == nullptr);

  // Verify CRC32 corruption detection: flip a byte inside a copy of core_qdict.
  const std::string corrupt_qdict = "/tmp/qizi_test_corrupt.qdict";
  {
    std::ifstream ifs(core_qdict, std::ios::binary);
    std::vector<char> bytes((std::istreambuf_iterator<char>(ifs)),
                            std::istreambuf_iterator<char>());
    EXPECT_TRUE(bytes.size() > 200);
    bytes[200] ^= 0x55;
    std::ofstream ofs(corrupt_qdict, std::ios::binary | std::ios::trunc);
    ofs.write(bytes.data(), static_cast<std::streamsize>(bytes.size()));
  }
  QDictReader bad_reader;
  EXPECT_TRUE(!bad_reader.Open(corrupt_qdict, &err, /*verify_crc=*/true));

  std::remove(core_tsv.c_str());
  std::remove(fb_tsv.c_str());
  std::remove(core_qdict.c_str());
  std::remove(fb_qdict.c_str());
  std::remove(corrupt_qdict.c_str());
}

}  // namespace

int main() {
  TestCanonicalSyllableTable();
  TestCompileMmapCoreAndFallback();
  if (g_failures > 0) {
    std::cerr << "test_qdict FAILED with " << g_failures << " failure(s).\n";
    return 1;
  }
  std::cout << "test_qdict PASSED.\n";
  return 0;
}

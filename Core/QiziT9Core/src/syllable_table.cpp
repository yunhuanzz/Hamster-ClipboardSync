#include "qizi/syllable_table.h"

#include <algorithm>
#include <array>
#include <cstring>
#include <utility>

namespace qizi::t9 {

namespace {

// Complete canonical Mandarin Pinyin syllable list (414 syllables, strictly sorted ascending).
// Covers 100% of PR-5 Core + Fallback curated dictionaries (8105 + base + ext + others).
constexpr std::array<const char*, 414> kCanonicalMandarinSyllables = {{
    "a",      "ai",     "an",     "ang",    "ao",     "ba",     "bai",    "ban",    "bang",
    "bao",    "bei",    "ben",    "beng",   "bi",     "bian",   "biang",  "biao",   "bie",
    "bin",    "bing",   "bo",     "bu",     "ca",     "cai",    "can",    "cang",   "cao",
    "ce",     "cei",    "cen",    "ceng",   "cha",    "chai",   "chan",   "chang",  "chao",
    "che",    "chen",   "cheng",  "chi",    "chong",  "chou",   "chu",    "chua",   "chuai",
    "chuan",  "chuang", "chui",   "chun",   "chuo",   "ci",     "cong",   "cou",    "cu",
    "cuan",   "cui",    "cun",    "cuo",    "da",     "dai",    "dan",    "dang",   "dao",
    "de",     "dei",    "den",    "deng",   "di",     "dia",    "dian",   "diao",   "die",
    "ding",   "diu",    "dong",   "dou",    "du",     "duan",   "dui",    "dun",    "duo",
    "e",      "ei",     "en",     "eng",    "er",     "fa",     "fan",    "fang",   "fei",
    "fen",    "feng",   "fiao",   "fo",     "fou",    "fu",     "ga",     "gai",    "gan",
    "gang",   "gao",    "ge",     "gei",    "gen",    "geng",   "gong",   "gou",    "gu",
    "gua",    "guai",   "guan",   "guang",  "gui",    "gun",    "guo",    "ha",     "hai",
    "han",    "hang",   "hao",    "he",     "hei",    "hen",    "heng",   "hong",   "hou",
    "hu",     "hua",    "huai",   "huan",   "huang",  "hui",    "hun",    "huo",    "ji",
    "jia",    "jian",   "jiang",  "jiao",   "jie",    "jin",    "jing",   "jiong",  "jiu",
    "ju",     "juan",   "jue",    "jun",    "ka",     "kai",    "kan",    "kang",   "kao",
    "ke",     "kei",    "ken",    "keng",   "kong",   "kou",    "ku",     "kua",    "kuai",
    "kuan",   "kuang",  "kui",    "kun",    "kuo",    "la",     "lai",    "lan",    "lang",
    "lao",    "le",     "lei",    "leng",   "li",     "lia",    "lian",   "liang",  "liao",
    "lie",    "lin",    "ling",   "liu",    "lo",     "long",   "lou",    "lu",     "luan",
    "lun",    "luo",    "lv",     "lve",    "ma",     "mai",    "man",    "mang",   "mao",
    "me",     "mei",    "men",    "meng",   "mi",     "mian",   "miao",   "mie",    "min",
    "ming",   "miu",    "mo",     "mou",    "mu",     "na",     "nai",    "nan",    "nang",
    "nao",    "ne",     "nei",    "nen",    "neng",   "ni",     "nian",   "niang",  "niao",
    "nie",    "nin",    "ning",   "niu",    "nong",   "nou",    "nu",     "nuan",   "nuo",
    "nv",     "nve",    "o",      "ou",     "pa",     "pai",    "pan",    "pang",   "pao",
    "pei",    "pen",    "peng",   "pi",     "pian",   "piao",   "pie",    "pin",    "ping",
    "po",     "pou",    "pu",     "qi",     "qia",    "qian",   "qiang",  "qiao",   "qie",
    "qin",    "qing",   "qiong",  "qiu",    "qu",     "quan",   "que",    "qun",    "ran",
    "rang",   "rao",    "re",     "ren",    "reng",   "ri",     "rong",   "rou",    "ru",
    "rua",    "ruan",   "rui",    "run",    "ruo",    "sa",     "sai",    "san",    "sang",
    "sao",    "se",     "sen",    "seng",   "sha",    "shai",   "shan",   "shang",  "shao",
    "she",    "shei",   "shen",   "sheng",  "shi",    "shou",   "shu",    "shua",   "shuai",
    "shuan",  "shuang", "shui",   "shun",   "shuo",   "si",     "song",   "sou",    "su",
    "suan",   "sui",    "sun",    "suo",    "ta",     "tai",    "tan",    "tang",   "tao",
    "te",     "tei",    "teng",   "ti",     "tian",   "tiao",   "tie",    "ting",   "tong",
    "tou",    "tu",     "tuan",   "tui",    "tun",    "tuo",    "wa",     "wai",    "wan",
    "wang",   "wei",    "wen",    "weng",   "wo",     "wu",     "xi",     "xia",    "xian",
    "xiang",  "xiao",   "xie",    "xin",    "xing",   "xiong",  "xiu",    "xu",     "xuan",
    "xue",    "xun",    "ya",     "yan",    "yang",   "yao",    "ye",     "yi",     "yin",
    "ying",   "yo",     "yong",   "you",    "yu",     "yuan",   "yue",    "yun",    "za",
    "zai",    "zan",    "zang",   "zao",    "ze",     "zei",    "zen",    "zeng",   "zha",
    "zhai",   "zhan",   "zhang",  "zhao",   "zhe",    "zhei",   "zhen",   "zheng",  "zhi",
    "zhong",  "zhou",   "zhu",    "zhua",   "zhuai",  "zhuan",  "zhuang", "zhui",   "zhun",
    "zhuo",   "zi",     "zong",   "zou",    "zu",     "zuan",   "zui",    "zun",    "zuo",
}};

bool StartsWith(std::string_view s, std::string_view prefix) noexcept {
  return s.size() >= prefix.size() && s.substr(0, prefix.size()) == prefix;
}

bool EndsWith(std::string_view s, std::string_view suffix) noexcept {
  return s.size() >= suffix.size() && s.substr(s.size() - suffix.size()) == suffix;
}

uint8_t PopCount32(uint32_t v) noexcept {
  uint8_t count = 0;
  while (v != 0) {
    v &= (v - 1);
    ++count;
  }
  return count;
}

void ExpandInitialVariants(std::string_view syl,
                           std::vector<std::pair<std::string, uint32_t>>* out) {
  out->emplace_back(std::string(syl), static_cast<uint32_t>(kFuzzyNone));

  if (StartsWith(syl, "zh")) {
    out->emplace_back("z" + std::string(syl.substr(2)), static_cast<uint32_t>(kFuzzyZ_Zh));
  } else if (StartsWith(syl, "z")) {
    out->emplace_back("zh" + std::string(syl.substr(1)), static_cast<uint32_t>(kFuzzyZ_Zh));
  }

  if (StartsWith(syl, "ch")) {
    out->emplace_back("c" + std::string(syl.substr(2)), static_cast<uint32_t>(kFuzzyC_Ch));
  } else if (StartsWith(syl, "c")) {
    out->emplace_back("ch" + std::string(syl.substr(1)), static_cast<uint32_t>(kFuzzyC_Ch));
  }

  if (StartsWith(syl, "sh")) {
    out->emplace_back("s" + std::string(syl.substr(2)), static_cast<uint32_t>(kFuzzyS_Sh));
  } else if (StartsWith(syl, "s")) {
    out->emplace_back("sh" + std::string(syl.substr(1)), static_cast<uint32_t>(kFuzzyS_Sh));
  }

  if (StartsWith(syl, "n")) {
    out->emplace_back("l" + std::string(syl.substr(1)), static_cast<uint32_t>(kFuzzyN_L));
  } else if (StartsWith(syl, "l")) {
    out->emplace_back("n" + std::string(syl.substr(1)), static_cast<uint32_t>(kFuzzyN_L));
    out->emplace_back("r" + std::string(syl.substr(1)), static_cast<uint32_t>(kFuzzyR_L));
  }

  if (StartsWith(syl, "r")) {
    out->emplace_back("l" + std::string(syl.substr(1)), static_cast<uint32_t>(kFuzzyR_L));
  }

  if (StartsWith(syl, "f")) {
    out->emplace_back("h" + std::string(syl.substr(1)), static_cast<uint32_t>(kFuzzyF_H));
  } else if (StartsWith(syl, "h")) {
    out->emplace_back("f" + std::string(syl.substr(1)), static_cast<uint32_t>(kFuzzyF_H));
  }
}

void ExpandFinalVariants(const std::string& syl,
                         uint32_t base_flags,
                         std::vector<std::pair<std::string, uint32_t>>* out) {
  out->emplace_back(syl, base_flags);

  if (EndsWith(syl, "ang")) {
    out->emplace_back(syl.substr(0, syl.size() - 1), base_flags | kFuzzyAn_Ang);
  } else if (EndsWith(syl, "an")) {
    out->emplace_back(syl + "g", base_flags | kFuzzyAn_Ang);
  }

  if (EndsWith(syl, "eng")) {
    out->emplace_back(syl.substr(0, syl.size() - 1), base_flags | kFuzzyEn_Eng);
  } else if (EndsWith(syl, "en")) {
    out->emplace_back(syl + "g", base_flags | kFuzzyEn_Eng);
  }

  if (EndsWith(syl, "ing")) {
    out->emplace_back(syl.substr(0, syl.size() - 1), base_flags | kFuzzyIn_Ing);
  } else if (EndsWith(syl, "in")) {
    out->emplace_back(syl + "g", base_flags | kFuzzyIn_Ing);
  }
}

}  // namespace

char LetterToT9Digit(char ch) noexcept {
  switch (ch) {
    case 'a': case 'b': case 'c': return '2';
    case 'd': case 'e': case 'f': return '3';
    case 'g': case 'h': case 'i': return '4';
    case 'j': case 'k': case 'l': return '5';
    case 'm': case 'n': case 'o': return '6';
    case 'p': case 'q': case 'r': case 's': return '7';
    case 't': case 'u': case 'v': return '8';
    case 'w': case 'x': case 'y': case 'z': return '9';
    default: return '\0';
  }
}

bool PinyinToT9Digits(std::string_view pinyin, std::string* out_digits) {
  if (pinyin.empty() || out_digits == nullptr) {
    return false;
  }
  out_digits->clear();
  out_digits->reserve(pinyin.size());
  for (char ch : pinyin) {
    const char d = LetterToT9Digit(ch);
    if (d == '\0') {
      out_digits->clear();
      return false;
    }
    out_digits->push_back(d);
  }
  return true;
}

uint32_t ComputeSyllableFuzzyMask(std::string_view pinyin) noexcept {
  uint32_t mask = kFuzzyNone;
  if (StartsWith(pinyin, "z")) {
    mask |= kFuzzyZ_Zh;
  } else if (StartsWith(pinyin, "c")) {
    mask |= kFuzzyC_Ch;
  } else if (StartsWith(pinyin, "s")) {
    mask |= kFuzzyS_Sh;
  } else if (StartsWith(pinyin, "n")) {
    mask |= kFuzzyN_L;
  } else if (StartsWith(pinyin, "l")) {
    mask |= kFuzzyN_L | kFuzzyR_L;
  } else if (StartsWith(pinyin, "r")) {
    mask |= kFuzzyR_L;
  } else if (StartsWith(pinyin, "f") || StartsWith(pinyin, "h")) {
    mask |= kFuzzyF_H;
  }

  if (EndsWith(pinyin, "ang") || EndsWith(pinyin, "an")) {
    mask |= kFuzzyAn_Ang;
  } else if (EndsWith(pinyin, "eng") || EndsWith(pinyin, "en")) {
    mask |= kFuzzyEn_Eng;
  } else if (EndsWith(pinyin, "ing") || EndsWith(pinyin, "in")) {
    mask |= kFuzzyIn_Ing;
  }
  return mask;
}

const std::vector<SyllableMeta>& DefaultSyllableTable() {
  static const std::vector<SyllableMeta> table = []() {
    std::vector<SyllableMeta> result;
    result.reserve(kCanonicalMandarinSyllables.size());
    for (size_t i = 0; i < kCanonicalMandarinSyllables.size(); ++i) {
      const std::string_view py(kCanonicalMandarinSyllables[i]);
      SyllableMeta meta{};
      meta.syllable_id = static_cast<uint16_t>(i + 1);
      meta.t9_len = static_cast<uint8_t>(py.size());
      meta.initial_digit = static_cast<uint8_t>(LetterToT9Digit(py[0]));
      meta.fuzzy_mask = ComputeSyllableFuzzyMask(py);
      std::memcpy(meta.pinyin, py.data(), py.size());
      meta.pinyin[py.size()] = '\0';
      for (size_t j = 0; j < py.size(); ++j) {
        meta.t9_digits[j] = LetterToT9Digit(py[j]);
      }
      meta.t9_digits[py.size()] = '\0';
      result.push_back(meta);
    }
    return result;
  }();
  return table;
}

uint16_t FindCanonicalSyllableId(std::string_view pinyin) noexcept {
  const auto& table = DefaultSyllableTable();
  auto it = std::lower_bound(
      table.begin(), table.end(), pinyin,
      [](const SyllableMeta& meta, std::string_view key) {
        return std::string_view(meta.pinyin, meta.t9_len) < key;
      });
  if (it == table.end()) {
    return kInvalidSyllableId;
  }
  if (std::string_view(it->pinyin, it->t9_len) != pinyin) {
    return kInvalidSyllableId;
  }
  return it->syllable_id;
}

std::string_view T9AdjacentNeighbors(char digit) noexcept {
  // Exact 3x3 keypad 4-adjacency matrix (QIZI_T9_CORE_SPEC.md Section V.3):
  //   1     2(abc) 3(def)
  //   4(ghi) 5(jkl) 6(mno)
  //   7(pqrs) 8(tuv) 9(wxyz)
  switch (digit) {
    case '2': return "35";
    case '3': return "26";
    case '4': return "57";
    case '5': return "2468";
    case '6': return "359";
    case '7': return "48";
    case '8': return "579";
    case '9': return "68";
    default: return "";
  }
}

bool AreT9KeysAdjacent(char a, char b) noexcept {
  const std::string_view neighbors = T9AdjacentNeighbors(a);
  return neighbors.find(b) != std::string_view::npos;
}

SyllableMatcher::SyllableMatcher(const SyllableMeta* metas, size_t count) {
  Build(metas, count);
}

SyllableMatcher::SyllableMatcher(const std::vector<SyllableMeta>& metas) {
  Build(metas.data(), metas.size());
}

void SyllableMatcher::Build(const SyllableMeta* metas, size_t count) {
  id_to_meta_.clear();
  entries_.clear();
  sub_entries_.clear();
  omit_entries_.clear();
  if (metas == nullptr || count == 0) {
    return;
  }

  uint16_t max_id = 0;
  for (size_t i = 0; i < count; ++i) {
    if (metas[i].syllable_id > max_id) {
      max_id = metas[i].syllable_id;
    }
  }
  id_to_meta_.resize(max_id);

  std::vector<std::pair<std::string, uint32_t>> init_vars;
  std::vector<std::pair<std::string, uint32_t>> full_vars;
  std::string t9_buf;
  entries_.reserve(count * 3);
  sub_entries_.reserve(count * 10);
  omit_entries_.reserve(count * 4);

  for (size_t i = 0; i < count; ++i) {
    const SyllableMeta& meta = metas[i];
    if (meta.syllable_id == kInvalidSyllableId || meta.t9_len == 0 ||
        meta.t9_len > kMaxSyllableLen) {
      continue;
    }
    id_to_meta_[meta.syllable_id - 1] = meta;

    const std::string_view py(meta.pinyin, meta.t9_len);
    init_vars.clear();
    full_vars.clear();
    ExpandInitialVariants(py, &init_vars);
    for (const auto& [init_py, init_flags] : init_vars) {
      ExpandFinalVariants(init_py, init_flags, &full_vars);
    }

    for (const auto& [surf_py, req_flags] : full_vars) {
      if (surf_py.size() > kMaxSyllableLen) {
        continue;
      }
      if (!PinyinToT9Digits(surf_py, &t9_buf)) {
        continue;
      }
      const uint32_t packed = PackT9Digits(t9_buf);
      if (packed == 0) {
        continue;
      }
      SyllableT9Match entry{};
      entry.packed_t9 = packed;
      entry.syllable_id = meta.syllable_id;
      entry.t9_len = static_cast<uint8_t>(t9_buf.size());
      entry.fuzzy_rule_count = PopCount32(req_flags);
      entry.required_fuzzy_flags = req_flags;
      entries_.push_back(entry);
    }

    // Precompute 3x3 4-adjacent 1-edit substitution surface keys for this canonical syllable.
    const std::string_view canon_t9(meta.t9_digits, meta.t9_len);
    for (size_t pos = 0; pos < canon_t9.size(); ++pos) {
      const std::string_view neighbors = T9AdjacentNeighbors(canon_t9[pos]);
      for (char nb : neighbors) {
        t9_buf.assign(canon_t9.data(), canon_t9.size());
        t9_buf[pos] = nb;
        const uint32_t packed = PackT9Digits(t9_buf);
        if (packed == 0) {
          continue;
        }
        Syllable1EditMatch m{};
        m.packed_t9 = packed;
        m.syllable_id = meta.syllable_id;
        m.surface_len = static_cast<uint8_t>(t9_buf.size());
        m.edit_offset = static_cast<uint8_t>(pos);
        m.is_omission = 0;
        sub_entries_.push_back(m);
      }
    }

    // Precompute single-key omission surface keys (user omitted 1 digit of canon_t9).
    if (canon_t9.size() >= 2) {
      for (size_t omitted_pos = 0; omitted_pos < canon_t9.size(); ++omitted_pos) {
        t9_buf.clear();
        t9_buf.reserve(canon_t9.size() - 1);
        t9_buf.append(canon_t9.data(), omitted_pos);
        t9_buf.append(canon_t9.data() + omitted_pos + 1, canon_t9.size() - omitted_pos - 1);
        const uint32_t packed = PackT9Digits(t9_buf);
        if (packed == 0) {
          continue;
        }
        Syllable1EditMatch m{};
        m.packed_t9 = packed;
        m.syllable_id = meta.syllable_id;
        m.surface_len = static_cast<uint8_t>(t9_buf.size());
        // Map omitted slot to its adjacent surface key index for consecutive-edit checks.
        const size_t local_off =
            (omitted_pos < t9_buf.size()) ? omitted_pos : (t9_buf.size() - 1);
        m.edit_offset = static_cast<uint8_t>(local_off);
        m.is_omission = 1;
        omit_entries_.push_back(m);
      }
    }
  }

  // Sort deterministically: exact matches first, then fewest fuzzy rules, then syllable_id.
  std::sort(entries_.begin(), entries_.end(),
            [](const SyllableT9Match& a, const SyllableT9Match& b) {
              if (a.packed_t9 != b.packed_t9) return a.packed_t9 < b.packed_t9;
              if (a.syllable_id != b.syllable_id) return a.syllable_id < b.syllable_id;
              if (a.fuzzy_rule_count != b.fuzzy_rule_count) {
                return a.fuzzy_rule_count < b.fuzzy_rule_count;
              }
              return a.required_fuzzy_flags < b.required_fuzzy_flags;
            });

  // Deduplicate identical (packed_t9, syllable_id, required_fuzzy_flags) while preserving
  // distinct fuzzy rule paths if any, and dropping fuzzy entry if exact match already exists
  // for the same (packed_t9, syllable_id).
  std::vector<SyllableT9Match> deduped;
  deduped.reserve(entries_.size());
  for (const auto& e : entries_) {
    if (!deduped.empty() && deduped.back().packed_t9 == e.packed_t9 &&
        deduped.back().syllable_id == e.syllable_id) {
      if (deduped.back().required_fuzzy_flags == kFuzzyNone ||
          deduped.back().required_fuzzy_flags == e.required_fuzzy_flags) {
        continue;
      }
    }
    deduped.push_back(e);
  }
  entries_.swap(deduped);

  // Final sort order for fast range queries: (packed_t9, fuzzy_rule_count, syllable_id).
  std::sort(entries_.begin(), entries_.end(),
            [](const SyllableT9Match& a, const SyllableT9Match& b) {
              if (a.packed_t9 != b.packed_t9) return a.packed_t9 < b.packed_t9;
              if (a.fuzzy_rule_count != b.fuzzy_rule_count) {
                return a.fuzzy_rule_count < b.fuzzy_rule_count;
              }
              if (a.syllable_id != b.syllable_id) return a.syllable_id < b.syllable_id;
              return a.required_fuzzy_flags < b.required_fuzzy_flags;
            });

  auto sort_and_dedup_1edit = [this](std::vector<Syllable1EditMatch>* vec) {
    std::sort(vec->begin(), vec->end(),
              [](const Syllable1EditMatch& a, const Syllable1EditMatch& b) {
                if (a.packed_t9 != b.packed_t9) return a.packed_t9 < b.packed_t9;
                if (a.syllable_id != b.syllable_id) return a.syllable_id < b.syllable_id;
                return a.edit_offset < b.edit_offset;
              });
    std::vector<Syllable1EditMatch> clean;
    clean.reserve(vec->size());
    for (const auto& e : *vec) {
      if (!clean.empty() && clean.back().packed_t9 == e.packed_t9 &&
          clean.back().syllable_id == e.syllable_id) {
        continue;
      }
      // Skip if (packed_t9, syllable_id) is already an exact 0-edit match.
      auto it = std::lower_bound(
          entries_.begin(), entries_.end(), e.packed_t9,
          [](const SyllableT9Match& ex, uint32_t key) { return ex.packed_t9 < key; });
      bool is_exact_same = false;
      while (it != entries_.end() && it->packed_t9 == e.packed_t9) {
        if (it->required_fuzzy_flags == kFuzzyNone && it->syllable_id == e.syllable_id) {
          is_exact_same = true;
          break;
        }
        ++it;
      }
      if (!is_exact_same) {
        clean.push_back(e);
      }
    }
    vec->swap(clean);
  };

  sort_and_dedup_1edit(&sub_entries_);
  sort_and_dedup_1edit(&omit_entries_);
}

void SyllableMatcher::Match(std::string_view t9_span,
                            uint32_t active_fuzzy_flags,
                            std::vector<SyllableT9Match>* out_matches) const {
  if (out_matches == nullptr || t9_span.empty() || t9_span.size() > kMaxSyllableLen) {
    return;
  }
  const uint32_t packed = PackT9Digits(t9_span);
  if (packed == 0) {
    return;
  }
  auto it = std::lower_bound(
      entries_.begin(), entries_.end(), packed,
      [](const SyllableT9Match& e, uint32_t key) { return e.packed_t9 < key; });

  while (it != entries_.end() && it->packed_t9 == packed) {
    if ((it->required_fuzzy_flags & active_fuzzy_flags) == it->required_fuzzy_flags) {
      out_matches->push_back(*it);
    }
    ++it;
  }
}

bool SyllableMatcher::HasExactMatch(std::string_view t9_span) const noexcept {
  if (t9_span.empty() || t9_span.size() > kMaxSyllableLen) {
    return false;
  }
  const uint32_t packed = PackT9Digits(t9_span);
  if (packed == 0) {
    return false;
  }
  auto it = std::lower_bound(
      entries_.begin(), entries_.end(), packed,
      [](const SyllableT9Match& e, uint32_t key) { return e.packed_t9 < key; });
  return it != entries_.end() && it->packed_t9 == packed &&
         it->required_fuzzy_flags == kFuzzyNone;
}

void SyllableMatcher::Match1EditSub(std::string_view t9_span,
                                    std::vector<Syllable1EditMatch>* out_matches) const {
  if (out_matches == nullptr || t9_span.empty() || t9_span.size() > kMaxSyllableLen) {
    return;
  }
  const uint32_t packed = PackT9Digits(t9_span);
  if (packed == 0) {
    return;
  }
  auto it = std::lower_bound(
      sub_entries_.begin(), sub_entries_.end(), packed,
      [](const Syllable1EditMatch& e, uint32_t key) { return e.packed_t9 < key; });
  while (it != sub_entries_.end() && it->packed_t9 == packed) {
    out_matches->push_back(*it);
    ++it;
  }
}

void SyllableMatcher::Match1EditOmit(std::string_view t9_span,
                                     std::vector<Syllable1EditMatch>* out_matches) const {
  if (out_matches == nullptr || t9_span.empty() || t9_span.size() >= kMaxSyllableLen) {
    return;
  }
  const uint32_t packed = PackT9Digits(t9_span);
  if (packed == 0) {
    return;
  }
  auto it = std::lower_bound(
      omit_entries_.begin(), omit_entries_.end(), packed,
      [](const Syllable1EditMatch& e, uint32_t key) { return e.packed_t9 < key; });
  while (it != omit_entries_.end() && it->packed_t9 == packed) {
    out_matches->push_back(*it);
    ++it;
  }
}

void SyllableMatcher::Match1EditExtra(std::string_view t9_span,
                                      std::vector<Syllable1EditMatch>* out_matches) const {
  if (out_matches == nullptr || t9_span.size() < 2 || t9_span.size() > kMaxSyllableLen + 1) {
    return;
  }
  char buf[kMaxSyllableLen + 1];
  const size_t n = t9_span.size();
  for (size_t drop = 0; drop < n; ++drop) {
    size_t w = 0;
    for (size_t i = 0; i < n; ++i) {
      if (i != drop) {
        buf[w++] = t9_span[i];
      }
    }
    const uint32_t packed = PackT9Digits(std::string_view(buf, w));
    if (packed == 0) {
      continue;
    }
    auto it = std::lower_bound(
        entries_.begin(), entries_.end(), packed,
        [](const SyllableT9Match& e, uint32_t key) { return e.packed_t9 < key; });
    while (it != entries_.end() && it->packed_t9 == packed) {
      if (it->required_fuzzy_flags == kFuzzyNone) {
        Syllable1EditMatch m{};
        m.packed_t9 = packed;
        m.syllable_id = it->syllable_id;
        m.surface_len = static_cast<uint8_t>(n);
        m.edit_offset = static_cast<uint8_t>(drop);
        m.is_omission = 2;
        out_matches->push_back(m);
      }
      ++it;
    }
  }
}

const SyllableMeta* SyllableMatcher::GetMeta(uint16_t syllable_id) const noexcept {
  if (syllable_id == kInvalidSyllableId || syllable_id > id_to_meta_.size()) {
    return nullptr;
  }
  const SyllableMeta& meta = id_to_meta_[syllable_id - 1];
  return meta.syllable_id == syllable_id ? &meta : nullptr;
}

}  // namespace qizi::t9

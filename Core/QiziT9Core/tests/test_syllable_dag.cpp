#include <iostream>
#include <string>
#include <string_view>
#include <vector>

#include "qizi/syllable_dag.h"
#include "qizi/syllable_table.h"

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

bool HasEdge(const qizi::t9::SyllableDagCache& dag,
             uint16_t start,
             uint16_t end,
             std::string_view pinyin) {
  const uint16_t sid = qizi::t9::FindCanonicalSyllableId(pinyin);
  if (sid == qizi::t9::kInvalidSyllableId || end >= dag.layer_count()) {
    return false;
  }
  for (const auto& e : dag.Layer(end)) {
    if (e.start == start && e.end == end && e.syllable_id == sid) {
      return true;
    }
  }
  return false;
}

void TestIncrementalPushAndZeroRecompute() {
  using namespace qizi::t9;
  SyllableMatcher matcher(DefaultSyllableTable());
  SyllableDagCache inc(&matcher, kFuzzyNone);
  SyllableDagCache full(&matcher, kFuzzyNone);

  // 36-digit long sentence T9 input ("wo zai tiao wai mai zhong jin tian tian qi zhen hao")
  const std::string seq = "9692484269246249466454684268426749436426";
  uint64_t expected_layers_computed = 0;

  for (size_t i = 0; i < seq.size(); ++i) {
    EXPECT_TRUE(inc.PushDigit(seq[i]));
    ++expected_layers_computed;

    // Crucial invariant: PushDigit computes ONLY the single new top layer (layers 0..N-1 zero recompute).
    EXPECT_EQ(inc.stats().layers_computed, expected_layers_computed);
    EXPECT_EQ(inc.stats().full_rebuilds, 0u);

    // Every edge must backtrack at most kMaxSyllableLen (6) steps.
    for (const auto& e : inc.Layer(i + 1)) {
      EXPECT_EQ(e.end, static_cast<uint16_t>(i + 1));
      EXPECT_TRUE(e.end > e.start);
      EXPECT_TRUE(static_cast<size_t>(e.end - e.start) <= kMaxSyllableLen);
    }

    // 100% equivalence with full from-scratch rebuild at every prefix length.
    EXPECT_TRUE(full.RebuildFull(inc.keys(), kFuzzyNone));
    EXPECT_TRUE(inc.Equals(full));
  }

  // Verify Backspace pops ONLY tail layer with zero recomputation.
  const uint64_t layers_before_bs = inc.stats().layers_computed;
  while (inc.length() > 0) {
    EXPECT_TRUE(inc.Backspace());
    EXPECT_EQ(inc.stats().layers_computed, layers_before_bs);
    EXPECT_EQ(inc.stats().full_rebuilds, 0u);
    EXPECT_TRUE(full.RebuildFull(inc.keys(), kFuzzyNone));
    EXPECT_TRUE(inc.Equals(full));
  }
  EXPECT_TRUE(!inc.Backspace());
}

void TestZigZagEditsAndSeparatorsEquivalence() {
  using namespace qizi::t9;
  SyllableMatcher matcher(DefaultSyllableTable());
  SyllableDagCache inc(&matcher, kFuzzyNone);
  SyllableDagCache full(&matcher, kFuzzyNone);

  // Scripted sequence with digits, separators '\'', and backspaces ('<').
  const std::string ops =
      "94264<<<94'268426<<'742649426<<<<<248264<<948264'364<<<<<<64426";

  for (char op : ops) {
    if (op == '<') {
      EXPECT_TRUE(inc.Backspace());
    } else if (op == '\'') {
      inc.PushSeparator();
    } else {
      EXPECT_TRUE(inc.PushDigit(op));
    }
    EXPECT_EQ(inc.stats().full_rebuilds, 0u);
    EXPECT_TRUE(full.RebuildFull(inc.keys(), kFuzzyNone));
    EXPECT_TRUE(inc.Equals(full));
  }

  // Explicit separator boundary test: "94'26" (xi'an) must NOT form "9426" (xian).
  inc.Reset();
  inc.PushDigit('9');
  inc.PushDigit('4');
  inc.PushSeparator();
  inc.PushDigit('2');
  inc.PushDigit('6');
  EXPECT_TRUE(HasEdge(inc, 0, 2, "xi"));
  EXPECT_TRUE(HasEdge(inc, 3, 5, "an"));
  EXPECT_TRUE(!HasEdge(inc, 0, 5, "xian"));
  EXPECT_TRUE(inc.Layer(3).empty());
  EXPECT_TRUE(inc.HasCompletePath(0));

  // Verify invalid characters are rejected without mutating state.
  const std::string keys_before(inc.keys());
  EXPECT_TRUE(!inc.PushDigit('0'));
  EXPECT_TRUE(!inc.PushDigit('1'));
  EXPECT_TRUE(!inc.PushDigit('a'));
  EXPECT_EQ(std::string(inc.keys()), keys_before);
}

void TestMaxLength6Syllables() {
  using namespace qizi::t9;
  SyllableMatcher matcher(DefaultSyllableTable());
  SyllableDagCache dag(&matcher, kFuzzyNone);

  // "zhuang" = 948264 (6 digits), "chuang" = 248264 (6 digits), "shuang" = 748264 (6 digits).
  for (char c : std::string_view("948264")) {
    EXPECT_TRUE(dag.PushDigit(c));
  }
  EXPECT_TRUE(HasEdge(dag, 0, 6, "zhuang"));

  dag.Reset();
  for (char c : std::string_view("248264")) {
    EXPECT_TRUE(dag.PushDigit(c));
  }
  EXPECT_TRUE(HasEdge(dag, 0, 6, "chuang"));

  dag.Reset();
  for (char c : std::string_view("748264")) {
    EXPECT_TRUE(dag.PushDigit(c));
  }
  EXPECT_TRUE(HasEdge(dag, 0, 6, "shuang"));
}

}  // namespace

int main() {
  TestIncrementalPushAndZeroRecompute();
  TestZigZagEditsAndSeparatorsEquivalence();
  TestMaxLength6Syllables();
  if (g_failures > 0) {
    std::cerr << "test_syllable_dag FAILED with " << g_failures << " failure(s).\n";
    return 1;
  }
  std::cout << "test_syllable_dag PASSED.\n";
  return 0;
}

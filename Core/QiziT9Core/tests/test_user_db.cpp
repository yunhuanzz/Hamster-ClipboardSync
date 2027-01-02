#include <cmath>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

#include "qizi/user_db.h"

namespace {

int g_failures = 0;

#define EXPECT_TRUE(cond)                                                            \
  do {                                                                               \
    if (!(cond)) {                                                                   \
      std::cerr << "[FAIL] " << __FILE__ << ":" << __LINE__ << " EXPECT_TRUE(" #cond \
                << ")\n";                                                            \
      ++g_failures;                                                                  \
    }                                                                                \
  } while (0)

#define EXPECT_EQ(a, b)                                                              \
  do {                                                                               \
    const auto _va = (a);                                                            \
    const auto _vb = (b);                                                            \
    if (!(_va == _vb)) {                                                             \
      std::cerr << "[FAIL] " << __FILE__ << ":" << __LINE__ << " EXPECT_EQ(" #a ", " \
                << #b << ") got " << _va << " vs " << _vb << "\n";                   \
      ++g_failures;                                                                  \
    }                                                                                \
  } while (0)

#define EXPECT_NEAR(a, b, eps)                                                         \
  do {                                                                                 \
    const double _va = static_cast<double>(a);                                         \
    const double _vb = static_cast<double>(b);                                         \
    if (std::fabs(_va - _vb) > (eps)) {                                                \
      std::cerr << "[FAIL] " << __FILE__ << ":" << __LINE__ << " EXPECT_NEAR(" #a ", " \
                << #b << ") got " << _va << " vs " << _vb << "\n";                     \
      ++g_failures;                                                                    \
    }                                                                                  \
  } while (0)

std::filesystem::path MakeTempDir(const char* name) {
  auto dir = std::filesystem::temp_directory_path() / name;
  std::filesystem::remove_all(dir);
  std::filesystem::create_directories(dir);
  return dir;
}

size_t CountOpenFds() {
  size_t count = 0;
  std::error_code ec;
  if (std::filesystem::exists("/proc/self/fd", ec)) {
    for (const auto& entry : std::filesystem::directory_iterator("/proc/self/fd", ec)) {
      (void)entry;
      ++count;
    }
  }
  return count;
}

void TestCommitLearnAndAtomicRollback() {
  using namespace qizi::t9;
  uint64_t fake_now = 1700000000ULL;
  UserDB db;
  db.SetClockForTesting([&]() { return fake_now; });

  const std::vector<uint16_t> syl_nihao = {240, 120};
  const std::vector<uint16_t> syl_nigan = {240, 100};

  // Initial state: empty, score == 0.
  EXPECT_TRUE(db.empty());
  EXPECT_NEAR(db.QueryScore(syl_nihao.data(), syl_nihao.size(), "你好"), 0.0, 1e-6);

  // Tx 1: learn "你好" once.
  const uint64_t tx1 = db.CommitLearn({UserLearnWord{syl_nihao, "你好"}});
  EXPECT_TRUE(tx1 > 0);
  EXPECT_EQ(db.size(), 1u);
  const UserEntry* e1 = db.FindEntry(syl_nihao.data(), syl_nihao.size(), "你好");
  EXPECT_TRUE(e1 != nullptr);
  EXPECT_EQ(e1->count, 1u);
  EXPECT_EQ(e1->last_used_ts, fake_now);
  // log2(1 + 1) * 0.5^0 = 1.0
  EXPECT_NEAR(db.QueryScore(syl_nihao.data(), syl_nihao.size(), "你好"), 1.0, 1e-5);

  // Tx 2: learn "你敢" (new key) and "你好" (existing key, duplicate within tx) at later timestamp.
  fake_now += 1000;
  const uint64_t tx2 = db.CommitLearn({
      UserLearnWord{syl_nigan, "你敢"},
      UserLearnWord{syl_nihao, "你好"},
      UserLearnWord{syl_nihao, "你好"},
  });
  EXPECT_TRUE(tx2 > tx1);
  EXPECT_EQ(db.size(), 2u);
  EXPECT_EQ(db.FindEntry(syl_nihao.data(), syl_nihao.size(), "你好")->count, 3u);
  EXPECT_EQ(db.FindEntry(syl_nigan.data(), syl_nigan.size(), "你敢")->count, 1u);

  // Rollback tx2: "你敢" must be completely erased; "你好" must revert to count=1 & original ts.
  EXPECT_TRUE(db.RollbackTx(tx2));
  EXPECT_EQ(db.size(), 1u);
  EXPECT_TRUE(db.FindEntry(syl_nigan.data(), syl_nigan.size(), "你敢") == nullptr);
  EXPECT_NEAR(db.QueryScore(syl_nigan.data(), syl_nigan.size(), "你敢"), 0.0, 1e-6);

  const UserEntry* e1_restored = db.FindEntry(syl_nihao.data(), syl_nihao.size(), "你好");
  EXPECT_TRUE(e1_restored != nullptr);
  EXPECT_EQ(e1_restored->count, 1u);
  EXPECT_EQ(e1_restored->last_used_ts, 1700000000ULL);

  // Idempotent double rollback must return false and mutate nothing.
  EXPECT_TRUE(!db.RollbackTx(tx2));
  EXPECT_EQ(db.size(), 1u);
  EXPECT_EQ(db.FindEntry(syl_nihao.data(), syl_nihao.size(), "你好")->count, 1u);
}

void TestSaturatedDecayFormula() {
  using namespace qizi::t9;
  uint64_t fake_now = 1700000000ULL;
  UserDbConfig cfg{};
  cfg.s_max = 4.0f;
  cfg.half_life_sec = 14.0 * 86400.0;
  UserDB db(cfg);
  db.SetClockForTesting([&]() { return fake_now; });

  const std::vector<uint16_t> syl = {10, 20};
  // Commit 31 times -> log2(1 + 31) = 5.0 -> must saturate at s_max = 4.0.
  for (int i = 0; i < 31; ++i) {
    db.CommitLearn({UserLearnWord{syl, "高频"}});
  }
  EXPECT_NEAR(db.QueryScore(syl.data(), syl.size(), "高频"), 4.0, 1e-5);

  // Advance clock by exactly 1 half-life (14 days): 5.0 * 0.5 = 2.5 (< s_max).
  fake_now += static_cast<uint64_t>(14 * 86400);
  EXPECT_NEAR(db.QueryScore(syl.data(), syl.size(), "高频"), 2.5, 1e-4);

  // Advance another half-life (28 days total): 5.0 * 0.25 = 1.25.
  fake_now += static_cast<uint64_t>(14 * 86400);
  EXPECT_NEAR(db.QueryScore(syl.data(), syl.size(), "高频"), 1.25, 1e-4);

  // Read-only frozen mode uses snapshot_ts_ (no further wall-clock drift).
  const float frozen_a = db.QueryScore(syl.data(), syl.size(), "高频", /*read_only_frozen=*/true);
  fake_now += 999999;
  const float frozen_b = db.QueryScore(syl.data(), syl.size(), "高频", /*read_only_frozen=*/true);
  EXPECT_NEAR(frozen_a, frozen_b, 1e-7);
}

void TestZeroFdAtomicFlushAndReload() {
  using namespace qizi::t9;
  const auto dir = MakeTempDir("qizi_test_user_db");
  const std::string db_path = (dir / "userdb.qbin").string();

  const size_t fd_before = CountOpenFds();

  uint64_t fake_now = 1710000000ULL;
  UserDB db;
  db.SetClockForTesting([&]() { return fake_now; });

  std::string err;
  // Non-existent file on first Load succeeds cleanly and holds zero fd.
  EXPECT_TRUE(db.Load(db_path, &err));
  EXPECT_TRUE(db.empty());
  EXPECT_EQ(CountOpenFds(), fd_before);

  const std::vector<uint16_t> syl_a = {101, 202};
  const std::vector<uint16_t> syl_b = {303};
  db.CommitLearn({UserLearnWord{syl_a, "上线"}, UserLearnWord{syl_b, "挑"}});
  db.CommitLearn({UserLearnWord{syl_a, "上线"}});

  EXPECT_TRUE(db.FlushAndClose(db_path, &err));
  EXPECT_EQ(CountOpenFds(), fd_before);
  EXPECT_TRUE(std::filesystem::exists(db_path));
  EXPECT_TRUE(!std::filesystem::exists(db_path + ".tmp"));
  EXPECT_TRUE(!std::filesystem::exists((dir / "LOCK").string()));

  // Reload into a fresh UserDB and verify exact state.
  UserDB db2;
  db2.SetClockForTesting([&]() { return fake_now; });
  EXPECT_TRUE(db2.Load(db_path, &err));
  EXPECT_EQ(CountOpenFds(), fd_before);
  EXPECT_EQ(db2.size(), 2u);
  EXPECT_EQ(db2.FindEntry(syl_a.data(), syl_a.size(), "上线")->count, 2u);
  EXPECT_EQ(db2.FindEntry(syl_b.data(), syl_b.size(), "挑")->count, 1u);

  // TrimMemory keeps learned entries and latest tx undoable.
  const uint64_t tx_old = db2.CommitLearn({UserLearnWord{syl_b, "挑"}});
  const uint64_t tx_latest = db2.CommitLearn({UserLearnWord{syl_b, "挑"}});
  EXPECT_TRUE(tx_latest > tx_old);
  db2.TrimMemory();
  EXPECT_EQ(db2.size(), 2u);
  EXPECT_EQ(db2.tx_history_size(), 1u);
  EXPECT_TRUE(db2.RollbackTx(tx_latest));
  EXPECT_EQ(db2.FindEntry(syl_b.data(), syl_b.size(), "挑")->count, 2u);

  // Corrupt CRC must be rejected cleanly on Load.
  {
    std::fstream fs(db_path, std::ios::in | std::ios::out | std::ios::binary);
    fs.seekp(0, std::ios::end);
    const std::streamoff sz = static_cast<std::streamoff>(fs.tellp());
    EXPECT_TRUE(sz > 24);
    fs.seekg(sz - 1);
    char last = 0;
    fs.get(last);
    fs.seekp(sz - 1);
    last ^= 0x55;
    fs.put(last);
  }
  UserDB db3;
  err.clear();
  EXPECT_TRUE(!db3.Load(db_path, &err));
  EXPECT_TRUE(!err.empty());
  EXPECT_EQ(CountOpenFds(), fd_before);

  std::filesystem::remove_all(dir);
}

}  // namespace

int main() {
  TestCommitLearnAndAtomicRollback();
  TestSaturatedDecayFormula();
  TestZeroFdAtomicFlushAndReload();
  if (g_failures > 0) {
    std::cerr << "test_user_db FAILED with " << g_failures << " failure(s).\n";
    return 1;
  }
  std::cout << "test_user_db PASSED.\n";
  return 0;
}

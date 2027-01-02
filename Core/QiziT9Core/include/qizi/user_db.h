#pragma once

#include <cstddef>
#include <cstdint>
#include <functional>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace qizi::t9 {

// Key for in-memory UserDB: exact (syllable_id_seq, text) with precomputed 64-bit FNV-1a text_hash.
struct UserKey {
  std::vector<uint16_t> syllable_ids;
  uint64_t text_hash = 0;
  std::string text;

  bool operator==(const UserKey& other) const noexcept {
    return text_hash == other.text_hash && syllable_ids == other.syllable_ids &&
           text == other.text;
  }
};

struct UserKeyHash {
  size_t operator()(const UserKey& k) const noexcept {
    uint64_t h = k.text_hash ^ 0x9E3779B97F4A7C15ULL;
    for (uint16_t sid : k.syllable_ids) {
      h ^= static_cast<uint64_t>(sid) + 0x9E3779B97F4A7C15ULL + (h << 6) + (h >> 2);
    }
    return static_cast<size_t>(h);
  }
};

struct UserEntry {
  uint32_t count = 0;
  uint64_t last_used_ts = 0;  // Unix seconds
  int16_t delta_boost = 0;    // Q8 optional fine adjustment (default 0)
};

struct UserLearnWord {
  std::vector<uint16_t> syllable_ids;
  std::string text;
};

struct UserDbConfig {
  float s_max = 4.0f;                      // Saturation cap S_max (Spec Section VI.4)
  double half_life_sec = 14.0 * 86400.0;   // Decay half-life T_{1/2} (14 days)
  size_t max_tx_history = 64;              // Bounded in-memory undo log window
};

// Lock-free in-memory UserDB with atomic transaction rollback and short-open atomic rename
// persistence (QIZI_T9_CORE_SPEC.md Section IV.3 & VI.4).
//
// Invariants:
// - NEVER holds an open file descriptor or LOCK file during runtime (eliminates iOS 0xdead10cc).
// - CommitLearn(words) returns a monotonic uint64_t tx_id and logs exact pre-commit deltas.
// - RollbackTx(tx_id) atomically restores pre-commit values (erasing newly created keys),
//   and is 100% idempotent.
// - FlushAndClose(path) writes to <path>.tmp, fsyncs, closes fd, and atomically renames to <path>.
class UserDB {
 public:
  using ClockSecFn = std::function<uint64_t()>;

  explicit UserDB(UserDbConfig config = {});

  void SetClockForTesting(ClockSecFn clock_fn);
  const UserDbConfig& config() const noexcept { return config_; }
  void SetConfig(const UserDbConfig& config) noexcept { config_ = config; }

  // Short-open read from disk into memory and immediately close fd.
  // Returns true if file does not exist yet (starts empty); returns false on corrupt/unreadable file.
  bool Load(const std::string& path, std::string* error_out = nullptr);

  // Short-open atomic persistence: write <path>.tmp -> fsync -> close(fd) -> rename(tmp, path).
  // No-op returning true when path is empty.
  bool FlushAndClose(const std::string& path, std::string* error_out = nullptr);

  // Release rebuildable / old undo log history while preserving learned entries.
  void TrimMemory();

  // Clear all learned entries and transaction history.
  void Clear();

  // Record a single commit transaction in memory. Returns non-zero monotonic tx_id,
  // or 0 if `words` contained no valid entries.
  uint64_t CommitLearn(const std::vector<UserLearnWord>& words, uint64_t now_ts_override = 0);

  // Atomically roll back transaction `tx_id`. Returns true if rolled back; false if unknown
  // or already rolled back (idempotent).
  bool RollbackTx(uint64_t tx_id);

  // Compute saturated decay user score (Spec Section VI.4):
  //   S_user(c) = min(S_max, log2(1 + count) * 0.5^(dt / T_{1/2}))
  // When `read_only_frozen` is true, uses the frozen snapshot timestamp (`snapshot_ts_`)
  // to guarantee zero wall-clock drift during read-only evaluations.
  float QueryScore(const uint16_t* syllable_ids,
                   size_t syllable_count,
                   std::string_view text,
                   bool read_only_frozen = false,
                   uint64_t now_ts_override = 0) const noexcept;

  const UserEntry* FindEntry(const uint16_t* syllable_ids,
                             size_t syllable_count,
                             std::string_view text) const noexcept;

  size_t size() const noexcept { return entries_.size(); }
  bool empty() const noexcept { return entries_.empty(); }
  size_t tx_history_size() const noexcept { return tx_log_.size(); }
  uint64_t last_tx_id() const noexcept { return next_tx_id_; }
  bool dirty() const noexcept { return dirty_; }

  static uint64_t HashText(std::string_view text) noexcept;

 private:
  struct UserTxDelta {
    UserKey key;
    bool existed = false;
    UserEntry prev_entry{};
  };

  struct UserTxRecord {
    uint64_t tx_id = 0;
    std::vector<UserTxDelta> deltas;
  };

  uint64_t NowSec() const noexcept;

  UserDbConfig config_{};
  ClockSecFn clock_sec_fn_;
  std::unordered_map<UserKey, UserEntry, UserKeyHash> entries_;
  std::vector<UserTxRecord> tx_log_;
  uint64_t next_tx_id_ = 0;
  uint64_t snapshot_ts_ = 0;
  bool dirty_ = false;
};

}  // namespace qizi::t9

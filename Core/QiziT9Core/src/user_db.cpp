#include "qizi/user_db.h"

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <limits>
#include <utility>

#include "qizi/qdict_format.h"

namespace qizi::t9 {

namespace {

inline constexpr char kUserDbMagic[4] = {'Q', 'Z', 'U', 'D'};
inline constexpr uint16_t kUserDbFormatVersion = 1;

struct UserDbFileHeader {
  char magic[4];
  uint16_t version;
  uint16_t reserved0;
  uint32_t entry_count;
  uint32_t crc32;
  uint64_t snapshot_ts;
};
static_assert(sizeof(UserDbFileHeader) == 24, "UserDbFileHeader must be 24 bytes");

void SetError(std::string* error_out, const std::string& msg) {
  if (error_out != nullptr) {
    *error_out = msg;
  }
}

uint64_t DefaultWallClockSec() noexcept {
  const auto now = std::chrono::system_clock::now().time_since_epoch();
  const auto secs = std::chrono::duration_cast<std::chrono::seconds>(now).count();
  return secs > 0 ? static_cast<uint64_t>(secs) : 0ULL;
}

template <typename T>
void AppendPod(std::vector<uint8_t>* buf, const T& v) {
  const auto* p = reinterpret_cast<const uint8_t*>(&v);
  buf->insert(buf->end(), p, p + sizeof(T));
}

template <typename T>
bool ReadPod(const uint8_t* data, size_t size, size_t* offset, T* out) noexcept {
  if (*offset > size || sizeof(T) > size - *offset) {
    return false;
  }
  std::memcpy(out, data + *offset, sizeof(T));
  *offset += sizeof(T);
  return true;
}

bool WriteAll(int fd, const uint8_t* data, size_t size) noexcept {
  size_t written = 0;
  while (written < size) {
    const ssize_t n = ::write(fd, data + written, size - written);
    if (n < 0) {
      if (errno == EINTR) {
        continue;
      }
      return false;
    }
    if (n == 0) {
      return false;
    }
    written += static_cast<size_t>(n);
  }
  return true;
}

bool ReadAll(int fd, std::vector<uint8_t>* out) {
  out->clear();
  uint8_t buf[16384];
  while (true) {
    const ssize_t n = ::read(fd, buf, sizeof(buf));
    if (n < 0) {
      if (errno == EINTR) {
        continue;
      }
      return false;
    }
    if (n == 0) {
      return true;
    }
    out->insert(out->end(), buf, buf + n);
  }
}

}  // namespace

UserDB::UserDB(UserDbConfig config) : config_(config), snapshot_ts_(DefaultWallClockSec()) {}

void UserDB::SetClockForTesting(ClockSecFn clock_fn) {
  clock_sec_fn_ = std::move(clock_fn);
}

uint64_t UserDB::NowSec() const noexcept {
  if (clock_sec_fn_) {
    return clock_sec_fn_();
  }
  return DefaultWallClockSec();
}

uint64_t UserDB::HashText(std::string_view text) noexcept {
  // 64-bit FNV-1a
  uint64_t h = 14695981039346656037ULL;
  for (char ch : text) {
    h ^= static_cast<uint8_t>(ch);
    h *= 1099511628211ULL;
  }
  return h;
}

void UserDB::Clear() {
  entries_.clear();
  tx_log_.clear();
  next_tx_id_ = 0;
  snapshot_ts_ = NowSec();
  dirty_ = false;
}

void UserDB::TrimMemory() {
  // Keep at most the single most recent transaction (so an immediate UndoLastCommit still works)
  // and release spare history vector capacity.
  if (tx_log_.size() > 1) {
    UserTxRecord latest = std::move(tx_log_.back());
    tx_log_.clear();
    tx_log_.push_back(std::move(latest));
    tx_log_.shrink_to_fit();
  }
}

bool UserDB::Load(const std::string& path, std::string* error_out) {
  Clear();
  if (path.empty()) {
    return true;
  }

  const int fd = ::open(path.c_str(), O_RDONLY);
  if (fd < 0) {
    if (errno == ENOENT) {
      // File does not exist yet: start clean with zero resident fd.
      snapshot_ts_ = NowSec();
      return true;
    }
    SetError(error_out, "Failed to open UserDB '" + path + "': " + std::strerror(errno));
    return false;
  }

  std::vector<uint8_t> bytes;
  const bool read_ok = ReadAll(fd, &bytes);
  const int read_err = errno;
  // Short-open discipline: close fd immediately after reading into memory.
  ::close(fd);

  if (!read_ok) {
    SetError(error_out, "Failed to read UserDB '" + path + "': " + std::strerror(read_err));
    return false;
  }

  if (bytes.empty()) {
    snapshot_ts_ = NowSec();
    return true;
  }

  if (bytes.size() < sizeof(UserDbFileHeader)) {
    SetError(error_out, "UserDB file truncated (smaller than header)");
    return false;
  }

  UserDbFileHeader hdr{};
  std::memcpy(&hdr, bytes.data(), sizeof(hdr));
  if (std::memcmp(hdr.magic, kUserDbMagic, sizeof(kUserDbMagic)) != 0) {
    SetError(error_out, "Invalid UserDB magic header");
    return false;
  }
  if (hdr.version != kUserDbFormatVersion) {
    SetError(error_out, "Unsupported UserDB format version");
    return false;
  }

  const uint8_t* payload = bytes.data() + sizeof(UserDbFileHeader);
  const size_t payload_size = bytes.size() - sizeof(UserDbFileHeader);
  const uint32_t actual_crc = ComputeCrc32(payload, payload_size, 0);
  if (actual_crc != hdr.crc32) {
    SetError(error_out, "UserDB CRC32 checksum mismatch");
    return false;
  }

  size_t off = 0;
  std::unordered_map<UserKey, UserEntry, UserKeyHash> loaded;
  loaded.reserve(hdr.entry_count);

  for (uint32_t i = 0; i < hdr.entry_count; ++i) {
    uint16_t syl_count = 0;
    uint16_t text_len = 0;
    UserEntry entry{};
    if (!ReadPod(payload, payload_size, &off, &syl_count) ||
        !ReadPod(payload, payload_size, &off, &text_len) ||
        !ReadPod(payload, payload_size, &off, &entry.count) ||
        !ReadPod(payload, payload_size, &off, &entry.last_used_ts) ||
        !ReadPod(payload, payload_size, &off, &entry.delta_boost)) {
      SetError(error_out, "UserDB record truncated");
      return false;
    }

    const size_t syl_bytes = static_cast<size_t>(syl_count) * sizeof(uint16_t);
    if (off > payload_size || syl_bytes > payload_size - off) {
      SetError(error_out, "UserDB syllable array truncated");
      return false;
    }
    UserKey key{};
    key.syllable_ids.resize(syl_count);
    if (syl_count > 0) {
      std::memcpy(key.syllable_ids.data(), payload + off, syl_bytes);
      off += syl_bytes;
    }

    if (off > payload_size || text_len > payload_size - off) {
      SetError(error_out, "UserDB text payload truncated");
      return false;
    }
    key.text.assign(reinterpret_cast<const char*>(payload + off), text_len);
    off += text_len;
    key.text_hash = HashText(key.text);

    loaded[std::move(key)] = entry;
  }

  if (off != payload_size) {
    SetError(error_out, "UserDB trailing unexpected bytes");
    return false;
  }

  entries_ = std::move(loaded);
  snapshot_ts_ = (hdr.snapshot_ts != 0) ? hdr.snapshot_ts : NowSec();
  dirty_ = false;
  return true;
}

bool UserDB::FlushAndClose(const std::string& path, std::string* error_out) {
  if (path.empty()) {
    return true;
  }

  // Deterministic ordering by (text, syllable_ids) for reproducible binary snapshots.
  std::vector<std::pair<const UserKey*, const UserEntry*>> sorted;
  sorted.reserve(entries_.size());
  for (const auto& kv : entries_) {
    sorted.emplace_back(&kv.first, &kv.second);
  }
  std::sort(sorted.begin(), sorted.end(), [](const auto& a, const auto& b) {
    if (a.first->text != b.first->text) {
      return a.first->text < b.first->text;
    }
    return a.first->syllable_ids < b.first->syllable_ids;
  });

  std::vector<uint8_t> payload;
  payload.reserve(sorted.size() * 32);

  for (const auto& [kptr, eptr] : sorted) {
    if (kptr->syllable_ids.size() > std::numeric_limits<uint16_t>::max() ||
        kptr->text.size() > std::numeric_limits<uint16_t>::max()) {
      continue;
    }
    const auto syl_count = static_cast<uint16_t>(kptr->syllable_ids.size());
    const auto text_len = static_cast<uint16_t>(kptr->text.size());
    AppendPod(&payload, syl_count);
    AppendPod(&payload, text_len);
    AppendPod(&payload, eptr->count);
    AppendPod(&payload, eptr->last_used_ts);
    AppendPod(&payload, eptr->delta_boost);
    if (syl_count > 0) {
      const auto* sb = reinterpret_cast<const uint8_t*>(kptr->syllable_ids.data());
      payload.insert(payload.end(), sb, sb + static_cast<size_t>(syl_count) * sizeof(uint16_t));
    }
    if (text_len > 0) {
      const auto* tb = reinterpret_cast<const uint8_t*>(kptr->text.data());
      payload.insert(payload.end(), tb, tb + text_len);
    }
  }

  UserDbFileHeader hdr{};
  std::memcpy(hdr.magic, kUserDbMagic, sizeof(kUserDbMagic));
  hdr.version = kUserDbFormatVersion;
  hdr.reserved0 = 0;
  hdr.entry_count = static_cast<uint32_t>(sorted.size());
  hdr.crc32 = ComputeCrc32(payload.data(), payload.size(), 0);
  hdr.snapshot_ts = (snapshot_ts_ != 0) ? snapshot_ts_ : NowSec();

  std::vector<uint8_t> image;
  image.reserve(sizeof(hdr) + payload.size());
  AppendPod(&image, hdr);
  image.insert(image.end(), payload.begin(), payload.end());

  const std::string tmp_path = path + ".tmp";
  const int fd = ::open(tmp_path.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (fd < 0) {
    SetError(error_out, "Failed to open temp UserDB '" + tmp_path + "': " + std::strerror(errno));
    return false;
  }

  bool ok = WriteAll(fd, image.data(), image.size());
  int err = errno;
  if (ok) {
    if (::fsync(fd) != 0) {
      ok = false;
      err = errno;
    }
  }
  // Always close fd immediately before rename (zero resident fd).
  const int close_rc = ::close(fd);
  if (ok && close_rc != 0) {
    ok = false;
    err = errno;
  }

  if (!ok) {
    ::unlink(tmp_path.c_str());
    SetError(error_out, "Failed to write/fsync temp UserDB '" + tmp_path + "': " +
                            std::strerror(err));
    return false;
  }

  if (::rename(tmp_path.c_str(), path.c_str()) != 0) {
    const int rename_err = errno;
    ::unlink(tmp_path.c_str());
    SetError(error_out,
             "Failed to atomically rename UserDB '" + tmp_path + "' -> '" + path +
                 "': " + std::strerror(rename_err));
    return false;
  }

  dirty_ = false;
  return true;
}

uint64_t UserDB::CommitLearn(const std::vector<UserLearnWord>& words, uint64_t now_ts_override) {
  if (words.empty()) {
    return 0;
  }
  const uint64_t ts = (now_ts_override != 0) ? now_ts_override : NowSec();

  UserTxRecord record{};
  record.deltas.reserve(words.size());

  for (const auto& w : words) {
    if (w.text.empty() || w.syllable_ids.empty()) {
      continue;
    }
    UserKey key{};
    key.syllable_ids = w.syllable_ids;
    key.text = w.text;
    key.text_hash = HashText(key.text);

    auto it = entries_.find(key);
    UserTxDelta delta{};
    delta.key = key;
    if (it != entries_.end()) {
      delta.existed = true;
      delta.prev_entry = it->second;
      if (it->second.count < std::numeric_limits<uint32_t>::max()) {
        ++it->second.count;
      }
      it->second.last_used_ts = ts;
    } else {
      delta.existed = false;
      UserEntry fresh{};
      fresh.count = 1;
      fresh.last_used_ts = ts;
      fresh.delta_boost = 0;
      entries_.emplace(std::move(key), fresh);
    }
    record.deltas.push_back(std::move(delta));
  }

  if (record.deltas.empty()) {
    return 0;
  }

  const uint64_t tx_id = ++next_tx_id_;
  record.tx_id = tx_id;
  tx_log_.push_back(std::move(record));
  if (config_.max_tx_history > 0 && tx_log_.size() > config_.max_tx_history) {
    tx_log_.erase(tx_log_.begin(),
                  tx_log_.begin() +
                      static_cast<std::ptrdiff_t>(tx_log_.size() - config_.max_tx_history));
  }
  snapshot_ts_ = ts;
  dirty_ = true;
  return tx_id;
}

bool UserDB::RollbackTx(uint64_t tx_id) {
  if (tx_id == 0) {
    return false;
  }
  auto it = std::find_if(tx_log_.begin(), tx_log_.end(),
                         [tx_id](const UserTxRecord& rec) { return rec.tx_id == tx_id; });
  if (it == tx_log_.end()) {
    return false;
  }

  // Revert deltas in reverse order so duplicate keys within the same tx restore exact pre-tx state.
  for (auto dit = it->deltas.rbegin(); dit != it->deltas.rend(); ++dit) {
    if (dit->existed) {
      entries_[dit->key] = dit->prev_entry;
    } else {
      entries_.erase(dit->key);
    }
  }

  tx_log_.erase(it);
  dirty_ = true;
  return true;
}

const UserEntry* UserDB::FindEntry(const uint16_t* syllable_ids,
                                   size_t syllable_count,
                                   std::string_view text) const noexcept {
  if (entries_.empty() || syllable_ids == nullptr || syllable_count == 0 || text.empty()) {
    return nullptr;
  }
  UserKey key{};
  key.syllable_ids.assign(syllable_ids, syllable_ids + syllable_count);
  key.text.assign(text.data(), text.size());
  key.text_hash = HashText(text);
  auto it = entries_.find(key);
  if (it == entries_.end()) {
    return nullptr;
  }
  return &it->second;
}

float UserDB::QueryScore(const uint16_t* syllable_ids,
                         size_t syllable_count,
                         std::string_view text,
                         bool read_only_frozen,
                         uint64_t now_ts_override) const noexcept {
  const UserEntry* entry = FindEntry(syllable_ids, syllable_count, text);
  if (entry == nullptr || entry->count == 0) {
    return 0.0f;
  }

  const uint64_t now_ts = (now_ts_override != 0)
                              ? now_ts_override
                              : (read_only_frozen ? snapshot_ts_ : NowSec());
  const double dt = (now_ts > entry->last_used_ts)
                        ? static_cast<double>(now_ts - entry->last_used_ts)
                        : 0.0;
  const double half_life = (config_.half_life_sec > 0.0) ? config_.half_life_sec : 1.0;
  const double decay = std::pow(0.5, dt / half_life);
  const double base = std::log2(1.0 + static_cast<double>(entry->count)) * decay;
  const double boost = static_cast<double>(entry->delta_boost) / 256.0;
  const double raw = std::max(0.0, base + boost);
  const double capped = std::min(static_cast<double>(config_.s_max), raw);
  return static_cast<float>(capped);
}

}  // namespace qizi::t9

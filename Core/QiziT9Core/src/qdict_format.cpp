#include "qizi/qdict_format.h"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstddef>
#include <limits>

namespace qizi::t9 {

namespace {

constexpr std::array<uint32_t, 256> MakeCrc32Table() noexcept {
  std::array<uint32_t, 256> table{};
  for (uint32_t i = 0; i < 256; ++i) {
    uint32_t c = i;
    for (int bit = 0; bit < 8; ++bit) {
      if ((c & 1u) != 0u) {
        c = 0xEDB88320u ^ (c >> 1u);
      } else {
        c >>= 1u;
      }
    }
    table[i] = c;
  }
  return table;
}

constexpr auto kCrc32Table = MakeCrc32Table();

}  // namespace

int16_t EncodeLogpQ8(double log10_prob) noexcept {
  if (!std::isfinite(log10_prob)) {
    return std::numeric_limits<int16_t>::min();
  }
  const double scaled = std::round(log10_prob * static_cast<double>(kLogpQ8Scale));
  const double min_v = static_cast<double>(std::numeric_limits<int16_t>::min());
  const double max_v = static_cast<double>(std::numeric_limits<int16_t>::max());
  const double clamped = std::clamp(scaled, min_v, max_v);
  return static_cast<int16_t>(clamped);
}

uint32_t ComputeCrc32(const void* data, size_t size, uint32_t seed) noexcept {
  const auto* bytes = static_cast<const uint8_t*>(data);
  uint32_t crc = ~seed;
  for (size_t i = 0; i < size; ++i) {
    crc = kCrc32Table[(crc ^ bytes[i]) & 0xFFu] ^ (crc >> 8u);
  }
  return ~crc;
}

uint32_t ComputeQDictCrc32(const uint8_t* image, size_t size) noexcept {
  if (image == nullptr || size < sizeof(QDictHeader)) {
    return 0;
  }
  const size_t crc_off = offsetof(QDictHeader, crc32);
  const uint32_t zero = 0;
  uint32_t crc = ComputeCrc32(image, crc_off, 0);
  crc = ComputeCrc32(&zero, sizeof(zero), crc);
  const size_t after_crc = crc_off + sizeof(zero);
  if (size > after_crc) {
    crc = ComputeCrc32(image + after_crc, size - after_crc, crc);
  }
  return crc;
}

uint32_t PackT9Digits(std::string_view digits) noexcept {
  if (digits.empty() || digits.size() > kMaxSyllableLen) {
    return 0;
  }
  uint32_t key = 0;
  for (char ch : digits) {
    if (ch < '2' || ch > '9') {
      return 0;
    }
    key = key * 10u + static_cast<uint32_t>(ch - '0');
  }
  return key;
}

uint16_t CountUtf8CodePoints(std::string_view utf8) noexcept {
  uint32_t count = 0;
  for (char ch : utf8) {
    const auto c = static_cast<unsigned char>(ch);
    // Count leading bytes (not 10xxxxxx continuation bytes).
    if ((c & 0xC0u) != 0x80u) {
      ++count;
    }
  }
  if (count > std::numeric_limits<uint16_t>::max()) {
    return std::numeric_limits<uint16_t>::max();
  }
  return static_cast<uint16_t>(count);
}

}  // namespace qizi::t9

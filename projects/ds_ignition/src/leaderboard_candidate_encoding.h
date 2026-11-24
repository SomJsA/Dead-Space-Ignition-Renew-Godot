#pragma once

#include <bit>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <cstring>
#include <optional>
#include <limits>

namespace hleig::leaderboard_candidate {

constexpr std::size_t kCandidateRowHeaderSize = 48;
constexpr std::size_t kCandidateColumnSize = 24;
constexpr std::size_t kCandidateColumnsPerRow = 2;
constexpr std::size_t kCandidateMaxRows = 2;
constexpr std::size_t kCandidateMaxBytes =
    24 + kCandidateMaxRows *
             (kCandidateRowHeaderSize +
              kCandidateColumnsPerRow * kCandidateColumnSize);
constexpr std::uint64_t kSyntheticLeaderboardXuidBase =
    0xB13EBABEBABEBABEULL;
constexpr std::uint32_t kSyntheticLeaderboardXuidCount = 16;

struct CandidateRow {
  std::uint64_t xuid;
  const char* gamertag;
  std::uint32_t source_value;
  double elapsed;
};

inline bool IsSyntheticLeaderboardXuid(std::uint64_t xuid) {
  return xuid >= kSyntheticLeaderboardXuidBase &&
         xuid - kSyntheticLeaderboardXuidBase <
             kSyntheticLeaderboardXuidCount;
}

inline void WriteBe16(std::uint8_t* data, std::uint16_t value) {
  data[0] = static_cast<std::uint8_t>(value >> 8);
  data[1] = static_cast<std::uint8_t>(value);
}

inline void WriteBe32(std::uint8_t* data, std::uint32_t value) {
  data[0] = static_cast<std::uint8_t>(value >> 24);
  data[1] = static_cast<std::uint8_t>(value >> 16);
  data[2] = static_cast<std::uint8_t>(value >> 8);
  data[3] = static_cast<std::uint8_t>(value);
}

inline void WriteBe64(std::uint8_t* data, std::uint64_t value) {
  WriteBe32(data, static_cast<std::uint32_t>(value >> 32));
  WriteBe32(data + 4, static_cast<std::uint32_t>(value));
}

inline std::size_t CandidateResultSize(std::size_t row_count) {
  if (!row_count || row_count > kCandidateMaxRows) {
    return 0;
  }
  return 24 + row_count *
                  (kCandidateRowHeaderSize +
                   kCandidateColumnsPerRow * kCandidateColumnSize);
}

inline std::optional<std::uint32_t> TimeMillisecondsToTicks(
    double milliseconds, std::uint32_t clock) {
  if (!std::isfinite(milliseconds) || milliseconds < 0 || !clock) {
    return std::nullopt;
  }
  const long double ticks =
      static_cast<long double>(milliseconds) * clock * 128.0L / 1000.0L;
  if (ticks > std::numeric_limits<std::uint32_t>::max()) {
    return std::nullopt;
  }
  return static_cast<std::uint32_t>(std::llround(ticks));
}

inline std::size_t EncodeCandidateResult(std::uint8_t* bytes,
                                         std::size_t capacity,
                                         std::uint32_t buffer_address,
                                         std::uint32_t view_id,
                                         const CandidateRow* rows,
                                         std::size_t row_count) {
  const std::size_t result_size = CandidateResultSize(row_count);
  if (!bytes || !rows || !result_size || capacity < result_size ||
      buffer_address > std::numeric_limits<std::uint32_t>::max() - result_size) {
    return 0;
  }
  for (std::size_t index = 0; index < row_count; ++index) {
    if (!rows[index].gamertag ||
        std::strlen(rows[index].gamertag) > 15) {
      return 0;
    }
  }

  std::memset(bytes, 0, result_size);
  WriteBe32(bytes, 1);
  WriteBe32(bytes + 4, buffer_address + 8);

  std::uint8_t* view = bytes + 8;
  WriteBe32(view, view_id);
  WriteBe32(view + 4, static_cast<std::uint32_t>(row_count));
  WriteBe32(view + 8, static_cast<std::uint32_t>(row_count));
  WriteBe32(view + 12, buffer_address + 24);

  const std::size_t columns_base =
      24 + row_count * kCandidateRowHeaderSize;
  for (std::size_t index = 0; index < row_count; ++index) {
    const CandidateRow& source = rows[index];
    std::uint8_t* row = bytes + 24 + index * kCandidateRowHeaderSize;
    const std::size_t columns_offset =
        columns_base + index * kCandidateColumnsPerRow * kCandidateColumnSize;
    WriteBe64(row, source.xuid);
    WriteBe32(row + 8, static_cast<std::uint32_t>(index + 1));
    WriteBe32(row + 12, 0);
    WriteBe64(row + 16, 0);
    std::memcpy(row + 24, source.gamertag,
                std::strlen(source.gamertag));
    WriteBe32(row + 40, kCandidateColumnsPerRow);
    WriteBe32(row + 44, buffer_address + columns_offset);

    std::uint8_t* first_column = bytes + columns_offset;
    WriteBe16(first_column, 1);
    first_column[8] = 1;
    WriteBe64(first_column + 16, source.source_value);

    std::uint8_t* second_column = first_column + kCandidateColumnSize;
    WriteBe16(second_column, 2);
    second_column[8] = 3;
    WriteBe64(second_column + 16, std::bit_cast<std::uint64_t>(source.elapsed));
  }
  return result_size;
}

}  // namespace hleig::leaderboard_candidate

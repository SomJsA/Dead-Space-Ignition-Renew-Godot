#include <array>
#include <cstdint>
#include <cstring>
#include <iostream>
#include <limits>

#include "leaderboard_candidate_encoding.h"

namespace {

using hleig::leaderboard_candidate::CandidateRow;
using hleig::leaderboard_candidate::EncodeCandidateResult;
using hleig::leaderboard_candidate::IsSyntheticLeaderboardXuid;
using hleig::leaderboard_candidate::TimeMillisecondsToTicks;

std::uint16_t ReadBe16(const std::uint8_t* data) {
  return static_cast<std::uint16_t>(
      static_cast<std::uint16_t>(data[0]) << 8 | data[1]);
}

std::uint32_t ReadBe32(const std::uint8_t* data) {
  return static_cast<std::uint32_t>(data[0]) << 24 |
         static_cast<std::uint32_t>(data[1]) << 16 |
         static_cast<std::uint32_t>(data[2]) << 8 |
         static_cast<std::uint32_t>(data[3]);
}

std::uint64_t ReadBe64(const std::uint8_t* data) {
  return static_cast<std::uint64_t>(ReadBe32(data)) << 32 |
         ReadBe32(data + 4);
}

bool Check(bool condition, const char* message) {
  if (!condition) {
    std::cerr << "FAIL: " << message << '\n';
  }
  return condition;
}

}  // namespace

int main() {
  constexpr std::uint32_t kBufferAddress = 0x40000000;
  constexpr std::uint32_t kViewId = 13;
  const std::array rows{
      CandidateRow{
          .xuid = 0xB13EBABEBABEBABEULL,
          .gamertag = "Local User",
          .source_value = 1,
          .elapsed = 1000.0,
      },
      CandidateRow{
          .xuid = 0xB13EBABEBABEBABFULL,
          .gamertag = "Local Two",
          .source_value = 2,
          .elapsed = 60000.0,
      },
  };

  std::array<std::uint8_t, hleig::leaderboard_candidate::kCandidateMaxBytes>
      bytes{};
  const std::size_t encoded =
      EncodeCandidateResult(bytes.data(), bytes.size(), kBufferAddress, kViewId,
                            rows.data(), rows.size());
  bool ok = true;
  ok &= Check(encoded == 216, "two-row result size");
  ok &= Check(ReadBe32(bytes.data()) == 1, "view count");
  ok &= Check(ReadBe32(bytes.data() + 4) == kBufferAddress + 8,
              "views pointer");
  ok &= Check(ReadBe32(bytes.data() + 8) == kViewId, "view id");
  ok &= Check(ReadBe32(bytes.data() + 12) == 2, "total row count");
  ok &= Check(ReadBe32(bytes.data() + 16) == 2, "returned row count");
  ok &= Check(ReadBe32(bytes.data() + 20) == kBufferAddress + 24,
              "first row pointer");

  const std::uint8_t* first_row = bytes.data() + 24;
  const std::uint8_t* second_row = bytes.data() + 72;
  ok &= Check(ReadBe64(first_row) == rows[0].xuid, "first xuid");
  ok &= Check(ReadBe64(second_row) == rows[1].xuid, "second xuid");
  ok &= Check(ReadBe32(first_row + 8) == 1, "first rank");
  ok &= Check(ReadBe32(second_row + 8) == 2, "second rank");
  ok &= Check(std::strcmp(
                  reinterpret_cast<const char*>(first_row + 24),
                  rows[0].gamertag) == 0,
              "first gamertag");
  ok &= Check(std::strcmp(
                  reinterpret_cast<const char*>(second_row + 24),
                  rows[1].gamertag) == 0,
              "second gamertag");

  const std::uint32_t first_columns = ReadBe32(first_row + 44);
  const std::uint32_t second_columns = ReadBe32(second_row + 44);
  ok &= Check(first_columns == kBufferAddress + 120,
              "first columns pointer");
  ok &= Check(second_columns == kBufferAddress + 168,
              "second columns pointer");
  const std::uint8_t* first_column =
      bytes.data() + (first_columns - kBufferAddress);
  const std::uint8_t* second_row_columns =
      bytes.data() + (second_columns - kBufferAddress);
  ok &= Check(ReadBe16(first_column) == 1, "source column id");
  ok &= Check(first_column[8] == 1, "source column type");
  ok &= Check(ReadBe64(first_column + 16) == 1, "source value");
  const std::uint8_t* first_row_time = first_column + 24;
  ok &= Check(ReadBe16(first_row_time) == 2, "first time column id");
  ok &= Check(first_row_time[8] == 3, "first time column type");
  ok &= Check(ReadBe64(first_row_time + 16) ==
                  std::bit_cast<std::uint64_t>(rows[0].elapsed),
              "first time bits");
  ok &= Check(ReadBe16(second_row_columns) == 1,
              "second source column id");
  const std::uint8_t* second_row_time = second_row_columns + 24;
  ok &= Check(ReadBe16(second_row_time) == 2, "second time column id");
  ok &= Check(ReadBe64(second_row_time + 16) ==
                  std::bit_cast<std::uint64_t>(rows[1].elapsed),
              "second time bits");

  ok &= Check(EncodeCandidateResult(bytes.data(), 119, kBufferAddress, kViewId,
                                    rows.data(), 1) == 0,
              "insufficient one-row capacity");
  ok &= Check(EncodeCandidateResult(bytes.data(), bytes.size(),
                                    std::numeric_limits<std::uint32_t>::max(),
                                    kViewId, rows.data(), 1) == 0,
              "buffer address overflow");
  const CandidateRow long_tag{
      .xuid = rows[0].xuid,
      .gamertag = "0123456789ABCDEF",
      .source_value = 1,
      .elapsed = 1.0,
  };
  ok &= Check(EncodeCandidateResult(bytes.data(), bytes.size(), kBufferAddress,
                                    kViewId, &long_tag, 1) == 0,
              "overlong gamertag");
  ok &= Check(TimeMillisecondsToTicks(1000.0, 60) == 7680,
              "one second tick projection");
  ok &= Check(TimeMillisecondsToTicks(60000.0, 60) == 460800,
              "one minute tick projection");
  ok &= Check(!TimeMillisecondsToTicks(-1.0, 60).has_value(),
              "negative time rejected");
  ok &= Check(!TimeMillisecondsToTicks(1.0, 0).has_value(),
              "zero clock rejected");
  ok &= Check(TimeMillisecondsToTicks(0.0, 60) == 0,
              "zero milliseconds remains valid");
  ok &= Check(IsSyntheticLeaderboardXuid(rows[0].xuid),
              "synthetic base xuid accepted");
  ok &= Check(IsSyntheticLeaderboardXuid(rows[1].xuid),
              "synthetic second row xuid accepted");
  ok &= Check(!IsSyntheticLeaderboardXuid(rows[0].xuid - 1),
              "xuid below synthetic namespace rejected");
  ok &= Check(
      !IsSyntheticLeaderboardXuid(
          rows[0].xuid +
          hleig::leaderboard_candidate::kSyntheticLeaderboardXuidCount),
      "xuid above synthetic namespace rejected");
  ok &= Check(!IsSyntheticLeaderboardXuid(0),
              "zero xuid rejected");
  return ok ? 0 : 1;
}

#pragma once

#include <array>
#include <cstdint>

struct HleigWindowsRoomTicket {
  const char* origin;
  const char* token;
  const char* room;
  const char* key;
  std::uint32_t round;
  std::uint32_t seat;
};

struct HleigWindowsRoomHud {
  std::uint32_t connection;
  std::uint32_t pause_phase;
  std::int32_t pause_frame;
  std::int32_t remaining_ms;
  std::uint64_t rtt_us;
};

// Optional, fixed-size presentation snapshot. Both arrays are ordered by room seat.
struct HleigMp1RoomStateV1 {
  std::int32_t frame;  // -1 before the first applied pair.
  std::uint32_t local_seat;
  std::uint32_t active_seat;
  std::int32_t tool_counts[2][3];  // A mirror, X projector, Y dismantle.
  std::int32_t cursor_columns[2];   // -1 when the original cursor is unavailable.
  std::int32_t cursor_rows[2];
};
static_assert(sizeof(HleigMp1RoomStateV1) == 52);

using HleigReadMp1RoomStateV1 = bool (*)(HleigMp1RoomStateV1*);

struct HleigMp1RoomVisualStateV1 {
  static constexpr int kColumns = 12;
  static constexpr int kRows = 10;
  static constexpr std::uint32_t kEmpty = 0x7fc00000;
  HleigMp1RoomStateV1 room;
  // Row-major guest float bits. An empty cell has the kEmpty representation.
  std::array<std::uint32_t, kColumns * kRows> mirror_angles;
};
static_assert(sizeof(HleigMp1RoomVisualStateV1) == 532);
using HleigReadMp1RoomVisualStateV1 = bool (*)(HleigMp1RoomVisualStateV1*);

using HleigRunWindowsRoom = int (*)(const char*, const char*, const char*,
                                   const HleigWindowsRoomTicket*);
using HleigReadWindowsRoomHud = bool (*)(HleigWindowsRoomHud*);

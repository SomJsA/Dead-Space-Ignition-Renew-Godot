#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

struct HleigMp1RoomStateV1;
struct HleigMp1RoomVisualStateV1;

namespace rex::kernel {
class GuestMemory;
}

namespace ds_ignition::room {

struct RoomCheckpoint {
  int level;
  std::array<std::uint8_t, 32> initial_state;
};

// Read this at the Trace Route world-update boundary, before simulation advances.
std::optional<RoomCheckpoint> ReadTraceAdmission(const rex::kernel::GuestMemory& memory,
                                                  std::uint32_t world);

inline constexpr std::uint32_t kOverrideSceneType = 0x820E7948;
inline constexpr std::uint32_t kOverrideBoardOffset = 1140;
inline constexpr std::uint32_t kOverridePhaseOffset = 1144;
inline constexpr std::uint32_t kOverridePlaying = 6;
inline constexpr std::uint32_t kOverrideResult = 7;
inline constexpr std::uint32_t kOverrideBoardStateOffset = 304;

std::optional<RoomCheckpoint> ReadOverrideCheckpoint(const rex::kernel::GuestMemory& memory,
                                                      std::uint32_t scene, std::uint32_t board,
                                                      int level);
#if defined(__ANDROID__)
[[gnu::visibility("hidden")]]
#endif
std::optional<RoomCheckpoint> ReadOverrideCheckpoint(const rex::kernel::GuestMemory& memory,
                                                      std::uint32_t scene, std::uint32_t board,
                                                      int level, std::vector<std::byte>* board_audit);
int ReadOverrideLevel(const rex::kernel::GuestMemory& memory);

// Reads the same original planes with a campaign path identity and a TUR-derived tile count.
std::optional<std::string> ReadCampaignGameplayPath(const rex::kernel::GuestMemory& memory);

bool ReadOverrideCampaignBoard(const rex::kernel::GuestMemory& memory,
                               std::uint32_t scene, std::uint32_t board, std::string_view path,
                               std::uint32_t tile_count, std::vector<std::byte>& snapshot);

inline constexpr std::uint32_t kHardwareSceneType = 0x82000A5C;
inline constexpr std::uint32_t kHardwareBoardType = 0x820E76F0;
inline constexpr std::uint32_t kHardwareBoardOffset = 0x24;
inline constexpr std::uint32_t kHardwareActiveOffset = 0xC44;

int ReadHardwareLevel(const rex::kernel::GuestMemory& memory);

#if defined(HLEIG_GODOT_STATE_BRIDGE)
bool ReadHardwareRoomPresentation(const rex::kernel::GuestMemory& memory,
                                  std::uint32_t scene, std::uint32_t board, std::uint32_t input,
                                  HleigMp1RoomStateV1& presentation);
bool ReadHardwareRoomVisualPresentation(const rex::kernel::GuestMemory& memory,
                                        std::uint32_t scene, std::uint32_t board, std::uint32_t input,
                                        HleigMp1RoomVisualStateV1& presentation);
#endif
std::optional<RoomCheckpoint> ReadHardwareCheckpoint(const rex::kernel::GuestMemory& memory,
                                                      std::uint32_t input, std::uint32_t board,
                                                      int level,
                                                      std::vector<std::byte>* board_audit = nullptr);
std::optional<std::array<std::uint32_t, 2>> ReadHardwareWins(
    const rex::kernel::GuestMemory& memory);

}  // namespace ds_ignition::room

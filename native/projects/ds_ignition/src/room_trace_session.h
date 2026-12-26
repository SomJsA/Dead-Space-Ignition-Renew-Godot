#pragma once

#include <cstdint>
#include <string_view>

struct HleigMp1RoomStateV1;
struct HleigMp1RoomVisualStateV1;
struct PPCContext;

namespace ds_ignition::room {

bool StartNativeRoom();

#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_HOSTED_TITLE)
void ConfigureCampaignAssistant();
bool CampaignPuzzleSkipAvailable(std::string_view course = {});
bool RequestCampaignPuzzleSkip(std::string_view course = {});
bool SkipHardwarePuzzle(PPCContext& ctx, std::uint8_t* base);
#endif
void StopNativeRoom();
#if defined(HLEIG_GODOT_STATE_BRIDGE)
bool ReadMp1RoomState(HleigMp1RoomStateV1& out);
bool ReadMp1RoomVisualState(HleigMp1RoomVisualStateV1& out);
#endif

bool BeforeHardwareRoomInput(std::uint32_t input, std::uint32_t caller);
bool BeforeHardwareRoomUpdate(PPCContext& ctx, std::uint8_t* base);
void AfterHardwareRoomUpdate(std::uint32_t board, std::uint32_t caller);
bool BeforeHardwareRoomComplete(std::uint32_t event, std::uint32_t caller);

}  // namespace ds_ignition::room

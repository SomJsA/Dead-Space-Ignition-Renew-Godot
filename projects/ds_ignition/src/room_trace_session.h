#pragma once

#include <cstdint>

struct PPCContext;

namespace ds_ignition::room {

bool StartNativeRoom();
void StopNativeRoom();

bool BeforeHardwareRoomInput(std::uint32_t input, std::uint32_t caller);
bool BeforeHardwareRoomUpdate(PPCContext& ctx, std::uint8_t* base);
void AfterHardwareRoomUpdate(std::uint32_t board, std::uint32_t caller);
bool BeforeHardwareRoomComplete(std::uint32_t event, std::uint32_t caller);

}  // namespace ds_ignition::room

#pragma once

#include "room_frame_link.h"

namespace rex::hid {
class IInputSystem;
}

namespace ds_ignition::room {

void InstallRoomInputCapture(rex::hid::IInputSystem& input);
void StopRoomInputCapture();
void EndRoomInputRound();
std::optional<Pad> TakeRoomInput();
bool TakeRoomStartPress();

}  // namespace ds_ignition::room

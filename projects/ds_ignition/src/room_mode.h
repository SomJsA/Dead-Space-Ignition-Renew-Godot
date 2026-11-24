#pragma once

namespace ds_ignition::room {

// The original multiplayer menu orders its tabs from left to right.
enum class RoomMode { TraceRoute, SystemOverride, HardwareCrack };

constexpr const char* RoomModeName(RoomMode mode) {
  switch (mode) {
    case RoomMode::TraceRoute: return "trace-route";
    case RoomMode::SystemOverride: return "system-override";
    case RoomMode::HardwareCrack: return "hardware-crack";
  }
  return "";
}

constexpr const char* RoomModeLabel(RoomMode mode) {
  switch (mode) {
    case RoomMode::TraceRoute: return "Trace";
    case RoomMode::SystemOverride: return "System Override";
    case RoomMode::HardwareCrack: return "Hardware Crack";
  }
  return "";
}

}  // namespace ds_ignition::room

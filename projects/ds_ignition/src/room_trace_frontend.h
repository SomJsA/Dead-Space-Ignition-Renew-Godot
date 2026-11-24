#pragma once

#include "room_mode.h"

#include <array>
#include <chrono>
#include <cstdint>
#include <mutex>
#include <optional>

namespace rex::kernel {
class GuestMemory;
}

namespace ds_ignition::room {

class TraceFrontend {
 public:
  using Packet = std::array<std::uint8_t, 16>;
  TraceFrontend(RoomMode mode, int level);
  std::optional<Packet> ReadInput(rex::kernel::GuestMemory& memory, unsigned slot);
  bool HasRemoteSlot();
  bool NotifyTitleStart();
  bool ConsumeTitleStart();
  void Loaded();

 private:
  enum class Menu { Unknown, Title, AutosaveInfo, Main, LobbyOpening, Lobby, SignInChanged };
  using Clock = std::chrono::steady_clock;
  struct Pulse {
    unsigned slot;
    std::uint16_t button;
    Clock::time_point release;
    bool delivered = false;
  };

  Menu ReadMenu(const rex::kernel::GuestMemory& memory) const;
  void Advance(Clock::time_point now, unsigned slot);

  const RoomMode mode_;
  const int level_;
  std::mutex mutex_;
  std::optional<Pulse> pulse_;
  Clock::time_point next_action_{}, next_menu_read_{};
  std::array<std::uint16_t, 2> reported_buttons_{};
  std::array<std::uint32_t, 2> packets_{};
  Menu menu_ = Menu::Unknown;
  unsigned main_step_ = 0, lobby_step_ = 0;
  unsigned signin_dismissals_ = 0, autosave_dismissals_ = 0;
  bool title_pressed_ = false, remote_slot_ = false, loaded_ = false;
  bool title_notification_ = false, title_action_ = false;
};

}  // namespace ds_ignition::room

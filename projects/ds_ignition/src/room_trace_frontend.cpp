#include "room_trace_frontend.h"

#include <string_view>

#include <rex/hid/pad.h>
#include <rex/kernel/guest_memory.h>
#include <rex/logging/log_category.h>
#include <rex/types.h>

namespace ds_ignition::room {
namespace {
using namespace std::chrono_literals;
constexpr std::uint32_t kFirstScriptMachine = 0x830807C8;
constexpr std::uint32_t kScriptMachineStride = 0x4C;
constexpr unsigned kScriptMachineCount = 12;
constexpr std::uint32_t kScriptMachineClass = 0x82000B88;
constexpr std::uint32_t kExistingSaveSuccessDialog = 0x502C4C69;
constexpr std::uint32_t kNewSaveSuccessDialog = 0x8A72160C;
constexpr std::uint32_t kSignInChangedPopup = 0x8F4ABA2E;

std::uint32_t ReadWord(const rex::kernel::GuestMemory& memory, std::uint32_t address) {
  const auto word = memory.Load<rex::be_u32>(address);
  return word ? static_cast<std::uint32_t>(*word) : 0;
}

struct ScriptMachine {
  std::uint32_t address;
  std::uint32_t image;
  std::uint32_t pc;
};

std::optional<ScriptMachine> FindScript(const rex::kernel::GuestMemory& memory,
                                        std::string_view source, std::uint32_t source_offset) {
  for (unsigned slot = 0; slot < kScriptMachineCount; ++slot) {
    const auto address = kFirstScriptMachine + slot * kScriptMachineStride;
    const auto image = ReadWord(memory, address + 8);
    const auto name = ReadWord(memory, address + 28);
    if (!image || name < image || name - image != source_offset ||
        ReadWord(memory, address) != kScriptMachineClass) {
      continue;
    }
    const auto pc = ReadWord(memory, address + 4);
    if (pc < image || pc >= name) continue;
    const auto actual = memory.ReadString(name, 128);
    if (actual && actual->ends_with(source)) return ScriptMachine{address, image, pc};
  }
  return {};
}
}  // namespace

TraceFrontend::TraceFrontend(RoomMode mode, int level) : mode_(mode), level_(level) {}

TraceFrontend::Menu TraceFrontend::ReadMenu(const rex::kernel::GuestMemory& memory) const {
  // The original script machine allocator can assign different slots on each platform.
  if (const auto lobby = FindScript(memory, "\\multiplayer_lobby.smos", 0x1288)) {
    return lobby->pc == lobby->image + 0x07B2 ? Menu::Lobby : Menu::LobbyOpening;
  }
  if (const auto main = FindScript(memory, "\\mainmenu.smos", 0x0DC8);
      main && main->pc == main->image + 0x073E) {
    return Menu::Main;
  }
  if (const auto title = FindScript(memory, "\\titlescreen.smos", 0x1147)) {
    if (title->pc == title->image + 0x0AF9) return Menu::Title;
    // The title script opens this specific warning, then waits for OK.
    if (title->pc == title->image + 0x0B1B && ReadWord(memory, title->pc) == 0x32030B09 &&
        ReadWord(memory, title->image + 0x0B10) == kSignInChangedPopup) {
      return Menu::SignInChanged;
    }
    // Only acknowledge the original storage success dialogs.
    if (title->pc == title->image + 0x0D49 && ReadWord(memory, title->pc) == 0x32030B09) {
      const auto save = FindScript(memory, "\\memcard.smos", 0x0438);
      const auto prompt = FindScript(memory, "\\mc_dialogs.smoh", 0x1560);
      if (save && save->pc == save->image + 0x02A7 && prompt &&
          prompt->pc == prompt->image + 0x04AE) {
        const auto locals = ReadWord(memory, prompt->address + 0x0C);
        const auto dialog = locals ? ReadWord(memory, locals + 0x0C) : 0;
        if (dialog == kExistingSaveSuccessDialog || dialog == kNewSaveSuccessDialog) {
          return Menu::AutosaveInfo;
        }
      }
    }
  }
  return Menu::Unknown;
}

void TraceFrontend::Advance(Clock::time_point now, unsigned slot) {
  if (pulse_ && now >= pulse_->release &&
      (pulse_->delivered || now >= pulse_->release + 1s)) {
    // Deliver a neutral poll before starting another press on that controller.
    if (pulse_->delivered && pulse_->slot != slot) return;
    pulse_.reset();
    return;
  }
  if (pulse_ || now < next_action_) return;
  if (menu_ == Menu::Title && !title_pressed_) {
    pulse_ = Pulse{0, rex::hid::kPadStart, now + 200ms};
    title_pressed_ = true;
  } else if (menu_ == Menu::SignInChanged || (menu_ == Menu::AutosaveInfo && title_pressed_)) {
    auto& attempts = menu_ == Menu::SignInChanged ? signin_dismissals_ : autosave_dismissals_;
    if (attempts == 3) return;
    // On slower devices the dialog can read A several frames after the input hook.
    pulse_ = Pulse{0, rex::hid::kPadA, now + 1300ms};
    next_action_ = now + 1700ms;
    ++attempts;
  } else if (menu_ == Menu::Main && main_step_ < 3) {
    pulse_ = Pulse{0, main_step_ == 2 ? rex::hid::kPadA : rex::hid::kPadDPadDown, now + 150ms};
    ++main_step_;
  } else if (menu_ == Menu::Lobby) {
    const auto mode_steps = static_cast<unsigned>(mode_);
    const unsigned start_step = static_cast<unsigned>(level_) + mode_steps;
    if (lobby_step_ > start_step) return;
    if (lobby_step_ == 0) {
      pulse_ = Pulse{1, rex::hid::kPadStart, now + 220ms};
      next_action_ = now + 1100ms;
    } else if (lobby_step_ <= mode_steps) {
      pulse_ = Pulse{0, rex::hid::kPadRightShoulder, now + 150ms};
    } else {
      const auto control = lobby_step_ == start_step ?
                               rex::hid::kPadA : rex::hid::kPadDPadRight;
      pulse_ = Pulse{0, control, now + 150ms};
    }
    ++lobby_step_;
  }
  if (pulse_ && now >= next_action_) next_action_ = now + 400ms;
}

std::optional<TraceFrontend::Packet> TraceFrontend::ReadInput(rex::kernel::GuestMemory& memory,
                                                              unsigned slot) {
  if (!level_ || slot >= 2) return {};
  const std::lock_guard lock(mutex_);
  const auto now = Clock::now();
  if (!loaded_ && now >= next_menu_read_) {
    const auto menu = ReadMenu(memory);
    if (menu != menu_) {
      menu_ = menu;
      if (menu_ == Menu::SignInChanged) {
        title_pressed_ = title_notification_ = title_action_ = false;
      }
      if (menu_ != Menu::Unknown) {
        REXSYS_INFO("HLEIG Trace room frontend menu {}", static_cast<unsigned>(menu_));
      }
      pulse_.reset();
      next_action_ = now + 350ms;
    }
    if (!remote_slot_ && (menu == Menu::LobbyOpening || menu == Menu::Lobby)) {
      remote_slot_ = true;
      REXSYS_INFO("HLEIG Trace room attached virtual controller slot 2");
    }
    next_menu_read_ = now + 30ms;
  }
  if (!loaded_) Advance(now, slot);
  const bool navigating = !loaded_ && (menu_ == Menu::SignInChanged || menu_ == Menu::AutosaveInfo ||
                                       menu_ == Menu::Main || menu_ == Menu::LobbyOpening ||
                                       menu_ == Menu::Lobby);
  const bool pulse_active = pulse_ && pulse_->slot == slot;
  if ((slot == 0 && !navigating && !pulse_active) || (slot == 1 && !remote_slot_)) return {};
  if (pulse_active) pulse_->delivered = true;
  const std::uint16_t buttons = pulse_active ? pulse_->button : 0;
  if (buttons != reported_buttons_[slot]) {
    reported_buttons_[slot] = buttons;
    ++packets_[slot];
    if (slot == 0 && menu_ == Menu::Title && buttons == rex::hid::kPadStart) {
      title_notification_ = true;
    }
  }
  const auto packet = packets_[slot];
  return Packet{static_cast<std::uint8_t>(packet >> 24), static_cast<std::uint8_t>(packet >> 16),
                static_cast<std::uint8_t>(packet >> 8), static_cast<std::uint8_t>(packet),
                static_cast<std::uint8_t>(buttons >> 8), static_cast<std::uint8_t>(buttons)};
}

bool TraceFrontend::HasRemoteSlot() {
  const std::lock_guard lock(mutex_);
  return remote_slot_;
}

bool TraceFrontend::NotifyTitleStart() {
  const std::lock_guard lock(mutex_);
  if (!title_notification_) return false;
  title_notification_ = false;
  title_action_ = true;
  return true;
}

bool TraceFrontend::ConsumeTitleStart() {
  const std::lock_guard lock(mutex_);
  if (!title_action_) return false;
  title_action_ = false;
  return menu_ == Menu::Title && !loaded_;
}

void TraceFrontend::Loaded() {
  const std::lock_guard lock(mutex_);
  loaded_ = true;
  pulse_.reset();
  title_notification_ = title_action_ = false;
}

}  // namespace ds_ignition::room

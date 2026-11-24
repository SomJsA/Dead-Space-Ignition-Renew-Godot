#pragma once

#include <rex/result.h>
#include <rex/setting.h>
#include <rex/ui/ui_system.h>

namespace ds_ignition::lan {

class Settings final : public rex::SettingOwner {
 public:
  Settings() : SettingOwner("lan") {}

  REX_SETTING(std::string, peer, "", "IPv4 address of the LAN test peer", rex::kStartupOnly,
              rex::kNoSave);
  REX_SETTING(std::string, bind_address, "127.0.0.1", "Local IPv4 address to bind",
              rex::kStartupOnly, rex::kNoSave);
  REX_SETTING(std::string, chinese_font, "", "Font for the Simplified Chinese in-game status",
              rex::kStartupOnly, rex::kNoSave);
  REX_SETTING(i32, port, 27878, "Local LAN test port", rex::Range{1, 65535},
              rex::kStartupOnly, rex::kNoSave);
  REX_SETTING(i32, peer_port, 27878, "Remote LAN test port", rex::Range{1, 65535},
              rex::kStartupOnly, rex::kNoSave);
};

[[nodiscard]] rex::Result<void> InstallLatencyOverlay(rex::ui::IUISystem& ui,
                                                       const Settings& settings);

}  // namespace ds_ignition::lan

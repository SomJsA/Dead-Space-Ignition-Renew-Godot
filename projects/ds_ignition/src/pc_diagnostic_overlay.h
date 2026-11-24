#pragma once

#include <rex/platform.h>

#if REX_PLATFORM_WIN32

#include <rex/gpu/graphics_system.h>
#include <rex/result.h>
#include <rex/setting.h>
#include <rex/settings_registry.h>
#include <rex/ui/ui_system.h>

namespace ds_ignition::pc_diag {

class Settings final : public rex::SettingOwner {
 public:
  Settings() : SettingOwner("pc.diagnostics") {}

  REX_SETTING(bool, enabled, false, "Open the PC frame and present diagnostic overlay at startup",
              rex::kStartupOnly);
  REX_SETTING(i32, sample_frames, 600, "Frame intervals retained by the diagnostic overlay",
              rex::Range{60, 6000}, rex::kStartupOnly);
};

[[nodiscard]] rex::Result<void> InstallPcDiagnosticOverlay(rex::ui::IUISystem &ui,
                                                           rex::gpu::IGraphicsSystem &graphics,
                                                           const Settings &settings);

}  // namespace ds_ignition::pc_diag

#endif

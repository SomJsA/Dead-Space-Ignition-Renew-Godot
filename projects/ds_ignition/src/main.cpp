// ds_ignition - ReXGlue Recompiled Project

#include <rex/app/title_app.h>
#include <cstdlib>
#if REX_PLATFORM_ANDROID
#include <rex/memory/virtual_memory.h>
#include <rex/platform/thread.h>
#endif

#include "generated/default/ds_ignition_init.h"

#include "lan_latency_overlay.h"
#include "room_input_capture.h"
#include "room_trace_session.h"
#if REX_PLATFORM_WIN32
#include "pc_diagnostic_overlay.h"
#endif

class DsIgnitionApp : public rex::app::TitleApp {
 public:
  DsIgnitionApp() : TitleApp("ds_ignition", kPPCImageConfig) {}

 protected:
  [[nodiscard]] rex::Result<void> OnConfigure(rex::SettingsRegistry& settings) override {
    if (auto configured = rex::app::TitleApp::OnConfigure(settings); !configured) {
      return configured;
    }
    if (auto configured = settings.Register(lan_); !configured) {
      return configured;
    }
#if REX_PLATFORM_WIN32
    return settings.Register(pc_diagnostics_);
#else
    return rex::Ok();
#endif
  }

  [[nodiscard]] rex::Result<void> OnInit() override {
    if (auto initialized = rex::app::TitleApp::OnInit(); !initialized) {
      return initialized;
    }
    if (auto initialized = ds_ignition::lan::InstallLatencyOverlay(GetUI(), lan_); !initialized) {
      return initialized;
    }
#if defined(HLEIG_LEGACY_TRACE_OBSERVER)
    const bool capture_room = std::getenv("HLEIG_ROOM_LIVE_INPUT") && ds_ignition::room::RoomHudRequested();
#else
    const bool capture_room = ds_ignition::room::StartNativeRoom();
#endif
    if (capture_room) {
      ds_ignition::room::InstallRoomInputCapture(GetInput());
    }
#if REX_PLATFORM_WIN32
    if (pc_diagnostics_.enabled.Get()) {
      return ds_ignition::pc_diag::InstallPcDiagnosticOverlay(GetUI(), GetGraphics(),
                                                              pc_diagnostics_);
    }
#endif
    return rex::Ok();
  }

 private:
  ds_ignition::lan::Settings lan_;
#if REX_PLATFORM_WIN32
  ds_ignition::pc_diag::Settings pc_diagnostics_;
#endif
};

static void StopRoom() {
#if !defined(HLEIG_LEGACY_TRACE_OBSERVER)
  ds_ignition::room::StopNativeRoom();
#endif
  ds_ignition::room::StopRoomInputCapture();
}

#if REX_PLATFORM_ANDROID
#include <android/log.h>

namespace {
void AndroidStatus(const char* message) {
  __android_log_print(ANDROID_LOG_INFO, "HLEIG", "%s", message);
}

void AndroidError(const char* phase, const rex::Error& error) {
  __android_log_print(ANDROID_LOG_ERROR, "HLEIG", "%s failed: %s", phase,
                      error.message.c_str());
}
}  // namespace
#endif

static int ReXTitleEntry(const rex::CLIArgList& args) {
#if REX_PLATFORM_ANDROID
  rex::memory::AndroidInitialize();
  rex::platform::AndroidInitialize();
#endif
  DsIgnitionApp app;
  if (auto initialized = app.Init(args); !initialized) {
#if REX_PLATFORM_ANDROID
    AndroidError("Init", initialized.error());
#endif
    StopRoom();
    const int result = app.Shutdown();
#if REX_PLATFORM_ANDROID
    rex::platform::AndroidShutdown();
    rex::memory::AndroidShutdown();
#endif
    return result;
  }
#if REX_PLATFORM_ANDROID
  AndroidStatus("Init succeeded");
#endif
  if (auto launched = app.LaunchTitle(); !launched) {
#if REX_PLATFORM_ANDROID
    AndroidError("LaunchTitle", launched.error());
#endif
    StopRoom();
    const int result = app.Shutdown();
#if REX_PLATFORM_ANDROID
    rex::platform::AndroidShutdown();
    rex::memory::AndroidShutdown();
#endif
    return result;
  }
#if REX_PLATFORM_ANDROID
  AndroidStatus("LaunchTitle succeeded");
#endif
  app.Run();
  StopRoom();
  const int result = app.Shutdown();
#if REX_PLATFORM_ANDROID
  __android_log_print(ANDROID_LOG_INFO, "HLEIG", "Shutdown returned %d", result);
  rex::platform::AndroidShutdown();
  rex::memory::AndroidShutdown();
#endif
  return result;
}

REX_DETAIL_ENTRY_POINTS(ReXTitleEntry)

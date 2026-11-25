// ds_ignition - ReXGlue Recompiled Project

#include <rex/app/title_app.h>
#include <cstdlib>
#if REX_PLATFORM_ANDROID
#include <rex/memory/virtual_memory.h>
#include <rex/platform/thread.h>
#endif
#if defined(HLEIG_GODOT_STATE_BRIDGE)
#include <atomic>
#include <string>
#include <vector>
#include "hleig_host_state.h"
#include "hosted_input.h"
#if REX_PLATFORM_ANDROID
#include <jni.h>
#else
#include <cstdio>
#endif
#endif

#include "generated/default/ds_ignition_init.h"

#include "lan_latency_overlay.h"
#include "room_input_capture.h"
#include "room_trace_session.h"
#if REX_PLATFORM_WIN32
#include "pc_diagnostic_overlay.h"
#endif

#if defined(HLEIG_GODOT_STATE_BRIDGE)
namespace {
enum class HostedPhase : int { kIdle, kStarting, kRunning, kStopped, kFailed };
std::atomic<HostedPhase> hosted_phase{HostedPhase::kIdle};
std::atomic_bool hosted_stop_requested{false};
}  // namespace
#endif

class DsIgnitionApp : public rex::app::TitleApp {
 public:
  explicit DsIgnitionApp(bool hosted) : TitleApp("ds_ignition", kPPCImageConfig), hosted_(hosted) {}

 protected:
  rex::AppSysRequirements GetRequirements() const override {
    auto requirements = rex::app::TitleApp::GetRequirements();
    if (hosted_) {
      requirements.ui = false;
      requirements.audio = false;
    }
    return requirements;
  }

#if defined(HLEIG_GODOT_STATE_BRIDGE)
  void OnRegisterModules(std::vector<rex::IModule*>& modules) override {
    rex::app::TitleApp::OnRegisterModules(modules);
    if (hosted_) modules.push_back(&ds_ignition::HostedInputModule());
  }
#endif

  [[nodiscard]] rex::Result<void> OnConfigure(rex::SettingsRegistry& settings) override {
    if (auto configured = rex::app::TitleApp::OnConfigure(settings); !configured) {
      return configured;
    }
    if (auto configured = settings.Register(lan_); !configured) {
      return configured;
    }
#if defined(HLEIG_GODOT_STATE_BRIDGE)
    if (hosted_ && hosted_stop_requested.load()) {
      rex::app::RequestShutdown(0);
    }
#endif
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
    if (hosted_) {
      return rex::Ok();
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
  const bool hosted_;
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

static int RunTitle(const rex::CLIArgList& args, bool hosted) {
#if REX_PLATFORM_ANDROID
  rex::memory::AndroidInitialize();
  rex::platform::AndroidInitialize();
#endif
  DsIgnitionApp app(hosted);
  int result = 0;
  if (auto initialized = app.Init(args); !initialized) {
#if REX_PLATFORM_ANDROID
    AndroidError("Init", initialized.error());
#elif defined(HLEIG_GODOT_STATE_BRIDGE)
    std::fprintf(stderr, "HLEIG-HOSTED Init failed: %s\n", initialized.error().message.c_str());
#endif
    result = 1;
  } else if (!rex::app::IsShutdownRequested()) {
#if REX_PLATFORM_ANDROID
    AndroidStatus("Init succeeded");
#endif
    if (auto launched = app.LaunchTitle(); !launched) {
#if REX_PLATFORM_ANDROID
      AndroidError("LaunchTitle", launched.error());
#elif defined(HLEIG_GODOT_STATE_BRIDGE)
      std::fprintf(stderr, "HLEIG-HOSTED LaunchTitle failed: %s\n", launched.error().message.c_str());
#endif
      result = 1;
    } else {
#if REX_PLATFORM_ANDROID
      AndroidStatus("LaunchTitle succeeded");
#endif
#if defined(HLEIG_GODOT_STATE_BRIDGE)
      if (hosted) {
        hosted_phase.store(HostedPhase::kRunning);
#if REX_PLATFORM_ANDROID
        __android_log_print(ANDROID_LOG_INFO, "HLEIG-HOSTED", "original_launched");
#else
        std::fprintf(stderr, "HLEIG-HOSTED original_launched\n");
#endif
      }
#endif
      app.Run();
    }
  }
  if (!hosted) StopRoom();
  const int shutdown_result = app.Shutdown();
#if REX_PLATFORM_ANDROID
  __android_log_print(ANDROID_LOG_INFO, "HLEIG", "Shutdown returned %d", shutdown_result);
  rex::platform::AndroidShutdown();
  rex::memory::AndroidShutdown();
#endif
  return shutdown_result ? shutdown_result : result;
}

#if !REX_PLATFORM_WIN32 || !defined(HLEIG_GODOT_STATE_BRIDGE)
static int ReXTitleEntry(const rex::CLIArgList& args) { return RunTitle(args, false); }

REX_DETAIL_ENTRY_POINTS(ReXTitleEntry)
#endif

#if defined(HLEIG_GODOT_STATE_BRIDGE)
namespace {
int RunHostedTitle(const std::string& game, const std::string& user, const std::string& cache,
                   bool installed_title) {
  if (game.empty() || user.empty() || cache.empty() || !hleig_act13_active_session() ||
      hosted_stop_requested.load()) {
    return -1;
  }
  auto idle = HostedPhase::kIdle;
  if (!hosted_phase.compare_exchange_strong(idle, HostedPhase::kStarting)) {
    return -1;
  }
#if REX_PLATFORM_ANDROID
  __android_log_print(ANDROID_LOG_INFO, "HLEIG-HOSTED",
                      "original_starting ui=none gpu=null installed_title=%d",
                      installed_title);
#endif
  std::vector<std::string> arguments{
      "--title.game_root=" + game, "--app.user_root=" + user, "--app.cache_root=" + cache,
      "--ui.driver=none", "--gpu.driver=null", "--apu.driver=none", "--hid.drivers=hleig-hosted"};
  if (installed_title) arguments.emplace_back("--kernel.license_mask=1");
  const int result = RunTitle(rex::CLIArgList::Parse(arguments), true);
  hosted_phase.store(result == 0 ? HostedPhase::kStopped : HostedPhase::kFailed);
#if REX_PLATFORM_ANDROID
  __android_log_print(ANDROID_LOG_INFO, "HLEIG-HOSTED", "original_exited status=%d", result);
#endif
  return result;
}

void StopHostedTitle() {
  ds_ignition::SetHostedPadButtons(0);
  ds_ignition::ResetHostedMovieConfirm();
  hosted_stop_requested.store(true);
  const auto phase = hosted_phase.load();
  if (phase == HostedPhase::kStarting || phase == HostedPhase::kRunning) {
    rex::app::RequestShutdown(0);
  }
}

void SetHostedButtons(uint32_t buttons) {
  if (hosted_phase.load() == HostedPhase::kRunning && !hosted_stop_requested.load()) {
    ds_ignition::SetHostedPadButtons(buttons);
  }
}
}  // namespace

#if REX_PLATFORM_ANDROID
namespace {
std::string ReadJavaPath(JNIEnv* env, jstring path) {
  if (!path) return {};
  const char* chars = env->GetStringUTFChars(path, nullptr);
  if (!chars) return {};
  std::string result(chars);
  env->ReleaseStringUTFChars(path, chars);
  return result;
}
}  // namespace

extern "C" JNIEXPORT jint JNICALL
Java_com_hleig_godot_client_HostedTitlePlugin_nativeRun(
    JNIEnv* env, jclass, jstring game_path, jstring user_path, jstring cache_path,
    jboolean installed_title) {
  return RunHostedTitle(ReadJavaPath(env, game_path), ReadJavaPath(env, user_path),
                        ReadJavaPath(env, cache_path), installed_title == JNI_TRUE);
}

extern "C" JNIEXPORT void JNICALL
Java_com_hleig_godot_client_HostedTitlePlugin_nativeStop(JNIEnv*, jclass) {
  StopHostedTitle();
}

extern "C" JNIEXPORT jint JNICALL
Java_com_hleig_godot_client_HostedTitlePlugin_nativePhase(JNIEnv*, jclass) {
  return static_cast<int>(hosted_phase.load());
}

extern "C" JNIEXPORT void JNICALL
Java_com_hleig_godot_client_HostedTitlePlugin_nativeSetButtons(JNIEnv*, jclass, jint buttons) {
  SetHostedButtons(static_cast<uint32_t>(buttons));
}
#elif REX_PLATFORM_WIN32
extern "C" __declspec(dllexport) int hleig_hosted_title_run(
    const char* game, const char* user, const char* cache, int installed_title) {
  if (!game || !user || !cache) return -1;
  return RunHostedTitle(game, user, cache, installed_title != 0);
}

extern "C" __declspec(dllexport) void hleig_hosted_title_stop() { StopHostedTitle(); }

extern "C" __declspec(dllexport) int hleig_hosted_title_phase() {
  return static_cast<int>(hosted_phase.load());
}

extern "C" __declspec(dllexport) void hleig_hosted_title_set_buttons(uint32_t buttons) {
  SetHostedButtons(buttons);
}
#endif
#endif

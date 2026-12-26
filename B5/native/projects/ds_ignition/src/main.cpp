// ds_ignition - ReXGlue Recompiled Project

#include <rex/app/title_app.h>
#include <rex/memory.h>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#if REX_PLATFORM_ANDROID
#include <android/log.h>
#include <jni.h>
#include <rex/memory/virtual_memory.h>
#include <rex/platform/thread.h>
#endif
#if defined(HLEIG_GODOT_STATE_BRIDGE)
#include <rex/chrono.h>
#include <algorithm>
#include <array>
#include <atomic>
#include <bit>
#include <span>
#include <string>
#include <string_view>
#include <utility>
#include <vector>
#include "hleig_host_state.h"
#include "hosted_input.h"
#include "system_override_state.h"
#include "trace_route_state.h"
#include <cstring>
#include <filesystem>
#include <mutex>
#include <optional>
#include "hleig_campaign_frontend.h"
#include "hleig_hosted_room.h"
#if defined(HLEIG_PORTABLE_HOSTED_TITLE)
#include "hleig_portable_title.h"
#endif
#if REX_PLATFORM_WIN32
#include <rex/ui/ui_system.h>
#include <rex/kernel/title_runtime.h>
#include <rex/gpu/graphics_system.h>
#endif
#endif

#include "generated/default/ds_ignition_init.h"

#include "lan_latency_overlay.h"
#include "room_frame_link.h"
#include "room_input_capture.h"
#include "room_trace_session.h"

#if defined(HLEIG_GODOT_STATE_BRIDGE)
namespace ds_ignition {
void ResetHostedMoviePresentation();
}
#endif
#if REX_PLATFORM_WIN32
#include "pc_diagnostic_overlay.h"
#include <string>
#include <thread>
#if !defined(HLEIG_GODOT_STATE_BRIDGE)
#include <imgui.h>
#endif
#endif

#if REX_PLATFORM_WIN32
namespace {
// The launcher creates both events for this session before spawning the game.
// Scope the worker to the running title so an inactive window cannot accept a skip.
class CampaignAssistantChannel {
 public:
  CampaignAssistantChannel() {
    const char* name = std::getenv("HLEIG_CAMPAIGN_ASSISTANT");
    if (!name) return;
    const std::string prefix(name);
    ready_ = OpenEventA(EVENT_MODIFY_STATE, FALSE, (prefix + "-ready").c_str());
    skip_ = OpenEventA(SYNCHRONIZE, FALSE, (prefix + "-skip").c_str());
    if (ready_ && skip_) {
      worker_ = std::jthread([this](std::stop_token stop) {
        while (!stop.stop_requested()) {
          if (ds_ignition::room::CampaignPuzzleSkipAvailable()) SetEvent(ready_);
          else ResetEvent(ready_);
          if (WaitForSingleObject(skip_, 75) == WAIT_OBJECT_0 && !stop.stop_requested()) {
            ds_ignition::room::RequestCampaignPuzzleSkip();
          }
        }
        ResetEvent(ready_);
      });
    }
  }

  ~CampaignAssistantChannel() {
    if (worker_.joinable()) {
      worker_.request_stop();
      worker_.join();
    }
    if (ready_) CloseHandle(ready_);
    if (skip_) CloseHandle(skip_);
  }

 private:
  HANDLE ready_ = nullptr;
  HANDLE skip_ = nullptr;
  std::jthread worker_;
};
}  // namespace
#endif

#if defined(HLEIG_GODOT_STATE_BRIDGE)
namespace {
enum class HostedPhase : int { kIdle, kStarting, kRunning, kStopped, kFailed };
std::atomic<HostedPhase> hosted_phase{HostedPhase::kIdle};
std::atomic_bool hosted_stop_requested{false};
#if REX_PLATFORM_WIN32
thread_local bool windows_room_ticket = false;
std::atomic_bool windows_room_active = false;
std::atomic<HWND> windows_campaign_surface{nullptr};
bool WindowsCpuCampaignEnabled() {
  return GetEnvironmentVariableW(L"HLEIG_WINDOWS_CPU_CAMPAIGN", nullptr, 0) != 0;
}

#endif
std::mutex hosted_frontend_mutex;
bool hosted_frontend_available = false;
std::atomic_bool story_clock_accelerated{false};
std::mutex hosted_story_mutex;
std::filesystem::path hosted_profile_link;
std::optional<std::filesystem::path> hosted_next_profile;

bool IsStoryProfileLink(const std::filesystem::path& path) {
#if REX_PLATFORM_WIN32
  const auto attrs = GetFileAttributesW(path.c_str());
  return attrs != INVALID_FILE_ATTRIBUTES && (attrs & FILE_ATTRIBUTE_REPARSE_POINT) &&
         (attrs & FILE_ATTRIBUTE_DIRECTORY);
#else
  std::error_code error;
  return std::filesystem::is_symlink(path, error) && !error;
#endif
}

bool ReplaceStoryProfile(const std::filesystem::path& profile) {
#if REX_PLATFORM_WIN32
  auto retired = hosted_profile_link;
  retired += L".retired";
  if (!IsStoryProfileLink(hosted_profile_link) || !IsStoryProfileLink(profile) ||
      !MoveFileExW(hosted_profile_link.c_str(), retired.c_str(), MOVEFILE_WRITE_THROUGH)) return false;
  if (!MoveFileExW(profile.c_str(), hosted_profile_link.c_str(), MOVEFILE_WRITE_THROUGH)) {
    MoveFileExW(retired.c_str(), hosted_profile_link.c_str(), MOVEFILE_WRITE_THROUGH);
    return false;
  }
  RemoveDirectoryW(retired.c_str());
  return true;
#else
  std::error_code error;
  if (!std::filesystem::is_symlink(hosted_profile_link, error) || error ||
      !std::filesystem::is_directory(profile, error) || error) return false;
  auto staged = hosted_profile_link;
  staged += ".next";
  std::filesystem::create_directory_symlink(profile, staged, error);
  if (error) return false;
  std::filesystem::rename(staged, hosted_profile_link, error);
  if (!error) return true;
  std::error_code ignored;
  std::filesystem::remove(staged, ignored);
  return false;
#endif
}

bool StoryClockRequested() {
#if REX_PLATFORM_WIN32
  return GetEnvironmentVariableW(L"HLEIG_STORY_JUMP_CLOCK", nullptr, 0) != 0;
#else
  return std::getenv("HLEIG_STORY_JUMP_CLOCK") != nullptr;
#endif
}

void SetStoryClock(bool accelerated) {
  if (story_clock_accelerated.exchange(accelerated) == accelerated) return;
  rex::Clock::QueryGuestTickCount();
  rex::Clock::SetGuestTimeScalar(accelerated ? 8.0 : 1.0);
#if REX_PLATFORM_ANDROID
  __android_log_print(ANDROID_LOG_INFO, "HLEIG-HOSTED", "story_clock_scalar=%.1f",
                      rex::Clock::GetGuestTimeScalar());
#else
  std::fprintf(stderr, "HLEIG_STORY_JUMP_CLOCK rate=%.1f\n", rex::Clock::GetGuestTimeScalar());
#endif
}

void SetHostedFrontendAvailable(bool enabled) {
  const std::lock_guard lock(hosted_frontend_mutex);
  hosted_frontend_available = enabled;
}

bool QueueStoryReload(std::filesystem::path profile) {
  if (profile.empty() || hosted_stop_requested.load() || hosted_next_profile ||
      !IsStoryProfileLink(hosted_profile_link)) return false;
  auto running = HostedPhase::kRunning;
  if (!hosted_phase.compare_exchange_strong(running, HostedPhase::kStarting)) return false;
  ds_ignition::SetHostedPadState(0, 0, 0, 0);
  ds_ignition::ResetHostedMovieConfirm();
  SetHostedFrontendAvailable(false);
  hosted_next_profile = std::move(profile);
  return true;
}
}  // namespace
#endif

#if REX_PLATFORM_WIN32 && !defined(HLEIG_GODOT_STATE_BRIDGE)
namespace {
class CampaignActions final : public rex::ui::DialogBase {
 public:
  bool Draw(ImGuiIO& io) override {
    if (!io.WantTextInput && ImGui::IsKeyPressed(ImGuiKey_F8, false)) {
      ds_ignition::room::RequestCampaignPuzzleSkip();
    }
    return true;
  }
};

std::unique_ptr<rex::ui::IDialog> CreateCampaignActions(rex::ui::IUISystem&) {
  return std::make_unique<CampaignActions>();
}

void InstallCampaignActions(rex::ui::IUISystem& ui) {
  constexpr rex::ui::OverlayConfig overlays[] = {
      {.name = "campaign_actions",
       .default_key = {rex::VirtualKey::kNone, rex::KeyModifiers::kNone},
       .create = &CreateCampaignActions},
  };
  if (ui.AddOverlays(overlays)) ui.ShowOverlay("campaign_actions", true);
}
}  // namespace
#endif

class DsIgnitionApp : public rex::app::TitleApp {
 public:
  explicit DsIgnitionApp(bool hosted, uintptr_t campaign_window = 0)
      : TitleApp("ds_ignition", kPPCImageConfig),
        hosted_(hosted), campaign_window_(campaign_window) {}

 protected:
#if defined(HLEIG_GODOT_STATE_BRIDGE)
  void OnRun() override {
    if (!hosted_) {
      TitleApp::OnRun();
      return;
    }
    while (!rex::app::IsShutdownRequested() && RunFrame()) {
      std::optional<std::filesystem::path> profile;
      {
        const std::lock_guard lock(hosted_story_mutex);
        profile = std::exchange(hosted_next_profile, std::nullopt);
      }
      if (!profile) continue;
      SetStoryClock(false);
      UnloadTitle();
      ds_ignition::ResetHostedMoviePresentation();
      hleig_system_override_observe_course(nullptr);
      ds_ignition::room::ConfigureCampaignAssistant();
      if (!ReplaceStoryProfile(*profile) || !LaunchTitle()) {
        hosted_phase.store(HostedPhase::kFailed);
        rex::app::RequestShutdown(1);
        return;
      }
      if (StoryClockRequested()) SetStoryClock(true);
      SetHostedFrontendAvailable(true);
      hosted_phase.store(HostedPhase::kRunning);
#if REX_PLATFORM_ANDROID
      __android_log_print(ANDROID_LOG_INFO, "HLEIG-HOSTED", "story_title_reloaded");
#else
      std::fputs("HLEIG-HOSTED story_title_reloaded\n", stderr);
#endif
    }
  }
#endif
  rex::AppSysRequirements GetRequirements() const override {
    auto requirements = rex::app::TitleApp::GetRequirements();
    if (hosted_ && !campaign_window_) {
      requirements.ui = false;
#if REX_PLATFORM_WIN32 && defined(HLEIG_GODOT_STATE_BRIDGE)
      requirements.audio = WindowsCpuCampaignEnabled();
#else
      requirements.audio = false;
#endif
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
#if REX_PLATFORM_WIN32 && defined(HLEIG_GODOT_STATE_BRIDGE)
    if (campaign_window_) {
      const auto surface = GetUI().GetNativeWindow();
      if (!surface || surface->type != rex::NativeWindow::Type::kWin32 || !surface->window) {
        return rex::Err<void>(rex::ErrorCategory::kConfig, "The campaign surface is unavailable");
      }
      const auto window = static_cast<HWND>(surface->window);
      const auto ex_style = GetWindowLongPtrW(window, GWL_EXSTYLE);
      SetWindowLongPtrW(window, GWL_EXSTYLE,
                       (ex_style & ~WS_EX_APPWINDOW) | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE);
      const auto client = reinterpret_cast<HWND>(campaign_window_);
      RECT client_bounds{};
      if (!GetWindowRect(client, &client_bounds)) {
        return rex::Err<void>(rex::ErrorCategory::kConfig, "Could not locate the Godot window");
      }
      // Leave the SDL client area intact after the D3D12 swap chain has attached to it.
      if (!SetWindowPos(window, client, client_bounds.left, client_bounds.top,
                        0, 0, SWP_NOACTIVATE | SWP_NOSIZE | SWP_FRAMECHANGED)) {
        return rex::Err<void>(rex::ErrorCategory::kConfig, "Could not position the campaign surface");
      }
      SetForegroundWindow(client);
      windows_campaign_surface.store(window, std::memory_order_release);
    }
    const bool hosted_room_requested = hosted_ && windows_room_ticket;
#else
    const bool hosted_room_requested = hosted_ && std::getenv("HLEIG_ROOM_MODE");
#endif
    if (hosted_ && !hosted_room_requested) {
#if defined(HLEIG_GODOT_STATE_BRIDGE) && !defined(HLEIG_LEGACY_TRACE_OBSERVER)
      const char* room_mode = std::getenv("HLEIG_ROOM_MODE");
      if (hleig_trace_route_active_session() && room_mode && std::string_view(room_mode) == "trace-route" &&
          ds_ignition::room::StartNativeRoom()) {
        ds_ignition::room::InstallRoomInputCapture(GetInput());
      }
#endif
      return rex::Ok();
    }
    if (!hosted_) {
      if (auto initialized = ds_ignition::lan::InstallLatencyOverlay(GetUI(), lan_); !initialized) {
        return initialized;
      }
    }
#if defined(HLEIG_LEGACY_TRACE_OBSERVER)
    const bool capture_room = std::getenv("HLEIG_ROOM_LIVE_INPUT") && ds_ignition::room::RoomHudRequested();
#else
    const bool capture_room = ds_ignition::room::StartNativeRoom();
#endif
    if (hosted_room_requested && !capture_room) {
      return rex::Err<void>(rex::ErrorCategory::kConfig,
                            "The hosted room admission ticket was rejected");
    }
    if (capture_room) {
      ds_ignition::room::InstallRoomInputCapture(GetInput());
    }
#if REX_PLATFORM_WIN32 && !defined(HLEIG_GODOT_STATE_BRIDGE)
    if (!capture_room && std::getenv("HLEIG_CAMPAIGN_ASSISTANT")) InstallCampaignActions(GetUI());
#endif
#if REX_PLATFORM_WIN32
    if (!hosted_ && pc_diagnostics_.enabled.Get()) {
      return ds_ignition::pc_diag::InstallPcDiagnosticOverlay(GetUI(), GetGraphics(),
                                                              pc_diagnostics_);
    }
#endif
    return rex::Ok();
  }

  void ReportError(std::string_view message) override {
    if (campaign_window_) {
      std::fprintf(stderr, "HLEIG campaign runtime: %.*s\n", static_cast<int>(message.size()),
                   message.data());
      return;
    }
    TitleApp::ReportError(message);
  }

  void OnTitleExit(rex::kernel::TitleExitReason reason) override {
    if (campaign_window_) {
      rex::app::RequestShutdown(0);
      return;
    }
    TitleApp::OnTitleExit(reason);
  }

 private:
  const bool hosted_;
  const uintptr_t campaign_window_;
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

extern "C" JNIEXPORT jboolean JNICALL
Java_com_hleig_xbox360_CampaignAssistant_nativeSkip(JNIEnv*, jclass, jboolean request) {
  return request ? ds_ignition::room::RequestCampaignPuzzleSkip()
                 : ds_ignition::room::CampaignPuzzleSkipAvailable();
}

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

static int RunTitle(const rex::CLIArgList& args, bool hosted, uintptr_t campaign_window = 0) {
#if REX_PLATFORM_ANDROID || REX_PLATFORM_WIN32 || defined(HLEIG_PORTABLE_HOSTED_TITLE)
  ds_ignition::room::ConfigureCampaignAssistant();
#endif
#if REX_PLATFORM_WIN32
  CampaignAssistantChannel assistant;
#endif
#if REX_PLATFORM_ANDROID
  rex::memory::AndroidInitialize();
  rex::platform::AndroidInitialize();
#endif
  DsIgnitionApp app(hosted, campaign_window);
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
        if (StoryClockRequested()) SetStoryClock(true);
        SetHostedFrontendAvailable(true);
        hosted_phase.store(HostedPhase::kRunning);
#if REX_PLATFORM_ANDROID
        __android_log_print(ANDROID_LOG_INFO, "HLEIG-HOSTED", "original_launched");
#else
        std::fprintf(stderr, "HLEIG-HOSTED original_launched\n");
#endif
      }
#endif
      app.Run();
#if REX_PLATFORM_WIN32 && defined(HLEIG_GODOT_STATE_BRIDGE)
      if (campaign_window) {
        const auto stats = app.GetGraphics().GetFrameStats();
        std::fprintf(stderr, "HLEIG campaign graphics frames=%llu\n",
                     static_cast<unsigned long long>(stats.frame_count));
      }
#endif
    }
  }
  StopRoom();
#if defined(HLEIG_GODOT_STATE_BRIDGE)
  if (hosted) {
    SetStoryClock(false);
    SetHostedFrontendAvailable(false);
  }
#if REX_PLATFORM_WIN32
  if (campaign_window) windows_campaign_surface.store(nullptr, std::memory_order_release);
#endif
#endif
  const int shutdown_result = app.Shutdown();
#if REX_PLATFORM_ANDROID
  __android_log_print(ANDROID_LOG_INFO, "HLEIG", "Shutdown returned %d", shutdown_result);
  rex::platform::AndroidShutdown();
  rex::memory::AndroidShutdown();
#endif
  return shutdown_result ? shutdown_result : result;
}

#if (!REX_PLATFORM_WIN32 || !defined(HLEIG_GODOT_STATE_BRIDGE)) && \
    !defined(HLEIG_PORTABLE_HOSTED_TITLE)
static int ReXTitleEntry(const rex::CLIArgList& args) { return RunTitle(args, false); }

REX_DETAIL_ENTRY_POINTS(ReXTitleEntry)
#endif

#if defined(HLEIG_GODOT_STATE_BRIDGE)
namespace {
int RunHostedTitle(const std::string& game, const std::string& user, const std::string& cache,
                   bool installed_title, uintptr_t campaign_window = 0) {
  const bool awaiting_frontend = REX_PLATFORM_ANDROID && StoryClockRequested();
  if (game.empty() || user.empty() || cache.empty() ||
      (!hleig_act13_active_session() && !awaiting_frontend) ||
      hosted_stop_requested.load()) {
    return -1;
  }
  auto idle = HostedPhase::kIdle;
  if (!hosted_phase.compare_exchange_strong(idle, HostedPhase::kStarting)) {
    return -1;
  }
  {
    const std::lock_guard lock(hosted_story_mutex);
    hosted_profile_link = std::filesystem::u8path(user);
  }
#if REX_PLATFORM_ANDROID
  __android_log_print(ANDROID_LOG_INFO, "HLEIG-HOSTED",
                      "original_starting ui=none gpu=null installed_title=%d",
                      installed_title);
#endif
  std::vector<std::string> arguments{
      "--title.game_root=" + game, "--app.user_root=" + user, "--app.cache_root=" + cache,
      "--hid.drivers=hleig-hosted"};
#if REX_PLATFORM_WIN32
  if (const char* vibration = std::getenv("HLEIG_CONTROLLER_VIBRATION");
      vibration && std::string_view(vibration) == "0") {
    arguments.emplace_back("--hid.vibration=false");
  }
#endif
  if (campaign_window) {
    const std::array surface_settings{
        "--ui.driver=sdl3", "--ui.fullscreen=false", "--ui.window_width=1280",
        "--ui.window_height=720", "--gpu.driver=d3d12", "--gpu.frame_limit=60",
        "--gpu.resolution_scale_x=1", "--gpu.resolution_scale_y=1",
        "--gpu.xenos.swap_post_effect=none", "--apu.driver=sdl3"};
    arguments.insert(arguments.end(), surface_settings.begin(), surface_settings.end());
  } else {
    const std::array headless_settings{"--ui.driver=none", "--gpu.driver=null"};
#if REX_PLATFORM_WIN32
    arguments.emplace_back(WindowsCpuCampaignEnabled() ? "--apu.driver=sdl3" : "--apu.driver=none");
#elif defined(HLEIG_PORTABLE_HOSTED_TITLE)
    const char* portable_campaign = std::getenv("HLEIG_PORTABLE_CAMPAIGN");
    arguments.emplace_back(portable_campaign && std::string_view(portable_campaign) == "1"
        ? "--apu.driver=sdl3" : "--apu.driver=none");
#else
    arguments.emplace_back("--apu.driver=none");
#endif
    arguments.insert(arguments.end(), headless_settings.begin(), headless_settings.end());
  }
  if (installed_title) arguments.emplace_back("--kernel.license_mask=1");
#if REX_PLATFORM_WIN32
  if (const char* audit = std::getenv("HLEIG_ROOM_FRAME_AUDIT"); windows_room_ticket && audit && *audit) {
    arguments.emplace_back("--log.file_name=" + user + "/mp1-runtime.log");
  }
#endif
  hleig_system_override_observe_course(nullptr);
  const int result = RunTitle(rex::CLIArgList::Parse(arguments), true, campaign_window);
  hleig_system_override_observe_course(nullptr);
  hosted_phase.store(result == 0 ? HostedPhase::kStopped : HostedPhase::kFailed);
#if REX_PLATFORM_ANDROID
  __android_log_print(ANDROID_LOG_INFO, "HLEIG-HOSTED", "original_exited status=%d", result);
#endif
  return result;
}

void StopHostedTitle() {
  ds_ignition::SetHostedPadState(0, 0, 0, 0);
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

bool SetHostedInputState(uint16_t buttons, int16_t left_x, int16_t left_y, uint8_t right_trigger,
                         uint8_t left_trigger = 0) {
  if (hosted_phase.load() != HostedPhase::kRunning || hosted_stop_requested.load()) return false;
  ds_ignition::SetHostedPadState(buttons, left_x, left_y, right_trigger, left_trigger);
  return true;
}

void SetHostedLeftStick(int32_t x, int32_t y) {
  if (hosted_phase.load() == HostedPhase::kRunning && !hosted_stop_requested.load()) {
    ds_ignition::SetHostedPadLeftStick(static_cast<int16_t>(std::clamp(x, -32768, 32767)),
                                      static_cast<int16_t>(std::clamp(y, -32768, 32767)));
  }
}
}  // namespace

#if REX_PLATFORM_WIN32
#define HLEIG_FRONTEND_EXPORT __declspec(dllexport)
#else
#define HLEIG_FRONTEND_EXPORT __attribute__((visibility("default")))
#endif

#if defined(HLEIG_PORTABLE_HOSTED_TITLE)
extern "C" HLEIG_FRONTEND_EXPORT int hleig_portable_title_run(
    const char* game, const char* user, const char* cache) {
  if (!game || !user || !cache) return -1;
  static std::atomic_flag claimed = ATOMIC_FLAG_INIT;
  if (claimed.test_and_set()) return -1;
  const int result = rex::app::detail::RunGuarded(
      [&] { return RunHostedTitle(game, user, cache, true); });
  if (result != 0) hosted_phase.store(HostedPhase::kFailed);
  return result;
}

extern "C" HLEIG_FRONTEND_EXPORT void hleig_portable_title_stop() { StopHostedTitle(); }

extern "C" HLEIG_FRONTEND_EXPORT int hleig_portable_title_phase() {
  return static_cast<int>(hosted_phase.load());
}

#if REX_PLATFORM_MAC
bool HleigAppleHostedTitleRunning() {
  return hosted_phase.load() == HostedPhase::kRunning && !hosted_stop_requested.load();
}
#endif

extern "C" HLEIG_FRONTEND_EXPORT bool hleig_portable_title_set_pad(
    uint16_t buttons, int16_t left_x, int16_t left_y, uint8_t right_trigger, uint8_t left_trigger) {
  return SetHostedInputState(buttons, left_x, left_y, right_trigger, left_trigger);
}

extern "C" HLEIG_FRONTEND_EXPORT bool hleig_portable_title_skip_puzzle(const char* course) {
  return course && hosted_phase.load() == HostedPhase::kRunning && !hosted_stop_requested.load() &&
         ds_ignition::room::RequestCampaignPuzzleSkip(course);
}

extern "C" HLEIG_FRONTEND_EXPORT bool hleig_portable_title_read_room_hud(HleigWindowsRoomHud* out) {
  if (!out || hosted_phase.load() != HostedPhase::kRunning || !std::getenv("HLEIG_ROOM_MODE")) {
    return false;
  }
  const auto hud = ds_ignition::room::ReadRoomHud();
  *out = {static_cast<uint32_t>(hud.state), static_cast<uint32_t>(hud.pause.phase),
          hud.pause.frame, hud.pause.remaining_ms, hud.rtt_us};
  return true;
}

extern "C" HLEIG_FRONTEND_EXPORT bool hleig_portable_title_read_mp1_state_v1(HleigMp1RoomStateV1* out) {
  return out && hosted_phase.load() == HostedPhase::kRunning &&
         ds_ignition::room::ReadMp1RoomState(*out);
}

extern "C" HLEIG_FRONTEND_EXPORT bool hleig_portable_title_read_mp1_visual_state_v1(
    HleigMp1RoomVisualStateV1* out) {
  return out && hosted_phase.load() == HostedPhase::kRunning &&
         ds_ignition::room::ReadMp1RoomVisualState(*out);
}
#endif

extern "C" HLEIG_FRONTEND_EXPORT uint32_t hleig_hosted_campaign_read_frontend(
    HleigCampaignFrontendScript* rows, uint32_t capacity) {
  if (!rows || capacity < kHleigCampaignFrontendCapacity) return 0;
  const std::lock_guard lock(hosted_frontend_mutex);
  auto* memory = hosted_frontend_available ? REX_GUEST_MEMORY() : nullptr;
  if (!memory) return 0;
  if (story_clock_accelerated.load() && !StoryClockRequested()) SetStoryClock(false);
  const auto word = [memory](uint32_t address) -> uint32_t {
    const auto value = memory->Load<rex::be_u32>(address);
    return value ? static_cast<uint32_t>(*value) : 0;
  };
  uint32_t written = 0;
  for (unsigned slot = 0; slot < kHleigCampaignFrontendCapacity; ++slot) {
    const uint32_t machine = 0x830807C8 + slot * 0x4C;
    if (word(machine) != 0x82000B88) continue;
    const uint32_t pc = word(machine + 4);
    const uint32_t image = word(machine + 8);
    const uint32_t name = word(machine + 28);
    if (!image || pc < image || pc >= name || name - image > 0x10000) continue;
    const auto path = memory->ReadString(name, 96);
    if (!path) continue;
    std::string_view script = *path;
    const auto slash = script.find_last_of("/\\");
    if (slash != std::string_view::npos) script.remove_prefix(slash + 1);
    if ((!script.ends_with(".smos") && !script.ends_with(".smoh")) || script.size() >= sizeof(rows[0].name))
      continue;
    // Reject a slot that was reclaimed while reading its script name.
    if (image != word(machine + 8) || name != word(machine + 28)) continue;
    auto& row = rows[written++];
    row = {};
    std::memcpy(row.name, script.data(), script.size());
    row.instruction = pc - image;
    const auto locals = word(machine + 12);
    row.local_selection = locals ? word(locals + 12) : 0;
  }
  return written;
}

#undef HLEIG_FRONTEND_EXPORT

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
    JNIEnv* env, jclass plugin, jstring game_path, jstring user_path, jstring cache_path,
    jboolean installed_title) {
  const bool room_requested = std::getenv("HLEIG_ROOM_MODE") != nullptr;
  if (room_requested && !ds_ignition::room::BindHostedRoomFrameTransport(env, plugin)) {
    return -1;
  }
  const int result = RunHostedTitle(ReadJavaPath(env, game_path), ReadJavaPath(env, user_path),
                                   ReadJavaPath(env, cache_path), installed_title == JNI_TRUE);
  if (room_requested) ds_ignition::room::ClearHostedRoomFrameTransport();
  return result;
}

extern "C" JNIEXPORT void JNICALL
Java_com_hleig_godot_client_HostedTitlePlugin_nativeStop(JNIEnv*, jclass) {
  StopHostedTitle();
}

extern "C" JNIEXPORT jint JNICALL
Java_com_hleig_godot_client_HostedTitlePlugin_nativePhase(JNIEnv*, jclass) {
  return static_cast<int>(hosted_phase.load());
}

namespace {
std::array<jint, 13> Mp1RoomControlValues(const HleigMp1RoomStateV1& state) {
  return {
      state.frame, static_cast<jint>(state.local_seat), static_cast<jint>(state.active_seat),
      state.tool_counts[0][0], state.tool_counts[0][1], state.tool_counts[0][2],
      state.tool_counts[1][0], state.tool_counts[1][1], state.tool_counts[1][2],
      state.cursor_columns[0], state.cursor_rows[0], state.cursor_columns[1], state.cursor_rows[1],
  };
}

jintArray MakeMp1RoomArray(JNIEnv* env, const std::span<const jint> values) {
  const auto count = static_cast<jsize>(values.size());
  const auto result = env->NewIntArray(count);
  if (result) env->SetIntArrayRegion(result, 0, count, values.data());
  return result;
}
}  // namespace

extern "C" JNIEXPORT jintArray JNICALL
Java_com_hleig_godot_client_HostedTitlePlugin_nativeReadHardwareRoomState(JNIEnv* env, jclass) {
  HleigMp1RoomStateV1 state{};
  if (hosted_phase.load() != HostedPhase::kRunning || hosted_stop_requested.load() ||
      !ds_ignition::room::ReadMp1RoomState(state)) return nullptr;
  return MakeMp1RoomArray(env, Mp1RoomControlValues(state));
}

extern "C" JNIEXPORT jintArray JNICALL
Java_com_hleig_godot_client_HostedTitlePlugin_nativeReadHardwareRoomVisualState(JNIEnv* env, jclass) {
  HleigMp1RoomVisualStateV1 visual{};
  if (hosted_phase.load() != HostedPhase::kRunning || hosted_stop_requested.load() ||
      !ds_ignition::room::ReadMp1RoomVisualState(visual)) return nullptr;
  const auto controls = Mp1RoomControlValues(visual.room);
  std::array<jint, 13 + HleigMp1RoomVisualStateV1::kColumns * HleigMp1RoomVisualStateV1::kRows> values{};
  const auto angles = std::ranges::copy(controls, values.begin()).out;
  std::ranges::transform(visual.mirror_angles, angles, [](std::uint32_t angle) {
    return std::bit_cast<jint>(angle);
  });
  return MakeMp1RoomArray(env, values);
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_hleig_godot_client_HostedTitlePlugin_nativeQueueStoryReload(
    JNIEnv* env, jclass, jstring user_path) {
  const std::filesystem::path profile(ReadJavaPath(env, user_path));
  std::error_code error;
  if (!std::filesystem::is_directory(profile, error) || error) return JNI_FALSE;
  const std::lock_guard lock(hosted_story_mutex);
  return QueueStoryReload(profile) ? JNI_TRUE : JNI_FALSE;
}

extern "C" JNIEXPORT void JNICALL
Java_com_hleig_godot_client_HostedTitlePlugin_nativeSetButtons(JNIEnv*, jclass, jint buttons) {
  SetHostedButtons(static_cast<uint32_t>(buttons));
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_hleig_godot_client_HostedTitlePlugin_nativeSetPadState(
    JNIEnv*, jclass, jint buttons, jint left_x, jint left_y, jint right_trigger, jint left_trigger) {
  if (buttons < 0 || buttons > 0xffff || left_x < -32768 || left_x > 32767 ||
      left_y < -32768 || left_y > 32767 || right_trigger < 0 || right_trigger > 255 ||
      left_trigger < 0 || left_trigger > 255) {
    return JNI_FALSE;
  }
  return SetHostedInputState(static_cast<uint16_t>(buttons), static_cast<int16_t>(left_x),
                             static_cast<int16_t>(left_y), static_cast<uint8_t>(right_trigger),
                             static_cast<uint8_t>(left_trigger))
             ? JNI_TRUE : JNI_FALSE;
}

extern "C" JNIEXPORT jboolean JNICALL
Java_com_hleig_godot_client_HostedTitlePlugin_nativeRequestCampaignPuzzleSkip(
    JNIEnv* env, jclass, jstring course) {
  if (!course || hosted_phase.load() != HostedPhase::kRunning || hosted_stop_requested.load()) {
    return JNI_FALSE;
  }
  const char* path = env->GetStringUTFChars(course, nullptr);
  if (!path) return JNI_FALSE;
  const bool accepted = ds_ignition::room::RequestCampaignPuzzleSkip(path);
  env->ReleaseStringUTFChars(course, path);
  return accepted ? JNI_TRUE : JNI_FALSE;
}

extern "C" JNIEXPORT void JNICALL
Java_com_hleig_godot_client_HostedTitlePlugin_nativeSetLeftStick(JNIEnv*, jclass, jint x, jint y) {
  SetHostedLeftStick(x, y);
}
#elif REX_PLATFORM_WIN32
extern "C" __declspec(dllexport) int hleig_hosted_title_queue_story_reload(int ending) {
  const std::lock_guard lock(hosted_story_mutex);
  auto staged = hosted_profile_link;
  staged += L".next";
  if (!IsStoryProfileLink(staged) || !QueueStoryReload(std::move(staged))) return 0;
  _putenv_s("HLEIG_CAMPAIGN_PLAY_ENDING", ending ? "1" : "");
  return 1;
}

namespace {
bool HexTicketPart(std::string_view value, size_t size) {
  if (value.size() != size) return false;
  for (const char c : value) {
    if ((c < '0' || c > '9') && (c < 'a' || c > 'f') && (c < 'A' || c > 'F')) return false;
  }
  return true;
}

bool ValidRoomTicket(const HleigWindowsRoomTicket& ticket) {
  if (!ticket.origin || !ticket.token || !ticket.room || !ticket.key ||
      ticket.round < 1 || ticket.round > 0x7fffffff || (ticket.seat != 1 && ticket.seat != 2)) {
    return false;
  }
  const std::string_view origin = ticket.origin;
  const std::string_view token = ticket.token;
  if (origin.size() > 512 || (!origin.starts_with("http://") && !origin.starts_with("https://")) ||
      token.size() > 2048 || !HexTicketPart(ticket.room, 32) || !HexTicketPart(ticket.key, 64)) {
    return false;
  }
  for (const unsigned char ch : token) {
    if (ch < 33 || ch > 126) return false;
  }
  return true;
}

class ScopedWindowsRoom {
 public:
  ~ScopedWindowsRoom() {
    if (active_) {
      windows_room_active.store(false, std::memory_order_release);
      windows_room_ticket = false;
    }
    while (used_ != 0) {
      const auto& entry = previous_[--used_];
      _putenv_s(entry.first, entry.second.c_str());
    }
  }

  bool Begin(const HleigWindowsRoomTicket& ticket) {
    const std::array<std::pair<const char*, std::string>, 8> fields{{
      {"HLEIG_ROOM_MODE", "hardware-crack"}, {"HLEIG_ROOM_LEVEL", "1"},
      {"HLEIG_ROOM_ORIGIN", ticket.origin}, {"HLEIG_ROOM_TOKEN", ticket.token},
      {"HLEIG_ROOM_ID", ticket.room}, {"HLEIG_ROOM_KEY", ticket.key},
      {"HLEIG_ROOM_ROUND", std::to_string(ticket.round)}, {"HLEIG_ROOM_SEAT", std::to_string(ticket.seat)},
    }};
    for (const auto& [name, value] : fields) {
      const char* previous = std::getenv(name);
      previous_[used_++] = {name, previous ? previous : ""};
      if (_putenv_s(name, value.c_str()) != 0) return false;
    }
    active_ = true;
    windows_room_ticket = true;
    windows_room_active.store(true, std::memory_order_release);
    return true;
  }

 private:
  std::array<std::pair<const char*, std::string>, 8> previous_{};
  size_t used_ = 0;
  bool active_ = false;
};
}  // namespace

extern "C" __declspec(dllexport) int hleig_hosted_title_run_room(
    const char* game, const char* user, const char* cache, const HleigWindowsRoomTicket* ticket) {
  if (!game || !user || !cache || !ticket || !ValidRoomTicket(*ticket) ||
      hosted_phase.load() != HostedPhase::kIdle) return -1;
  ScopedWindowsRoom room;
  if (!room.Begin(*ticket)) return -1;
  return RunHostedTitle(game, user, cache, true);
}

extern "C" __declspec(dllexport) bool hleig_hosted_campaign_skip(const char* course, bool request) {
  if (!course || hosted_phase != HostedPhase::kRunning || windows_room_active) return false;
  return request ? ds_ignition::room::RequestCampaignPuzzleSkip(course)
                  : ds_ignition::room::CampaignPuzzleSkipAvailable(course);
}

extern "C" __declspec(dllexport) bool hleig_hosted_room_read_hud(HleigWindowsRoomHud* out) {
  if (!out || !windows_room_active.load(std::memory_order_acquire)) return false;
  const auto hud = ds_ignition::room::ReadRoomHud();
  *out = {static_cast<uint32_t>(hud.state), static_cast<uint32_t>(hud.pause.phase),
          hud.pause.frame, hud.pause.remaining_ms, hud.rtt_us};
  return true;
}

extern "C" __declspec(dllexport) bool hleig_hosted_room_read_mp1_state_v1(HleigMp1RoomStateV1* out) {
  return out && windows_room_active.load(std::memory_order_acquire) &&
         ds_ignition::room::ReadMp1RoomState(*out);
}

extern "C" __declspec(dllexport) bool hleig_hosted_room_read_mp1_visual_state_v1(
    HleigMp1RoomVisualStateV1* out) {
  return out && windows_room_active.load(std::memory_order_acquire) &&
         ds_ignition::room::ReadMp1RoomVisualState(*out);
}

extern "C" __declspec(dllexport) int hleig_hosted_title_run(
    const char* game, const char* user, const char* cache, int installed_title) {
  if (!game || !user || !cache) return -1;
  return RunHostedTitle(game, user, cache, installed_title != 0);
}

extern "C" __declspec(dllexport) int hleig_hosted_campaign_run(
    const char* game, const char* user, const char* cache, uintptr_t godot_window) {
  if (!game || !user || !cache || !godot_window) return -1;
  return RunHostedTitle(game, user, cache, true, godot_window);
}

extern "C" __declspec(dllexport) HWND hleig_hosted_campaign_surface() {
  return windows_campaign_surface.load(std::memory_order_acquire);
}

extern "C" __declspec(dllexport) void hleig_hosted_title_stop() { StopHostedTitle(); }

extern "C" __declspec(dllexport) int hleig_hosted_title_phase() {
  return static_cast<int>(hosted_phase.load());
}

extern "C" __declspec(dllexport) void hleig_hosted_title_set_buttons(uint32_t buttons) {
  SetHostedButtons(buttons);
}

extern "C" __declspec(dllexport) bool hleig_hosted_title_set_campaign_pad_v1(
    uint16_t buttons, int16_t left_x, int16_t left_y, uint8_t right_trigger, uint8_t left_trigger) {
  return SetHostedInputState(buttons, left_x, left_y, right_trigger, left_trigger);
}

extern "C" __declspec(dllexport) bool hleig_hosted_title_set_system_override_pad(
    uint16_t buttons, int16_t left_x, int16_t left_y, uint8_t right_trigger) {
  return SetHostedInputState(buttons, left_x, left_y, right_trigger);
}

extern "C" __declspec(dllexport) void hleig_hosted_title_set_left_stick(int32_t x, int32_t y) {
  SetHostedLeftStick(x, y);
}
#endif
#endif

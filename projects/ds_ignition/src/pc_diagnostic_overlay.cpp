#include "pc_diagnostic_overlay.h"

#if REX_PLATFORM_WIN32

#include "pc_frame_timeline.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <cinttypes>
#include <cstdio>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>

#include <imgui.h>

#include <rex/platform/perf.h>
#include <rex/title.h>
#include <rex/ui/style.h>

#include <dxgi1_6.h>
#include <psapi.h>
#include <windows.h>

namespace ds_ignition::pc_diag {
namespace {

using Clock = std::chrono::steady_clock;

constexpr auto kPlatformMetricRefresh = std::chrono::milliseconds(500);
constexpr std::size_t kPlotSamples = 120;

struct RuntimeLinks {
  rex::ui::IUISystem *ui = nullptr;
  rex::gpu::IGraphicsSystem *graphics = nullptr;
  std::size_t sample_capacity = 600;
};

RuntimeLinks g_runtime_links;

struct PlatformMetrics {
  std::uint64_t process_working_set_mb = 0;
  std::uint64_t process_private_mb = 0;
  std::optional<std::uint64_t> gpu_local_usage_mb;
  std::optional<std::uint64_t> gpu_local_budget_mb;
};

std::uint64_t BytesToMb(std::uint64_t bytes) {
  return (bytes + (std::uint64_t{1} << 20) - 1) >> 20;
}

IDXGIAdapter3 *AcquireGpuMemoryAdapter() {
  IDXGIFactory1 *factory1 = nullptr;
  if (FAILED(CreateDXGIFactory1(IID_PPV_ARGS(&factory1))) || factory1 == nullptr) {
    return nullptr;
  }

  IDXGIFactory6 *factory6 = nullptr;
  factory1->QueryInterface(IID_PPV_ARGS(&factory6));

  IDXGIAdapter1 *adapter = nullptr;
  IDXGIAdapter3 *adapter3 = nullptr;
  HRESULT enum_result = E_FAIL;
  if (factory6 != nullptr) {
    enum_result = factory6->EnumAdapterByGpuPreference(0, DXGI_GPU_PREFERENCE_HIGH_PERFORMANCE,
                                                       IID_PPV_ARGS(&adapter));
  }
  if (FAILED(enum_result)) {
    enum_result = factory1->EnumAdapters1(0, &adapter);
  }
  if (SUCCEEDED(enum_result) && adapter != nullptr) {
    adapter->QueryInterface(IID_PPV_ARGS(&adapter3));
    adapter->Release();
  }
  if (factory6 != nullptr) {
    factory6->Release();
  }
  factory1->Release();
  return adapter3;
}

void ReadGpuMemory(IDXGIAdapter3 *adapter3, PlatformMetrics &metrics) {
  if (adapter3 == nullptr) {
    return;
  }
  DXGI_QUERY_VIDEO_MEMORY_INFO memory_info{};
  if (SUCCEEDED(adapter3->QueryVideoMemoryInfo(0, DXGI_MEMORY_SEGMENT_GROUP_LOCAL, &memory_info))) {
    metrics.gpu_local_usage_mb = BytesToMb(memory_info.CurrentUsage);
    metrics.gpu_local_budget_mb = BytesToMb(memory_info.Budget);
  }
}

PlatformMetrics ReadPlatformMetrics(IDXGIAdapter3 *gpu_memory_adapter) {
  PlatformMetrics metrics;
  PROCESS_MEMORY_COUNTERS_EX counters{};
  counters.cb = sizeof(counters);
  if (GetProcessMemoryInfo(GetCurrentProcess(),
                           reinterpret_cast<PROCESS_MEMORY_COUNTERS *>(&counters),
                           sizeof(counters))) {
    metrics.process_working_set_mb = BytesToMb(counters.WorkingSetSize);
    metrics.process_private_mb = BytesToMb(counters.PrivateUsage);
  }
  ReadGpuMemory(gpu_memory_adapter, metrics);
  return metrics;
}

std::optional<double> SnapshotPerfCounterUs(std::string_view name) {
#ifdef REXGLUE_ENABLE_PERF_COUNTERS
  const auto counter = rex::platform::FindCounter(name);
  if (!counter) {
    return std::nullopt;
  }
  return static_cast<double>(rex::platform::GetSnapshotCounter(*counter)) / 1000.0;
#else
  (void)name;
  return std::nullopt;
#endif
}

class DiagnosticOverlay final : public rex::ui::DialogBase {
 public:
  DiagnosticOverlay(rex::ui::IUISystem &ui, rex::gpu::IGraphicsSystem &graphics,
                    std::size_t sample_capacity)
      : ui_(ui),
        graphics_(graphics),
        timeline_(sample_capacity),
        gpu_memory_adapter_(AcquireGpuMemoryAdapter()),
        last_platform_refresh_(Clock::now() - kPlatformMetricRefresh) {
    plot_history_.fill(0.0f);
    last_observation_ = Clock::now();
    last_frame_count_ = graphics_.GetFrameStats().frame_count;
  }

  ~DiagnosticOverlay() override {
    if (gpu_memory_adapter_ != nullptr) {
      gpu_memory_adapter_->Release();
    }
  }

  bool Draw(ImGuiIO &) override {
    ObserveFrameIntervals();
    RefreshPlatformMetrics(false);

    const rex::gpu::FrameStats frame_stats = graphics_.GetFrameStats();
    const FrameIntervalStats intervals = timeline_.Snapshot();
    const rex::VideoMode video_mode = ui_.GetVideoMode();
    const rex::gpu::GraphicsSettings &graphics_settings = graphics_.GetSettings();
    const std::uint32_t draw_width =
        video_mode.width *
        static_cast<std::uint32_t>(std::max(1, graphics_settings.resolution_scale_x.Get()));
    const std::uint32_t draw_height =
        video_mode.height *
        static_cast<std::uint32_t>(std::max(1, graphics_settings.resolution_scale_y.Get()));
    const auto window_size = ReadWindowSize();
    const std::optional<double> present_cpu_ms = SnapshotPerfCounterUs("present_cpu_us");
    const std::optional<double> present_gpu_ms = SnapshotPerfCounterUs("present_gpu_us");
    const std::optional<std::int64_t> draw_calls = SnapshotPerfCounter("draw_calls");
    const std::optional<std::int64_t> vertices = SnapshotPerfCounter("vertices_processed");

    ImGui::SetNextWindowPos(ImVec2(12.0f, 12.0f), ImGuiCond_FirstUseEver);
    ImGui::SetNextWindowSize(ImVec2(440.0f, 286.0f), ImGuiCond_FirstUseEver);
    ImGui::SetNextWindowBgAlpha(ui_.GetStyle().metrics.window_alpha.hud);
    constexpr ImGuiWindowFlags kFlags =
        ImGuiWindowFlags_NoCollapse | ImGuiWindowFlags_NoResize | ImGuiWindowFlags_NoSavedSettings;
    if (ImGui::Begin("HLEIG PC Diagnostics##overlay", nullptr, kFlags)) {
      ImGui::Text("Driver: %s  |  Title refresh: %.1f Hz", graphics_.GetDriverName().c_str(),
                  video_mode.refresh_rate);
      if (window_size) {
        ImGui::Text("Resolution: title %ux%u | draw %ux%u | window %ux%u", video_mode.width,
                    video_mode.height, draw_width, draw_height, window_size->first,
                    window_size->second);
      } else {
        ImGui::Text("Resolution: title %ux%u | draw %ux%u | window N/A", video_mode.width,
                    video_mode.height, draw_width, draw_height);
      }

      const double timeline_fps = intervals.avg_ms > 0.0 ? 1000.0 / intervals.avg_ms : 0.0;
      ImGui::Text("FPS: %.1f  |  1s guest: %.1f  |  frame avg: %.2f ms", timeline_fps,
                  frame_stats.fps, frame_stats.frame_time_ms);
      ImGui::Text("Intervals ms: min %.2f  avg %.2f  p95 %.2f  max %.2f  n=%" PRIu64,
                  intervals.min_ms, intervals.avg_ms, intervals.p95_ms, intervals.max_ms,
                  static_cast<std::uint64_t>(intervals.sample_count));
      ImGui::PlotLines("##frame_interval", plot_history_.data(),
                       static_cast<int>(plot_history_.size()),
                       static_cast<int>(plot_history_index_), "Frame interval (ms)", 0.0f, 50.0f,
                       ImVec2(416.0f, 42.0f));

      ImGui::Separator();
      ImGui::Text("Present CPU: %s  |  Present GPU: %s", FormatMs(present_cpu_ms).c_str(),
                  FormatMs(present_gpu_ms).c_str());
      ImGui::Text("Draws: %s  |  Vertices: %s", FormatCount(draw_calls).c_str(),
                  FormatCount(vertices).c_str());
      ImGui::Text("Process mem: %" PRIu64 " MB  |  private: %" PRIu64 " MB",
                  platform_metrics_.process_working_set_mb, platform_metrics_.process_private_mb);
      if (platform_metrics_.gpu_local_usage_mb && platform_metrics_.gpu_local_budget_mb) {
        ImGui::Text("VRAM local: %" PRIu64 " / %" PRIu64 " MB",
                    *platform_metrics_.gpu_local_usage_mb, *platform_metrics_.gpu_local_budget_mb);
      } else {
        ImGui::TextUnformatted("VRAM local: N/A");
      }
      ImGui::Text("Title frames: %" PRIu64 "  |  interval samples: %zu", frame_stats.frame_count,
                  timeline_.size());
    }
    ImGui::End();
    return true;
  }

  void OnShow() override {
    timeline_.Reset();
    plot_history_.fill(0.0f);
    plot_history_index_ = 0;
    last_observation_ = Clock::now();
    last_frame_count_ = graphics_.GetFrameStats().frame_count;
    last_platform_refresh_ = Clock::now() - kPlatformMetricRefresh;
  }

 private:
  void ObserveFrameIntervals() {
    const Clock::time_point now = Clock::now();
    const std::uint64_t frame_count = graphics_.GetFrameStats().frame_count;
    if (frame_count < last_frame_count_) {
      timeline_.Reset();
      last_frame_count_ = frame_count;
      last_observation_ = now;
      return;
    }
    const std::uint64_t elapsed_frames = frame_count - last_frame_count_;
    if (elapsed_frames == 0) {
      return;
    }

    const double elapsed_ms =
        std::chrono::duration<double, std::milli>(now - last_observation_).count();
    const double interval_ms = elapsed_ms / static_cast<double>(elapsed_frames);
    const std::size_t samples_to_add = std::min<std::size_t>(elapsed_frames, timeline_.capacity());
    for (std::size_t i = 0; i < samples_to_add; ++i) {
      timeline_.AddFrameIntervalMs(interval_ms);
    }
    plot_history_[plot_history_index_] = static_cast<float>(interval_ms);
    plot_history_index_ = (plot_history_index_ + 1) % plot_history_.size();
    last_frame_count_ = frame_count;
    last_observation_ = now;
  }

  void RefreshPlatformMetrics(bool force) {
    const Clock::time_point now = Clock::now();
    if (!force && now - last_platform_refresh_ < kPlatformMetricRefresh) {
      return;
    }
    platform_metrics_ = ReadPlatformMetrics(gpu_memory_adapter_);
    last_platform_refresh_ = now;
  }

  [[nodiscard]] std::optional<std::pair<std::uint32_t, std::uint32_t>> ReadWindowSize() const {
    const rex::Result<rex::NativeWindow> native_window = ui_.GetNativeWindow();
    if (!native_window || native_window->type != rex::NativeWindow::Type::kWin32 ||
        native_window->window == nullptr) {
      return std::nullopt;
    }
    RECT client_rect{};
    if (!GetClientRect(static_cast<HWND>(native_window->window), &client_rect)) {
      return std::nullopt;
    }
    return std::make_pair(static_cast<std::uint32_t>(client_rect.right - client_rect.left),
                          static_cast<std::uint32_t>(client_rect.bottom - client_rect.top));
  }

  static std::optional<std::int64_t> SnapshotPerfCounter(std::string_view name) {
#ifdef REXGLUE_ENABLE_PERF_COUNTERS
    const auto counter = rex::platform::FindCounter(name);
    if (!counter) {
      return std::nullopt;
    }
    return rex::platform::GetSnapshotCounter(*counter);
#else
    (void)name;
    return std::nullopt;
#endif
  }

  static std::string FormatMs(const std::optional<double> &value) {
    if (!value) {
      return "N/A";
    }
    std::array<char, 32> text{};
    std::snprintf(text.data(), text.size(), "%.3f ms", *value);
    return text.data();
  }

  static std::string FormatCount(const std::optional<std::int64_t> &value) {
    if (!value) {
      return "N/A";
    }
    return std::to_string(*value);
  }

  rex::ui::IUISystem &ui_;
  rex::gpu::IGraphicsSystem &graphics_;
  FrameTimeline timeline_;
  IDXGIAdapter3 *gpu_memory_adapter_ = nullptr;
  std::array<float, kPlotSamples> plot_history_{};
  std::size_t plot_history_index_ = 0;
  std::uint64_t last_frame_count_ = 0;
  Clock::time_point last_observation_{};
  Clock::time_point last_platform_refresh_{};
  PlatformMetrics platform_metrics_{};
};

std::unique_ptr<rex::ui::IDialog> CreateOverlay(rex::ui::IUISystem &) {
  if (g_runtime_links.ui == nullptr || g_runtime_links.graphics == nullptr) {
    return nullptr;
  }
  return std::make_unique<DiagnosticOverlay>(*g_runtime_links.ui, *g_runtime_links.graphics,
                                             g_runtime_links.sample_capacity);
}

}  // namespace

rex::Result<void> InstallPcDiagnosticOverlay(rex::ui::IUISystem &ui,
                                             rex::gpu::IGraphicsSystem &graphics,
                                             const Settings &settings) {
  g_runtime_links.ui = &ui;
  g_runtime_links.graphics = &graphics;
  g_runtime_links.sample_capacity =
      static_cast<std::size_t>(std::clamp(settings.sample_frames.Get(), 60, 6000));

  constexpr std::array<rex::ui::OverlayConfig, 1> kOverlays = {
      rex::ui::OverlayConfig{
          .name = "pc_diagnostics",
          .default_key = {rex::VirtualKey::kF10, rex::KeyModifiers::kNone},
          .create = &CreateOverlay,
      },
  };
  rex::Result<void> result = ui.AddOverlays(kOverlays);
  g_runtime_links = {};
  if (!result) {
    return result;
  }
  ui.ShowOverlay("pc_diagnostics", true);
  return rex::Ok();
}

}  // namespace ds_ignition::pc_diag

#endif

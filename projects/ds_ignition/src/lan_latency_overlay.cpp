#include "lan_latency_overlay.h"

#include "lan_latency.h"
#include "room_frame_link.h"

#include <array>
#include <cstdio>
#include <memory>
#include <optional>

#include <imgui.h>

#include <rex/logging/log_category.h>

namespace ds_ignition::lan {
namespace {

class LatencyOverlay final : public rex::ui::DialogBase {
 public:
  LatencyOverlay(const Settings& settings, ImFont* font)
      : room_(room::RoomHudRequested()), font_(font) {
    if (!room_) {
      probe_.emplace(settings.bind_address.Get(), static_cast<uint16_t>(settings.port.Get()),
                     settings.peer.Get(), static_cast<uint16_t>(settings.peer_port.Get()));
    }
  }

  bool Draw(ImGuiIO& io) override {
    if (io.DisplaySize.x <= 0 || io.DisplaySize.y <= 0) {
      return true;
    }
    const auto room_sample = room_ ? room::ReadRoomHud() : room::HudSample{};
    const auto sample = Sample(room_sample);
    if (sample.state != previous_state_) {
      REXUI_INFO("HLEIG LAN overlay state={} window={}x{}",
                  static_cast<int>(sample.state), io.DisplaySize.x, io.DisplaySize.y);
      previous_state_ = sample.state;
    }
    const bool chinese = font_ != nullptr;
    const char* label = chinese ? "正在连接…" : room_ ? "Room | Connecting" : "LAN | Connecting";
    ImU32 color = IM_COL32(231, 226, 207, 255);
    char measurement[48];
    switch (sample.state) {
      case LinkState::kConnected:
        std::snprintf(measurement, sizeof(measurement), chinese ? "%s延迟 %.1f 毫秒" : "%s RTT  %.1f ms",
                      chinese ? (room_ ? "联机" : "局域网") : (room_ ? "Room" : "LAN"),
                      static_cast<double>(sample.rtt.count()) / 1000.0);
        label = measurement;
        color = IM_COL32(175, 243, 205, 255);
        break;
      case LinkState::kTimedOut:
        label = chinese ? (room_ ? "正在重新连接…" : "局域网未响应")
                        : (room_ ? "Room | Reconnecting" : "LAN | No reply");
        color = IM_COL32(255, 197, 132, 255);
        break;
      case LinkState::kUnavailable:
        label = chinese ? "连接暂不可用" : room_ ? "Room | Unavailable" : "LAN | Unavailable";
        color = IM_COL32(255, 197, 132, 255);
        break;
      case LinkState::kFinished:
        label = chinese ? "对局已结束" : "Room | Finished";
        color = IM_COL32(175, 243, 205, 255);
        break;
      case LinkState::kMeasuring:
        label = chinese ? "正在测量延迟…" : "Room | Measuring RTT";
        break;
      case LinkState::kConnecting:
        break;
    }
    if (room_ && sample.state == LinkState::kConnected) {
      const auto& pause = room_sample.pause;
      switch (pause.phase) {
        case room::PausePhase::Pausing:
          label = pause.recovering ? (chinese ? "正在同步重连…" : "Room | Resynchronizing")
                                   : (chinese ? "正在同步暂停…" : "Room | Pausing");
          break;
        case room::PausePhase::Paused:
          label = chinese ? "已暂停，按 START 继续" : "Room | Paused - Start to resume";
          break;
        case room::PausePhase::Resuming:
          label = pause.recovering ? (chinese ? "等待重连确认…" : "Room | Waiting for reconnect")
                                   : (chinese ? "等待双方确认…" : "Room | Waiting for both players");
          if (pause.remaining_ms > 0) {
            std::snprintf(measurement, sizeof(measurement),
                          chinese ? "%d 秒后继续" : "Room | Resuming in %d",
                          (pause.remaining_ms + 999) / 1000);
            label = measurement;
          }
          break;
        case room::PausePhase::Synchronizing:
          label = chinese ? "正在同步恢复…" : "Room | Synchronizing resume";
          break;
        default:
          break;
      }
    }
    constexpr float inset = 12.0f;
    constexpr ImVec2 padding(8.0f, 5.0f);
    constexpr auto flags = ImGuiWindowFlags_NoDecoration | ImGuiWindowFlags_NoInputs |
                           ImGuiWindowFlags_NoFocusOnAppearing | ImGuiWindowFlags_NoSavedSettings;
    if (font_) ImGui::PushFont(font_, 16.0f);
    // The label can grow as soon as a measurement or countdown replaces the previous status.
    const ImVec2 text_size = ImGui::CalcTextSize(label);
    ImGui::SetNextWindowSize(
        ImVec2(text_size.x + 2.0f * padding.x, text_size.y + 2.0f * padding.y));
    ImGui::SetNextWindowPos(ImVec2(io.DisplaySize.x - inset, inset), ImGuiCond_Always, ImVec2(1, 0));
    ImGui::SetNextWindowBgAlpha(0.9f);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, padding);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowRounding, 4.0f);
    if (ImGui::Begin("##lan_latency", nullptr, flags)) {
      ImGui::PushStyleColor(ImGuiCol_Text, color);
      ImGui::TextUnformatted(label);
      ImGui::PopStyleColor();
    }
    ImGui::End();
    ImGui::PopStyleVar(2);
    if (font_) ImGui::PopFont();
    return true;
  }

 private:
  LatencySample Sample(const room::HudSample& sample) const {
    if (probe_) return probe_->Read();
    switch (sample.state) {
      case room::HudSample::State::Connected:
        return {LinkState::kConnected, std::chrono::microseconds(sample.rtt_us)};
      case room::HudSample::State::TimedOut:
        return {LinkState::kTimedOut, {}};
      case room::HudSample::State::Unavailable:
        return {LinkState::kUnavailable, {}};
      case room::HudSample::State::Finished:
        return {LinkState::kFinished, std::chrono::microseconds(sample.rtt_us)};
      case room::HudSample::State::Measuring:
        return {LinkState::kMeasuring, {}};
      default:
        return {};
    }
  }

  const bool room_;
  ImFont* const font_;
  std::optional<LatencyProbe> probe_;
  LinkState previous_state_ = LinkState::kUnavailable;
};

// AddOverlays invokes the factory while registering, on the initialization thread.
thread_local const Settings* creating_settings = nullptr;

std::unique_ptr<rex::ui::IDialog> Create(rex::ui::IUISystem& ui) {
  if (!creating_settings) return nullptr;
  ImFont* font = nullptr;
  const auto path = creating_settings->chinese_font.Get();
  if (!path.empty()) {
    ImFontConfig config;
    config.Flags |= ImFontFlags_NoLoadError;
    font = ui.GetFonts().AddFontFromFileTTF(path.c_str(), 16.0f, &config);
    if (font) {
      REXUI_INFO("HLEIG LAN overlay uses Simplified Chinese");
    } else {
      REXUI_WARN("Could not load the Simplified Chinese in-game status font");
    }
  }
  return std::make_unique<LatencyOverlay>(*creating_settings, font);
}

}  // namespace

rex::Result<void> InstallLatencyOverlay(rex::ui::IUISystem& ui, const Settings& settings) {
  if (settings.peer.Get().empty() && !room::RoomHudRequested()) {
    return rex::Ok();
  }
  constexpr std::array<rex::ui::OverlayConfig, 1> overlays = {
      rex::ui::OverlayConfig{.name = "lan_latency",
                             .default_key = {rex::VirtualKey::kNone, rex::KeyModifiers::kNone},
                             .create = &Create},
  };
  creating_settings = &settings;
  auto result = ui.AddOverlays(overlays);
  creating_settings = nullptr;
  if (result) {
    ui.ShowOverlay("lan_latency", true);
    REXUI_INFO("HLEIG LAN latency overlay enabled");
  }
  return result;
}

}  // namespace ds_ignition::lan

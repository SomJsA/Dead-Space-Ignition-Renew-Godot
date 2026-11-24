#pragma once

#include "room_mode.h"

#include <array>
#include <cstdint>
#include <memory>
#include <optional>

namespace ds_ignition::room {

using Pad = std::array<std::uint8_t, 12>;
using PadSampler = std::optional<Pad> (*)();

struct Frame {
  std::array<Pad, 2> pads;
  // Each two-bit value describes a slot's old-engine tailwind check.
  // 0 means it was not evaluated, 1 means false, 2 means true.
  std::uint8_t draft = 0;
};

enum class FramePoll { Waiting, Ready, Interrupted };

struct Telemetry {
  int error = 0;
  std::uint64_t io_calls = 0;
  std::uint64_t last_rtt_us = 0;
};

enum class PausePhase { Idle, Pausing, Paused, Resuming, Synchronizing, Failed };

struct PauseStatus {
  PausePhase phase = PausePhase::Idle;
  int frame = -1;
  int remaining_ms = 0;
  bool recovering = false;
};

struct HudSample {
  enum class State { Connecting, Connected, TimedOut, Unavailable, Finished, Measuring };
  State state = State::Connecting;
  std::uint64_t rtt_us = 0;
  PauseStatus pause;
};

enum class LoadingState { Idle, Waiting, Ready, Failed };

bool RoomHudRequested();
HudSample ReadRoomHud();

class FrameLink {
 public:
  // The launcher supplies a one-round ticket in the process environment.
  static std::unique_ptr<FrameLink> FromEnvironment(RoomMode mode = RoomMode::TraceRoute,
                                                    PadSampler sampler = nullptr);
  ~FrameLink();
  int Seat() const;
  bool UsesInputBuffer() const;
  // Report the mode and level observed in the title, together with a digest
  // of the original simulation state. The caller can keep drawing while waiting.
  bool BeginLoading(int level, const std::array<std::uint8_t, 32>& state);
  LoadingState ReadLoading() const;
  // Called on the simulation thread. The network worker services the
  // request while rendering remains independently scheduled.
  std::optional<Frame> WaitForFrame(int frame, const Pad& local,
                                   std::uint8_t preceding_host_draft, bool pause = false);
  // Buffered rooms can keep the title thread drawing during the same exchange.
  bool RequestBufferedFrame(int frame, std::uint8_t preceding_host_draft, bool pause);
  FramePoll PollBufferedFrame(Frame& frame);
  PauseStatus ReadPause() const;
  bool ConfirmPause(int frame, const std::array<std::uint8_t, 32>& state);
  void RequestResume();
  void ResumeFrameApplied(int frame);
  bool PublishLastDraft(int frame, std::uint8_t draft);
  bool ConfirmResult(int frame, int winner, const std::array<std::uint8_t, 32>& state);
  // Wakes the guest before shutdown and notifies the room of an unfinished exit.
  void LeaveAndCancel();
  Telemetry ReadTelemetry() const;

 private:
  struct Impl;
  explicit FrameLink(std::unique_ptr<Impl> impl);
  std::unique_ptr<Impl> impl_;
};

void ReportRoomFault();

}  // namespace ds_ignition::room

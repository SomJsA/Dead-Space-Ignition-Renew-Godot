#include "room_input_capture.h"

#include <chrono>
#include <condition_variable>
#include <deque>
#include <mutex>
#include <thread>
#include <utility>

#include <rex/hid/input_system.h>

namespace ds_ignition::room {
namespace {
using namespace std::chrono_literals;
using Clock = std::chrono::steady_clock;
constexpr auto kSamplePeriod = 8ms;
constexpr auto kInputStall = 1s;
constexpr auto kMaximumEdgeAge = 3s;
constexpr std::size_t kMaximumEdges = 32;

void PutWord(Pad& pad, std::size_t offset, std::uint16_t value) {
  pad[offset] = static_cast<std::uint8_t>(value >> 8);
  pad[offset + 1] = static_cast<std::uint8_t>(value);
}

Pad Encode(const rex::hid::PadState& state) {
  Pad pad{};
  PutWord(pad, 0, state.buttons);
  pad[2] = state.left_trigger;
  pad[3] = state.right_trigger;
  PutWord(pad, 4, static_cast<std::uint16_t>(state.thumb_lx));
  PutWord(pad, 6, static_cast<std::uint16_t>(state.thumb_ly));
  PutWord(pad, 8, static_cast<std::uint16_t>(state.thumb_rx));
  PutWord(pad, 10, static_cast<std::uint16_t>(state.thumb_ry));
  return pad;
}

struct InputEdges {
  std::uint16_t buttons = 0;
  std::array<std::int8_t, 4> directions{};
  bool left_trigger = false;
  bool right_trigger = false;
  bool operator==(const InputEdges&) const = default;
};

std::int8_t StickDirection(std::int16_t value, std::int8_t previous) {
  if (value >= 4096 || (previous == 1 && value >= 2560)) return 1;
  if (value <= -4096 || (previous == -1 && value <= -2560)) return -1;
  return 0;
}

struct Capture {
  explicit Capture(rex::hid::IInputSystem& source)
      : input(source), worker([this](std::stop_token stop) { Poll(stop); }) {}

  void Poll(std::stop_token stop) {
    std::unique_lock lock(mutex);
    while (changed.wait(lock, stop, [this] { return active; }) && !stop.stop_requested()) {
      const auto epoch = round_epoch;
      lock.unlock();
      const auto reading = input.GetState(0);
      lock.lock();
      if (stop.stop_requested()) return;
      if (active && epoch == round_epoch) Observe(reading ? reading->state : rex::hid::PadState{});
      changed.wait_for(lock, stop, kSamplePeriod, [this, epoch] { return epoch != round_epoch; });
    }
  }

  void Observe(const rex::hid::PadState& state) {
    // Menu buttons already held when the round opens stay ignored until released.
    if (!have_sample) {
      suppressed = state.buttons;
      have_sample = true;
    }
    const auto newly_pressed = state.buttons & ~raw_buttons & ~suppressed;
    start_press |= (newly_pressed & rex::hid::kPadStart) != 0;
    raw_buttons = state.buttons;
    suppressed &= state.buttons;
    constexpr auto room_buttons = rex::hid::kPadStart | rex::hid::kPadBack;
    const auto buttons = static_cast<std::uint16_t>(state.buttons & ~suppressed & ~room_buttons);
    latest = Encode(state);
    PutWord(latest, 0, buttons);
    const InputEdges current{
        buttons,
        {StickDirection(state.thumb_lx, observed.directions[0]),
         StickDirection(state.thumb_ly, observed.directions[1]),
         StickDirection(state.thumb_rx, observed.directions[2]),
         StickDirection(state.thumb_ry, observed.directions[3])},
        state.left_trigger >= (observed.left_trigger ? 20 : 30),
        state.right_trigger >= (observed.right_trigger ? 20 : 30)};
    if (current == observed) return;
    observed = current;
    if (edges.size() == kMaximumEdges) {
      DiscardEdges();
      return;
    }
    edges.push_back({latest, Clock::now()});
  }

  Pad Take() {
    const std::lock_guard lock(mutex);
    const auto now = Clock::now();
    if (!active) {
      active = true;
      changed.notify_all();
    } else if (now - last_take >= kInputStall) {
      DiscardEdges();
    }
    last_take = now;
    if (!edges.empty() && now - edges.front().time > kMaximumEdgeAge) DiscardEdges();
    if (edges.empty()) return latest;
    const auto result = edges.front().pad;
    edges.pop_front();
    return result;
  }

  bool TakeStart() {
    const std::lock_guard lock(mutex);
    return std::exchange(start_press, false);
  }

  void Reset() {
    const std::lock_guard lock(mutex);
    active = false;
    ++round_epoch;
    latest = {};
    observed = {};
    raw_buttons = 0;
    have_sample = false;
    start_press = false;
    DiscardEdges();
    changed.notify_all();
  }

  void DiscardEdges() {
    edges.clear();
    suppressed = raw_buttons;
    observed.buttons = 0;
    PutWord(latest, 0, 0);
  }

  struct Edge { Pad pad; Clock::time_point time; };
  rex::hid::IInputSystem& input;
  std::mutex mutex;
  std::condition_variable_any changed;
  std::deque<Edge> edges;
  Pad latest{};
  Clock::time_point last_take{};
  InputEdges observed;
  std::uint16_t raw_buttons = 0, suppressed = 0;
  unsigned round_epoch = 0;
  bool active = false, have_sample = false;
  bool start_press = false;
  std::jthread worker;
};

std::mutex capture_mutex;
std::unique_ptr<Capture> capture;
}  // namespace

void InstallRoomInputCapture(rex::hid::IInputSystem& input) {
  const std::lock_guard lock(capture_mutex);
  capture = std::make_unique<Capture>(input);
}

void StopRoomInputCapture() {
  std::unique_ptr<Capture> current;
  {
    const std::lock_guard lock(capture_mutex);
    current = std::move(capture);
  }
}

void EndRoomInputRound() {
  const std::lock_guard lock(capture_mutex);
  if (capture) capture->Reset();
}

std::optional<Pad> TakeRoomInput() {
  const std::lock_guard lock(capture_mutex);
  if (capture) return capture->Take();
  return {};
}

bool TakeRoomStartPress() {
  const std::lock_guard lock(capture_mutex);
  return capture && capture->TakeStart();
}

}  // namespace ds_ignition::room

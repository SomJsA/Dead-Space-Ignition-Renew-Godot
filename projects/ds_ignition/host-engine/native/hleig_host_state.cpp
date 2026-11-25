#include "hleig_host_state.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <bit>
#include <cmath>
#include <cstddef>
#include <deque>
#include <mutex>

static_assert(std::endian::native == std::endian::little);
static_assert(sizeof(HleigAct13State) == 1296);
static_assert(offsetof(HleigAct13State, revision) == 8);
static_assert(offsetof(HleigAct13State, phase) == 24);
static_assert(offsetof(HleigAct13State, generation) == 32);
static_assert(offsetof(HleigAct13State, leg_count) == 64);
static_assert(offsetof(HleigAct13State, tools) == 72);
static_assert(offsetof(HleigAct13State, legs) == 144);
static_assert(sizeof(HleigAct13Cell) == 16);
static_assert(offsetof(HleigAct13BoardState, board) == 1296);
static_assert(offsetof(HleigAct13Board, cells) == 16);
static_assert(sizeof(HleigAct13BoardState) == 2592);
static_assert(offsetof(HleigAct13SceneState, camera) == sizeof(HleigAct13BoardState));
static_assert(sizeof(HleigAct13SceneState) == 2720);

namespace {
std::mutex state_mutex;
std::atomic<uint64_t> active_session{0};
std::atomic<uint64_t> board_preparation_session{0};
HleigAct13SceneState latest{};
constexpr size_t kCameraHistorySize = 8;
std::array<HleigAct13SceneState, kCameraHistorySize> camera_history{};
size_t camera_history_next = 0;
size_t camera_history_count = 0;
struct Completion {
  HleigAct13SceneState frame;
  HleigAct13State retirement;
};
std::deque<Completion> pending_completions;
uint64_t session_counter = 0;
uint64_t revision_counter = 0;
uint32_t retired_generation = 0;

void SetStatus(uint32_t phase, uint32_t reason) {
  camera_history_count = 0;
  HleigAct13State event{};
  event.schema = HLEIG_ACT13_SCHEMA;
  event.size = sizeof(event);
  event.revision = ++revision_counter;
  event.session = latest.state.session;
  event.phase = phase;
  event.reason = reason;
  event.generation = latest.state.generation;
  event.update = latest.state.update;
  event.owner = latest.state.owner;
  event.scene = latest.state.scene;
  latest = {event, {}, {}};
}

bool ValidFrame(const HleigAct13State& source) {
  if (!source.session || !source.generation || !source.update || !source.owner || !source.scene ||
      source.phase != HLEIG_ACT13_FRAME || !std::isfinite(source.scene_timer) ||
      !std::isfinite(source.latch_timer)) {
    return false;
  }
  for (size_t beam = 0; beam < HLEIG_ACT13_EMITTERS; ++beam) {
    if (!source.leg_count[beam] || source.leg_count[beam] > HLEIG_ACT13_MAX_LEGS) {
      return false;
    }
    for (size_t leg = 0; leg < source.leg_count[beam]; ++leg) {
      for (const float coordinate : source.legs[beam][leg]) {
        if (!std::isfinite(coordinate)) {
          return false;
        }
      }
    }
  }
  return true;
}

bool ValidBoard(const HleigAct13Board& board) {
  if (board.columns != HLEIG_ACT13_COLUMNS || board.rows != HLEIG_ACT13_ROWS || board.player > 1) {
    return false;
  }
  for (const auto& cell : board.cells) {
    if (cell.type > 15 || cell.owner < -1 || cell.owner > 1 ||
        !std::isfinite(cell.current_angle) || !std::isfinite(cell.target_angle)) {
      return false;
    }
  }
  return true;
}

bool Act13ReceiversLit(const HleigAct13Board& board) {
  const auto& green = board.cells[33];
  const auto& red = board.cells[71];
  return board.columns == HLEIG_ACT13_COLUMNS && board.rows == HLEIG_ACT13_ROWS &&
         green.type == 4 && green.active && red.type == 5 && red.active;
}

bool ValidCamera(const HleigAct13Camera& camera) {
  for (const auto& matrix : {&camera.view, &camera.projection}) {
    for (const float coefficient : *matrix) {
      if (!std::isfinite(coefficient)) {
        return false;
      }
    }
  }
  return camera.view[15] == 1.0f && camera.projection[0] != 0.0f &&
         camera.projection[5] != 0.0f && camera.projection[14] != 0.0f;
}

bool CameraMatches(const HleigAct13Camera& state, const HleigAct13Camera& draw) {
  const auto equal = [](float a, float b) {
    return a == b || std::abs(a - b) < 0.00001f * std::max(1.0f, std::abs(a));
  };
  return std::equal(std::begin(state.view), std::end(state.view), std::begin(draw.view), equal) &&
         std::equal(std::begin(state.projection), std::end(state.projection),
                    std::begin(draw.projection), equal);
}

int FindRetainedScene(uint64_t session, uint32_t generation, uint32_t first_update,
                      uint32_t last_update, const HleigAct13Camera* camera,
                      HleigAct13SceneState* destination) {
  if (!session || !destination || first_update > last_update) {
    return 0;
  }
  std::lock_guard lock(state_mutex);
  if (latest.state.session != session || latest.state.generation != generation ||
      latest.state.phase != HLEIG_ACT13_FRAME) {
    return 0;
  }
  for (size_t age = 0; age < camera_history_count; ++age) {
    const size_t index = (camera_history_next + kCameraHistorySize - age - 1) % kCameraHistorySize;
    const auto& frame = camera_history[index];
    if (frame.state.update >= first_update && frame.state.update <= last_update &&
        (!camera || CameraMatches(frame.camera, *camera))) {
      *destination = frame;
      return 1;
    }
  }
  return 0;
}

int PublishFrame(const HleigAct13State& source, const HleigAct13Board& board,
                 const HleigAct13Camera* camera = nullptr) {
  if (!ValidFrame(source)) {
    return 0;
  }
  std::lock_guard lock(state_mutex);
  const auto& previous = latest.state;
  if (source.session != active_session.load(std::memory_order_relaxed) ||
      source.generation <= retired_generation || source.generation < previous.generation ||
      (source.generation == previous.generation &&
       (source.update <= previous.update || source.scene != previous.scene ||
        source.owner != previous.owner))) {
    return 0;
  }
  if (source.generation != previous.generation) {
    camera_history_count = 0;
  }
  latest = {source, board, camera ? *camera : HleigAct13Camera{}};
  latest.state.schema = camera ? HLEIG_ACT13_SCENE_SCHEMA : HLEIG_ACT13_SCHEMA;
  latest.state.size = camera ? sizeof(HleigAct13SceneState) : sizeof(HleigAct13State);
  latest.state.reason = 0;
  latest.state.revision = ++revision_counter;
  if (camera) {
    camera_history[camera_history_next] = latest;
    camera_history_next = (camera_history_next + 1) % kCameraHistorySize;
    camera_history_count = std::min(camera_history_count + 1, kCameraHistorySize);
  }
  return 1;
}

bool ReadAfter(uint64_t after_revision, HleigAct13SceneState& destination) {
  while (!pending_completions.empty() &&
         pending_completions.front().retirement.revision <= after_revision) {
    pending_completions.pop_front();
  }
  if (!pending_completions.empty()) {
    const auto& completion = pending_completions.front();
    destination = after_revision < completion.frame.state.revision
                      ? completion.frame : HleigAct13SceneState{completion.retirement, {}, {}};
  } else if (latest.state.revision > after_revision) {
    destination = latest;
  } else {
    return false;
  }
  return true;
}
}  // namespace

uint64_t hleig_act13_attach() {
  std::lock_guard lock(state_mutex);
  if (active_session.load(std::memory_order_relaxed)) {
    return 0;
  }
  latest = {};
  pending_completions.clear();
  latest.state.session = ++session_counter;
  retired_generation = 0;
  SetStatus(HLEIG_ACT13_WAITING, 0);
  active_session.store(latest.state.session, std::memory_order_release);
  return latest.state.session;
}

uint64_t hleig_act13_active_session() {
  return active_session.load(std::memory_order_acquire);
}

void hleig_act13_detach(uint64_t session) {
  std::lock_guard lock(state_mutex);
  if (session && session == active_session.load(std::memory_order_relaxed)) {
    SetStatus(HLEIG_ACT13_CLOSED, 0);
    pending_completions.clear();
    board_preparation_session.store(0, std::memory_order_release);
    active_session.store(0, std::memory_order_release);
  }
}

void hleig_act13_note_board_loaded(uint64_t session) {
  std::lock_guard lock(state_mutex);
  if (session && session == active_session.load(std::memory_order_relaxed)) {
    board_preparation_session.store(session, std::memory_order_release);
  }
}

int hleig_act13_board_preparation_requested(uint64_t session) {
  return session && session == board_preparation_session.load(std::memory_order_acquire);
}

int hleig_act13_publish(const HleigAct13State* source) {
  if (!source || source->schema != HLEIG_ACT13_SCHEMA || source->size != sizeof(*source)) {
    return 0;
  }
  return PublishFrame(*source, {});
}

int hleig_act13_publish_board(const HleigAct13BoardState* source) {
  if (!source || source->state.schema != HLEIG_ACT13_BOARD_SCHEMA ||
      source->state.size != sizeof(*source) || !ValidBoard(source->board)) {
    return 0;
  }
  return PublishFrame(source->state, source->board);
}

int hleig_act13_publish_scene(const HleigAct13SceneState* source) {
  if (!source || source->state.schema != HLEIG_ACT13_SCENE_SCHEMA ||
      source->state.size != sizeof(*source) || !ValidBoard(source->board) ||
      !ValidCamera(source->camera)) {
    return 0;
  }
  return PublishFrame(source->state, source->board, &source->camera);
}

int hleig_act13_complete(uint64_t session, uint32_t generation,
                        uint32_t owner, uint32_t scene, uint32_t update) {
  std::lock_guard lock(state_mutex);
  const auto& frame = latest.state;
  if (!session || session != active_session.load(std::memory_order_relaxed) ||
      frame.session != session || frame.generation != generation || frame.owner != owner ||
      frame.scene != scene || frame.phase != HLEIG_ACT13_FRAME || update < frame.update ||
      update - frame.update > 1 || !Act13ReceiversLit(latest.board)) {
    return 0;
  }

  // The original completion step may advance without tracing new rays.
  auto& completion = pending_completions.emplace_back();
  completion.frame = latest;
  completion.frame.state.revision = ++revision_counter;
  completion.frame.state.reason = HLEIG_ACT13_COMPLETION_REASON;
  retired_generation = generation;
  SetStatus(HLEIG_ACT13_RETIRED, HLEIG_ACT13_COMPLETION_REASON);
  latest.state.update = update;
  completion.retirement = latest.state;
  return 1;
}

void hleig_act13_invalidate(uint64_t session, uint32_t reason, int retire) {
  std::lock_guard lock(state_mutex);
  if (!session || session != active_session.load(std::memory_order_relaxed) ||
      !latest.state.generation || latest.state.phase == HLEIG_ACT13_RETIRED ||
      (!retire && latest.state.phase == HLEIG_ACT13_HIDDEN)) {
    return;
  }
  if (retire) {
    retired_generation = latest.state.generation;
  }
  SetStatus(retire ? HLEIG_ACT13_RETIRED : HLEIG_ACT13_HIDDEN, reason);
}

int hleig_act13_read(uint64_t after_revision, HleigAct13State* destination) {
  if (!destination) {
    return 0;
  }
  std::lock_guard lock(state_mutex);
  if (latest.state.revision <= after_revision) {
    return 0;
  }
  *destination = latest.state;
  destination->schema = HLEIG_ACT13_SCHEMA;
  destination->size = sizeof(*destination);
  return 1;
}

int hleig_act13_read_board(uint64_t after_revision, HleigAct13BoardState* destination) {
  if (!destination) {
    return 0;
  }
  std::lock_guard lock(state_mutex);
  HleigAct13SceneState selected;
  if (!ReadAfter(after_revision, selected)) {
    return 0;
  }
  *destination = {selected.state, selected.board};
  destination->state.schema = HLEIG_ACT13_SCHEMA;
  destination->state.size = sizeof(HleigAct13State);
  if (selected.board.columns) {
    destination->state.schema = HLEIG_ACT13_BOARD_SCHEMA;
    destination->state.size = sizeof(*destination);
  }
  return 1;
}

int hleig_act13_read_scene(uint64_t after_revision, HleigAct13SceneState* destination) {
  if (!destination) {
    return 0;
  }
  std::lock_guard lock(state_mutex);
  if (!ReadAfter(after_revision, *destination)) {
    return 0;
  }
  if (destination->state.schema != HLEIG_ACT13_SCENE_SCHEMA && destination->board.columns) {
    destination->state.schema = HLEIG_ACT13_BOARD_SCHEMA;
    destination->state.size = sizeof(HleigAct13BoardState);
  }
  return 1;
}

int hleig_act13_match_camera(uint64_t session, uint32_t generation,
                            uint32_t first_update, uint32_t last_update,
                            const HleigAct13Camera* camera, HleigAct13SceneState* destination) {
  return camera && ValidCamera(*camera)
      ? FindRetainedScene(session, generation, first_update, last_update, camera, destination)
      : 0;
}

int hleig_act13_read_update(uint64_t session, uint32_t generation, uint32_t update,
                           HleigAct13SceneState* destination) {
  return FindRetainedScene(session, generation, update, update, nullptr, destination);
}

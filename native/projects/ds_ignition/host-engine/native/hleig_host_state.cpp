#include "hleig_host_state.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <bit>
#include <cmath>
#include <cstddef>
#include <cstring>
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
static_assert(offsetof(HleigHardwareCrackScene, path) == 96);
static_assert(offsetof(HleigHardwareCrackScene, tools) == 288);
static_assert(offsetof(HleigHardwareCrackScene, camera) == 360);
static_assert(offsetof(HleigHardwareCrackScene, cells) == 488);
static_assert(offsetof(HleigHardwareCrackScene, emitters) == 2408);
static_assert(sizeof(HleigHardwareCrackEmitter) == 592);
static_assert(sizeof(HleigHardwareCrackScene) == 30824);

namespace {
constexpr uint32_t kHardwarePrefixSize = offsetof(HleigHardwareCrackScene, emitters);
constexpr uint32_t HardwareFrameSize(uint32_t count) {
  return kHardwarePrefixSize + count * static_cast<uint32_t>(sizeof(HleigHardwareCrackEmitter));
}
constexpr uint32_t kLegacyHardwareSize = HardwareFrameSize(HLEIG_HWCR_LEGACY_MAX_EMITTERS);
static_assert(kLegacyHardwareSize == 11880);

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
HleigHardwareCrackScene hardware_scene{};
std::array<HleigHardwareCrackScene, kCameraHistorySize> hardware_history{};
size_t hardware_history_next = 0;
size_t hardware_history_count = 0;
std::deque<HleigHardwareCrackScene> hardware_completions;
uint64_t hardware_revision = 0;
uint32_t hardware_retired_generation = 0;

void SetHardwareStatus(uint32_t phase, uint32_t reason, bool retain_terminal = false) {
  hardware_history_count = retain_terminal ? std::min(hardware_history_count, size_t{1}) : 0;
  HleigHardwareCrackScene status{};
  status.schema = HLEIG_HWCR_SCENE_SCHEMA;
  status.size = kHardwarePrefixSize;
  status.revision = ++hardware_revision;
  status.session = hardware_scene.session;
  status.phase = phase;
  status.reason = reason;
  status.generation = hardware_scene.generation;
  status.update = hardware_scene.update;
  status.owner = hardware_scene.owner;
  status.scene = hardware_scene.scene;
  status.path_hash = hardware_scene.path_hash;
  std::ranges::copy(hardware_scene.path, status.path);
  hardware_scene = status;
}

void InvalidateHardwareScene(uint32_t reason, bool retire) {
  if (!hardware_scene.generation || hardware_scene.phase == HLEIG_ACT13_RETIRED ||
      (!retire && hardware_scene.phase == HLEIG_ACT13_HIDDEN)) {
    return;
  }
  // Render and scene state can become ready at different times during the same board load.
  if (hardware_scene.phase == HLEIG_ACT13_WAITING &&
      reason != HLEIG_ACT13_PATH_CHANGED_REASON && reason != HLEIG_ACT13_PATH_INVALID_REASON) {
    return;
  }
  if (retire) hardware_retired_generation = hardware_scene.generation;
  SetHardwareStatus(retire ? HLEIG_ACT13_RETIRED : HLEIG_ACT13_HIDDEN, reason);
}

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

bool ValidHardwareScene(const HleigHardwareCrackScene& source) {
  const bool small_board = source.columns == 10 && source.rows == 8;
  const bool large_board = source.columns == 12 && source.rows == 10;
  if (source.phase != HLEIG_ACT13_FRAME || !source.session || !source.generation || !source.update ||
      !source.owner || !source.scene || !source.path_hash || !source.path[0] ||
      !std::memchr(source.path, 0, sizeof(source.path)) || (!small_board && !large_board) ||
      source.player > 1 || source.latch > 1 || !std::isfinite(source.scene_timer) ||
      !std::isfinite(source.latch_timer) || !source.emitter_count ||
      source.emitter_count > HLEIG_HWCR_MAX_EMITTERS || source.reserved || !ValidCamera(source.camera)) {
    return false;
  }
  const bool cursor_hidden = source.cursor_column == -1 && source.cursor_row == -1;
  if (!cursor_hidden && (source.cursor_column < 0 || source.cursor_row < 0 ||
      static_cast<uint32_t>(source.cursor_column) >= source.columns ||
      static_cast<uint32_t>(source.cursor_row) >= source.rows)) {
    return false;
  }
  for (uint32_t i = 0; i < source.columns * source.rows; ++i) {
    const auto& cell = source.cells[i];
    if (cell.type > 15 || cell.owner < -1 || cell.owner > 1 ||
        !std::isfinite(cell.current_angle) || !std::isfinite(cell.target_angle)) {
      return false;
    }
  }
  for (const auto& slot : source.tools) {
    if (slot.limit < 0 || slot.available < 0 || slot.available > slot.limit || slot.locked > 1) {
      return false;
    }
  }
  std::array<uint8_t, HLEIG_HWCR_MAX_CELLS> emitted{};
  for (uint32_t i = 0; i < source.emitter_count; ++i) {
    const auto& emitter = source.emitters[i];
    const auto kind = emitter.kind & HLEIG_HWCR_EMITTER_KIND_MASK;
    const auto material_tag = emitter.kind >> HLEIG_HWCR_EMITTER_MATERIAL_SHIFT;
    if (emitter.row >= source.rows || emitter.column >= source.columns || kind > 15 ||
        material_tag > HLEIG_HWCR_EMITTER_MAX_MATERIAL_TAG ||
        (material_tag && (source.schema != HLEIG_HWCR_SCENE_SCHEMA ||
                          kind != HLEIG_HWCR_PROJECTOR_RAY_KIND)) ||
        emitter.leg_count > HLEIG_ACT13_MAX_LEGS) {
      return false;
    }
    const auto cell_index = emitter.row * source.columns + emitter.column;
    auto& count = emitted[cell_index];
    if (kind == HLEIG_HWCR_PROJECTOR_RAY_KIND) {
      if (source.cells[cell_index].type != HLEIG_HWCR_PROJECTOR_TYPE ||
          count >= HLEIG_HWCR_PROJECTOR_RAY_SOURCES ||
          (source.schema == HLEIG_HWCR_LEGACY_SCENE_SCHEMA && count)) {
        return false;
      }
    } else if (count || source.cells[cell_index].type == HLEIG_HWCR_PROJECTOR_TYPE) {
      return false;
    }
    ++count;
    for (uint32_t leg = 0; leg < emitter.leg_count; ++leg) {
      for (float coordinate : emitter.legs[leg]) {
        if (!std::isfinite(coordinate)) return false;
      }
    }
  }
  return true;
}

bool CopyHardwareFrame(const HleigHardwareCrackScene& frame, HleigHardwareCrackScene* destination,
                       bool legacy) {
  if (legacy) {
    if (frame.emitter_count > HLEIG_HWCR_LEGACY_MAX_EMITTERS) return false;
    std::array<bool, HLEIG_HWCR_MAX_CELLS> emitted{};
    for (uint32_t i = 0; i < frame.emitter_count; ++i) {
      const auto& emitter = frame.emitters[i];
      auto& seen = emitted[emitter.row * frame.columns + emitter.column];
      if (seen) return false;
      seen = true;
    }
    std::memset(destination, 0, kLegacyHardwareSize);
    std::memcpy(destination, &frame, frame.size);
    destination->schema = HLEIG_HWCR_LEGACY_SCENE_SCHEMA;
    destination->size = kLegacyHardwareSize;
    for (uint32_t i = 0; i < frame.emitter_count; ++i) {
      destination->emitters[i].kind &= HLEIG_HWCR_EMITTER_KIND_MASK;
    }
  } else {
    std::memcpy(destination, &frame, frame.size);
  }
  return true;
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
  hardware_scene = {};
  hardware_scene.session = latest.state.session;
  hardware_completions.clear();
  hardware_retired_generation = 0;
  SetHardwareStatus(HLEIG_ACT13_WAITING, 0);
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
    SetHardwareStatus(HLEIG_ACT13_CLOSED, 0);
    hardware_completions.clear();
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
  if (!session || session != active_session.load(std::memory_order_relaxed)) return;
  if (reason == HLEIG_ACT13_PATH_CHANGED_REASON || reason == HLEIG_ACT13_PATH_INVALID_REASON) {
    board_preparation_session.store(0, std::memory_order_release);
  }
  InvalidateHardwareScene(reason, retire != 0);
  if (!latest.state.generation || latest.state.phase == HLEIG_ACT13_RETIRED ||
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

int hleig_hwcr_prepare_scene(uint64_t session, uint32_t generation, uint32_t owner,
                             uint64_t path_hash, const char* path, uint32_t path_size) {
  if (!session || !generation || !owner || !path_hash || !path ||
      !path_size || path_size >= HLEIG_HWCR_PATH_CAPACITY || std::memchr(path, 0, path_size)) return 0;
  std::lock_guard lock(state_mutex);
  if (session != active_session.load(std::memory_order_relaxed) ||
      generation <= hardware_retired_generation || generation <= hardware_scene.generation) return 0;
  HleigHardwareCrackScene waiting{};
  waiting.schema = HLEIG_HWCR_SCENE_SCHEMA;
  waiting.size = kHardwarePrefixSize;
  waiting.revision = ++hardware_revision;
  waiting.session = session;
  waiting.phase = HLEIG_ACT13_WAITING;
  waiting.generation = generation;
  waiting.owner = owner;
  waiting.path_hash = path_hash;
  std::memcpy(waiting.path, path, path_size);
  hardware_history_count = 0;
  hardware_scene = waiting;
  return 1;
}

int hleig_hwcr_publish_scene(const HleigHardwareCrackScene* source) {
  if (!source || source->size < kHardwarePrefixSize || source->size > sizeof(*source)) return 0;
  const auto count = source->emitter_count;
  const bool legacy = source->schema == HLEIG_HWCR_LEGACY_SCENE_SCHEMA &&
      source->size == kLegacyHardwareSize && count <= HLEIG_HWCR_LEGACY_MAX_EMITTERS;
  const bool variable = (source->schema == HLEIG_HWCR_VARIABLE_SCENE_SCHEMA ||
                         source->schema == HLEIG_HWCR_SCENE_SCHEMA) &&
      count <= HLEIG_HWCR_MAX_EMITTERS && source->size == HardwareFrameSize(count);
  if (!legacy && !variable) return 0;
  HleigHardwareCrackScene incoming;
  std::memcpy(&incoming, source, source->size);
  if (!ValidHardwareScene(incoming)) return 0;
  incoming.schema = HLEIG_HWCR_SCENE_SCHEMA;
  incoming.size = HardwareFrameSize(count);
  std::lock_guard lock(state_mutex);
  const auto& previous = hardware_scene;
  if (source->session != active_session.load(std::memory_order_relaxed) ||
      source->generation <= hardware_retired_generation || source->generation < previous.generation ||
      (source->generation == previous.generation &&
       (source->update <= previous.update || (previous.scene && source->scene != previous.scene) ||
        source->owner != previous.owner || source->path_hash != previous.path_hash))) {
    return 0;
  }
  if (source->generation != previous.generation) hardware_history_count = 0;
  incoming.reason = 0;
  incoming.revision = ++hardware_revision;
  std::memcpy(&hardware_scene, &incoming, incoming.size);
  std::memcpy(&hardware_history[hardware_history_next], &incoming, incoming.size);
  hardware_history_next = (hardware_history_next + 1) % hardware_history.size();
  hardware_history_count = std::min(hardware_history_count + 1, hardware_history.size());
  return 1;
}

static int ReadHardwareScene(uint64_t session, uint64_t after_revision,
                             HleigHardwareCrackScene* destination, bool legacy) {
  if (!session || !destination) return 0;
  std::lock_guard lock(state_mutex);
  if (session != hardware_scene.session) return 0;
  while (!hardware_completions.empty() && hardware_completions.front().revision <= after_revision) {
    hardware_completions.pop_front();
  }
  for (const auto& next : hardware_completions) {
    if (CopyHardwareFrame(next, destination, legacy)) return 1;
  }
  return hardware_scene.revision > after_revision && CopyHardwareFrame(hardware_scene, destination, legacy);
}

int hleig_hwcr_read_scene(uint64_t session, uint64_t after_revision,
                         HleigHardwareCrackScene* destination) {
  return ReadHardwareScene(session, after_revision, destination, true);
}

int hleig_hwcr_read_scene_full(uint64_t session, uint64_t after_revision,
                              HleigHardwareCrackScene* destination) {
  return ReadHardwareScene(session, after_revision, destination, false);
}

static int ReadHardwareUpdate(uint64_t session, uint32_t generation, uint32_t update,
                              HleigHardwareCrackScene* destination, bool legacy) {
  if (!session || !generation || !update || !destination) return 0;
  std::lock_guard lock(state_mutex);
  const bool completed = hardware_scene.phase == HLEIG_ACT13_RETIRED &&
                         hardware_scene.reason == HLEIG_ACT13_COMPLETION_REASON;
  if (hardware_scene.session != session || hardware_scene.generation != generation ||
      (hardware_scene.phase != HLEIG_ACT13_FRAME && !completed)) {
    return 0;
  }
  for (size_t age = 1; age <= hardware_history_count; ++age) {
    const auto index = (hardware_history_next + hardware_history.size() - age) % hardware_history.size();
    const auto& frame = hardware_history[index];
    if (frame.update == update) {
      return CopyHardwareFrame(frame, destination, legacy);
    }
    if (frame.update < update) break;
  }
  return 0;
}

int hleig_hwcr_read_update(uint64_t session, uint32_t generation, uint32_t update,
                           HleigHardwareCrackScene* destination) {
  return ReadHardwareUpdate(session, generation, update, destination, true);
}

int hleig_hwcr_read_update_full(uint64_t session, uint32_t generation, uint32_t update,
                                HleigHardwareCrackScene* destination) {
  return ReadHardwareUpdate(session, generation, update, destination, false);
}

int hleig_hwcr_complete(uint64_t session, uint32_t generation, uint32_t owner,
                        uint32_t scene, uint32_t update) {
  std::lock_guard lock(state_mutex);
  if (!session || session != active_session.load(std::memory_order_relaxed) ||
      generation != hardware_scene.generation || owner != hardware_scene.owner ||
      scene != hardware_scene.scene || hardware_scene.phase != HLEIG_ACT13_FRAME ||
      update < hardware_scene.update || update - hardware_scene.update > 1) {
    return 0;
  }
  auto& completion = hardware_completions.emplace_back(hardware_scene);
  completion.revision = ++hardware_revision;
  completion.reason = HLEIG_ACT13_COMPLETION_REASON;
  hardware_retired_generation = generation;
  SetHardwareStatus(HLEIG_ACT13_RETIRED, HLEIG_ACT13_COMPLETION_REASON, true);
  hardware_scene.update = update;
  hardware_completions.push_back(hardware_scene);
  return 1;
}

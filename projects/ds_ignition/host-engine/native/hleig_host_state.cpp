#include "hleig_host_state.h"

#include <atomic>
#include <bit>
#include <cmath>
#include <cstddef>
#include <mutex>

static_assert(std::endian::native == std::endian::little);
static_assert(sizeof(HleigAct13State) == 1296);
static_assert(offsetof(HleigAct13State, revision) == 8);
static_assert(offsetof(HleigAct13State, phase) == 24);
static_assert(offsetof(HleigAct13State, generation) == 32);
static_assert(offsetof(HleigAct13State, leg_count) == 64);
static_assert(offsetof(HleigAct13State, tools) == 72);
static_assert(offsetof(HleigAct13State, legs) == 144);

namespace {
std::mutex state_mutex;
std::atomic<uint64_t> active_session{0};
HleigAct13State latest{};
uint64_t session_counter = 0;
uint64_t revision_counter = 0;
uint32_t retired_generation = 0;

void SetStatus(uint32_t phase, uint32_t reason) {
  HleigAct13State event{};
  event.schema = HLEIG_ACT13_SCHEMA;
  event.size = sizeof(event);
  event.revision = ++revision_counter;
  event.session = latest.session;
  event.phase = phase;
  event.reason = reason;
  event.generation = latest.generation;
  event.update = latest.update;
  event.owner = latest.owner;
  event.scene = latest.scene;
  latest = event;
}

bool ValidFrame(const HleigAct13State& source) {
  if (source.schema != HLEIG_ACT13_SCHEMA || source.size != sizeof(source) ||
      !source.session || !source.generation || !source.update || !source.owner || !source.scene ||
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
}  // namespace

uint64_t hleig_act13_attach() {
  std::lock_guard lock(state_mutex);
  if (active_session.load(std::memory_order_relaxed)) {
    return 0;
  }
  latest = {};
  latest.session = ++session_counter;
  retired_generation = 0;
  SetStatus(HLEIG_ACT13_WAITING, 0);
  active_session.store(latest.session, std::memory_order_release);
  return latest.session;
}

uint64_t hleig_act13_active_session() {
  return active_session.load(std::memory_order_acquire);
}

void hleig_act13_detach(uint64_t session) {
  std::lock_guard lock(state_mutex);
  if (session && session == active_session.load(std::memory_order_relaxed)) {
    SetStatus(HLEIG_ACT13_CLOSED, 0);
    active_session.store(0, std::memory_order_release);
  }
}

int hleig_act13_publish(const HleigAct13State* source) {
  if (!source || !ValidFrame(*source)) {
    return 0;
  }
  std::lock_guard lock(state_mutex);
  if (source->session != active_session.load(std::memory_order_relaxed) ||
      source->generation <= retired_generation || source->generation < latest.generation ||
      (source->generation == latest.generation &&
       (source->update <= latest.update || source->scene != latest.scene ||
        source->owner != latest.owner))) {
    return 0;
  }
  latest = *source;
  latest.reason = 0;
  latest.revision = ++revision_counter;
  return 1;
}

void hleig_act13_invalidate(uint64_t session, uint32_t reason, int retire) {
  std::lock_guard lock(state_mutex);
  if (!session || session != active_session.load(std::memory_order_relaxed) ||
      !latest.generation || latest.phase == HLEIG_ACT13_RETIRED ||
      (!retire && latest.phase == HLEIG_ACT13_HIDDEN)) {
    return;
  }
  if (retire) {
    retired_generation = latest.generation;
  }
  SetStatus(retire ? HLEIG_ACT13_RETIRED : HLEIG_ACT13_HIDDEN, reason);
}

int hleig_act13_read(uint64_t after_revision, HleigAct13State* destination) {
  if (!destination) {
    return 0;
  }
  std::lock_guard lock(state_mutex);
  if (latest.revision <= after_revision) {
    return 0;
  }
  *destination = latest;
  return 1;
}

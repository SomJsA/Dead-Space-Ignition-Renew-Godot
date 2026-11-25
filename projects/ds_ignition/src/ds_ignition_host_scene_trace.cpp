#include "host_scene_bridge.h"
#include "host_scene_draw_lease.h"
#include "host_scene_hardware_crack.h"

#if defined(HLEIG_GODOT_STATE_BRIDGE)
#include "hleig_host_state.h"
#endif

#include <algorithm>
#include <atomic>
#include <bit>
#include <array>
#include <chrono>
#include <cstddef>
#include <limits>
#include <mutex>
#include <span>
#include <string>
#include <string_view>
#include <utility>

#include <rex/kernel/title_runtime.h>
#include <rex/platform.h>
#include <rex/ppc/hook.h>
#include <rex/ppc/context.h>
#include <rex/ppc/midasm.h>
#include <rex/types.h>
#include <rex/xenos/packet.h>

void SaveTraceObserveGuestOpen(u8* base, const PPCContext& ctx);
void SaveTraceObserveCampaignRequest(u8* base, const PPCContext& ctx);

#if REX_PLATFORM_ANDROID || (REX_PLATFORM_WIN32 && defined(HLEIG_GODOT_STATE_BRIDGE))

#if REX_PLATFORM_ANDROID
#include <android/log.h>
#include <sys/system_properties.h>

#include "host_scene_hardware_crack_draw_shadow.h"
#define HLEIG_SCENE_LOG __android_log_print
#else
#include <cstdio>
#include <cstdlib>
#endif
#include "room_trace_session.h"

namespace {

#if REX_PLATFORM_ANDROID
constexpr int kSceneInfo = ANDROID_LOG_INFO;
constexpr int kSceneWarn = ANDROID_LOG_WARN;
#else
constexpr int kSceneInfo = 0;
constexpr int kSceneWarn = 1;

template <typename... Args>
void HLEIG_SCENE_LOG(int severity, const char* tag, const char* format, Args... args) {
  char message[4096];
  std::snprintf(message, sizeof(message), format, args...);
  std::fprintf(stderr, "%s%s %s\n", tag, severity == kSceneWarn ? " warning" : "", message);
}
#endif

constexpr auto kHardwareCrackDiagnosticInterval = std::chrono::milliseconds(100);
constexpr auto kHardwareCrackOverlayPublishInterval = std::chrono::milliseconds(16);
constexpr auto kPacketShadowPublishInterval = std::chrono::milliseconds(33);
constexpr const char* kLevelIdentityLogTag = "HLEIG-LEVELID";
constexpr const char* kHardwareCrackLogTag = "HLEIG-HWC-SHADOW";
constexpr const char* kHardwareCrackPm4LogTag = "HLEIG-HWC-PM4";

thread_local HostHardwareCrackAct13Capture g_act13_scene_capture;

bool HardwareCrackHostEngineEnabled() {
  static const bool enabled = [] {
#if REX_PLATFORM_ANDROID
    char value[PROP_VALUE_MAX]{};
    return __system_property_get("debug.hleig.hwc_host_engine", value) == 1 && value[0] == '1';
#else
    const char* value = std::getenv("HLEIG_ACT13_TRACE");
    return value && std::string_view(value) == "1";
#endif
  }();
  return enabled;
}

uint64_t Act13HostSession() {
#if defined(HLEIG_GODOT_STATE_BRIDGE)
  return hleig_act13_active_session();
#else
  return 0;
#endif
}

#if defined(HLEIG_GODOT_STATE_BRIDGE)
void PublishAct13HostState(uint64_t session, const HostHardwareCrackSnapshot& snapshot,
                          const HostHardwareCrackAct13Frame& frame,
                          const HleigAct13Camera* camera) {
  static_assert(kHardwareCrackBeams == HLEIG_ACT13_EMITTERS);
  static_assert(kHardwareCrackBeamLegs == HLEIG_ACT13_MAX_LEGS);
  static_assert(kHardwareCrackToolSlotCount == HLEIG_ACT13_TOOLS);
  HleigAct13SceneState packet{};
  auto& state = packet.state;
  state.schema = HLEIG_ACT13_SCENE_SCHEMA;
  state.size = sizeof(packet);
  state.session = session;
  state.phase = HLEIG_ACT13_FRAME;
  state.generation = frame.generation;
  state.update = frame.guest_update_epoch;
  state.owner = snapshot.owner;
  state.scene = snapshot.scene;
  state.scene_timer = snapshot.scene_timer;
  state.latch_timer = snapshot.latch_timer;
  state.cursor_column = snapshot.cursor_column;
  state.cursor_row = snapshot.cursor_row;
  for (size_t index = 0; index < frame.inventory.size(); ++index) {
    const auto& tool = frame.inventory[index];
    state.tools[index] = {tool.available, tool.limit, tool.locked ? 1u : 0u};
  }
  for (size_t index = 0; index < frame.world_beams.size(); ++index) {
    const auto& beam = frame.world_beams[index];
    state.leg_count[index] = static_cast<uint32_t>(beam.count);
    for (size_t leg = 0; leg < beam.count; ++leg) {
      std::ranges::copy(beam.legs[leg].start, state.legs[index][leg]);
      std::ranges::copy(beam.legs[leg].end, state.legs[index][leg] + 3);
    }
  }
  auto& board = packet.board;
  board.columns = snapshot.width;
  board.rows = snapshot.height;
  board.player = snapshot.player;
  board.latch = snapshot.latch;
  for (size_t index = 0; index < std::size(board.cells); ++index) {
    const auto& cell = snapshot.cells[index];
    board.cells[index] = {
        static_cast<uint8_t>(cell.type), static_cast<int8_t>(cell.owner),
        cell.active_89, cell.animating_30, cell.angle_40, cell.angle_38,
        {cell.flags_80, cell.flags_81, cell.flags_90, cell.flags_91}};
  }
  if (camera) {
    packet.camera = *camera;
    if (hleig_act13_publish_scene(&packet)) {
      return;
    }
  }
  state.schema = HLEIG_ACT13_BOARD_SCHEMA;
  state.size = sizeof(HleigAct13BoardState);
  const HleigAct13BoardState board_packet{state, board};
  hleig_act13_publish_board(&board_packet);
}
#endif

void TraceAct13WorldRays(const HostHardwareCrackSnapshot& snapshot,
                         const HostHardwareCrackAct13Frame& frame) {
  // Emit one atomic log record. Hexadecimal binary32 preserves exact coordinates
  // and fits both beams (up to 24 legs each) within the Android log entry limit.
  static_assert(sizeof(float) == sizeof(uint32_t));
  constexpr std::string_view hex = "0123456789abcdef";
  std::array<char, kHardwareCrackBeams * kHardwareCrackBeamLegs * 6 * 8 + 1> encoded{};
  size_t cursor = 0;
  for (const auto& beam : frame.world_beams) {
    for (size_t index = 0; index < beam.count; ++index) {
      const auto& leg = beam.legs[index];
      for (const auto& point : {leg.start, leg.end}) {
        for (float coordinate : point) {
          const uint32_t bits = std::bit_cast<uint32_t>(coordinate);
          for (int shift = 28; shift >= 0; shift -= 4) {
            encoded[cursor++] = hex[(bits >> shift) & 15];
          }
        }
      }
    }
  }
  HLEIG_SCENE_LOG(kSceneInfo, "HLEIG-HWC-RAYS",
                      "v=1 generation=%u epoch=%u scene=%08X owner=%08X green=%zu red=%zu words=%s",
                      frame.generation, frame.guest_update_epoch, snapshot.scene, snapshot.owner,
                      frame.world_beams[0].count, frame.world_beams[1].count, encoded.data());
}


class RuntimeReader final : public HostSceneMemoryReader {
 public:
  RuntimeReader() : memory_(REX_GUEST_MEMORY()) {}
  explicit RuntimeReader(u8* base) : memory_(base ? REX_GUEST_MEMORY() : nullptr) {}

  bool Read(u32 address, void* data, std::size_t size) const override {
    return memory_ && address && data && size &&
           memory_->CopyFrom(address, std::span(static_cast<std::byte*>(data), size));
  }

 private:
  const rex::kernel::GuestMemory* memory_;
};

bool ReadGuestU32(
    const HostSceneMemoryReader& reader, u32 address, u32& value) {
  if (!reader.Read(address, &value, sizeof(value))) {
    return false;
  }
  value = rex::byte_swap(value);
  return true;
}

bool ReadGuestU8(
    const HostSceneMemoryReader& reader, u32 address, u32& value) {
  u8 byte = 0;
  if (!reader.Read(address, &byte, sizeof(byte))) {
    return false;
  }
  value = byte;
  return true;
}

bool PlausiblePointer(
    const HostSceneMemoryReader& reader, u32 address) {
  u8 ignored = 0;
  return address != 0 && reader.Read(address, &ignored, sizeof(ignored));
}

bool AddGuestOffset(u32 base, u32 offset, u32& address) {
  if (base > std::numeric_limits<u32>::max() - offset) {
    return false;
  }
  address = base + offset;
  return true;
}

u32 ReadGuestWord(const HostSceneMemoryReader& reader, u32 object, u32 offset) {
  u32 address = 0;
  u32 value = 0;
  return object && AddGuestOffset(object, offset, address) &&
                 ReadGuestU32(reader, address, value)
             ? value
             : 0;
}

constexpr u32 kHardwareCrackBoardUpdate = 0xC60;

#if defined(HLEIG_GODOT_STATE_BRIDGE)
bool ReadAct13Camera(const RuntimeReader& reader, const HostHardwareCrackSnapshot& snapshot,
                     HleigAct13Camera& camera) {
  // The verified title's graphics globals at 0x8315AD90 hold the adjacent
  // view and projection matrices at +0x120 and +0x160.
  constexpr u32 kAct13ViewMatrix = 0x8315AEB0;
  std::array<u32, 32> words{};
  std::array<u32, 32> witness{};
  if (ReadGuestWord(reader, snapshot.owner, kHardwareCrackBoardUpdate) != snapshot.guest_update_epoch ||
      !reader.Read(kAct13ViewMatrix, words.data(), sizeof(words)) ||
      !reader.Read(kAct13ViewMatrix, witness.data(), sizeof(witness)) || words != witness ||
      ReadGuestWord(reader, snapshot.owner, kHardwareCrackBoardUpdate) != snapshot.guest_update_epoch) {
    return false;
  }
  for (size_t index = 0; index < 16; ++index) {
    camera.view[index] = std::bit_cast<float>(rex::byte_swap(words[index]));
    camera.projection[index] = std::bit_cast<float>(rex::byte_swap(words[index + 16]));
  }
  return true;
}
#endif

u8 ReadGuestByte(const HostSceneMemoryReader& reader, u32 object, u32 offset) {
  u32 address = 0;
  u8 value = 0;
  return object && AddGuestOffset(object, offset, address) &&
                 reader.Read(address, &value, sizeof(value))
             ? value
             : 0;
}

#if REX_PLATFORM_ANDROID
bool HardwareCrackPm4ProbeOn() {
  if (!HostSceneHardwareCrackProbeEnabled()) {
    return false;
  }
  char value[PROP_VALUE_MAX] = {};
  return __system_property_get("debug.hleig.hwc_pm4", value) > 0 && value[0] == '1';
}

u32 PhysicalPm4Address(u32 address) {
  // The E-range physical alias starts one 4 KiB page into memory.
  return (address + (address >= 0xE0000000 ? 0x1000 : 0)) & 0x1FFFFFFF;
}

thread_local u32 g_pm4_scene_callback = 0;
thread_local u32 g_pm4_scene_owner = 0;

class HardwareCrackPm4SceneScope {
 public:
  HardwareCrackPm4SceneScope(u32 callback, u32 owner, u32 caller)
      : enabled_(HardwareCrackPm4ProbeOn()) {
    if (enabled_) {
      previous_callback_ = std::exchange(g_pm4_scene_callback, callback);
      previous_owner_ = std::exchange(g_pm4_scene_owner, owner);
      static thread_local u32 logged = 0;
      if (logged < 64) {
        ++logged;
        HLEIG_SCENE_LOG(kSceneInfo, kHardwareCrackPm4LogTag,
                            "kind=scene scope=%08X owner=%08X caller=%08X",
                            callback, owner, caller);
      }
    }
  }

  ~HardwareCrackPm4SceneScope() {
    if (enabled_) {
      g_pm4_scene_callback = previous_callback_;
      g_pm4_scene_owner = previous_owner_;
    }
  }

 private:
  bool enabled_;
  u32 previous_callback_ = 0;
  u32 previous_owner_ = 0;
};

class HardwareCrackPm4WriterProbe {
 public:
  HardwareCrackPm4WriterProbe(u8* base, const PPCContext& ctx, u32 writer)
      : reader_(HardwareCrackPm4ProbeOn() ? base : nullptr),
        device_(ctx.r3.u32), writer_(writer), caller_(static_cast<u32>(ctx.lr)),
        before_(ReadGuestWord(reader_, device_, kCursorOffset)) {}

  ~HardwareCrackPm4WriterProbe() {
    if (before_ < 0xA0000000 || (before_ & 3)) {
      return;
    }
    const u32 after = ReadGuestWord(reader_, device_, kCursorOffset);
    if (after <= before_ || (after & 3) || after - before_ > kMaxSpanBytes) {
      return;
    }
    // The cursor points to the last word written. A wrap or partial packet
    // ends the observed span. Observe complete packets only.
    static thread_local u32 records = 0;
    static thread_local u32 indirect_records = 0;
    for (u64 position = static_cast<u64>(before_) + 4; position <= after;) {
      const u32 address = static_cast<u32>(position);
      u32 header = 0;
      if (!ReadGuestU32(reader_, address, header)) {
        return;
      }
      const u32 type = header >> 30;
      u32 words = 0;
      if (type == 1) {
        words = 2;
      } else if (header && type != 2) {
        words = ((header >> 16) & 0x3FFF) + 1;
      }
      if (words > (after - position) / 4) {
        return;
      }
      const u32 opcode = (header >> 8) & 0x7F;
      const u32 initiator_word = opcode == rex::xenos::PM4_DRAW_INDX ? 2 : 1;
      if (type == 3 && words >= initiator_word &&
          (opcode == rex::xenos::PM4_DRAW_INDX || opcode == rex::xenos::PM4_DRAW_INDX_2) &&
          records < kMaxRecords) {
        u32 initiator = 0;
        if (ReadGuestU32(reader_, address + initiator_word * 4, initiator)) {
          ++records;
          HLEIG_SCENE_LOG(
              kSceneInfo, kHardwareCrackPm4LogTag,
              "kind=writer writer=%08X caller=%08X scope=%08X owner=%08X "
              "pm4_addr=%08X pm4_header=%08X pm4_draw=%08X",
              writer_, caller_, g_pm4_scene_callback, g_pm4_scene_owner,
              PhysicalPm4Address(address), header, initiator);
        }
      }
      if (type == 3 && words >= 2 &&
          (opcode == rex::xenos::PM4_INDIRECT_BUFFER ||
           opcode == rex::xenos::PM4_INDIRECT_BUFFER_PFD) &&
          indirect_records < 2048) {
        u32 target = 0;
        u32 length = 0;
        if (ReadGuestU32(reader_, address + 4, target) &&
            ReadGuestU32(reader_, address + 8, length)) {
          ++indirect_records;
          HLEIG_SCENE_LOG(
              kSceneInfo, kHardwareCrackPm4LogTag,
              "kind=ib_writer writer=%08X caller=%08X scope=%08X "
              "pm4_addr=%08X target=%08X words=%u",
              writer_, caller_, g_pm4_scene_callback, PhysicalPm4Address(address),
              target & 0x1FFFFFFF, length & 0xFFFFF);
        }
      }
      position += (words + 1) * 4;
    }
  }

 private:
  static constexpr u32 kCursorOffset = 0x30;
  static constexpr u32 kMaxSpanBytes = 16 * 1024;
  static constexpr u32 kMaxRecords = 8192;
  RuntimeReader reader_;
  u32 device_;
  u32 writer_;
  u32 caller_;
  u32 before_;
};
#endif

void LogHardwareCrackOwner(const char* event, u8* base, u32 owner, u32 caller) {
  RuntimeReader reader(base);
  HLEIG_SCENE_LOG(
      kSceneInfo, kHardwareCrackLogTag,
      "event=%s owner=%08X caller=%08X class=%08X grid=%ux%u "
      "first_cell=%08X update=%u",
      event, owner, caller, ReadGuestWord(reader, owner, 0),
      ReadGuestWord(reader, owner, 0x40C), ReadGuestWord(reader, owner, 0x410),
      ReadGuestWord(reader, owner, 0x518),
      ReadGuestWord(reader, owner, 0xC60));
}

std::mutex g_hardware_crack_mutex;
HostHardwareCrackProbeState g_hardware_crack_state;
std::atomic<u32> g_hardware_crack_sequence{1};
HostHardwareCrackTicketPublisher g_hardware_crack_ticket_publisher;
// Retain all offers across the 1.5 second receipt lifetime at the overlay publication rate.
std::array<HostHardwareCrackFrameTicket, 128> g_hardware_crack_view_offers{};
std::size_t g_hardware_crack_view_offer_next = 0;
u64 g_hardware_crack_last_view_offer = 0;
u64 g_hardware_crack_last_view_commit = 0;
thread_local u32* g_board_resource_header = nullptr;

#if REX_PLATFORM_ANDROID
struct HardwareCrackRecordingScope {
  u64 id = 0;
  u64 session = 0;
  u32 entry = 0;
  u32 generation = 0;
  u32 scene_epoch = 0;
  u32 owner = 0;
  u32 update = 0;
};
thread_local HardwareCrackRecordingScope* g_hardware_crack_recording = nullptr;
std::atomic<u64> g_hardware_crack_recording_ids{1};
#endif

void RevokeHardwareCrackTicketLocked(HostHardwareCrackRevokeReason reason) {
#if defined(HLEIG_GODOT_STATE_BRIDGE)
  if (const auto session = Act13HostSession(); session && reason != HostHardwareCrackRevokeReason::kNone) {
    const bool retire = reason != HostHardwareCrackRevokeReason::kFocusLost &&
                        reason != HostHardwareCrackRevokeReason::kSnapshotInvalid;
    hleig_act13_invalidate(session, static_cast<uint32_t>(reason), retire);
  }
#endif
  g_hardware_crack_ticket_publisher.Revoke(
      reason, g_hardware_crack_state.lifecycle.completion_epoch);
#if REX_PLATFORM_ANDROID
  ResetHardwareCrackDrawShadow();
  if (const u64 view_ticket = std::exchange(g_hardware_crack_last_view_offer, 0)) {
    g_hardware_crack_view_offers.fill({});
    g_hardware_crack_view_offer_next = 0;
    HostSceneRevokeHardwareCrack(view_ticket, reason);
  }
#endif
}

#if REX_PLATFORM_ANDROID
void ObserveHardwareCrackRecordedBuffer(
    u32 device, u32 target, u32 words, u32 producer, u32 caller) {
  static thread_local u32 records = 0;
  const bool trace = HardwareCrackPm4ProbeOn();
  if (!trace && !Act13HostSession()) {
    return;
  }
  target &= 0x1FFFFFFF;
  words &= 0xFFFFFF;
  if (!target || !words || words > 0xFFFFF) {
    return;
  }
  HostHardwareCrackFrameTicket ticket;
  const bool has_ticket = g_hardware_crack_ticket_publisher.TryRead(ticket);
  const HardwareCrackRecordingScope* recording = g_hardware_crack_recording;
  const u64 anchored_recording =
      has_ticket && recording && recording->generation == ticket.lease_generation &&
              recording->scene_epoch == ticket.scene_epoch && recording->owner == ticket.owner
          ? recording->id : 0;
  const auto* record_ticket = anchored_recording && producer == 0x82113C78 ? &ticket : nullptr;
  const bool stable_update = record_ticket && recording->session && recording->update &&
      recording->update == ReadGuestWord(RuntimeReader(), recording->owner, kHardwareCrackBoardUpdate);
  RecordHardwareCrackDrawShadowBuffer(target, words, record_ticket,
      stable_update ? recording->session : 0, stable_update ? recording->update : 0);
  if (!trace || records >= 8192) {
    return;
  }
  ++records;
  HLEIG_SCENE_LOG(
      kSceneInfo, kHardwareCrackPm4LogTag,
      "kind=record target=%08X words=%u device=%08X producer=%08X caller=%08X scope=%08X "
      "scope_owner=%08X generation=%u scene_epoch=%u board_owner=%08X ticket=%llu recording=%llu",
      target, words, device, producer, caller, g_pm4_scene_callback,
      g_pm4_scene_owner, has_ticket ? ticket.lease_generation : 0,
      has_ticket ? ticket.scene_epoch : 0, has_ticket ? ticket.owner : 0,
      static_cast<unsigned long long>(has_ticket ? ticket.ticket_sequence : 0),
      static_cast<unsigned long long>(anchored_recording));
}

void AnchorHardwareCrackRecording(u32 owner, u8* base) {
  HardwareCrackRecordingScope* recording = g_hardware_crack_recording;
  HostHardwareCrackFrameTicket ticket;
  if (!recording || recording->generation ||
      !g_hardware_crack_ticket_publisher.TryRead(ticket) || ticket.owner != owner) {
    return;
  }
  recording->generation = ticket.lease_generation;
  recording->scene_epoch = ticket.scene_epoch;
  recording->owner = owner;
  recording->session = Act13HostSession();
  if (recording->session) {
    const auto update = ReadGuestWord(RuntimeReader(base), owner, kHardwareCrackBoardUpdate);
    if (update == ticket.guest_update_epoch) {
      recording->update = update;
    }
  }
  StartHardwareCrackDrawShadow(g_hardware_crack_ticket_publisher, recording->session != 0);
  if (!HardwareCrackPm4ProbeOn()) {
    return;
  }
  HLEIG_SCENE_LOG(
      kSceneInfo, kHardwareCrackPm4LogTag,
      "kind=recording_anchor recording=%llu entry=%08X generation=%u scene_epoch=%u board_owner=%08X",
      static_cast<unsigned long long>(recording->id), recording->entry, recording->generation,
      recording->scene_epoch, owner);
}

void ObserveHardwareCrackRecordingScope(
    PPCContext& ctx, u8* base, u32 entry, PPCFunc* original) {
  if (g_hardware_crack_recording || (!HardwareCrackPm4ProbeOn() && !Act13HostSession())) {
    original(ctx, base);
    return;
  }
  HardwareCrackRecordingScope recording;
  recording.id = g_hardware_crack_recording_ids.fetch_add(1, std::memory_order_relaxed);
  recording.entry = entry;
  g_hardware_crack_recording = &recording;
  original(ctx, base);
  g_hardware_crack_recording = nullptr;
}
#endif

void HandleHardwareCrackStateEvent(const PPCContext& ctx, u8* base) {
  const bool trace = HostSceneHardwareCrackProbeEnabled();
  if (!trace && !Act13HostSession()) {
    return;
  }
  std::lock_guard lock(g_hardware_crack_mutex);
  if (!g_hardware_crack_state.owner || ctx.r30.u32 != g_hardware_crack_state.owner) {
    return;
  }
  if (trace) {
    HLEIG_SCENE_LOG(kSceneInfo, kHardwareCrackLogTag,
                        "event=state owner=%08X event=%u name=%s caller=%08X",
                        ctx.r30.u32, ctx.r4.u32,
                        HardwareCrackStateName(ctx.r4.u32),
                        static_cast<u32>(ctx.lr));
  }
  const bool completion_caller =
      ctx.lr == 0x82482110 || ctx.lr == 0x82482124;
  if (ctx.r4.u32 != 26 || !completion_caller) {
    return;
  }
  constexpr auto reason = HostHardwareCrackRevokeReason::kSceneEventCompleted;
#if defined(HLEIG_GODOT_STATE_BRIDGE)
  static_assert(static_cast<uint32_t>(reason) == HLEIG_ACT13_COMPLETION_REASON);
  if (const auto session = Act13HostSession()) {
    RuntimeReader reader(base);
    auto state = g_hardware_crack_state;
    HostHardwareCrackSnapshot snapshot{};
    HostHardwareCrackAct13Frame frame{};
    HostHardwareCrackReadDiagnostics diagnostics{};
    const bool read = ReadHardwareCrackShadow(reader, state, ctx.r30.u32,
        g_hardware_crack_sequence.load(std::memory_order_relaxed), snapshot, &diagnostics);
    const bool captured = read && g_act13_scene_capture.Finish(reader, snapshot, frame);
    if (captured) {
      HleigAct13Camera camera{};
      const bool have_camera = ReadAct13Camera(reader, snapshot, camera);
      PublishAct13HostState(session, snapshot, frame, have_camera ? &camera : nullptr);
    }
    const auto& green = snapshot.cells[33];
    const auto& red = snapshot.cells[71];
    const bool retained = read && snapshot.width == HLEIG_ACT13_COLUMNS &&
        snapshot.height == HLEIG_ACT13_ROWS && green.type == 4 && green.active_89 &&
        red.type == 5 && red.active_89 &&
        hleig_act13_complete(session, snapshot.generation, snapshot.owner, snapshot.scene,
                             snapshot.guest_update_epoch);
    HLEIG_SCENE_LOG(kSceneInfo, "HLEIG-HWC-ENGINE",
                        "completion_capture generation=%u epoch=%u board=%d rays=%d retained=%d receivers=%u,%u read_failure=%s",
                        snapshot.generation, snapshot.guest_update_epoch, read, captured, retained,
                        unsigned(green.active_89), unsigned(red.active_89),
                        read ? "-" : diagnostics.failure);
    if (captured && HardwareCrackHostEngineEnabled()) TraceAct13WorldRays(snapshot, frame);
  }
#else
  (void)base;
#endif
  InvalidateHardwareCrackLease(g_hardware_crack_state, reason);
  InvalidateHardwareCrackLevel(g_hardware_crack_state);
  RevokeHardwareCrackTicketLocked(reason);
  HLEIG_SCENE_LOG(kSceneInfo, kHardwareCrackLogTag,
                      "event=completion_revoke owner=%08X caller=%08X",
                      ctx.r30.u32, static_cast<u32>(ctx.lr));
}

std::string_view SafeGuestString(u8* base, u32 address) {
  static thread_local std::array<char, 256> buffer{};
  if (!address) {
    return {};
  }
  RuntimeReader reader(base);
  std::size_t length = 0;
  bool terminated = false;
  while (length + 1 < buffer.size() &&
         address <= std::numeric_limits<u32>::max() - length) {
    u8 character = 0;
    if (!reader.Read(
            address + static_cast<u32>(length), &character,
            sizeof(character))) {
      break;
    }
    if (!character) {
      terminated = true;
      break;
    }
    buffer[length++] = static_cast<char>(character);
  }
  if (!terminated) {
    return {};
  }
  buffer[length] = '\0';
  return std::string_view(buffer.data(), length);
}

std::string SafeGuestStringCopy(u8* base, u32 address) {
  return std::string(SafeGuestString(base, address));
}

}  // namespace

#if REX_PLATFORM_ANDROID
void HostSceneHardwareCrackFrameCommitted(uint64_t ticket_sequence, uint64_t lease_instance) {
  std::lock_guard lock(g_hardware_crack_mutex);
  if (ticket_sequence <= g_hardware_crack_last_view_commit) {
    return;
  }
  const auto offer = std::find_if(
      g_hardware_crack_view_offers.begin(), g_hardware_crack_view_offers.end(),
      [&](const HostHardwareCrackFrameTicket& candidate) {
        return candidate.valid && candidate.ticket_sequence == ticket_sequence &&
               candidate.lease_instance == lease_instance;
      });
  if (offer == g_hardware_crack_view_offers.end()) {
    return;
  }
  const auto& offered = *offer;
  const auto now_ns = static_cast<uint64_t>(
      std::chrono::duration_cast<std::chrono::nanoseconds>(
          std::chrono::steady_clock::now().time_since_epoch()).count());
  HostHardwareCrackFrameTicket latest;
  const uint64_t validity_ns = static_cast<uint64_t>(offered.validity_ms) * UINT64_C(1000000);
  if (now_ns < offered.published_monotonic_ns ||
      now_ns - offered.published_monotonic_ns >= validity_ns ||
      !g_hardware_crack_ticket_publisher.TryRead(latest) ||
      (latest.ticket_sequence < offered.ticket_sequence ||
       latest.lease_generation != offered.lease_generation ||
       latest.path_epoch != offered.path_epoch || latest.path_hash != offered.path_hash ||
       latest.level_build_epoch != offered.level_build_epoch ||
       latest.scene_epoch != offered.scene_epoch || latest.scene != offered.scene ||
       latest.owner != offered.owner || latest.completion_epoch != offered.completion_epoch ||
       latest.draw_family_epoch != offered.draw_family_epoch || latest.phase != offered.phase)) {
    return;
  }
  g_hardware_crack_last_view_commit = ticket_sequence;
  HLEIG_SCENE_LOG(kSceneInfo, "HLEIG-HWC-VIEW",
                      "committed ticket=%llu lease=%llu generation=%u update_epoch=%u guest_ticket=%llu",
                      static_cast<unsigned long long>(ticket_sequence),
                      static_cast<unsigned long long>(lease_instance),
                      offered.lease_generation, offered.guest_update_epoch,
                      static_cast<unsigned long long>(latest.ticket_sequence));
}

void HostSceneHardwareCrackWindowPaused() {
  std::lock_guard lock(g_hardware_crack_mutex);
  if (g_hardware_crack_last_view_offer || Act13HostSession()) {
    constexpr auto reason = HostHardwareCrackRevokeReason::kFocusLost;
    InvalidateHardwareCrackLease(g_hardware_crack_state, reason);
    RevokeHardwareCrackTicketLocked(reason);
  }
}
#endif

REX_EXTERN(__imp__sub_8245FF18);
REX_EXTERN(__imp__sub_824589B8);
REX_EXTERN(__imp__sub_824774E8);
REX_EXTERN(__imp__sub_82477D38);
REX_EXTERN(__imp__sub_821495F8);
REX_EXTERN(__imp__sub_824A3F08);
REX_EXTERN(__imp__sub_824C0960);
REX_EXTERN(__imp__sub_824CAC38);
REX_EXTERN(__imp__sub_82481618);
REX_EXTERN(__imp__sub_8247F4A8);
REX_EXTERN(__imp__sub_8246C680);
REX_EXTERN(__imp__sub_82485050);
REX_EXTERN(__imp__sub_82481288);
REX_EXTERN(__imp__sub_82480E38);
REX_EXTERN(__imp__sub_824A7398);
REX_EXTERN(__imp__sub_824A7CA0);
REX_EXTERN(__imp__sub_824A7F08);
REX_EXTERN(__imp__sub_8211BD80);
REX_EXTERN(__imp__sub_8211CFD0);
REX_EXTERN(__imp__sub_8211D530);
REX_EXTERN(__imp__sub_821235F0);
REX_EXTERN(__imp__sub_82126180);
REX_EXTERN(__imp__sub_821571B8);
REX_EXTERN(__imp__sub_82157310);
REX_EXTERN(__imp__sub_82158C60);
REX_EXTERN(__imp__sub_8215C818);
REX_EXTERN(__imp__sub_82159758);
REX_EXTERN(__imp__sub_8215FC10);
REX_EXTERN(__imp__sub_821662A8);
REX_EXTERN(__imp__sub_82483470);
REX_EXTERN(__imp__sub_824A39F0);

REX_HOOK_RAW(sub_8246C680) {
  if (!ds_ignition::room::BeforeHardwareRoomComplete(ctx.r4.u32, ctx.lr)) return;
  HandleHardwareCrackStateEvent(ctx, base);
  __imp__sub_8246C680(ctx, base);
}

REX_HOOK_RAW(sub_82485050) {
  if (!ds_ignition::room::BeforeHardwareRoomComplete(ctx.r4.u32, ctx.lr)) return;
  HandleHardwareCrackStateEvent(ctx, base);
  __imp__sub_82485050(ctx, base);
}

REX_HOOK_RAW(sub_82483470) {
  if (!HostSceneHardwareCrackProbeEnabled()) {
    __imp__sub_82483470(ctx, base);
    return;
  }
  const u32 owner = ctx.r3.u32;
  const u32 caller = static_cast<u32>(ctx.lr);
  const std::string path = SafeGuestStringCopy(base, ctx.r4.u32);
  const bool campaign = IsCampaignHardwareCrackPath(path);
  {
    std::lock_guard lock(g_hardware_crack_mutex);
    InvalidateHardwareCrackLease(g_hardware_crack_state,
                                HostHardwareCrackRevokeReason::kLevelChanged);
    InvalidateHardwareCrackLevel(g_hardware_crack_state);
    RevokeHardwareCrackTicketLocked(HostHardwareCrackRevokeReason::kLevelChanged);
  }
  if (campaign) {
    HLEIG_SCENE_LOG(kSceneInfo, kHardwareCrackLogTag,
                        "event=board_load_begin owner=%08X caller=%08X path=%s",
                        owner, caller, path.c_str());
  }
  u32 resource_header = 0;
  u32* previous_header = g_board_resource_header;
  g_board_resource_header = campaign ? &resource_header : nullptr;
  __imp__sub_82483470(ctx, base);
  g_board_resource_header = previous_header;
  if (campaign) {
    RuntimeReader reader(base);
    bool accepted;
    {
      std::lock_guard lock(g_hardware_crack_mutex);
      accepted = CommitHardwareCrackBoardLoad(reader, g_hardware_crack_state,
                                             path, owner, resource_header);
    }
#if defined(HLEIG_GODOT_STATE_BRIDGE)
    if (accepted && HardwareCrackPathHash(path) == kAct13PathHash) {
      hleig_act13_note_board_loaded(Act13HostSession());
    }
#endif
    HLEIG_SCENE_LOG(kSceneInfo, kHardwareCrackLogTag,
                        "event=board_load_commit owner=%08X accepted=%d header=%08X",
                        owner, accepted ? 1 : 0, resource_header);
    LogHardwareCrackOwner("board_load_end", base, owner, caller);
  }
}

REX_HOOK_RAW(sub_824A39F0) {
  // The Hardware Crack loader reads this stack output before parsing the board.
  u32* header = ctx.lr == 0x824834F4 ? g_board_resource_header : nullptr;
  const u32 output = ctx.r3.u32;
  const u32 registry = ctx.r4.u32;
  __imp__sub_824A39F0(ctx, base);
  if (header) {
    RuntimeReader reader(base);
    const u32 resource = ReadGuestWord(reader, output, 0);
    *header = ReadGuestWord(reader, resource, 0);
    HLEIG_SCENE_LOG(
        kSceneInfo, kHardwareCrackLogTag,
        "event=board_resource registry=%08X data=%08X header=%08X count=%u",
        registry, resource, *header,
        ReadGuestWord(reader, resource, 8));
  }
}

REX_HOOK_RAW(sub_82481288) {
  if (HostSceneHardwareCrackProbeEnabled()) {
    static thread_local auto next_log = std::chrono::steady_clock::time_point{};
    const auto now = std::chrono::steady_clock::now();
    if (now >= next_log) {
      next_log = now + std::chrono::seconds(1);
      LogHardwareCrackOwner("board_present_callback", base, ctx.r3.u32,
                            static_cast<u32>(ctx.lr));
    }
  }
#if REX_PLATFORM_ANDROID
  const HardwareCrackPm4SceneScope scope(
      0x82481288, ctx.r3.u32, static_cast<u32>(ctx.lr));
#endif
  __imp__sub_82481288(ctx, base);
}

#if REX_PLATFORM_ANDROID
REX_HOOK_RAW(sub_82480E38) {
  AnchorHardwareCrackRecording(ctx.r3.u32, base);
  const HardwareCrackPm4SceneScope scope(
      0x82480E38, ctx.r3.u32, static_cast<u32>(ctx.lr));
  __imp__sub_82480E38(ctx, base);
}

REX_HOOK_RAW(sub_824A7398) {
  ObserveHardwareCrackRecordingScope(ctx, base, 0x824A7398, __imp__sub_824A7398);
}

REX_HOOK_RAW(sub_824A7CA0) {
  ObserveHardwareCrackRecordingScope(ctx, base, 0x824A7CA0, __imp__sub_824A7CA0);
}

REX_HOOK_RAW(sub_824A7F08) {
  ObserveHardwareCrackRecordingScope(ctx, base, 0x824A7F08, __imp__sub_824A7F08);
}

REX_HOOK_RAW(sub_8211BD80) {
  const HardwareCrackPm4WriterProbe probe(base, ctx, 0x8211BD80);
  __imp__sub_8211BD80(ctx, base);
}

REX_HOOK_RAW(sub_8211CFD0) {
  const HardwareCrackPm4WriterProbe probe(base, ctx, 0x8211CFD0);
  __imp__sub_8211CFD0(ctx, base);
}

REX_HOOK_RAW(sub_8211D530) {
  const HardwareCrackPm4WriterProbe probe(base, ctx, 0x8211D530);
  __imp__sub_8211D530(ctx, base);
}

REX_HOOK_RAW(sub_821235F0) {
  const HardwareCrackPm4WriterProbe probe(base, ctx, 0x821235F0);
  __imp__sub_821235F0(ctx, base);
}

REX_HOOK_RAW(sub_82126180) {
  const HardwareCrackPm4WriterProbe probe(base, ctx, 0x82126180);
  __imp__sub_82126180(ctx, base);
}

REX_HOOK_RAW(sub_821571B8) {
  const HardwareCrackPm4WriterProbe probe(base, ctx, 0x821571B8);
  __imp__sub_821571B8(ctx, base);
}

REX_HOOK_RAW(sub_82157310) {
  const HardwareCrackPm4WriterProbe probe(base, ctx, 0x82157310);
  __imp__sub_82157310(ctx, base);
}

REX_HOOK_RAW(sub_82158C60) {
  const HardwareCrackPm4WriterProbe probe(base, ctx, 0x82158C60);
  __imp__sub_82158C60(ctx, base);
}

REX_HOOK_RAW(sub_8215C818) {
  ObserveHardwareCrackRecordedBuffer(
      ctx.r3.u32, ctx.r5.u32, ctx.r6.u32, 0x8215C818, static_cast<u32>(ctx.lr));
  __imp__sub_8215C818(ctx, base);
}

REX_HOOK_RAW(sub_82159758) {
  const HardwareCrackPm4WriterProbe probe(base, ctx, 0x82159758);
  __imp__sub_82159758(ctx, base);
}

REX_HOOK_RAW(sub_8215FC10) {
  const HardwareCrackPm4WriterProbe probe(base, ctx, 0x8215FC10);
  __imp__sub_8215FC10(ctx, base);
}

REX_HOOK_RAW(sub_821662A8) {
  const HardwareCrackPm4WriterProbe probe(base, ctx, 0x821662A8);
  __imp__sub_821662A8(ctx, base);
}
#endif


REX_HOOK_RAW(sub_824CAC38) {
  SaveTraceObserveCampaignRequest(base, ctx);
  const bool hardware_crack = HostSceneHardwareCrackProbeEnabled();
  const bool level_identity = HostScenePacketLevelIdentityEnabled();
  if (!hardware_crack && !level_identity) {
    __imp__sub_824CAC38(ctx, base);
    return;
  }
  RuntimeReader reader(base);
  u32 arguments = 0;
  u32 path_pointer = 0;
  u32 arguments_address = 0;
  const bool arguments_read =
      AddGuestOffset(ctx.r4.u32, 0x0C, arguments_address) &&
      ReadGuestU32(reader, arguments_address, arguments) &&
      ReadGuestU32(reader, arguments, path_pointer);
  const std::string path =
      arguments_read ? SafeGuestStringCopy(base, path_pointer) : std::string{};
  if (hardware_crack) {
    bool staged = false;
    {
      std::lock_guard lock(g_hardware_crack_mutex);
      if (arguments_read) {
        staged = StageHardwareCrackPath(g_hardware_crack_state, path);
      } else {
        ResetHardwareCrackProbeState(g_hardware_crack_state);
      }
      RevokeHardwareCrackTicketLocked(
          staged ? HostHardwareCrackRevokeReason::kPathChanged
                 : HostHardwareCrackRevokeReason::kPathInvalid);
    }
    HLEIG_SCENE_LOG(
        staged ? kSceneInfo : kSceneWarn,
        "HLEIG-HWC-SHADOW",
        "Script path staged=%d readable=%d path=%s",
        staged ? 1 : 0,
        arguments_read ? 1 : 0,
        path.c_str());
  }
  if (level_identity) {
    if (arguments_read) {
      HLEIG_SCENE_LOG(
          kSceneInfo,
          kLevelIdentityLogTag,
          "script path machine=%08X context=%08X arguments=%08X path_ptr=%08X "
          "campaign_packet=%d path=%s",
          ctx.r3.u32,
          ctx.r4.u32,
          arguments,
          path_pointer,
          IsCampaignPacketAttackTurPath(path) ? 1 : 0,
          path.c_str());
    } else {
      HLEIG_SCENE_LOG(
          kSceneWarn,
          kLevelIdentityLogTag,
          "script path unreadable machine=%08X context=%08X",
          ctx.r3.u32,
          ctx.r4.u32);
    }
  }
  __imp__sub_824CAC38(ctx, base);
}

REX_HOOK_RAW(sub_82477D38) {
  const u32 container = ctx.r3.u32;
  __imp__sub_82477D38(ctx, base);
  if (HostSceneHardwareCrackProbeEnabled()) {
    RuntimeReader reader(base);
    HostHardwareCrackLevelIdentity identity;
    HostHardwareCrackReadDiagnostics diagnostics;
    const bool read = ReadHardwareCrackLevelIdentity(
        reader, container, identity, &diagnostics);
    std::lock_guard lock(g_hardware_crack_mutex);
    const bool committed =
        read && CommitHardwareCrackLevel(g_hardware_crack_state, identity);
    if (!committed) {
      InvalidateHardwareCrackLevel(g_hardware_crack_state);
    }
    RevokeHardwareCrackTicketLocked(HostHardwareCrackRevokeReason::kLevelChanged);
    static thread_local auto next_log =
        std::chrono::steady_clock::time_point{};
    const auto now = std::chrono::steady_clock::now();
    if (now >= next_log) {
      next_log = now + std::chrono::seconds(1);
      HLEIG_SCENE_LOG(
          kSceneInfo,
          "HLEIG-HWC-SHADOW",
          "Level identity accepted=%d reason=%s container=%08X "
          "manager=%08X object=%08X generation=%u path=%s",
          committed ? 1 : 0,
          diagnostics.failure,
          container,
          identity.manager,
          identity.level_object,
          g_hardware_crack_state.generation,
          identity.path.data());
    }
  }
  if (HostScenePacketLevelIdentityEnabled()) {
    RuntimeReader reader(base);
    u32 manager = 0;
    u32 level_object = 0;
    u32 manager_backref = 0;
    u32 cached_path_pointer = 0;
    u32 level_flag = 0;
    u32 parameter_a = 0;
    u32 parameter_b = 0;
    u32 address = 0;
    const bool relation_read =
        AddGuestOffset(container, 0x440, address) &&
        ReadGuestU32(reader, address, manager) &&
        PlausiblePointer(reader, manager) &&
        AddGuestOffset(manager, 0x71C0, address) &&
        ReadGuestU32(reader, address, manager_backref) &&
        AddGuestOffset(container, 0x474, address) &&
        ReadGuestU32(reader, address, level_object) &&
        AddGuestOffset(container, 0x574, address) &&
        ReadGuestU32(reader, address, cached_path_pointer) &&
        AddGuestOffset(container, 0x492, address) &&
        ReadGuestU8(reader, address, level_flag) &&
        AddGuestOffset(container, 0x4D4, address) &&
        ReadGuestU32(reader, address, parameter_a) &&
        AddGuestOffset(container, 0x4D8, address) &&
        ReadGuestU32(reader, address, parameter_b);
    const std::string path =
        relation_read ? SafeGuestStringCopy(base, cached_path_pointer) : "";
    const bool verified =
        relation_read && manager_backref == container &&
        level_object != 0 && PlausiblePointer(reader, level_object) &&
        IsCampaignPacketAttackTurPath(path);
    HLEIG_SCENE_LOG(
        verified ? kSceneInfo : kSceneWarn,
        kLevelIdentityLogTag,
        "level build verified=%d container=%08X manager=%08X backref=%08X "
        "level=%08X flag=%u a=%d b=%d path_ptr=%08X path=%s",
        verified ? 1 : 0,
        container,
        manager,
        manager_backref,
        level_object,
        level_flag,
        static_cast<int32_t>(parameter_a),
        static_cast<int32_t>(parameter_b),
        cached_path_pointer,
        path.c_str());
  }
}

REX_HOOK_RAW(sub_82481618) {
  if (!ds_ignition::room::BeforeHardwareRoomInput(ctx.r3.u32, ctx.lr)) return;
  if (HostSceneHardwareCrackProbeEnabled()) {
    RuntimeReader reader(base);
    static thread_local auto next_log = std::chrono::steady_clock::time_point{};
    const auto now = std::chrono::steady_clock::now();
    const bool log = now >= next_log;
    if (log) {
      next_log = now + std::chrono::seconds(1);
    }
    u32 scene = 0;
    u32 owner = 0;
    u32 scene_level_container = 0;
    std::lock_guard lock(g_hardware_crack_mutex);
    if (CaptureHardwareCrackScene(
            reader, ctx.r3.u32, scene, owner, scene_level_container,
            g_hardware_crack_state.direct_board_owner)) {
      const uint32_t scene_epoch_before =
          g_hardware_crack_state.lifecycle.scene_epoch;
      const bool accepted =
          AcceptHardwareCrackScene(
              g_hardware_crack_state,
              scene,
              owner,
              scene_level_container,
              ctx.r3.u32);
      if (accepted &&
          g_hardware_crack_state.lifecycle.scene_epoch != scene_epoch_before) {
        RevokeHardwareCrackTicketLocked(
            HostHardwareCrackRevokeReason::kSceneChanged);
      }
      if (log) {
        HLEIG_SCENE_LOG(
            accepted ? kSceneInfo : kSceneWarn,
            kHardwareCrackLogTag,
            "Scene relation accepted=%d scene=%08X owner=%08X "
            "scene_level=%08X level_container=%08X linked=%d generation=%u",
            accepted ? 1 : 0,
            scene,
            owner,
            scene_level_container,
            g_hardware_crack_state.level_container,
            g_hardware_crack_state.level_scene_linked ? 1 : 0,
            g_hardware_crack_state.generation);
      }
      if (accepted) {
        const u32 input_root = ReadGuestWord(reader, 0x8267CD38, 0);
        const u32 device_table = ReadGuestWord(reader, input_root, 0x14);
        const u32 player_index = ReadGuestWord(reader, owner, 0xC48) & 0xFF;
        const u32 device_slot =
            ReadGuestByte(reader, owner, 0xB5C + player_index);
        const u32 device =
            ReadGuestWord(reader, device_table, (device_slot + 3) * 4);
        const u32 raw_buttons =
            static_cast<u32>(ReadGuestByte(reader, device, 0xF2)) |
            (static_cast<u32>(ReadGuestByte(reader, device, 0xF3)) << 8) |
            (static_cast<u32>(ReadGuestByte(reader, device, 0xF4)) << 16) |
            (static_cast<u32>(ReadGuestByte(reader, device, 0xF5)) << 24);
        static thread_local u32 last_buttons = 0;
        static thread_local u32 last_device = 0;
        if (log || raw_buttons != last_buttons || device != last_device) {
          HLEIG_SCENE_LOG(
              kSceneInfo, kHardwareCrackLogTag,
              "input_raw=%08X device=%08X slot=%u player=%u f2=%02X "
              "up=%02X down=%02X left=%02X right=%02X cursor=%u,%u "
              "mode12=%u active44=%u a19=%u/%u y21=%u/%u x27=%u/%u "
              "latch=%u",
              raw_buttons, device, device_slot, player_index,
              ReadGuestByte(reader, device, 0xF2),
              ReadGuestByte(reader, device, 0xEB),
              ReadGuestByte(reader, device, 0xEC),
              ReadGuestByte(reader, device, 0xED),
              ReadGuestByte(reader, device, 0xEE),
              ReadGuestByte(reader, ctx.r3.u32, 0x10),
              ReadGuestByte(reader, ctx.r3.u32, 0x11),
              ReadGuestWord(reader, owner, 0x0C),
              ReadGuestByte(reader, owner, 0xC44),
              ReadGuestByte(reader, owner, 0xBD2),
              ReadGuestWord(reader, owner, 0xBC8),
              ReadGuestByte(reader, owner, 0xB92),
              ReadGuestWord(reader, owner, 0xB88),
              ReadGuestByte(reader, owner, 0xBB2),
              ReadGuestWord(reader, owner, 0xBA8),
              ReadGuestByte(reader, owner, 0xC50));
          last_buttons = raw_buttons;
          last_device = device;
        }
      }
      if (!accepted) {
        InvalidateHardwareCrackLease(
            g_hardware_crack_state,
            HostHardwareCrackRevokeReason::kSceneChanged);
        RevokeHardwareCrackTicketLocked(
            HostHardwareCrackRevokeReason::kSceneChanged);
        if (log) {
          HLEIG_SCENE_LOG(
              kSceneWarn,
              kHardwareCrackLogTag,
              "Scene relation rejected reason=level-scene-link expected=%08X "
              "observed=%08X level_ready=%d path_generation=%u scene_generation=%u",
              g_hardware_crack_state.level_container,
              scene_level_container,
              g_hardware_crack_state.level_ready ? 1 : 0,
              g_hardware_crack_state.path_generation,
              g_hardware_crack_state.scene_generation);
        }
      }
    } else {
      g_hardware_crack_state.input_context = 0;
      InvalidateHardwareCrackLease(
          g_hardware_crack_state,
          HostHardwareCrackRevokeReason::kSceneChanged);
      RevokeHardwareCrackTicketLocked(
          HostHardwareCrackRevokeReason::kSceneChanged);
      if (log) {
        const u32 input = ctx.r3.u32;
        const u32 input_scene = ReadGuestWord(reader, input, 0x0C);
        const u32 input_owner = ReadGuestWord(reader, input_scene, 0x24);
        const u32 candidate = ReadGuestWord(reader, input_scene, 0x434);
        HLEIG_SCENE_LOG(
            kSceneWarn, kHardwareCrackLogTag,
            "Scene capture rejected reason=scene-read input=%08X caller=%08X "
            "scene=%08X class=%08X owner=%08X candidate_434=%08X readable_434=%d",
            input, static_cast<u32>(ctx.lr), input_scene,
            ReadGuestWord(reader, input_scene, 0), input_owner, candidate,
            PlausiblePointer(reader, candidate) ? 1 : 0);
      }
    }
  }
  __imp__sub_82481618(ctx, base);
}

REX_EXTERN(__imp__sub_82469850);
REX_EXTERN(__imp__sub_82467A48);

// Capture the original emitter update and its raycast calls. These hooks use
// the original function arguments; they do not depend on a generated stack layout.
REX_HOOK_RAW(sub_82469850) {
  const bool capture = g_act13_scene_capture.BeginEmitter(RuntimeReader(base), ctx.r3.u32);
  __imp__sub_82469850(ctx, base);
  if (capture) g_act13_scene_capture.EndEmitter();
}

REX_HOOK_RAW(sub_82467A48) {
  const u32 emitter = ctx.r3.u32;
  if (ctx.lr != 0x82469C14 || !g_act13_scene_capture.CapturingEmitter(emitter)) {
    __imp__sub_82467A48(ctx, base);
    return;
  }
  const RuntimeReader reader(base);
  const u32 point = ctx.r4.u32;
  HostHardwareCrackRayPoint start{}, end{};
  const bool have_start = g_act13_scene_capture.ReadPoint(reader, point, start);
  __imp__sub_82467A48(ctx, base);
  const bool have_end = g_act13_scene_capture.ReadPoint(reader, point, end);
  g_act13_scene_capture.RecordRay(emitter, start, end, have_start && have_end);
}

REX_HOOK_RAW(sub_8247F4A8) {
  const u32 owner = ctx.r3.u32;
  const auto caller = ctx.lr;
  if (!ds_ignition::room::BeforeHardwareRoomUpdate(ctx, base)) return;
  const auto host_session = Act13HostSession();
  const bool probe = host_session || HostSceneHardwareCrackProbeEnabled();
  const bool diagnostic_capture = HardwareCrackHostEngineEnabled();
  const bool host_engine = host_session || (diagnostic_capture && probe);
  if (host_engine) g_act13_scene_capture.BeginUpdate(owner);
  __imp__sub_8247F4A8(ctx, base);
  ds_ignition::room::AfterHardwareRoomUpdate(owner, caller);
  if (probe) {
    static thread_local auto next_overlay_publish =
        std::chrono::steady_clock::time_point{};
    static thread_local auto next_diagnostic_log =
        std::chrono::steady_clock::time_point{};
    const auto now = std::chrono::steady_clock::now();
    const bool overlay_enabled =
#if REX_PLATFORM_ANDROID
        !host_session && HostSceneHardwareCrackOverlayEnabled();
#else
        false;
#endif
    const bool publish_overlay = now >= next_overlay_publish;
    if (publish_overlay) {
      next_overlay_publish = now + (overlay_enabled ? kHardwareCrackOverlayPublishInterval
                                                     : kHardwareCrackDiagnosticInterval);
    }
    const bool trace_update = (!host_session || diagnostic_capture) && now >= next_diagnostic_log;
    if (trace_update) {
      next_diagnostic_log = now + kHardwareCrackDiagnosticInterval;
    }
    HostHardwareCrackSnapshot snapshot;
    HostHardwareCrackReadDiagnostics diagnostics;
    HostHardwareCrackFrameTicket ticket;
    bool read_valid = false;
    bool ticket_ready = false;
    u32 sequence = 0;
    u32 valid_ticket_streak = 0;
    HostHardwareCrackPhase phase = HostHardwareCrackPhase::kOff;
    HostHardwareCrackRevokeReason revoke_reason =
        HostHardwareCrackRevokeReason::kSnapshotInvalid;
    bool rearmed_from_fallback = false;
    bool revoke_published = false;
    HostHardwareCrackAct13Frame act13_frame{};
    bool has_scene = false;
    const RuntimeReader scene_reader(base);
    {
      RuntimeReader reader(base);
      std::lock_guard lock(g_hardware_crack_mutex);
      if (g_hardware_crack_state.lifecycle.phase ==
          HostHardwareCrackPhase::kRevoking) {
        CompleteHardwareCrackGuestFallback(g_hardware_crack_state);
      } else if (g_hardware_crack_state.lifecycle.phase ==
                 HostHardwareCrackPhase::kFallback) {
        rearmed_from_fallback =
            TryRearmHardwareCrackFromFallback(g_hardware_crack_state);
      }
      sequence =
          g_hardware_crack_sequence.fetch_add(1, std::memory_order_relaxed);
      read_valid = ReadHardwareCrackShadow(
          reader,
          g_hardware_crack_state,
          owner,
          sequence,
          snapshot,
          &diagnostics);
      if (trace_update) {
        HLEIG_SCENE_LOG(
            kSceneInfo, kHardwareCrackLogTag,
            "state owner=%08X mode12=%u active44=%u a19=%u/%u "
            "y21=%u/%u x27=%u/%u latch=%u power=%.3f",
            owner,
            ReadGuestWord(reader, owner, 0x0C),
            ReadGuestByte(reader, owner, 0xC44),
            ReadGuestByte(reader, owner, 0xBD2),
            ReadGuestWord(reader, owner, 0xBC8),
            ReadGuestByte(reader, owner, 0xB92),
            ReadGuestWord(reader, owner, 0xB88),
            ReadGuestByte(reader, owner, 0xBB2),
            ReadGuestWord(reader, owner, 0xBA8),
            ReadGuestByte(reader, owner, 0xC50),
            std::bit_cast<float>(ReadGuestWord(reader, owner, 0xB6C)));
      }
      if (read_valid) {
        const auto published_ns =
            std::chrono::duration_cast<std::chrono::nanoseconds>(
                now.time_since_epoch())
                .count();
        ticket_ready =
            BuildHardwareCrackShadowTicket(g_hardware_crack_state, snapshot,
                                           static_cast<uint64_t>(published_ns), ticket) &&
            g_hardware_crack_ticket_publisher.Publish(ticket) &&
            CommitHardwareCrackTicketPublication(g_hardware_crack_state, ticket);
        if (!ticket_ready) {
          revoke_reason = HostHardwareCrackRevokeReason::kSnapshotInvalid;
          if (g_hardware_crack_state.lifecycle.phase !=
              HostHardwareCrackPhase::kFallback) {
            InvalidateHardwareCrackLease(
                g_hardware_crack_state, revoke_reason);
          }
          RevokeHardwareCrackTicketLocked(revoke_reason);
          revoke_published = true;
        }
      } else if (g_hardware_crack_state.lifecycle.revoke_reason !=
                 HostHardwareCrackRevokeReason::kNone) {
        revoke_reason = g_hardware_crack_state.lifecycle.revoke_reason;
      }
      if (!ticket_ready && !revoke_published) {
        RevokeHardwareCrackTicketLocked(revoke_reason);
      }
      if (ticket_ready && publish_overlay && overlay_enabled) {
        g_hardware_crack_view_offers[g_hardware_crack_view_offer_next] = ticket;
        g_hardware_crack_view_offer_next =
            (g_hardware_crack_view_offer_next + 1) % g_hardware_crack_view_offers.size();
        g_hardware_crack_last_view_offer = ticket.ticket_sequence;
      }
      valid_ticket_streak =
          g_hardware_crack_state.lifecycle.valid_ticket_streak;
      phase = g_hardware_crack_state.lifecycle.phase;
      if (host_engine && !read_valid) g_act13_scene_capture = {};
      has_scene = host_engine && read_valid &&
          g_act13_scene_capture.Finish(reader, snapshot, act13_frame);
#if defined(HLEIG_GODOT_STATE_BRIDGE)
      if (host_session && ticket_ready && has_scene) {
        HleigAct13Camera camera{};
        const bool have_camera = ReadAct13Camera(reader, snapshot, camera);
        PublishAct13HostState(host_session, snapshot, act13_frame, have_camera ? &camera : nullptr);
      }
#endif
    }
    if (ticket_ready) {
      if (publish_overlay && !host_session) {
        HostHardwareCrackToolInventory inventory{};
        const bool has_inventory = !has_scene && overlay_enabled &&
            ReadHardwareCrackTools(scene_reader, snapshot, inventory);
        HostScenePublishHardwareCrack(snapshot, ticket,
                                     has_scene ? &act13_frame.inventory : has_inventory ? &inventory : nullptr,
                                     has_scene ? &act13_frame.board_beams : nullptr);
      }
      if (has_scene && trace_update) {
        TraceAct13WorldRays(snapshot, act13_frame);
        const auto& green = act13_frame.world_beams[0];
        const auto& red = act13_frame.world_beams[1];
        const auto& green_end = green.legs[green.count - 1].end;
        const auto& red_end = red.legs[red.count - 1].end;
        HLEIG_SCENE_LOG(kSceneInfo, "HLEIG-HWC-ENGINE",
                            "generation=%u epoch=%u green=%zu red=%zu green_end=%.3f,%.3f,%.3f red_end=%.3f,%.3f,%.3f",
                            act13_frame.generation, act13_frame.guest_update_epoch, green.count, red.count,
                            green_end[0], green_end[1], green_end[2], red_end[0], red_end[1], red_end[2]);
      }
      if (trace_update) {
        HLEIG_SCENE_LOG(
            kSceneInfo,
            "HLEIG-HWC-SHADOW",
            "Ticket published sequence=%u track=%llu phase=%s streak=%u "
            "generation=%u path_epoch=%u level_epoch=%u scene_epoch=%u "
            "rearmed=%d",
            sequence,
            static_cast<unsigned long long>(ticket.ticket_sequence),
            HardwareCrackPhaseName(ticket.phase),
            valid_ticket_streak,
            ticket.lease_generation,
            ticket.path_epoch,
            ticket.level_build_epoch,
            ticket.scene_epoch,
            rearmed_from_fallback ? 1 : 0);
      }
    } else {
      static thread_local auto next_failure_log =
          std::chrono::steady_clock::time_point{};
      if (now >= next_failure_log) {
        next_failure_log = now + std::chrono::seconds(1);
        HLEIG_SCENE_LOG(
            kSceneInfo,
            "HLEIG-HWC-SHADOW",
            "Ticket rejected read=%d reason=%s sequence=%u generation=%u "
            "path_generation=%u scene_generation=%u scene=%08X owner=%08X "
            "expected_owner=%08X grid=%ux%u player=%u object=%08X "
            "level_container=%08X scene_level=%08X update_epoch=%u flags=%08X "
            "phase=%s revoke=%s",
            read_valid ? 1 : 0,
            diagnostics.failure,
            sequence,
            diagnostics.generation,
            diagnostics.path_generation,
            diagnostics.scene_generation,
            diagnostics.scene,
            diagnostics.owner,
            diagnostics.expected_owner,
            diagnostics.width,
            diagnostics.height,
            diagnostics.player,
            diagnostics.level_object,
            diagnostics.level_container,
            diagnostics.scene_level_container,
            diagnostics.guest_update_epoch,
            diagnostics.identity_flags,
            HardwareCrackPhaseName(phase),
            HardwareCrackRevokeReasonName(revoke_reason));
      }
    }
  }
}

#if REX_PLATFORM_ANDROID
REX_HOOK_RAW(sub_8245FF18) {
  const u32 scene = ctx.r3.u32;
  __imp__sub_8245FF18(ctx, base);
  static thread_local u32 hook_hit_count = 0;
  ++hook_hit_count;
  if (hook_hit_count <= 3) {
    HLEIG_SCENE_LOG(
        kSceneInfo,
        "HLEIG-HOSTSCENE",
        "Packet scene update hook hit=%u scene=%08X",
        hook_hit_count,
        scene);
  }
  const bool shadow_enabled = HostScenePacketShadowEnabled();
  const bool draw_lease_enabled = HostScenePacketDrawLeaseEnabled();
  const bool level_identity_enabled = HostScenePacketLevelIdentityEnabled();
  if (scene != 0 &&
      (shadow_enabled || draw_lease_enabled || level_identity_enabled)) {
    static thread_local auto next_publish = std::chrono::steady_clock::now();
    const auto now = std::chrono::steady_clock::now();
    if (now >= next_publish) {
      next_publish = now + kPacketShadowPublishInterval;
      RuntimeReader reader(base);
      HostPacketShadowSnapshot snapshot;
      HostPacketShadowReadDiagnostics diagnostics;
      static std::atomic<u32> next_sequence{1};
      const u32 sequence =
          next_sequence.fetch_add(1, std::memory_order_relaxed);
      const bool published =
          ReadPacketAttackShadow(
              reader, scene, sequence, snapshot, &diagnostics);
      if (published) {
        if (shadow_enabled) {
          HostScenePublishPacketShadow(snapshot);
        }
        if (draw_lease_enabled) {
          HostPacketDrawLeaseUpdate(snapshot);
        }
        if (level_identity_enabled) {
          static thread_local auto next_identity_log =
              std::chrono::steady_clock::time_point{};
          if (now >= next_identity_log) {
            next_identity_log = now + std::chrono::seconds(1);
            HLEIG_SCENE_LOG(
                kSceneInfo,
                kLevelIdentityLogTag,
                "scene identity verified=%d sequence=%u scene=%08X class=%08X "
                "manager=%08X container=%08X reverse=%08X global_path=%08X "
                "cached_path=%08X level=%08X flag=%u a=%d b=%d path=%s",
                snapshot.level_identity_ready ? 1 : 0,
                snapshot.sequence,
                snapshot.scene,
                snapshot.class_table,
                snapshot.engine_434,
                snapshot.container_71c0,
                snapshot.container_reverse_440,
                snapshot.global_path_pointer_3bc,
                snapshot.level_path_pointer_574,
                snapshot.level_object_474,
                snapshot.level_flag_492,
                static_cast<int32_t>(snapshot.level_parameter_a_4d4),
                static_cast<int32_t>(snapshot.level_parameter_b_4d8),
                snapshot.level_path.data());
          }
        }
      } else {
        if (draw_lease_enabled) {
          HostPacketDrawLeaseInvalidate();
        }
        static thread_local auto next_failure_log =
            std::chrono::steady_clock::time_point{};
        if ((shadow_enabled || draw_lease_enabled || level_identity_enabled) &&
            now >= next_failure_log) {
          next_failure_log = now + std::chrono::seconds(1);
          HLEIG_SCENE_LOG(
              kSceneInfo,
              "HLEIG-HOSTSCENE",
              "Packet shadow read rejected scene=%08X class=%08X sequence=%u "
              "reason=%s handle=%08X engine=%08X trail=%u/%u style=%u "
              "position=%.3f,%.3f,%.3f",
              scene,
              diagnostics.class_table,
              sequence,
              diagnostics.failure,
              diagnostics.handle_24,
              diagnostics.engine_434,
              diagnostics.trail_index_4f0,
              diagnostics.trail_capacity_504,
              diagnostics.style_478,
              diagnostics.position_x_424,
              diagnostics.position_y_428,
              diagnostics.position_z_42c);
        }
      }
    }
  }
}

REX_HOOK_RAW(sub_824774E8) {
  const u32 container = ctx.r3.u32;
  __imp__sub_824774E8(ctx, base);
  if (HostScenePacketLevelIdentityEnabled()) {
    RuntimeReader reader(base);
    u32 cached_path_pointer = 0;
    u32 cached_path_address = 0;
    const std::string returned_path = SafeGuestStringCopy(base, ctx.r3.u32);
    std::string cached_path;
    if (AddGuestOffset(container, 0x574, cached_path_address) &&
        ReadGuestU32(reader, cached_path_address, cached_path_pointer)) {
      cached_path = SafeGuestStringCopy(base, cached_path_pointer);
    }
    HLEIG_SCENE_LOG(
        kSceneInfo,
        kLevelIdentityLogTag,
        "path cache container=%08X returned_ptr=%08X returned=%s "
        "cached_ptr=%08X cached=%s equivalent=%d",
        container,
        ctx.r3.u32,
        returned_path.c_str(),
        cached_path_pointer,
        cached_path.c_str(),
        PacketAttackPathsEquivalent(returned_path, cached_path) ? 1 : 0);
  }
}

REX_HOOK_RAW(sub_824589B8) {
  const u32 manager = ctx.r3.u32;
  const u32 container = ctx.r4.u32;
  __imp__sub_824589B8(ctx, base);
  if (HostScenePacketLevelIdentityEnabled()) {
    RuntimeReader reader(base);
    u32 backref = 0;
    u32 address = 0;
    const bool read =
        AddGuestOffset(manager, 0x71C0, address) &&
        ReadGuestU32(reader, address, backref);
    HLEIG_SCENE_LOG(
        read && backref == container ? kSceneInfo : kSceneWarn,
        kLevelIdentityLogTag,
        "manager container link manager=%08X container=%08X backref=%08X "
        "verified=%d",
        manager,
        container,
        backref,
        read && backref == container ? 1 : 0);
  }
}
#endif

REX_HOOK_RAW(sub_821495F8) {
  SaveTraceObserveGuestOpen(base, ctx);
#if REX_PLATFORM_ANDROID
  if (HostScenePacketDrawLeaseEnabled()) {
    const std::string_view path = SafeGuestString(base, ctx.r3.u32);
    static thread_local u32 open_hook_hit_count = 0;
    if (++open_hook_hit_count <= 5) {
      HLEIG_SCENE_LOG(
          kSceneInfo,
          "HLEIG-DRAWLEASE",
          "File open hook hit=%u path=%.*s",
          open_hook_hit_count,
          static_cast<int>(path.size()),
          path.data());
    }
  }
#endif
  __imp__sub_821495F8(ctx, base);
}

#if REX_PLATFORM_ANDROID
REX_HOOK_RAW(sub_824A3F08) {
  if (HostScenePacketDrawLeaseEnabled()) {
    const std::string_view path = SafeGuestString(base, ctx.r4.u32);
    static thread_local u32 resource_hook_hit_count = 0;
    if (++resource_hook_hit_count <= 24) {
      HLEIG_SCENE_LOG(
          kSceneInfo,
          "HLEIG-DRAWLEASE",
          "Resource hook hit=%u path=%.*s mode=%u flag=%u",
          resource_hook_hit_count,
          static_cast<int>(path.size()),
          path.data(),
          ctx.r5.u32,
          ctx.r6.u32);
    }
    if (IsCampaignPacketAttackTurPath(path)) {
      HLEIG_SCENE_LOG(
          kSceneInfo,
          "HLEIG-DRAWLEASE",
          "Resource path request path=%.*s mode=%u flag=%u",
          static_cast<int>(path.size()),
          path.data(),
          ctx.r5.u32,
          ctx.r6.u32);
      HostPacketDrawLeaseResourceOpened(path, ctx.r5.u32, ctx.r6.u32);
    }
  }
  __imp__sub_824A3F08(ctx, base);
}

REX_HOOK_RAW(sub_824C0960) {
  if (HostScenePacketDrawLeaseEnabled()) {
    const std::string_view path = SafeGuestString(base, ctx.r4.u32);
    if (IsCampaignPacketAttackTurPath(path)) {
      HLEIG_SCENE_LOG(
          kSceneInfo,
          "HLEIG-DRAWLEASE",
          "Storage resolver request path=%.*s",
          static_cast<int>(path.size()),
          path.data());
      HostPacketDrawLeaseResourceOpened(path, 0, 0);
    }
  }
  __imp__sub_824C0960(ctx, base);
}
#endif

#endif

// These branches of sub_82113B80 write the deferred descriptor inline.
// Capture each pair after the guest has advanced the corresponding queue cursor.
REX_MIDASM_HOOK(HardwareCrackPm4RecordWorkerList, (PPCContext& ctx)) {
#if REX_PLATFORM_ANDROID
  ObserveHardwareCrackRecordedBuffer(ctx.r31.u32, ctx.r11.u32, ctx.r29.u32, 0x82113C14, 0);
#else
  (void)ctx;
#endif
}
REX_MIDASM_AT(HardwareCrackPm4RecordWorkerList, 0x82113C14, after, ctx);

REX_MIDASM_HOOK(HardwareCrackPm4RecordCommandList, (PPCContext& ctx)) {
#if REX_PLATFORM_ANDROID
  ObserveHardwareCrackRecordedBuffer(ctx.r31.u32, ctx.r29.u32, ctx.r30.u32, 0x82113C78, 0);
#else
  (void)ctx;
#endif
}
REX_MIDASM_AT(HardwareCrackPm4RecordCommandList, 0x82113C78, after, ctx);

// At this instruction the command queue has selected the physical address
// and dword count it will write to the primary ring.
REX_MIDASM_HOOK(HardwareCrackPm4Submit, (PPCContext& ctx)) {
#if REX_PLATFORM_ANDROID
  static thread_local u32 records = 0;
  const u32 slot = ctx.r23.u32;
  const bool trace = HardwareCrackPm4ProbeOn();
  if (slot >= 4096 || (!trace && !Act13HostSession())) {
    return;
  }
  RuntimeReader reader;
  u32 descriptor = 0;
  if (!AddGuestOffset(ctx.r21.u32, slot * 8, descriptor)) {
    return;
  }
  // The hook trampoline moves r1 while callbacks run. Use the guest's
  // loaded word count rather than reading its local stack slot here.
  const u32 words = ctx.r10.u32;
  if (!words || words > 0xFFFFF) {
    return;
  }
  const u32 source = ReadGuestWord(reader, descriptor, 4) & 0x1FFFFFFF;
  const u32 source_words = ReadGuestWord(reader, descriptor, 0) & 0xFFFFFF;
  const u32 target = ctx.r29.u32 & 0x1FFFFFFF;
  SubmitHardwareCrackDrawShadowBuffer(source, source_words, target, words);
  if (!trace || records >= 2048) {
    return;
  }
  ++records;
  const u32 device = ctx.r24.u32;
  HLEIG_SCENE_LOG(
      kSceneInfo, kHardwareCrackPm4LogTag,
      "kind=submit source=%08X source_words=%u target=%08X words=%u "
      "device=%08X callback=%08X scope=%08X",
      source, source_words, target, words, device, ReadGuestWord(reader, device, 0x5C18),
      g_pm4_scene_callback);
#else
  (void)ctx;
#endif
}
REX_MIDASM_AT(HardwareCrackPm4Submit, 0x8211361C, after, ctx);

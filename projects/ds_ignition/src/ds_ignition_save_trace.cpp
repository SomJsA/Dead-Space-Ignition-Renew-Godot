#include <chrono>
#include <array>
#include <atomic>
#include <cstddef>
#include <cstring>
#include <string>
#include <string_view>

#include <rex/memory.h>
#include <rex/memory/virtual_memory.h>
#include <rex/platform.h>
#include <rex/ppc/context.h>
#include <rex/ppc/hook.h>
#include <rex/ppc/recompiled_code.h>
#include <rex/types.h>

#include "leaderboard_candidate_response.h"

#if REX_PLATFORM_ANDROID
#include <android/log.h>
#include <sys/system_properties.h>
#define HLEIG_SAVE_TRACE_AVAILABLE 1
#define HLEIG_SAVE_LOG __android_log_print
#elif REX_PLATFORM_WIN32 && defined(HLEIG_GODOT_STATE_BRIDGE)
#include <cstdio>
#include <cstdlib>
#define HLEIG_SAVE_TRACE_AVAILABLE 1
#endif

#if defined(HLEIG_SAVE_TRACE_AVAILABLE) && defined(HLEIG_GODOT_STATE_BRIDGE)
#include <utility>
#include "act13_save_writer_gate.h"
#include "hleig_host_state.h"

#if REX_PLATFORM_ANDROID
extern "C" u32 rex_xam_close_completed_ignition_save_writer(u32 handle, u32 expected_bytes);
#endif
#endif

namespace {

#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
#if REX_PLATFORM_ANDROID
constexpr int kSaveTraceInfo = ANDROID_LOG_INFO;
#else
constexpr int kSaveTraceInfo = 0;

template <typename... Args>
void HLEIG_SAVE_LOG(int, const char* tag, const char* format, Args... args) {
  char message[1024];
  std::snprintf(message, sizeof(message), format, args...);
  std::fprintf(stderr, "%s %s\n", tag, message);
}
#endif
constexpr const char* kLogTag = "HLEIG-SAVE-TRACE";
// sub_8243CA48 uses a one-time startup latch and the fixed manager object.
constexpr u32 kFrontendSaveStarted = 0x8267CFE0;
constexpr u32 kSaveManager = 0x83081600;
// sub_8249DEF0 selects the name used by content create and the pump's gate.
constexpr u32 kSaveNameSlot = 0x8267CE18;
constexpr u32 kSaveConfigSlot = 0x8267CD54;
constexpr u32 kSaveEnvironmentSlot = 0x8267CD4C;
constexpr u32 kUnreadable = 0xFFFFFFFF;

struct NativeDispatch {
  u32 selector;
  u32 return_pc;
};

thread_local const NativeDispatch* g_native_dispatch = nullptr;

struct TraceBudget {
  u32 remaining;
  std::chrono::steady_clock::time_point next_sample{};

  bool Take(std::chrono::milliseconds interval = {}) {
    if (!remaining) {
      return false;
    }
    if (interval.count()) {
      const auto now = std::chrono::steady_clock::now();
      if (now < next_sample) {
        return false;
      }
      next_sample = now + interval;
    }
    --remaining;
    return true;
  }
};

bool SaveTraceEnabled() {
  static const bool enabled = [] {
#if REX_PLATFORM_ANDROID
    char value[PROP_VALUE_MAX] = {};
    const bool sampled =
        __system_property_get("debug.hleig.save_trace", value) > 0 &&
        std::strcmp(value, "1") == 0;
    HLEIG_SAVE_LOG(
        kSaveTraceInfo, kLogTag,
        "property sampled enabled=%d value=%s", sampled ? 1 : 0, value);
    return sampled;
#else
    const char* value = std::getenv("HLEIG_SAVE_TRACE");
    return value && std::string_view(value) == "1";
#endif
  }();
  return enabled;
}

#if REX_PLATFORM_ANDROID && defined(HLEIG_LEADERBOARD_TRACE_TEST_ONLY)
bool LeaderboardBufferTraceEnabled() {
  static const bool enabled = [] {
    char value[PROP_VALUE_MAX] = {};
    return __system_property_get("debug.hleig.leaderboard_trace", value) > 0 &&
           std::strcmp(value, "1") == 0;
  }();
  return enabled;
}
#endif

bool ReadGuest(u8* base, u32 address, void* data, std::size_t size) {
  if (!address || !data || !size) {
    return false;
  }
  u8* host = rex::memory::GuestPtr<u8*>(base, address);
  std::size_t readable = 0;
  rex::memory::PageAccess access = rex::memory::PageAccess::kNoAccess;
  if (!rex::memory::QueryProtect(host, readable, access) ||
      readable < size ||
      (static_cast<u8>(access) &
       static_cast<u8>(rex::memory::PageAccess::kReadOnly)) == 0) {
    return false;
  }
  std::memcpy(data, host, size);
  return true;
}

bool ReadU8(u8* base, u32 address, u32& value) {
  u8 byte = 0;
  if (!ReadGuest(base, address, &byte, sizeof(byte))) {
    return false;
  }
  value = byte;
  return true;
}

bool ReadU32(u8* base, u32 address, u32& value) {
  if (!ReadGuest(base, address, &value, sizeof(value))) {
    return false;
  }
  value = rex::byte_swap(value);
  return true;
}

#if REX_PLATFORM_ANDROID && defined(HLEIG_LEADERBOARD_TRACE_TEST_ONLY)
bool ReadU64(u8* base, u32 address, u64& value) {
  if (!ReadGuest(base, address, &value, sizeof(value))) {
    return false;
  }
  value = rex::byte_swap(value);
  return true;
}
#endif

u32 TraceWord(u8* base, u32 address, u32 offset = 0) {
  u32 value = 0;
  return address && address <= kUnreadable - offset &&
                 ReadU32(base, address + offset, value)
             ? value
             : kUnreadable;
}

u32 TraceByte(u8* base, u32 address, u32 offset = 0) {
  u32 value = 0;
  return address && address <= kUnreadable - offset &&
                 ReadU8(base, address + offset, value)
             ? value
             : kUnreadable;
}

#if defined(HLEIG_GODOT_STATE_BRIDGE)
thread_local ignition::save_writer::Witness completed_save_writer;

ignition::save_writer::Snapshot ReadSaveWriter(u8* base, u32 manager) {
  static_assert(kSaveManager == ignition::save_writer::kManager);
  const u32 payload = TraceWord(base, manager, 0x3C);
  return {manager, TraceWord(base, manager, 0x24), TraceByte(base, manager, 0x08),
          TraceWord(base, manager, 0x40), TraceByte(base, manager, 0x09),
          TraceWord(base, manager, 0xE4), payload, TraceWord(base, payload, 8),
          TraceWord(base, manager, 0x4C), TraceWord(base, manager, 0x50),
          TraceWord(base, manager, 0x10)};
}

bool ObserveHostedSaveWriter() {
#if REX_PLATFORM_WIN32
  if (!SaveTraceEnabled()) return false;
#endif
  return hleig_act13_active_session() != 0;
}
#endif

std::string SafeGuestString(u8* base, u32 address) {
  static thread_local std::array<char, 192> buffer{};
  buffer.fill('\0');
  if (!address) {
    return {};
  }
  for (std::size_t index = 0; index + 1 < buffer.size(); ++index) {
    u8 value = 0;
    if (!ReadGuest(base, address + static_cast<u32>(index), &value,
                   sizeof(value))) {
      return {};
    }
    if (!value) {
      return index ? std::string(buffer.data(), index) : std::string();
    }
    if (value < 0x20 || value > 0x7E) {
      return {};
    }
    buffer[index] = static_cast<char>(value);
  }
  return {};
}

#if REX_PLATFORM_ANDROID && defined(HLEIG_LEADERBOARD_TRACE_TEST_ONLY)
void LogLeaderboardEnumeratorBuffer(u8* base, u32 status, u32 buffer,
                                    u32 buffer_length) {
  const u32 view_count = TraceWord(base, buffer, 0);
  const u32 views_pointer = TraceWord(base, buffer, 4);
  const u32 view_id = TraceWord(base, views_pointer, 0);
  const u32 total_rows = TraceWord(base, views_pointer, 4);
  const u32 returned_rows = TraceWord(base, views_pointer, 8);
  const u32 rows_pointer = TraceWord(base, views_pointer, 12);
  u64 first_xuid = 0;
  const bool have_xuid = returned_rows != 0 && returned_rows != kUnreadable &&
                         ReadU64(base, rows_pointer, first_xuid);
  const u32 rank = have_xuid ? TraceWord(base, rows_pointer, 8) : 0;
  const std::string gamertag =
      have_xuid ? SafeGuestString(base, rows_pointer + 24) : std::string();
  const u32 column_count = have_xuid ? TraceWord(base, rows_pointer, 40) : 0;
  const u32 columns_pointer =
      have_xuid ? TraceWord(base, rows_pointer, 44) : 0;
  const u32 first_column_id = TraceWord(base, columns_pointer, 0);
  const u32 first_column_type = TraceByte(base, columns_pointer, 8);
  u64 first_column_bits = 0;
  const bool have_column_bits =
      TraceWord(base, columns_pointer, 0) != kUnreadable &&
      ReadU64(base, columns_pointer + 16, first_column_bits);
  HLEIG_SAVE_LOG(
      kSaveTraceInfo, kLogTag,
      "event=leaderboard_enumerate status=%08X buffer=%08X length=%u "
      "view_count=%u views_ptr=%08X view_id=%u total_rows=%u "
      "returned_rows=%u rows_ptr=%08X first_xuid=%016llX rank=%u "
      "gamertag=%s column_count=%u columns_ptr=%08X first_column=%u "
      "first_type=%u first_bits=%016llX",
      status, buffer, buffer_length, view_count, views_pointer, view_id,
      total_rows, returned_rows, rows_pointer,
      static_cast<unsigned long long>(first_xuid), rank, gamertag.c_str(),
      column_count, columns_pointer, first_column_id, first_column_type,
      have_column_bits ? static_cast<unsigned long long>(first_column_bits) : 0);
}
#endif

struct SaveManagerFields {
  u32 active = 0;
  u32 state = 0;
  u32 previous_state = 0;
  u32 device = 0;
  u32 device_mode = 0;
  u32 overlapped = 0;
  u32 payload = 0;
  u32 current_device = 0;
  u32 previous_device = 0;
  u32 handle = 0;
};

SaveManagerFields ReadManagerFields(u8* base, u32 manager) {
  SaveManagerFields fields;
  ReadU8(base, manager + 0x08, fields.active);
  ReadU32(base, manager + 0x24, fields.state);
  ReadU32(base, manager + 0x28, fields.previous_state);
  ReadU32(base, manager + 0x40, fields.device);
  ReadU32(base, manager + 0x44, fields.device_mode);
  ReadU32(base, manager + 0x4C, fields.overlapped);
  ReadU32(base, manager + 0x60, fields.payload);
  ReadU32(base, manager + 0x64, fields.current_device);
  ReadU32(base, manager + 0x68, fields.previous_device);
  ReadU32(base, manager + 0xE4, fields.handle);
  return fields;
}

void LogManager(u8* base, const char* event, u32 manager, u32 result = 0) {
  const SaveManagerFields fields = ReadManagerFields(base, manager);
  HLEIG_SAVE_LOG(
      kSaveTraceInfo, kLogTag,
      "event=%s manager=%08X result=%08X active=%u state=%u prev=%u "
      "device=%u mode=%u ovl=%08X payload=%08X current=%u previous=%u "
      "handle=%08X",
      event, manager, result, fields.active, fields.state, fields.previous_state,
      fields.device, fields.device_mode, fields.overlapped, fields.payload,
      fields.current_device, fields.previous_device, fields.handle);
}

bool ShouldLogOpen(std::string_view path) {
  return path.find("savedrive") != std::string_view::npos ||
         path.find("SaveGame") != std::string_view::npos ||
         path.find("vt3_save.bin") != std::string_view::npos;
}

void LogCall(const char* event, const PPCContext& ctx, u32 result = 0) {
  HLEIG_SAVE_LOG(
      kSaveTraceInfo, kLogTag,
      "event=%s result=%08X r3=%08X r4=%08X r5=%08X r6=%08X "
      "r7=%08X r8=%08X r9=%08X",
      event, result, ctx.r3.u32, ctx.r4.u32, ctx.r5.u32, ctx.r6.u32,
      ctx.r7.u32, ctx.r8.u32, ctx.r9.u32);
}

void LogFrontendSave(u8* base, const char* boundary, const char* phase,
                     u32 caller, u32 frame, u32 return_pc) {
  HLEIG_SAVE_LOG(
      kSaveTraceInfo, kLogTag,
      "event=%s_%s return_pc=%08X dispatch=%d selector=%08X dispatch_pc=%08X "
      "caller=%08X caller_state=%08X frame=%08X frame_flag=%08X "
      "frame_value=%08X frame_type=%08X started=%08X manager_ready=%08X "
      "manager_flag_0e=%08X manager_state=%08X config=%08X",
      boundary, phase, return_pc, g_native_dispatch != nullptr,
      g_native_dispatch ? g_native_dispatch->selector : 0,
      g_native_dispatch ? g_native_dispatch->return_pc : 0, caller,
      TraceWord(base, caller, 0x24), frame, TraceByte(base, frame, 4),
      TraceWord(base, frame, 0x14), TraceWord(base, frame, 0x18),
      TraceByte(base, kFrontendSaveStarted), TraceByte(base, kSaveManager, 6),
      TraceByte(base, kSaveManager, 0x0E),
      TraceWord(base, kSaveManager, 0x24), TraceWord(base, kSaveConfigSlot));
}

template <auto Original>
void TraceFrontendSave(PPCContext& ctx, u8* base, const char* boundary,
                       TraceBudget& budget,
                       std::chrono::milliseconds interval = {}) {
  if (!SaveTraceEnabled() || !budget.Take(interval)) {
    Original(ctx, base);
    return;
  }
  const u32 caller = ctx.r3.u32;
  const u32 frame = ctx.r4.u32;
  const u32 return_pc = static_cast<u32>(ctx.lr);
  LogFrontendSave(base, boundary, "before", caller, frame, return_pc);
  Original(ctx, base);
  LogFrontendSave(base, boundary, "after", caller, frame, return_pc);
}

void LogManagerPump(u8* base, const char* event, u32 manager, u32 return_pc,
                    u32 result) {
  const SaveManagerFields fields = ReadManagerFields(base, manager);
  HLEIG_SAVE_LOG(
      kSaveTraceInfo, kLogTag,
      "event=%s manager=%08X result=%08X active=%u state=%u prev=%u "
      "device=%u mode=%u ovl=%08X payload=%08X current=%u previous=%u "
      "handle=%08X return_pc=%08X config=%08X ready=%08X state_enabled=%08X",
      event, manager, result, fields.active, fields.state, fields.previous_state,
      fields.device, fields.device_mode, fields.overlapped, fields.payload,
      fields.current_device, fields.previous_device, fields.handle, return_pc,
      TraceWord(base, kSaveConfigSlot), TraceByte(base, manager, 6),
      TraceByte(base, manager, 7));
}
#endif

std::atomic<u32> g_read_calls{0};
std::atomic<u32> g_save_flow_sequence{0};

}  // namespace

REX_EXTERN(__imp__sub_8249D608);
REX_EXTERN(__imp__sub_8249DA60);
REX_EXTERN(__imp__sub_8249DFA0);
REX_EXTERN(__imp__sub_8249D218);
REX_EXTERN(__imp__sub_82149D30);
REX_EXTERN(__imp__sub_8249E620);
REX_EXTERN(__imp__sub_8214A428);
REX_EXTERN(__imp__sub_8214A4C8);
REX_EXTERN(__imp__sub_82338118);
REX_EXTERN(__imp__sub_823EDFB8);
REX_EXTERN(__imp__sub_8243C548);
REX_EXTERN(__imp__sub_8243C7C0);
REX_EXTERN(__imp__sub_8243CA48);
REX_EXTERN(__imp__sub_8243CAD0);
REX_EXTERN(__imp__sub_82476D88);
REX_EXTERN(__imp__sub_8249D528);
REX_EXTERN(__imp__sub_8249D380);
REX_EXTERN(__imp__sub_8249D6B8);
REX_EXTERN(__imp__sub_8249DEF0);
REX_EXTERN(__imp__sub_8249E3C0);
REX_EXTERN(__imp__sub_8214C7D0);

void SaveTraceObserveGuestOpen(u8* base, const PPCContext& ctx) {
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  if (SaveTraceEnabled()) {
    const std::string path = SafeGuestString(base, ctx.r3.u32);
    if (ShouldLogOpen(path)) {
      HLEIG_SAVE_LOG(
          kSaveTraceInfo, kLogTag,
          "event=open path_ptr=%08X path=%s r4=%08X r5=%08X r6=%08X "
          "r7=%08X r8=%08X r9=%08X",
          ctx.r3.u32, path.c_str(), ctx.r4.u32, ctx.r5.u32, ctx.r6.u32,
          ctx.r7.u32, ctx.r8.u32, ctx.r9.u32);
    }
  }
#else
  (void)base;
  (void)ctx;
#endif
}

void SaveTraceObserveCampaignRequest(u8* base, const PPCContext& ctx) {
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  static thread_local TraceBudget budget{32};
  if (SaveTraceEnabled() && budget.Take()) {
    LogFrontendSave(base, "campaign_request", "before", ctx.r3.u32, ctx.r4.u32,
                    static_cast<u32>(ctx.lr));
  }
#else
  (void)base;
  (void)ctx;
#endif
}

REX_HOOK_RAW(sub_8214A4C8) {
  const u32 user_index = ctx.r3.u32;
  const u32 device_id = ctx.r4.u32;
  const u32 content_type = ctx.r5.u32;
  const u32 content_flags = ctx.r6.u32;
  const u32 items_per_enumerate = ctx.r7.u32;
  const u32 buffer_size_ptr = ctx.r8.u32;
  const u32 handle_out = ctx.r9.u32;
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  if (SaveTraceEnabled()) {
    const u32 sequence = g_save_flow_sequence.fetch_add(1, std::memory_order_relaxed) + 1;
    HLEIG_SAVE_LOG(
        kSaveTraceInfo, kLogTag,
        "event=content_enumerator_before seq=%u user=%u device=%u type=%u "
        "flags=%08X items=%u buffer_size_ptr=%08X handle_out=%08X",
        sequence, user_index, device_id, content_type, content_flags,
        items_per_enumerate, buffer_size_ptr, handle_out);
  }
#endif
  __imp__sub_8214A4C8(ctx, base);
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  if (SaveTraceEnabled()) {
    const u32 sequence = g_save_flow_sequence.fetch_add(1, std::memory_order_relaxed) + 1;
    u32 buffer_size = 0;
    u32 handle = 0;
    const bool have_buffer_size = ReadU32(base, buffer_size_ptr, buffer_size);
    const bool have_handle = ReadU32(base, handle_out, handle);
    HLEIG_SAVE_LOG(
        kSaveTraceInfo, kLogTag,
        "event=content_enumerator_after seq=%u status=%08X buffer_size=%08X "
        "buffer_read=%d handle=%08X handle_read=%d",
        sequence, ctx.r3.u32, buffer_size, have_buffer_size ? 1 : 0, handle,
        have_handle ? 1 : 0);
  }
#endif
}

REX_HOOK_RAW(sub_8214C7D0) {
  const u32 handle = ctx.r3.u32;
  const u32 items_returned_ptr = ctx.r6.u32;
  const u32 buffer = ctx.r4.u32;
  const u32 buffer_length = ctx.r5.u32;
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  if (SaveTraceEnabled()) {
    const u32 sequence = g_save_flow_sequence.fetch_add(1, std::memory_order_relaxed) + 1;
    HLEIG_SAVE_LOG(
        kSaveTraceInfo, kLogTag,
        "event=content_enumerate_before seq=%u handle=%08X buffer=%08X "
        "buffer_length=%u count_out=%08X",
        sequence, handle, buffer, buffer_length, items_returned_ptr);
  }
#endif
  __imp__sub_8214C7D0(ctx, base);
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
#if REX_PLATFORM_ANDROID && defined(HLEIG_LEADERBOARD_TRACE_TEST_ONLY)
  if (LeaderboardBufferTraceEnabled()) {
    u32 candidate_status = ctx.r3.u32;
    if (hleig::leaderboard_candidate::TryWriteTraceRouteResult(
            buffer, buffer_length, items_returned_ptr, candidate_status)) {
      ctx.r3.u32 = candidate_status;
    }
  }
  if (LeaderboardBufferTraceEnabled()) {
    LogLeaderboardEnumeratorBuffer(base, ctx.r3.u32, buffer, buffer_length);
  }
#endif
  if (SaveTraceEnabled()) {
    const u32 sequence = g_save_flow_sequence.fetch_add(1, std::memory_order_relaxed) + 1;
    u32 item_count = 0;
    u32 first_device = 0;
    u32 first_type = 0;
    const bool have_count = ReadU32(base, items_returned_ptr, item_count);
    const bool have_first = item_count != 0 && buffer != 0 &&
                            ReadU32(base, buffer, first_device) &&
                            ReadU32(base, buffer + 4, first_type);
    const std::string first_file =
        have_first ? SafeGuestString(base, buffer + 0x108) : std::string();
    HLEIG_SAVE_LOG(
        kSaveTraceInfo, kLogTag,
        "event=content_enumerate_after seq=%u status=%08X count=%u count_read=%d "
        "first_device=%u first_type=%u first_file=%s",
        sequence, ctx.r3.u32, item_count, have_count ? 1 : 0, first_device,
        first_type, first_file.c_str());
  }
#endif
}

REX_HOOK_RAW(sub_8214A428) {
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  if (SaveTraceEnabled()) {
    HLEIG_SAVE_LOG(
        kSaveTraceInfo, kLogTag,
        "event=content_create_before r3=%08X r4=%08X r5=%08X "
        "r6=%08X r7=%08X r8=%08X r9=%08X overlapped=%08X",
        ctx.r3.u32, ctx.r4.u32, ctx.r5.u32, ctx.r6.u32, ctx.r7.u32,
        ctx.r8.u32, ctx.r9.u32, TraceWord(base, ctx.r1.u32, 0x54));
  }
#endif
  __imp__sub_8214A428(ctx, base);
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  if (SaveTraceEnabled()) {
    HLEIG_SAVE_LOG(
        kSaveTraceInfo, kLogTag,
        "event=content_create_after result=%08X r4=%08X r5=%08X r6=%08X",
        ctx.r3.u32, ctx.r4.u32, ctx.r5.u32, ctx.r6.u32);
  }
#endif
}

REX_HOOK_RAW(sub_8249D380) {
  const u32 manager = ctx.r3.u32;
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  if (SaveTraceEnabled()) {
    static thread_local auto next_log = std::chrono::steady_clock::time_point{};
    const auto now = std::chrono::steady_clock::now();
    if (now >= next_log) {
      next_log = now + std::chrono::milliseconds(200);
      LogManager(base, "device_poll_before", manager);
    }
  }
#endif
  __imp__sub_8249D380(ctx, base);
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  if (SaveTraceEnabled()) {
    LogManager(base, "device_poll_after", manager, ctx.r3.u32);
  }
#endif
}

REX_HOOK_RAW(sub_8249D6B8) {
  const u32 manager = ctx.r3.u32;
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  if (SaveTraceEnabled()) {
    static thread_local auto next_log = std::chrono::steady_clock::time_point{};
    const auto now = std::chrono::steady_clock::now();
    if (now >= next_log) {
      next_log = now + std::chrono::milliseconds(200);
      LogManager(base, "content_poll_before", manager);
    }
  }
#endif
  __imp__sub_8249D6B8(ctx, base);
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  if (SaveTraceEnabled()) {
    LogManager(base, "content_poll_after", manager, ctx.r3.u32);
  }
#endif
}

REX_HOOK_RAW(sub_82338118) {
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  if (SaveTraceEnabled()) {
    LogCall("profile_branch_before", ctx);
  }
#endif
  __imp__sub_82338118(ctx, base);
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  if (SaveTraceEnabled()) {
    LogCall("profile_branch_after", ctx, ctx.r3.u32);
  }
#endif
}

#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
// The thunk tail-dispatches by selector, so retain it across the guest call.
REX_HOOK_RAW(sub_82476D88) {
  if (!SaveTraceEnabled()) {
    __imp__sub_82476D88(ctx, base);
    return;
  }
  const NativeDispatch dispatch{ctx.r4.u32, static_cast<u32>(ctx.lr)};
  const NativeDispatch* previous = g_native_dispatch;
  g_native_dispatch = &dispatch;
  __imp__sub_82476D88(ctx, base);
  g_native_dispatch = previous;
}

REX_HOOK_RAW(sub_8249DEF0) {
  static thread_local TraceBudget budget{32};
  const bool trace = SaveTraceEnabled() && budget.Take();
  const u32 return_pc = static_cast<u32>(ctx.lr);
  const u32 environment = trace ? TraceWord(base, kSaveEnvironmentSlot) : 0;
  const u32 selector = trace ? TraceWord(base, environment, 0x6378) : 0;
  __imp__sub_8249DEF0(ctx, base);
  if (trace) {
    HLEIG_SAVE_LOG(
        kSaveTraceInfo, kLogTag,
        "event=save_config_selected return_pc=%08X config_selector=%08X "
        "name_ptr=%08X config=%08X",
        return_pc, selector, TraceWord(base, kSaveNameSlot),
        TraceWord(base, kSaveConfigSlot));
  }
}

REX_HOOK_RAW(sub_8243C7C0) {
  static thread_local TraceBudget budget{32};
  const bool trace = SaveTraceEnabled() && budget.Take();
  const u32 return_pc = static_cast<u32>(ctx.lr);
  if (trace) {
    HLEIG_SAVE_LOG(kSaveTraceInfo, kLogTag,
                        "event=save_collection_before return_pc=%08X", return_pc);
  }
  __imp__sub_8243C7C0(ctx, base);
  if (trace) {
    HLEIG_SAVE_LOG(kSaveTraceInfo, kLogTag,
                        "event=save_collection_after return_pc=%08X", return_pc);
  }
}

REX_HOOK_RAW(sub_823EDFB8) {
  // The collection walk branches on the type returned to this call site.
  constexpr u32 kSaveCollectionLookupReturnPc = 0x8243C7F0;
  static thread_local TraceBudget budget{32};
  const bool trace = ctx.lr == kSaveCollectionLookupReturnPc &&
                     SaveTraceEnabled() && budget.Take();
  const u32 output = ctx.r3.u32;
  const u32 key = ctx.r4.u32;
  __imp__sub_823EDFB8(ctx, base);
  if (trace) {
    HLEIG_SAVE_LOG(
        kSaveTraceInfo, kLogTag,
        "event=save_collection_lookup key=%08X value=%08X type=%08X",
        key, TraceWord(base, output), TraceWord(base, output, 4));
  }
}

REX_HOOK_RAW(sub_8243C548) {
  static thread_local TraceBudget budget{512};
  TraceFrontendSave<__imp__sub_8243C548>(ctx, base, "frontend_save_ready", budget,
                                        std::chrono::milliseconds(500));
}
#endif

REX_HOOK_RAW(sub_8243CA48) {
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  static thread_local TraceBudget budget{32};
  TraceFrontendSave<__imp__sub_8243CA48>(ctx, base, "frontend_save_start", budget);
#else
  __imp__sub_8243CA48(ctx, base);
#endif
}

REX_HOOK_RAW(sub_8243CAD0) {
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  static thread_local TraceBudget budget{512};
  TraceFrontendSave<__imp__sub_8243CAD0>(ctx, base, "frontend_save_pump", budget,
                                        std::chrono::milliseconds(500));
#else
  __imp__sub_8243CAD0(ctx, base);
#endif
}

REX_HOOK_RAW(sub_8249D528) {
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  if (SaveTraceEnabled()) {
    LogManager(base, "state_transition_before", ctx.r3.u32);
  }
#endif
  __imp__sub_8249D528(ctx, base);
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  if (SaveTraceEnabled()) {
    LogManager(base, "state_transition_after", ctx.r3.u32, ctx.r3.u32);
  }
#endif
}

#if defined(HLEIG_SAVE_TRACE_AVAILABLE) && defined(HLEIG_GODOT_STATE_BRIDGE)
REX_HOOK_RAW(sub_8249DFA0) {
  const u32 manager = ctx.r3.u32;
  const bool trace = manager == kSaveManager && SaveTraceEnabled();
  const bool observe_start = manager == kSaveManager && ObserveHostedSaveWriter() &&
      TraceByte(base, manager, 0x08) == 0;
  ignition::save_writer::Snapshot before{};
  if (observe_start) {
    completed_save_writer = {};
    before = ReadSaveWriter(base, manager);
  }
  if (trace) {
    // The writer reads decimal offset 60 in the guest instruction.
    const u32 payload_context = TraceWord(base, manager, 0x3C);
    HLEIG_SAVE_LOG(kSaveTraceInfo, kLogTag,
        "event=saveio_guest_writer_enter manager=%08X state=%u active=%u device=%u "
        "handle=%08X expected_bytes=%u phase_flag=%u",
        manager, TraceWord(base, manager, 0x24), TraceByte(base, manager, 0x08),
        TraceWord(base, manager, 0x40), TraceWord(base, manager, 0xE4),
        TraceWord(base, payload_context, 8), TraceByte(base, manager, 9));
  }
  __imp__sub_8249DFA0(ctx, base);
  if (observe_start) {
    completed_save_writer = ignition::save_writer::ObserveWrite(
        before, ReadSaveWriter(base, manager), ctx.r3.u32);
  }
  if (trace) {
    HLEIG_SAVE_LOG(kSaveTraceInfo, kLogTag,
        "event=saveio_guest_writer_return manager=%08X writer_result=%08X state=%u active=%u "
        "device=%u io_status=%08X io_info=%u handle=%08X",
        manager, ctx.r3.u32, TraceWord(base, manager, 0x24), TraceByte(base, manager, 0x08),
        TraceWord(base, manager, 0x40), TraceWord(base, manager, 0x4C),
        TraceWord(base, manager, 0x50), TraceWord(base, manager, 0xE4));
  }
}

REX_HOOK_RAW(sub_82149D30) {
  const bool observe = ignition::save_writer::MatchesCompletionCall(
      completed_save_writer, static_cast<u32>(ctx.lr), ctx.r31.u32, ctx.r3.u32, ctx.r4.u32,
      ctx.r5.u32, ctx.r6.u32) && ObserveHostedSaveWriter();
  __imp__sub_82149D30(ctx, base);
  if (observe) {
    const auto state = ReadSaveWriter(base, kSaveManager);
    completed_save_writer.completion_confirmed = ignition::save_writer::MatchesCompletedWrite(
        completed_save_writer, state, ctx.r3.u32);
    if (SaveTraceEnabled()) {
      HLEIG_SAVE_LOG(kSaveTraceInfo, kLogTag,
          "event=saveio_compat_writer_completion pc=82149D30 lr=8249D9B0 handle=%08X "
          "result=%08X iosb=%08X completed=%u confirmed=%u",
          state.handle, ctx.r3.u32, state.io_status, state.completed_bytes,
          u32(completed_save_writer.completion_confirmed));
    }
  }
}

REX_HOOK_RAW(sub_8249D218) {
  if (ctx.lr == ignition::save_writer::kMetadataReopenLink && ctx.r3.u32 == kSaveManager &&
      ObserveHostedSaveWriter()) {
    const auto witness = std::exchange(completed_save_writer, {});
    const auto state = ReadSaveWriter(base, ctx.r3.u32);
    if (ignition::save_writer::CanReleaseWriter(witness, state, static_cast<u32>(ctx.lr),
                                                  ctx.r31.u32, ctx.r30.u32)) {
#if REX_PLATFORM_ANDROID
      const u32 result = rex_xam_close_completed_ignition_save_writer(state.handle, state.completed_bytes);
      if (SaveTraceEnabled()) {
        HLEIG_SAVE_LOG(kSaveTraceInfo, kLogTag,
            "event=saveio_completed_writer_close pc=8249D218 lr=8249D9D4 handle=%08X "
            "expected=%u completed=%u result=%08X",
            state.handle, state.expected_bytes, state.completed_bytes, result);
      }
#else
      HLEIG_SAVE_LOG(kSaveTraceInfo, kLogTag,
          "event=saveio_guest_metadata_reopen handle=%08X expected=%u completed=%u",
          state.handle, state.expected_bytes, state.completed_bytes);
#endif
    } else if (SaveTraceEnabled()) {
      HLEIG_SAVE_LOG(kSaveTraceInfo, kLogTag,
          "event=saveio_completed_writer_close_rejected pc=8249D218 lr=8249D9D4 "
          "handle=%08X io_status=%08X io_information=%u completed=%u completion_error=%08X",
          state.handle, state.io_status, state.io_information, state.completed_bytes, ctx.r30.u32);
    }
  }
  __imp__sub_8249D218(ctx, base);
}
#endif

REX_HOOK_RAW(sub_8249E3C0) {
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  static thread_local TraceBudget budget{512};
  const bool trace = SaveTraceEnabled() &&
                     budget.Take(std::chrono::milliseconds(500));
  const u32 manager = ctx.r3.u32;
  const u32 return_pc = static_cast<u32>(ctx.lr);
  if (trace) {
    LogManagerPump(base, "manager_pump_before", manager, return_pc, 0);
  }
#endif
  __imp__sub_8249E3C0(ctx, base);
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  if (trace) {
    LogManagerPump(base, "manager_pump_after", manager, return_pc, ctx.r3.u32);
  }
#endif
}

REX_HOOK_RAW(sub_8249D608) {
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  if (SaveTraceEnabled()) {
    static thread_local auto next_log = std::chrono::steady_clock::time_point{};
    const auto now = std::chrono::steady_clock::now();
    if (now >= next_log) {
      next_log = now + std::chrono::milliseconds(200);
      LogManager(base, "readiness_before", ctx.r3.u32);
    }
  }
#endif
  __imp__sub_8249D608(ctx, base);
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  if (SaveTraceEnabled()) {
    LogManager(base, "readiness_after", ctx.r3.u32);
  }
#endif
}

REX_HOOK_RAW(sub_8249DA60) {
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  const u32 manager = ctx.r3.u32;
  if (SaveTraceEnabled()) {
    LogManager(base, "create_before", manager);
  }
#endif
  __imp__sub_8249DA60(ctx, base);
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  if (SaveTraceEnabled()) {
    LogManager(base, "create_after", manager, ctx.r3.u32);
  }
#endif
}

REX_HOOK_RAW(sub_8249E620) {
  const u32 manager = ctx.r3.u32;
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  if (SaveTraceEnabled()) {
    LogManager(base, "read_before", manager);
    if (g_read_calls.fetch_add(1, std::memory_order_relaxed) < 32) {
      HLEIG_SAVE_LOG(
          kSaveTraceInfo, kLogTag, "event=read_call manager=%08X", manager);
    }
  }
#endif
  __imp__sub_8249E620(ctx, base);
#if defined(HLEIG_SAVE_TRACE_AVAILABLE)
  if (SaveTraceEnabled()) {
    // This guest callback returns progress and completion tokens as well as errors.
    LogManager(base, "read_after", manager, ctx.r3.u32);
  }
#endif
}

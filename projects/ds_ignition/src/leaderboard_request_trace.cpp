#include <array>
#include <atomic>
#include <bit>
#include <cmath>
#include <cstddef>
#include <cstring>
#include <deque>
#include <limits>
#include <span>

#include <rex/kernel/title_runtime.h>
#include <rex/platform.h>
#include <rex/ppc/context.h>
#include <rex/ppc/hook.h>
#include <rex/types.h>

#include "leaderboard_candidate_encoding.h"
#include "leaderboard_candidate_response.h"

#if defined(HLEIG_LEADERBOARD_TRACE_TEST_ONLY)
#include "ds_ignition_funcs.h"
#endif

#if REX_PLATFORM_ANDROID
#include <android/log.h>
#include <sys/system_properties.h>
#endif

#if defined(HLEIG_LEADERBOARD_TRACE_TEST_ONLY) && REX_PLATFORM_ANDROID

namespace {

constexpr const char* kLogTag = "HLEIG-LB-REQ";
constexpr u32 kSigninManager = 0x8257CA5C;
constexpr u32 kScoreServiceTable = 0x8253740C;
constexpr u32 kSelectionOffset = 0x10;
constexpr u32 kRequestStateOffset = 0x8E0;

std::atomic<u64> g_requested_session{0};

struct PendingLeaderboardTime {
  double milliseconds;
  u64 xuid;
  u32 view_id;
  u32 generation;
};

thread_local std::deque<PendingLeaderboardTime>
    g_pending_leaderboard_times;

struct RequestedSessionSnapshot {
  u32 view_id;
  u32 generation;
};

RequestedSessionSnapshot CurrentRequestedSession() {
  const u64 raw = g_requested_session.load(std::memory_order_acquire);
  return {
      .view_id = static_cast<u32>(raw),
      .generation = static_cast<u32>(raw >> 32),
  };
}

u64 SyntheticLocalXuid() {
  return hleig::leaderboard_candidate::kSyntheticLeaderboardXuidBase;
}

bool TraceEnabled() {
  std::array<char, PROP_VALUE_MAX> value{};
  return __system_property_get("debug.hleig.leaderboard_trace", value.data()) > 0 &&
         value[0] == '1';
}

struct TraceBudget {
  u32 remaining = 64;

  bool Take() {
    if (!remaining) {
      return false;
    }
    --remaining;
    return true;
  }
};

class GuestReader final {
 public:
  GuestReader() : memory_(REX_GUEST_MEMORY()) {}

  bool Read(u32 address, void* data, std::size_t size) const {
    return memory_ && address && data && size &&
           memory_->CopyFrom(
               address,
               std::span(static_cast<std::byte*>(data), size));
  }

  bool ReadU8(u32 address, u32& value) const {
    u8 byte = 0;
    if (!Read(address, &byte, sizeof(byte))) {
      return false;
    }
    value = byte;
    return true;
  }

  bool ReadU16(u32 address, u32& value) const {
    u16 raw = 0;
    if (!Read(address, &raw, sizeof(raw))) {
      return false;
    }
    value = rex::byte_swap(raw);
    return true;
  }

  bool ReadU32(u32 address, u32& value) const {
    u32 raw = 0;
    if (!Read(address, &raw, sizeof(raw))) {
      return false;
    }
    value = rex::byte_swap(raw);
    return true;
  }

  bool ReadU64(u32 address, u64& value) const {
    u64 raw = 0;
    if (!Read(address, &raw, sizeof(raw))) {
      return false;
    }
    value = rex::byte_swap(raw);
    return true;
  }

 private:
  const rex::kernel::GuestMemory* memory_;
};

class GuestWriter final {
 public:
  GuestWriter() : memory_(REX_GUEST_MEMORY()) {}

  bool Write(u32 address, const void* data, std::size_t size) const {
    return memory_ && address && data && size &&
           memory_->CopyTo(
               address,
               std::span(static_cast<const std::byte*>(data), size));
  }

 private:
  rex::kernel::GuestMemory* memory_;
};

void WriteBe16(u8* data, u16 value) {
  data[0] = static_cast<u8>(value >> 8);
  data[1] = static_cast<u8>(value);
}

void WriteBe32(u8* data, u32 value) {
  data[0] = static_cast<u8>(value >> 24);
  data[1] = static_cast<u8>(value >> 16);
  data[2] = static_cast<u8>(value >> 8);
  data[3] = static_cast<u8>(value);
}

void WriteBe64(u8* data, u64 value) {
  WriteBe32(data, static_cast<u32>(value >> 32));
  WriteBe32(data + 4, static_cast<u32>(value));
}

u32 CandidateResponseMode() {
  std::array<char, PROP_VALUE_MAX> value{};
  if (__system_property_get("debug.hleig.leaderboard_candidate_response",
                            value.data()) <= 0) {
    return 0;
  }
  if (std::strcmp(value.data(), "1") == 0) {
    return 1;
  }
  if (std::strcmp(value.data(), "2") == 0) {
    return 2;
  }
  return 0;
}

bool TimeTickOverrideEnabled() {
  static const bool enabled = [] {
    std::array<char, PROP_VALUE_MAX> value{};
    return __system_property_get("debug.hleig.leaderboard_time_override",
                                 value.data()) > 0 &&
           value[0] == '1';
  }();
  return enabled;
}

bool AddOffset(u32 base, u32 offset, u32& address) {
  if (!base || base > std::numeric_limits<u32>::max() - offset) {
    return false;
  }
  address = base + offset;
  return true;
}

u32 ReadWord(const GuestReader& reader, u32 object, u32 offset) {
  u32 address = 0;
  u32 value = 0;
  return object && AddOffset(object, offset, address) &&
                 reader.ReadU32(address, value)
             ? value
             : 0;
}

u8 ReadByte(const GuestReader& reader, u32 object, u32 offset) {
  u32 address = 0;
  u32 value = 0;
  return object && AddOffset(object, offset, address) &&
                 reader.ReadU8(address, value)
             ? static_cast<u8>(value)
             : 0;
}

u64 ReadQword(const GuestReader& reader, u32 object, u32 offset) {
  u32 address = 0;
  u64 value = 0;
  return object && AddOffset(object, offset, address) &&
                 reader.ReadU64(address, value)
             ? value
             : 0;
}

struct SelectionSummary {
  u32 count = 0;
  u32 first_xuid_high16 = 0;
  u64 first_xuid = 0;
  u32 record_count = 0;
};

SelectionSummary ReadSelection(const GuestReader& reader, u32 selection) {
  SelectionSummary summary;
  u32 count_address = 0;
  if (!selection || !AddOffset(selection, 0, count_address) ||
      !reader.ReadU8(count_address, summary.count)) {
    return summary;
  }
  summary.record_count = std::min(summary.count, 4u);
  if (summary.record_count) {
    const u32 first_record = selection + 8;
    summary.first_xuid = ReadQword(reader, first_record, 8);
    summary.first_xuid_high16 = static_cast<u32>(summary.first_xuid >> 48);
  }
  return summary;
}

bool HasSelectedPointer(const GuestReader& reader, u32 pointers, u32 count) {
  for (u32 index = 0; index < std::min(count, 8u); ++index) {
    const u32 pointer = ReadWord(reader, pointers, index * 4);
    if (pointer) {
      return true;
    }
  }
  return false;
}

void LogHookContext(
    const char* hook,
    const PPCContext& ctx,
    const GuestReader& reader,
    u32 outer,
    u32 selection,
    u32 state) {
  const SelectionSummary selected = ReadSelection(reader, selection);
  const u32 manager = ReadWord(reader, kSigninManager, 0);
  const u32 signin = ReadWord(reader, manager, 4);
  const u64 manager_xuid = ReadQword(reader, manager, 0x18);
  const u32 state72 = ReadWord(reader, state, 72);
  const u32 state318 = ReadWord(reader, state, 0x318);
  const u32 state320 = ReadByte(reader, state, 0x320);
  __android_log_print(
      ANDROID_LOG_INFO,
      kLogTag,
      "event=%s entry lr=%08X r3=%08X r4=%08X r5=%08X r6=%08X r7=%08X "
      "r8=%08X outer=%08X selection=%08X selection_count=%u "
      "first_xuid=%016llX first_xuid_high16=%04X manager=%08X signin=%u "
      "manager_xuid=%016llX state=%08X state72=%u state318=%08X state320=%u",
      hook,
      static_cast<u32>(ctx.lr),
      ctx.r3.u32,
      ctx.r4.u32,
      ctx.r5.u32,
      ctx.r6.u32,
      ctx.r7.u32,
      ctx.r8.u32,
      outer,
      selection,
      selected.count,
      static_cast<unsigned long long>(selected.first_xuid),
      selected.first_xuid_high16,
      manager,
      signin,
      static_cast<unsigned long long>(manager_xuid),
      state,
      state72,
      state318,
      state320);
}

void LogSimpleHook(const char* hook, const PPCContext& ctx) {
  __android_log_print(
      ANDROID_LOG_INFO,
      kLogTag,
      "event=%s lr=%08X r3=%08X r4=%08X r5=%08X r6=%08X r7=%08X r8=%08X",
      hook,
      static_cast<u32>(ctx.lr),
      ctx.r3.u32,
      ctx.r4.u32,
      ctx.r5.u32,
      ctx.r6.u32,
      ctx.r7.u32,
      ctx.r8.u32);
}

}  // namespace

REX_HOOK_RAW(sub_8214C7F0) {
  const u32 lr = static_cast<u32>(ctx.lr);
  if (lr == 0x824B6870 && TraceEnabled()) {
    static thread_local TraceBudget preflight_budget;
    if (preflight_budget.Take()) {
      const u32 overlapped = ctx.r3.u32;
      __imp__sub_8214C7F0(ctx, base);
      __android_log_print(
          ANDROID_LOG_INFO, kLogTag,
          "event=guest_score_preflight stage=completion lr=%08X "
          "overlapped=%08X result=%08X",
          lr, overlapped, ctx.r3.u32);
      return;
    }
  }
  const char* lane = nullptr;
  u32 message = 0x000B0025;
  u32 owner_offset = 668;
  switch (lr) {
    case 0x824B33E8:
      lane = "score_write";
      break;
    case 0x824B3AB0:
      lane = "session_end";
      message = 0x000B0015;
      break;
    case 0x824B3DE0:
      lane = "zero_view_write";
      owner_offset = 184;
      break;
  }

  static thread_local TraceBudget budget;
  if (lane == nullptr || !TraceEnabled() || !budget.Take()) {
    __imp__sub_8214C7F0(ctx, base);
    return;
  }

  static std::atomic<u32> sequence{0};
  const u32 call_sequence = sequence.fetch_add(1, std::memory_order_relaxed) + 1;
  const u32 overlapped_address = ctx.r3.u32;
  const u32 owner = overlapped_address >= owner_offset ? overlapped_address - owner_offset : 0;
  __imp__sub_8214C7F0(ctx, base);
  __android_log_print(
      ANDROID_LOG_INFO,
      kLogTag,
      "event=guest_overlapped_completion seq=%u lr=%08X message=%08X "
      "lane=%s owner=%08X overlapped_address=%08X result=%08X",
      call_sequence,
      lr,
      message,
      lane,
      owner,
      overlapped_address,
      ctx.r3.u32);
}

REX_HOOK_RAW(sub_824B6728) {
  if (!TraceEnabled()) {
    __imp__sub_824B6728(ctx, base);
    return;
  }
  const u32 manager = ctx.r3.u32;
  const GuestReader reader;
  const u32 state_before = ReadWord(reader, manager, 72);
  __imp__sub_824B6728(ctx, base);
  const u32 state_after = ReadWord(reader, manager, 72);
  static thread_local TraceBudget budget;
  if (state_before != state_after && budget.Take()) {
    const u32 session = ReadWord(reader, manager, 792);
    __android_log_print(
        ANDROID_LOG_INFO, kLogTag,
        "event=guest_score_preflight stage=state manager=%08X "
        "before=%u after=%u session=%08X session_flags=%02X",
        manager, state_before, state_after, session,
        static_cast<u32>(ReadByte(reader, session, 9)));
  }
}

REX_HOOK_RAW(sub_823311A0) {
  static thread_local TraceBudget budget;
  if (static_cast<u32>(ctx.lr) != 0x824B683C || !TraceEnabled() || !budget.Take()) {
    __imp__sub_823311A0(ctx, base);
    return;
  }
  const u32 participants = ctx.r3.u32;
  const u32 manager = ctx.r4.u32;
  const u32 overlapped = ctx.r7.u32;
  __imp__sub_823311A0(ctx, base);
  __android_log_print(
      ANDROID_LOG_INFO, kLogTag,
      "event=guest_score_preflight stage=start lr=824B683C "
      "participants=%u manager=%08X overlapped=%08X result=%08X",
      participants, manager, overlapped, ctx.r3.u32);
}

REX_HOOK_RAW(sub_82331450) {
  static thread_local TraceBudget budget;
  if (static_cast<u32>(ctx.lr) != 0x823311DC || ctx.r3.u32 != 0x704 ||
      !TraceEnabled() || !budget.Take()) {
    __imp__sub_82331450(ctx, base);
    return;
  }
  const u32 output = ctx.r4.u32;
  const GuestReader reader;
  const u32 table = ReadWord(reader, kScoreServiceTable, 0);
  __imp__sub_82331450(ctx, base);
  __android_log_print(
      ANDROID_LOG_INFO, kLogTag,
      "event=guest_score_preflight stage=service_lookup lr=823311DC "
      "service=704 table=%08X operation=%08X result=%08X",
      table, ReadWord(reader, output, 0), ctx.r3.u32);
}

REX_HOOK_RAW(sub_824706B8) {
  static thread_local TraceBudget budget;
  const bool trace = TraceEnabled() && budget.Take();
  const u32 outer = ctx.r3.u32;
  const u32 selection = ReadWord(GuestReader(), outer, kSelectionOffset);
  const u32 state = ReadWord(GuestReader(), outer, kRequestStateOffset);
  if (trace) {
    const GuestReader reader;
    const SelectionSummary selected = ReadSelection(reader, selection);
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_824706B8 before outer=%08X r4=%08X r5=%08X r6=%08X "
        "r7=%08X selection=%08X selection_count=%u state=%08X "
        "state72=%u state320=%u outer0=%08X outer4=%08X outer8=%08X outer12=%08X",
        outer,
        ctx.r4.u32,
        ctx.r5.u32,
        ctx.r6.u32,
        ctx.r7.u32,
        selection,
        selected.count,
        state,
        ReadWord(reader, state, 72),
        ReadByte(reader, state, 0x320),
        ReadWord(reader, outer, 0),
        ReadWord(reader, outer, 4),
        ReadWord(reader, outer, 8),
        ReadWord(reader, outer, 12));
    for (u32 index = 0; index < selected.record_count; ++index) {
      const u32 record = selection + 8 + index * 40;
      __android_log_print(
          ANDROID_LOG_INFO,
          kLogTag,
          "event=sub_824706B8 record index=%u user=%u signin=%u xuid=%016llX "
          "outer_f0=%016llX outer_f8=%016llX outer7a8=%08X",
          index,
          ReadByte(reader, record, 0),
          ReadByte(reader, record, 1),
          static_cast<unsigned long long>(ReadQword(reader, record, 8)),
          static_cast<unsigned long long>(ReadQword(reader, outer, 0xF0 + index * 0x50)),
          static_cast<unsigned long long>(ReadQword(reader, outer, 0xF8 + index * 0x50)),
          ReadWord(reader, outer, 0x7A8 + index * 0x50));
    }
  }
  __imp__sub_824706B8(ctx, base);
  if (trace) {
    const GuestReader reader;
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_824706B8 after outer=%08X state=%08X state72=%u "
        "state320=%u r3=%08X",
        outer,
        state,
        ReadWord(reader, state, 72),
        ReadByte(reader, state, 0x320),
        ctx.r3.u32);
  }
}

REX_HOOK_RAW(sub_824B69A0) {
  static thread_local TraceBudget budget;
  const bool trace = TraceEnabled() && budget.Take();
  const GuestReader reader;
  const u32 state = ctx.r3.u32;
  const u32 selection = ctx.r4.u32;
  const u32 pointers = ctx.r8.u32;
  const SelectionSummary selected = ReadSelection(reader, selection);
  const u32 state72 = ReadWord(reader, state, 72);
  const u32 state320 = ReadByte(reader, state, 0x320);
  const bool any_pointer = HasSelectedPointer(reader, pointers, selected.count);
  const bool identity_marker =
      selected.first_xuid_high16 != 0 &&
      (selected.first_xuid_high16 & 0x000F) == 9 &&
      (selected.first_xuid_high16 & 0x00C0) != 0;
  const char* reason = "queued_or_unknown";
  if (state72 >= 1 && state72 <= 4) {
    reason = "state_guard";
  } else if (state72 == 6) {
    reason = "state_already_6";
  } else if (identity_marker) {
    reason = "identity_marker";
  } else if (!any_pointer) {
    reason = "no_selected_pointer";
  } else if (!state320) {
    reason = "queue_latch_zero";
  }
  if (trace) {
    LogHookContext(
        "sub_824B69A0-entry",
        ctx,
        reader,
        state,
        selection,
        state);
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_824B69A0 classify any_pointer=%d identity_marker=%d "
        "state72=%u state320=%u pointers=%08X reason=%s",
        any_pointer ? 1 : 0,
        identity_marker ? 1 : 0,
        state72,
        state320,
        pointers,
        reason);
  }
  __imp__sub_824B69A0(ctx, base);
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_824B69A0-return r3=%08X state72=%u state318=%08X "
        "state320=%u",
        ctx.r3.u32,
        ReadWord(reader, state, 72),
        ReadWord(reader, state, 0x318),
        ReadByte(reader, state, 0x320));
  }
}

REX_HOOK_RAW(sub_8248F158) {
  static thread_local TraceBudget budget;
  const bool trace = TraceEnabled() && budget.Take();
  if (trace) {
    LogSimpleHook("sub_8248F158-entry", ctx);
  }
  __imp__sub_8248F158(ctx, base);
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_8248F158-return r3=%08X",
        ctx.r3.u32);
  }
}

REX_HOOK_RAW(sub_824CC180) {
  static thread_local TraceBudget budget;
  const bool trace = TraceEnabled() && budget.Take();
  if (trace) {
    LogSimpleHook("sub_824CC180-entry", ctx);
  }
  __imp__sub_824CC180(ctx, base);
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_824CC180-return r3=%08X",
        ctx.r3.u32);
  }
}

REX_HOOK_RAW(sub_824CC3A8) {
  static thread_local TraceBudget budget;
  const bool trace = TraceEnabled() && budget.Take();
  if (trace) {
    LogSimpleHook("sub_824CC3A8-entry", ctx);
  }
  __imp__sub_824CC3A8(ctx, base);
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_824CC3A8-return r3=%08X",
        ctx.r3.u32);
  }
}

REX_HOOK_RAW(sub_8248E740) {
  static thread_local TraceBudget budget;
  const bool trace = TraceEnabled() && budget.Take();
  if (trace) {
    LogSimpleHook("sub_8248E740-entry", ctx);
  }
  __imp__sub_8248E740(ctx, base);
  if (trace) {
    const GuestReader reader;
    const u32 projected_row = ctx.r3.u32;
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_8248E740-return r3=%08X rank=%u time_ticks=%u",
        projected_row,
        ReadWord(reader, projected_row, 0),
        ReadWord(reader, projected_row, 4));
  }
}

REX_HOOK_RAW(sub_8248EFC8) {
  static thread_local TraceBudget budget;
  const bool trace = TraceEnabled() && budget.Take();
  if (trace) {
    LogSimpleHook("sub_8248EFC8-entry", ctx);
  }
  __imp__sub_8248EFC8(ctx, base);
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_8248EFC8-return r3=%08X",
        ctx.r3.u32);
  }
}

REX_HOOK_RAW(sub_82494358) {
  static thread_local TraceBudget budget;
  const bool trace = TraceEnabled() && budget.Take();
  if (trace) {
    LogSimpleHook("sub_82494358-entry", ctx);
  }
  __imp__sub_82494358(ctx, base);
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_82494358-return r3=%08X",
        ctx.r3.u32);
  }
}

REX_HOOK_RAW(sub_8248EBB8) {
  static thread_local TraceBudget budget;
  const bool trace = TraceEnabled() && budget.Take();
  if (trace) {
    LogSimpleHook("sub_8248EBB8-entry", ctx);
  }
  __imp__sub_8248EBB8(ctx, base);
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_8248EBB8-return r3=%08X",
        ctx.r3.u32);
  }
}

REX_HOOK_RAW(sub_824D43C8) {
  static thread_local TraceBudget budget;
  const bool trace = TraceEnabled() && budget.Take();
  if (trace) {
    LogSimpleHook("sub_824D43C8-entry", ctx);
  }
  __imp__sub_824D43C8(ctx, base);
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_824D43C8-return r3=%08X",
        ctx.r3.u32);
  }
}

REX_HOOK_RAW(sub_824B7600) {
  static thread_local TraceBudget budget;
  const bool trace = TraceEnabled() && budget.Take();
  const GuestReader reader;
  const u32 object = ctx.r3.u32;
  const u32 selection = ctx.r4.u32;
  const SelectionSummary selected = ReadSelection(reader, selection);
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_824B7600-entry object=%08X state=%u selection=%08X "
        "selector=%08X record_index=%08X selection_count=%u "
        "first_xuid=%016llX object8=%016llX object20=%u object21=%u "
        "object24=%u",
        object,
        ReadWord(reader, object, 0),
        selection,
        ctx.r5.u32,
        ctx.r6.u32,
        selected.count,
        static_cast<unsigned long long>(selected.first_xuid),
        static_cast<unsigned long long>(ReadQword(reader, object, 8)),
        ReadByte(reader, object, 20),
        ReadByte(reader, object, 21),
        ReadWord(reader, object, 24));
  }
  __imp__sub_824B7600(ctx, base);
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_824B7600-return r3=%08X object=%08X state=%u "
        "object8=%016llX object20=%u object21=%u object24=%u",
        ctx.r3.u32,
        object,
        ReadWord(reader, object, 0),
        static_cast<unsigned long long>(ReadQword(reader, object, 8)),
        ReadByte(reader, object, 20),
        ReadByte(reader, object, 21),
        ReadWord(reader, object, 24));
  }
}

REX_HOOK_RAW(sub_824B7550) {
  static thread_local TraceBudget budget;
  const bool trace = TraceEnabled() && budget.Take();
  const GuestReader reader;
  const u32 object = ctx.r3.u32;
  const u32 selection = ctx.r4.u32;
  const SelectionSummary selected = ReadSelection(reader, selection);
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_824B7550-entry object=%08X state=%u selection=%08X "
        "pivot=%08X mode=%08X index=%08X selection_count=%u "
        "first_xuid=%016llX object8=%016llX object20=%u object21=%u "
        "object24=%u",
        object,
        ReadWord(reader, object, 0),
        selection,
        ctx.r5.u32,
        ctx.r6.u32,
        ctx.r7.u32,
        selected.count,
        static_cast<unsigned long long>(selected.first_xuid),
        static_cast<unsigned long long>(ReadQword(reader, object, 8)),
        ReadByte(reader, object, 20),
        ReadByte(reader, object, 21),
        ReadWord(reader, object, 24));
  }
  __imp__sub_824B7550(ctx, base);
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_824B7550-return r3=%08X object=%08X state=%u "
        "object8=%016llX object20=%u object21=%u object24=%u",
        ctx.r3.u32,
        object,
        ReadWord(reader, object, 0),
        static_cast<unsigned long long>(ReadQword(reader, object, 8)),
        ReadByte(reader, object, 20),
        ReadByte(reader, object, 21),
        ReadWord(reader, object, 24));
  }
}

REX_HOOK_RAW(sub_824B8990) {
  static thread_local TraceBudget budget;
  const bool trace = TraceEnabled() && budget.Take();
  const GuestReader reader;
  const u32 object = ctx.r3.u32;
  const u32 selection = ctx.r4.u32;
  const SelectionSummary selected = ReadSelection(reader, selection);
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_824B8990-entry object=%08X state=%u selection=%08X "
        "mode=%08X index=%08X selection_count=%u first_xuid=%016llX "
        "object8=%016llX object18=%u object19=%u object20=%u object24=%u",
        object,
        ReadWord(reader, object, 0),
        selection,
        ctx.r5.u32,
        ctx.r6.u32,
        selected.count,
        static_cast<unsigned long long>(selected.first_xuid),
        static_cast<unsigned long long>(ReadQword(reader, object, 8)),
        ReadByte(reader, object, 18),
        ReadByte(reader, object, 19),
        ReadByte(reader, object, 20),
        ReadWord(reader, object, 24));
  }
  __imp__sub_824B8990(ctx, base);
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_824B8990-return r3=%08X object=%08X state=%u "
        "object8=%016llX object18=%u object19=%u object20=%u object24=%u",
        ctx.r3.u32,
        object,
        ReadWord(reader, object, 0),
        static_cast<unsigned long long>(ReadQword(reader, object, 8)),
        ReadByte(reader, object, 18),
        ReadByte(reader, object, 19),
        ReadByte(reader, object, 20),
        ReadWord(reader, object, 24));
  }
}

REX_HOOK_RAW(sub_824B77D0) {
  static thread_local TraceBudget budget;
  const bool trace = TraceEnabled() && budget.Take();
  const GuestReader reader;
  const u32 destination = ctx.r3.u32;
  const u32 source = ctx.r4.u32;
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_824B77D0-entry destination=%08X source=%08X "
        "xuid=%016llX rank=%u column_count=%u columns_ptr=%08X "
        "destination_time=%016llX destination_source=%u",
        destination,
        source,
        static_cast<unsigned long long>(ReadQword(reader, source, 0)),
        ReadWord(reader, source, 8),
        ReadWord(reader, source, 40),
        ReadWord(reader, source, 44),
        static_cast<unsigned long long>(ReadQword(reader, destination, 48)),
        ReadByte(reader, destination, 56));
  }
  __imp__sub_824B77D0(ctx, base);
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_824B77D0-return destination=%08X xuid=%016llX "
        "rank=%u rating_bits=%016llX time_bits=%016llX source_value=%u",
        destination,
        static_cast<unsigned long long>(ReadQword(reader, destination, 40)),
        ReadWord(reader, destination, 0),
        static_cast<unsigned long long>(ReadQword(reader, destination, 8)),
        static_cast<unsigned long long>(ReadQword(reader, destination, 48)),
        ReadByte(reader, destination, 56));
  }
  if (TimeTickOverrideEnabled()) {
    const RequestedSessionSnapshot session = CurrentRequestedSession();
    const u64 xuid = ReadQword(reader, source, 0);
    const double milliseconds =
        std::bit_cast<double>(ReadQword(reader, destination, 48));
    if (hleig::leaderboard_candidate::IsSyntheticLeaderboardXuid(xuid) &&
        session.view_id == 13 &&
        std::isfinite(milliseconds) && milliseconds >= 0) {
      if (g_pending_leaderboard_times.size() >= 16) {
        g_pending_leaderboard_times.clear();
      }
      g_pending_leaderboard_times.push_back(
          {.milliseconds = milliseconds,
           .xuid = xuid,
           .view_id = session.view_id,
           .generation = session.generation});
    }
  }
}

REX_HOOK_RAW(sub_8243DC10) {
  static thread_local TraceBudget budget;
  const bool trace = TraceEnabled() && budget.Take();
  const GuestReader reader;
  const u32 input = ctx.r4.u32;
  const u32 state = ReadWord(reader, input, 12);
  const u32 output_owner = ReadWord(reader, state, 0);
  const u32 ticks = ReadWord(reader, state, 4);
  u32 clock = 0;
  const bool have_clock = reader.ReadU32(0x83081734, clock);
  u32 effective_ticks = ticks;
  double source_milliseconds = 0;
  bool tick_override = false;
  const char* tick_override_result = "not_requested";
  if (TimeTickOverrideEnabled()) {
    tick_override_result = "no_pending";
  }
  if (TimeTickOverrideEnabled() && !g_pending_leaderboard_times.empty()) {
    const RequestedSessionSnapshot session = CurrentRequestedSession();
    const PendingLeaderboardTime pending = g_pending_leaderboard_times.front();
    if (pending.generation != session.generation ||
        !hleig::leaderboard_candidate::IsSyntheticLeaderboardXuid(
            pending.xuid) ||
        pending.view_id != session.view_id || pending.view_id != 13) {
      g_pending_leaderboard_times.clear();
      tick_override_result = "stale";
    } else if (ticks != std::numeric_limits<u32>::max()) {
      g_pending_leaderboard_times.pop_front();
      tick_override_result = "preserved_existing_tick";
    } else if (!have_clock) {
      g_pending_leaderboard_times.pop_front();
      tick_override_result = "clock_unavailable";
    } else if (const auto corrected =
                   hleig::leaderboard_candidate::TimeMillisecondsToTicks(
                       pending.milliseconds, clock);
               corrected.has_value()) {
      std::array<u8, 4> encoded{};
      WriteBe32(encoded.data(), *corrected);
      GuestWriter writer;
      if (writer.Write(state + 4, encoded.data(), encoded.size())) {
        source_milliseconds = pending.milliseconds;
        effective_ticks = *corrected;
        tick_override = true;
        g_pending_leaderboard_times.pop_front();
        tick_override_result = "applied";
      } else {
        g_pending_leaderboard_times.pop_front();
        tick_override_result = "write_failed";
      }
    } else {
      g_pending_leaderboard_times.pop_front();
      tick_override_result = "conversion_invalid";
    }
  }
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_8243DC10-entry r3=%08X input=%08X state=%08X "
        "output_owner=%08X output_sink=%08X ticks=%u effective_ticks=%u "
        "clock=%u clock_read=%d tick_override=%d source_ms=%.6f "
        "tick_override_result=%s",
        ctx.r3.u32,
        input,
        state,
        output_owner,
        ReadWord(reader, output_owner, 12),
        ticks,
        effective_ticks,
        clock,
        have_clock ? 1 : 0,
        tick_override ? 1 : 0,
        source_milliseconds,
        tick_override_result);
  }
  __imp__sub_8243DC10(ctx, base);
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_8243DC10-return r3=%08X input=%08X ticks=%u "
        "effective_ticks=%u",
        ctx.r3.u32,
        input,
        ticks,
        effective_ticks);
  }
}

REX_HOOK_RAW(sub_824B6DD0) {
  static thread_local TraceBudget budget;
  const bool trace = TraceEnabled() && budget.Take();
  const GuestReader reader;
  const u32 manager = ctx.r3.u32;
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_824B6DD0-entry manager=%08X r4=%08X selector=%u "
        "record_index=%u spec0=%08X spec4=%08X spec8=%08X spec12=%08X",
        manager,
        ctx.r4.u32,
        ReadByte(reader, manager, 0x15),
        ReadWord(reader, manager, 0x18),
        ReadWord(reader, manager, 0xED0),
        ReadWord(reader, manager, 0xED4),
        ReadWord(reader, manager, 0xED8),
        ReadWord(reader, manager, 0xEDC));
  }
  __imp__sub_824B6DD0(ctx, base);
  const u32 spec = ReadWord(reader, manager, 0xED0);
  hleig::leaderboard_candidate::SetRequestedViewId(ReadWord(reader, spec, 0));
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_824B6DD0-return r3=%08X manager=%08X selector=%u "
        "record_index=%u spec0=%08X spec4=%08X spec8=%08X spec12=%08X",
        ctx.r3.u32,
        manager,
        ReadByte(reader, manager, 0x15),
        ReadWord(reader, manager, 0x18),
        ReadWord(reader, manager, 0xED0),
        ReadWord(reader, manager, 0xED4),
        ReadWord(reader, manager, 0xED8),
        ReadWord(reader, manager, 0xEDC));
  }
}

REX_HOOK_RAW(sub_824B6D18) {
  static thread_local TraceBudget budget;
  const bool trace = TraceEnabled() && budget.Take();
  const GuestReader reader;
  const u32 manager = ctx.r3.u32;
  if (trace) {
    const u32 spec = ReadWord(reader, manager, 3792);
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_824B6D18-entry manager=%08X pivot=%016llX "
        "state=%u rank=%u mode=%u flags30=%u spec=%08X enumerator=%08X "
        "xuid_array=%08X",
        manager,
        static_cast<unsigned long long>(ctx.r4.u64),
        ReadWord(reader, manager, 0),
        ReadWord(reader, manager, 16),
        ReadByte(reader, manager, 20),
        ReadByte(reader, manager, 30),
        spec,
        ReadWord(reader, manager, 1096),
        ReadWord(reader, manager, 1128));
    constexpr std::size_t kStatsSpecBytes = 8 + 64 * sizeof(u16);
    std::array<u8, kStatsSpecBytes> bytes{};
    if (reader.Read(spec, bytes.data(), bytes.size())) {
      constexpr char kHex[] = "0123456789abcdef";
      std::array<char, 2 * kStatsSpecBytes + 1> hex{};
      for (std::size_t index = 0; index < bytes.size(); ++index) {
        hex[2 * index] = kHex[bytes[index] >> 4];
        hex[2 * index + 1] = kHex[bytes[index] & 0xF];
      }
      __android_log_print(ANDROID_LOG_INFO,
                          kLogTag,
                          "event=stats_spec manager=%08X spec=%08X spec_bytes=%s",
                          manager,
                          spec,
                          hex.data());
    }
  }
  __imp__sub_824B6D18(ctx, base);
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_824B6D18-return r3=%08X manager=%08X state=%u "
        "flags30=%u enumerator=%08X xuid_array=%08X",
        ctx.r3.u32,
        manager,
        ReadWord(reader, manager, 0),
        ReadByte(reader, manager, 30),
        ReadWord(reader, manager, 1096),
        ReadWord(reader, manager, 1128));
  }
}

REX_HOOK_RAW(sub_8214CBE8) {
  static thread_local TraceBudget budget;
  const bool trace = TraceEnabled() && budget.Take();
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_8214CBE8-entry r3=%08X rank=%u r5=%08X r6=%08X "
        "spec=%08X r8=%08X enumerator=%08X r10=%08X",
        ctx.r3.u32,
        ctx.r4.u32,
        ctx.r5.u32,
        ctx.r6.u32,
        ctx.r7.u32,
        ctx.r8.u32,
        ctx.r9.u32,
        ctx.r10.u32);
  }
  __imp__sub_8214CBE8(ctx, base);
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_8214CBE8-return r3=%08X",
        ctx.r3.u32);
  }
}

REX_HOOK_RAW(sub_8214CC48) {
  static thread_local TraceBudget budget;
  const bool trace = TraceEnabled() && budget.Take();
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_8214CC48-entry r3=%08X pivot=%016llX r5=%08X r6=%08X "
        "spec=%08X r8=%08X enumerator=%08X r10=%08X",
        ctx.r3.u32,
        static_cast<unsigned long long>(ctx.r4.u64),
        ctx.r5.u32,
        ctx.r6.u32,
        ctx.r7.u32,
        ctx.r8.u32,
        ctx.r9.u32,
        ctx.r10.u32);
  }
  __imp__sub_8214CC48(ctx, base);
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_8214CC48-return r3=%08X",
        ctx.r3.u32);
  }
}

REX_HOOK_RAW(sub_82470908) {
  static thread_local TraceBudget budget;
  const bool trace = TraceEnabled() && budget.Take();
  if (trace) {
    LogSimpleHook("sub_82470908-entry", ctx);
  }
  __imp__sub_82470908(ctx, base);
  if (trace) {
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "event=sub_82470908-return r3=%08X",
        ctx.r3.u32);
  }
}

namespace hleig::leaderboard_candidate {

void SetRequestedViewId(u32 view_id) {
  const RequestedSessionSnapshot current = CurrentRequestedSession();
  u32 generation = current.generation + 1;
  if (!generation) {
    generation = 1;
  }
  g_requested_session.store(
      (static_cast<u64>(generation) << 32) | view_id,
      std::memory_order_release);
  g_pending_leaderboard_times.clear();
}

bool TryWriteTraceRouteResult(u32 buffer_address, u32 buffer_length,
                              u32 items_returned_address, u32& status) {
  constexpr u32 kNoMoreFiles = 0x3E5;
  const u32 mode = CandidateResponseMode();
  if (status != kNoMoreFiles || !mode) {
    return false;
  }
  const u32 requested_view_id = CurrentRequestedSession().view_id;
  const u32 view_id = requested_view_id ? requested_view_id : 13;
  const std::array rows{
      hleig::leaderboard_candidate::CandidateRow{
          .xuid = SyntheticLocalXuid(),
          .gamertag = "Local User",
          .source_value = 1,
          .elapsed = mode == 2 ? 1000.0 : 39550.0,
      },
      hleig::leaderboard_candidate::CandidateRow{
          .xuid = SyntheticLocalXuid() + 1,
          .gamertag = "Local Two",
          .source_value = 2,
          .elapsed = 60000.0,
      },
  };
  const std::size_t row_count = mode == 2 ? 2 : 1;
  std::array<u8, hleig::leaderboard_candidate::kCandidateMaxBytes> bytes{};
  const std::size_t result_size =
      hleig::leaderboard_candidate::EncodeCandidateResult(
          bytes.data(), bytes.size(), buffer_address, view_id, rows.data(),
          row_count);
  if (!result_size || buffer_length < result_size) {
    return false;
  }

  GuestWriter writer;
  if (!writer.Write(buffer_address, bytes.data(), result_size)) {
    return false;
  }
  if (items_returned_address) {
    std::array<u8, 4> count{};
    WriteBe32(count.data(), 1);
    if (!writer.Write(items_returned_address, count.data(), count.size())) {
      return false;
    }
  }
  __android_log_print(
      ANDROID_LOG_INFO, kLogTag,
      "event=candidate_response buffer=%08X view=%u mode=%u rows=%zu bytes=%zu",
      buffer_address, view_id, mode, row_count, result_size);
  return true;
}

}  // namespace hleig::leaderboard_candidate

#endif

#if !defined(HLEIG_LEADERBOARD_TRACE_TEST_ONLY) || !REX_PLATFORM_ANDROID
namespace hleig::leaderboard_candidate {

void SetRequestedViewId(u32) {}

bool TryWriteTraceRouteResult(u32, u32, u32, u32&) {
  return false;
}

}  // namespace hleig::leaderboard_candidate
#endif

#pragma once

#include <cstdint>

namespace ignition::save_writer {

inline constexpr std::uint32_t kManager = 0x83081600;
inline constexpr std::uint32_t kRequestedBytes = 2048;
inline constexpr std::uint32_t kGetOverlappedResultLink = 0x8249D9B0;
inline constexpr std::uint32_t kMetadataReopenLink = 0x8249D9D4;

struct Snapshot {
  std::uint32_t manager, state, active, device, phase_flag, handle, payload_context;
  std::uint32_t expected_bytes, io_status, io_information, completed_bytes;
};

struct Witness {
  std::uint32_t handle = 0;
  std::uint32_t payload_context = 0;
  bool completion_confirmed = false;
};

constexpr bool Qualifies(const Snapshot& state) {
  return state.manager == kManager && state.state == 3 && state.device == 1 &&
         state.phase_flag == 0 && state.handle >= 0xF8000004 && !(state.handle & 3) &&
         state.payload_context && state.payload_context != UINT32_MAX &&
         state.expected_bytes == kRequestedBytes;
}

constexpr Witness ObserveWrite(const Snapshot& before, const Snapshot& after,
                               std::uint32_t writer_result) {
  if (!Qualifies(before) || !Qualifies(after) || before.active || after.active != 1 ||
      before.handle != after.handle || before.payload_context != after.payload_context ||
      writer_result != 1 || after.io_status || after.io_information != before.expected_bytes) {
    return {};
  }
  return {after.handle, after.payload_context};
}

constexpr bool MatchesCompletionCall(Witness observed, std::uint32_t return_pc,
                                     std::uint32_t manager, std::uint32_t handle,
                                     std::uint32_t io_status_address, std::uint32_t byte_count_address,
                                     std::uint32_t wait) {
  return return_pc == kGetOverlappedResultLink && manager == kManager && observed.handle &&
         observed.handle == handle && io_status_address == kManager + 0x4C &&
         byte_count_address == kManager + 0x10 && wait == 0;
}

constexpr bool MatchesCompletedWrite(Witness observed, const Snapshot& live,
                                    std::uint32_t completion_result) {
  return completion_result == 1 && Qualifies(live) && live.active == 1 &&
         observed.handle == live.handle && observed.payload_context == live.payload_context &&
         live.io_status == 0 && live.io_information == live.expected_bytes &&
         live.completed_bytes == live.expected_bytes;
}

constexpr bool CanReleaseWriter(Witness observed, const Snapshot& live, std::uint32_t return_pc,
                                std::uint32_t caller_manager, std::uint32_t completion_error) {
  return return_pc == kMetadataReopenLink && caller_manager == kManager && completion_error == 0 &&
         observed.completion_confirmed && MatchesCompletedWrite(observed, live, 1);
}

}  // namespace ignition::save_writer

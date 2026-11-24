#include "host_scene_hardware_crack.h"

#include <algorithm>
#include <bit>
#include <chrono>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <string>
#include <type_traits>

#include "host_scene_shadow.h"

namespace {

constexpr uint32_t kLevelReverseLinkOffset = 0x440;
constexpr uint32_t kLevelObjectOffset = 0x474;
constexpr uint32_t kLevelPathPointerOffset = 0x574;
constexpr uint32_t kManagerContainerBackrefOffset = 0x71C0;

bool HasHardwareCrackTicketIdentity(
    uint32_t flags, uint32_t container, uint32_t manager, uint32_t level_object) {
  constexpr uint32_t kUpdateProof =
      kHardwareCrackIdentityOwnerUpdateMatched |
      kHardwareCrackIdentityUpdateEpochStable;
  constexpr uint32_t kSourceFlags =
      kHardwareCrackIdentityLevelSceneLinked |
      kHardwareCrackIdentityDirectBoardLoaded;
  if ((flags & kUpdateProof) != kUpdateProof) {
    return false;
  }
  switch (flags & kSourceFlags) {
    case kHardwareCrackIdentityLevelSceneLinked:
      return container != 0 && manager != 0 && level_object != 0;
    case kHardwareCrackIdentityDirectBoardLoaded:
      return container == 0 && manager == 0 && level_object == 0;
    default:
      return false;
  }
}

bool MatchesHardwareCrackTicketSource(
    const HostHardwareCrackProbeState& state, uint32_t flags) {
  if (!state.level_scene_linked || !state.owner_update_matched ||
      !state.generation || state.scene_generation != state.generation ||
      !HasHardwareCrackTicketIdentity(
          flags, state.level_container, state.manager, state.level_object)) {
    return false;
  }
  if (flags & kHardwareCrackIdentityDirectBoardLoaded) {
    return state.direct_board_owner != 0 && state.direct_board_owner == state.owner;
  }
  return state.level_ready && state.direct_board_owner == 0;
}

bool ReadU8(
    const HostSceneMemoryReader& reader,
    uint32_t address,
    uint32_t& value) {
  uint8_t byte = 0;
  if (!reader.Read(address, &byte, sizeof(byte))) {
    return false;
  }
  value = byte;
  return true;
}

uint32_t DecodeU32(const uint8_t* bytes) {
  return (static_cast<uint32_t>(bytes[0]) << 24) |
         (static_cast<uint32_t>(bytes[1]) << 16) |
         (static_cast<uint32_t>(bytes[2]) << 8) |
         static_cast<uint32_t>(bytes[3]);
}

bool ReadU32(
    const HostSceneMemoryReader& reader,
    uint32_t address,
    uint32_t& value) {
  uint8_t bytes[sizeof(uint32_t)]{};
  if (!reader.Read(address, bytes, sizeof(bytes))) {
    return false;
  }
  value = DecodeU32(bytes);
  return true;
}

bool ReadF32(
    const HostSceneMemoryReader& reader,
    uint32_t address,
    float& value) {
  uint32_t bits = 0;
  if (!ReadU32(reader, address, bits)) {
    return false;
  }
  value = std::bit_cast<float>(bits);
  return true;
}

bool AddOffset(uint32_t base, uint32_t offset, uint32_t& address) {
  if (base > std::numeric_limits<uint32_t>::max() - offset) {
    return false;
  }
  address = base + offset;
  return true;
}

bool IsReadablePointer(
    const HostSceneMemoryReader& reader,
    uint32_t address) {
  uint8_t ignored = 0;
  return address != 0 && reader.Read(address, &ignored, sizeof(ignored));
}

bool ReadSceneRelation(
    const HostSceneMemoryReader& reader,
    uint32_t scene,
    uint32_t& owner,
    uint32_t& level_container,
    uint32_t direct_board_owner = 0) {
  owner = 0;
  level_container = 0;
  uint32_t owner_address = 0;
  uint32_t level_container_address = 0;
  if (!scene || !AddOffset(scene, 0x24, owner_address) ||
      !ReadU32(reader, owner_address, owner) || !IsReadablePointer(reader, owner)) {
    return false;
  }
  if (direct_board_owner) {
    return owner == direct_board_owner;
  }
  return AddOffset(scene, 0x434, level_container_address) &&
         ReadU32(reader, level_container_address, level_container) &&
         IsReadablePointer(reader, level_container);
}

bool ReadAsciiString(
    const HostSceneMemoryReader& reader,
    uint32_t address,
    std::array<char, kHardwareCrackPathCapacity>& output) {
  if (!address) {
    return false;
  }
  output.fill('\0');
  for (std::size_t index = 0; index + 1 < output.size(); ++index) {
    uint32_t current_address = 0;
    uint32_t byte = 0;
    if (!AddOffset(
            address,
            static_cast<uint32_t>(index),
            current_address) ||
        !ReadU8(reader, current_address, byte)) {
      return false;
    }
    if (byte == 0) {
      return index != 0;
    }
    if (byte < 0x20 || byte > 0x7E) {
      return false;
    }
    output[index] = static_cast<char>(byte);
  }
  return false;
}

std::string NormalizePath(std::string_view path) {
  std::string normalized(path);
  for (char& character : normalized) {
    if (character == '\\') {
      character = '/';
    } else if (character >= 'A' && character <= 'Z') {
      character = static_cast<char>(character - 'A' + 'a');
    }
  }
  return normalized;
}

bool IsSupportedGrid(uint32_t width, uint32_t height) {
  return (width == 10 && height == 8) ||
         (width == 12 && height == 10);
}

uint64_t MonotonicNowNs() {
  return static_cast<uint64_t>(
      std::chrono::duration_cast<std::chrono::nanoseconds>(
          std::chrono::steady_clock::now().time_since_epoch())
          .count());
}

bool CopyPath(
    std::string_view path,
    std::array<char, kHardwareCrackPathCapacity>& output) {
  if (path.empty() || path.size() >= output.size()) {
    return false;
  }
  output.fill('\0');
  for (std::size_t index = 0; index < path.size(); ++index) {
    const unsigned char character =
        static_cast<unsigned char>(path[index]);
    if (character < 0x20 || character > 0x7E) {
      return false;
    }
    output[index] = static_cast<char>(character);
  }
  return true;
}

uint32_t BumpGeneration(HostHardwareCrackProbeState& state) {
  state.generation = state.next_generation++;
  if (state.next_generation == 0) {
    state.next_generation = 1;
  }
  if (state.generation == 0) {
    state.generation = state.next_generation++;
  }
  state.path_generation = state.generation;
  state.scene_generation = 0;
  return state.generation;
}

void BumpNonzero(uint32_t& value) {
  ++value;
  if (value == 0) {
    ++value;
  }
}

void ClearHardwareCrackTicketProof(HostHardwareCrackProbeState& state) {
  state.lifecycle.ticket_valid = false;
  state.lifecycle.valid_ticket_streak = 0;
  state.lifecycle.suppression_token_active = false;
  state.owner_update_matched = false;
}

void EnterHardwareCrackCandidate(
    HostHardwareCrackProbeState& state,
    HostHardwareCrackRevokeReason live_revoke_reason) {
  ClearHardwareCrackTicketProof(state);
  if (state.lifecycle.phase == HostHardwareCrackPhase::kRevoking) {
    return;
  }
  if (state.lifecycle.phase == HostHardwareCrackPhase::kShadow ||
      state.lifecycle.phase == HostHardwareCrackPhase::kActive) {
    InvalidateHardwareCrackLease(state, live_revoke_reason);
    return;
  }
  state.lifecycle.phase = HostHardwareCrackPhase::kCandidate;
  state.lifecycle.revoke_reason = HostHardwareCrackRevokeReason::kNone;
}

uint64_t PackU32Pair(uint32_t low, uint32_t high) {
  return static_cast<uint64_t>(low) | (static_cast<uint64_t>(high) << 32);
}

uint32_t UnpackLow32(uint64_t value) {
  return static_cast<uint32_t>(value);
}

uint32_t UnpackHigh32(uint64_t value) {
  return static_cast<uint32_t>(value >> 32);
}

uint64_t PackPhaseBits(const HostHardwareCrackFrameTicket& ticket) {
  return static_cast<uint64_t>(static_cast<uint8_t>(ticket.phase)) |
         (static_cast<uint64_t>(ticket.valid ? 1 : 0) << 8) |
         (static_cast<uint64_t>(ticket.width) << 16) |
         (static_cast<uint64_t>(ticket.height) << 24) |
         (static_cast<uint64_t>(ticket.player) << 32) |
         (static_cast<uint64_t>(ticket.latch) << 40);
}

void UnpackPhaseBits(uint64_t value, HostHardwareCrackFrameTicket& ticket) {
  ticket.phase = static_cast<HostHardwareCrackPhase>(value & 0xFF);
  ticket.valid = ((value >> 8) & 1) != 0;
  ticket.width = static_cast<uint8_t>((value >> 16) & 0xFF);
  ticket.height = static_cast<uint8_t>((value >> 24) & 0xFF);
  ticket.player = static_cast<uint8_t>((value >> 32) & 0xFF);
  ticket.latch = static_cast<uint8_t>((value >> 40) & 0xFF);
}

static_assert(std::is_trivially_copyable_v<HostHardwareCrackFrameTicket>);
static_assert(std::atomic<uint64_t>::is_always_lock_free);

HostHardwareCrackReadDiagnostics BaseDiagnostics(
    const HostHardwareCrackProbeState& state,
    uint32_t owner,
    uint32_t scene) {
  HostHardwareCrackReadDiagnostics diagnostics;
  diagnostics.generation = state.generation;
  diagnostics.scene = scene;
  diagnostics.owner = owner;
  diagnostics.expected_owner = state.owner;
  diagnostics.level_object = state.level_object;
  diagnostics.level_container = state.level_container;
  diagnostics.scene_level_container = state.scene_level_container;
  diagnostics.guest_update_epoch = state.guest_update_epoch;
  diagnostics.path_generation = state.path_generation;
  diagnostics.scene_generation = state.scene_generation;
  diagnostics.identity_flags =
      (state.level_scene_linked
           ? kHardwareCrackIdentityLevelSceneLinked
           : 0) |
      (state.owner_update_matched
           ? kHardwareCrackIdentityOwnerUpdateMatched
           : 0);
  return diagnostics;
}

bool Fail(
    const char* reason,
    HostHardwareCrackReadDiagnostics diagnostics,
    HostHardwareCrackReadDiagnostics* output) {
  diagnostics.failure = reason;
  if (output) {
    *output = diagnostics;
  }
  return false;
}

}  // namespace

bool IsHardwareCrackPath(std::string_view path) {
  const std::string normalized = NormalizePath(path);
  constexpr std::string_view kDirectory = "hardwarecrack/";
  constexpr std::string_view kExtension = ".crack";

  const std::size_t directory = normalized.find(kDirectory);
  if (directory == std::string::npos ||
      (directory != 0 && normalized[directory - 1] != '/') ||
      !normalized.ends_with(kExtension)) {
    return false;
  }
  const std::size_t leaf_begin = directory + kDirectory.size();
  const std::size_t leaf_end = normalized.size() - kExtension.size();
  if (leaf_begin >= leaf_end ||
      normalized.find('/', leaf_begin) != std::string::npos) {
    return false;
  }
  const std::string_view leaf(
      normalized.data() + leaf_begin,
      leaf_end - leaf_begin);
  return leaf.starts_with("hack_");
}

bool IsCampaignHardwareCrackPath(std::string_view path) {
  if (!IsHardwareCrackPath(path)) {
    return false;
  }
  const std::string normalized = NormalizePath(path);
  constexpr std::string_view kDirectory = "hardwarecrack/";
  const std::size_t leaf_begin = normalized.find(kDirectory) +
                                 kDirectory.size();
  const std::string_view leaf(
      normalized.data() + leaf_begin,
      normalized.size() - leaf_begin - std::string_view(".crack").size());
  return !leaf.empty() &&
         leaf != "hack_" &&
         !leaf.ends_with("_hint") &&
         !leaf.starts_with("mp_test") &&
         !leaf.starts_with("scratchpad");
}

const char* HardwareCrackStateName(uint32_t state_id) {
  switch (state_id) {
    case 1:
      return "State_Startup";
    case 2:
      return "State_TitleScreen";
    case 3:
      return "State_Frontend";
    case 4:
      return "State_GameBridge";
    case 5:
      return "State_GameManager_Load";
    case 6:
      return "State_Setup";
    case 7:
      return "State_WaitingToStart";
    case 8:
      return "State_GameIntro";
    case 9:
      return "State_GamePlaying";
    case 10:
      return "State_Results";
    case 11:
      return "State_Exit";
    case 12:
      return "State_Restart";
    case 13:
      return "State_FE_Bridge";
    case 14:
      return "State_GamePaused";
    case 15:
      return "State_CleanupGame";
    case 16:
      return "State_GameEndMenu";
    case 17:
      return "State_HWCIntro";
    case 18:
      return "State_HWCSelectCell";
    case 19:
      return "State_HWCPlaceMirror";
    case 20:
      return "State_HWCRotatePiece";
    case 21:
      return "State_HWCDeletePiece";
    case 22:
      return "State_HWCPlaceHardwareComponent";
    case 23:
      return "State_HWCPlaceReceiver";
    case 24:
      return "State_HWCPlaceOmniReceiver";
    case 25:
      return "State_HWCPlaceLaser";
    case 26:
      return "State_HWCLevelComplete";
    case 27:
      return "State_HWCPlaceProjector";
    case 28:
      return "State_HWCPlaceCapacitor";
    case 29:
      return "State_HWCPlaceAutoReflector";
    case 30:
      return "State_HWCPlaceHardwareDoubleComponent";
    case 31:
      return "State_HWCLoadFile";
    default:
      return "State_Unknown";
  }
}

HostHardwareCrackActiveCellSummary SummarizeHardwareCrackActiveCells(
    const HostHardwareCrackSnapshot& snapshot) {
  HostHardwareCrackActiveCellSummary summary;
  const std::size_t width = snapshot.width;
  const std::size_t height = snapshot.height;
  const std::size_t count =
      std::min(width * height, snapshot.cells.size());
  for (std::size_t index = 0; index < count; ++index) {
    const HostHardwareCrackCellSnapshot& cell = snapshot.cells[index];
    if (cell.type < 0 || cell.type >= 16) {
      continue;
    }
    const std::size_t type = static_cast<std::size_t>(cell.type);
    const bool active = cell.active_89 != 0;
    if (cell.type != 0 || cell.owner >= 0) {
      ++summary.occupied;
    }
    ++summary.cells_by_type[type];
    if (active) {
      ++summary.active_by_type[type];
    }
    if (type == 4 || type == 5 || type == 6) {
      ++summary.types_4_5_6_total;
      summary.types_4_5_6_active += active ? 1 : 0;
    }
    if (type == 13 || type == 14) {
      ++summary.types_13_14_total;
      summary.types_13_14_active += active ? 1 : 0;
    }
  }
  return summary;
}

uint64_t HardwareCrackPathHash(std::string_view path) {
  uint64_t hash = UINT64_C(14695981039346656037);
  for (const unsigned char byte : path) {
    hash ^= byte;
    hash *= UINT64_C(1099511628211);
  }
  return hash;
}

void ResetHardwareCrackProbeState(HostHardwareCrackProbeState& state) {
  const uint32_t next_ticket_sequence =
      state.lifecycle.next_ticket_sequence != 0
          ? state.lifecycle.next_ticket_sequence
          : 1;
  const uint64_t last_ticket_sequence = state.lifecycle.last_ticket_sequence;
  const uint64_t next_lease_instance =
      state.lifecycle.next_lease_instance != 0
          ? state.lifecycle.next_lease_instance
          : 1;
  const uint64_t last_lease_instance = state.lifecycle.last_lease_instance;
  const uint64_t last_ticket_published_monotonic_ns =
      state.lifecycle.last_ticket_published_monotonic_ns;
  const uint32_t last_ticket_validity_ms =
      state.lifecycle.last_ticket_validity_ms;
  const uint32_t last_ticket_draw_family_epoch =
      state.lifecycle.last_ticket_draw_family_epoch;
  const uint32_t path_epoch = state.lifecycle.path_epoch;
  const uint32_t level_build_epoch = state.lifecycle.level_build_epoch;
  const uint32_t scene_epoch = state.lifecycle.scene_epoch;
  const uint32_t draw_family_epoch = state.lifecycle.draw_family_epoch;
  const uint32_t completion_epoch = state.lifecycle.completion_epoch;
  if (state.generation != 0) {
    state.next_generation = state.generation + 1;
    if (state.next_generation == 0) {
      state.next_generation = 1;
    }
  }
  state.path_generation = 0;
  state.generation = 0;
  state.scene_generation = 0;
  state.level_container = 0;
  state.manager = 0;
  state.level_object = 0;
  state.scene = 0;
  state.owner = 0;
  state.input_context = 0;
  state.direct_board_owner = 0;
  state.scene_level_container = 0;
  state.guest_update_epoch = 0;
  state.update_count = 0;
  state.path_hash = 0;
  state.level_ready = false;
  state.level_scene_linked = false;
  state.owner_update_matched = false;
  state.lifecycle = {};
  state.lifecycle.next_ticket_sequence = next_ticket_sequence;
  state.lifecycle.last_ticket_sequence = last_ticket_sequence;
  state.lifecycle.next_lease_instance = next_lease_instance;
  state.lifecycle.last_lease_instance = last_lease_instance;
  state.lifecycle.last_ticket_published_monotonic_ns =
      last_ticket_published_monotonic_ns;
  state.lifecycle.last_ticket_validity_ms = last_ticket_validity_ms;
  state.lifecycle.last_ticket_draw_family_epoch = last_ticket_draw_family_epoch;
  state.lifecycle.path_epoch = path_epoch;
  state.lifecycle.level_build_epoch = level_build_epoch;
  state.lifecycle.scene_epoch = scene_epoch;
  state.lifecycle.draw_family_epoch = draw_family_epoch;
  state.lifecycle.completion_epoch = completion_epoch;
  state.path.fill('\0');
}

bool StageHardwareCrackPath(
    HostHardwareCrackProbeState& state,
    std::string_view path) {
  if (!IsCampaignHardwareCrackPath(path)) {
    ResetHardwareCrackProbeState(state);
    return false;
  }
  HostHardwareCrackProbeState staged = state;
  staged.level_container = 0;
  staged.manager = 0;
  staged.level_object = 0;
  staged.scene = 0;
  staged.owner = 0;
  staged.input_context = 0;
  staged.direct_board_owner = 0;
  staged.scene_level_container = 0;
  staged.guest_update_epoch = 0;
  staged.update_count = 0;
  staged.level_ready = false;
  staged.level_scene_linked = false;
  staged.owner_update_matched = false;
  ClearHardwareCrackTicketProof(staged);
  if (!CopyPath(path, staged.path)) {
    ResetHardwareCrackProbeState(state);
    return false;
  }
  staged.path_hash = HardwareCrackPathHash(path);
  BumpGeneration(staged);
  BumpNonzero(staged.lifecycle.path_epoch);
  EnterHardwareCrackCandidate(
      staged, HostHardwareCrackRevokeReason::kPathChanged);
  state = staged;
  return true;
}

bool ReadHardwareCrackLevelIdentity(
    const HostSceneMemoryReader& reader,
    uint32_t container,
    HostHardwareCrackLevelIdentity& identity,
    HostHardwareCrackReadDiagnostics* diagnostics) {
  HostHardwareCrackReadDiagnostics local;
  identity = {};
  if (container == 0) {
    return Fail("null-container", local, diagnostics);
  }

  uint32_t manager_offset = 0;
  uint32_t object_offset = 0;
  uint32_t path_pointer_offset = 0;
  uint32_t backref_offset = 0;
  uint32_t path_pointer = 0;
  uint32_t backref = 0;
  if (!AddOffset(container, kLevelReverseLinkOffset, manager_offset) ||
      !AddOffset(container, kLevelObjectOffset, object_offset) ||
      !AddOffset(container, kLevelPathPointerOffset, path_pointer_offset) ||
      !ReadU32(reader, manager_offset, identity.manager)) {
    return Fail("level-container-read", local, diagnostics);
  }
  local.level_object = identity.level_object;
  if (identity.manager == 0 ||
      !IsReadablePointer(reader, identity.manager) ||
      !AddOffset(
          identity.manager,
          kManagerContainerBackrefOffset,
          backref_offset) ||
      !ReadU32(reader, backref_offset, backref) ||
      backref != container ||
      !ReadU32(reader, object_offset, identity.level_object) ||
      identity.level_object == 0 ||
      !IsReadablePointer(reader, identity.level_object) ||
      !ReadU32(reader, path_pointer_offset, path_pointer) ||
      !ReadAsciiString(reader, path_pointer, identity.path) ||
      !IsCampaignHardwareCrackPath(identity.path.data())) {
    return Fail("level-identity", local, diagnostics);
  }

  identity.container = container;
  identity.relation_valid = true;
  local.level_object = identity.level_object;
  local.failure = "ok";
  if (diagnostics) {
    *diagnostics = local;
  }
  return true;
}

bool CommitHardwareCrackLevel(
    HostHardwareCrackProbeState& state,
    const HostHardwareCrackLevelIdentity& identity) {
  if (!identity.relation_valid ||
      !IsCampaignHardwareCrackPath(identity.path.data())) {
    InvalidateHardwareCrackLease(
        state, HostHardwareCrackRevokeReason::kLevelChanged);
    InvalidateHardwareCrackLevel(state);
    return false;
  }
  if (state.path_generation == 0 ||
      std::string_view(state.path.data()) != identity.path.data()) {
    if (!StageHardwareCrackPath(state, identity.path.data())) {
      return false;
    }
  }

  BumpGeneration(state);
  BumpNonzero(state.lifecycle.level_build_epoch);
  state.level_container = identity.container;
  state.manager = identity.manager;
  state.level_object = identity.level_object;
  state.scene = 0;
  state.owner = 0;
  state.input_context = 0;
  state.direct_board_owner = 0;
  state.scene_level_container = 0;
  state.guest_update_epoch = 0;
  state.update_count = 0;
  state.level_scene_linked = false;
  EnterHardwareCrackCandidate(
      state, HostHardwareCrackRevokeReason::kLevelChanged);
  state.level_ready = true;
  return true;
}

bool CommitHardwareCrackBoardLoad(
    const HostSceneMemoryReader& reader,
    HostHardwareCrackProbeState& state,
    std::string_view path,
    uint32_t owner,
    uint32_t resource_header) {
  InvalidateHardwareCrackLease(state, HostHardwareCrackRevokeReason::kLevelChanged);
  InvalidateHardwareCrackLevel(state);
  if (!state.path_generation || path != state.path.data() ||
      !IsCampaignHardwareCrackPath(path) || !IsReadablePointer(reader, owner)) {
    return false;
  }

  uint32_t width_address = 0;
  uint32_t height_address = 0;
  uint32_t width = 0;
  uint32_t height = 0;
  if (!AddOffset(owner, 0x40C, width_address) ||
      !AddOffset(owner, 0x410, height_address) ||
      !ReadU32(reader, width_address, width) ||
      !ReadU32(reader, height_address, height) ||
      !IsSupportedGrid(width, height) ||
      width != ((resource_header >> 8) & 0xFF) ||
      height != (resource_header & 0xFF)) {
    return false;
  }

  BumpGeneration(state);
  BumpNonzero(state.lifecycle.level_build_epoch);
  state.direct_board_owner = owner;
  EnterHardwareCrackCandidate(state, HostHardwareCrackRevokeReason::kLevelChanged);
  return true;
}

void InvalidateHardwareCrackLevel(HostHardwareCrackProbeState& state) {
  state.level_container = 0;
  state.manager = 0;
  state.level_object = 0;
  state.scene = 0;
  state.owner = 0;
  state.input_context = 0;
  state.direct_board_owner = 0;
  state.scene_level_container = 0;
  state.guest_update_epoch = 0;
  state.scene_generation = 0;
  state.update_count = 0;
  state.level_ready = false;
  state.level_scene_linked = false;
  state.owner_update_matched = false;
  ClearHardwareCrackTicketProof(state);
}

bool CaptureHardwareCrackScene(
    const HostSceneMemoryReader& reader,
    uint32_t input_context,
    uint32_t& scene,
    uint32_t& owner,
    uint32_t& scene_level_container,
    uint32_t direct_board_owner) {
  scene = 0;
  owner = 0;
  scene_level_container = 0;
  uint32_t scene_address = 0;
  if (input_context == 0 ||
      !AddOffset(input_context, 0x0C, scene_address) ||
      !ReadU32(reader, scene_address, scene) ||
      !IsReadablePointer(reader, scene) ||
      !ReadSceneRelation(reader, scene, owner, scene_level_container,
                         direct_board_owner)) {
    scene = 0;
    owner = 0;
    scene_level_container = 0;
    return false;
  }
  return true;
}

bool AcceptHardwareCrackScene(
    HostHardwareCrackProbeState& state,
    uint32_t scene,
    uint32_t owner,
    uint32_t scene_level_container,
    uint32_t input_context) {
  state.input_context = 0;
  const bool direct = state.direct_board_owner != 0;
  if ((!direct && !state.level_ready) || state.path_generation == 0 ||
      state.generation != state.path_generation ||
      scene == 0 || owner == 0 || (!direct && scene_level_container == 0) ||
      (direct && (owner != state.direct_board_owner || scene_level_container))) {
    ClearHardwareCrackTicketProof(state);
    InvalidateHardwareCrackLease(
        state, HostHardwareCrackRevokeReason::kSceneChanged);
    return false;
  }
  if (scene_level_container != state.level_container) {
    state.scene = scene;
    state.owner = owner;
    state.scene_level_container = scene_level_container;
    state.level_scene_linked = false;
    state.scene_generation = 0;
    state.guest_update_epoch = 0;
    state.update_count = 0;
    InvalidateHardwareCrackLease(
        state, HostHardwareCrackRevokeReason::kSceneChanged);
    return false;
  }
  if (state.scene != scene || state.owner != owner ||
      state.scene_level_container != scene_level_container) {
    BumpNonzero(state.lifecycle.scene_epoch);
    state.scene = scene;
    state.owner = owner;
    state.scene_level_container = scene_level_container;
    state.level_scene_linked = true;
    state.scene_generation = state.generation;
    state.guest_update_epoch = 0;
    state.update_count = 0;
    EnterHardwareCrackCandidate(
        state, HostHardwareCrackRevokeReason::kSceneChanged);
  }
  if (!state.level_scene_linked || state.scene_generation != state.path_generation) {
    return false;
  }
  state.input_context = input_context;
  return true;
}

bool ReadHardwareCrackShadow(
    const HostSceneMemoryReader& reader,
    HostHardwareCrackProbeState& state,
    uint32_t owner,
    uint32_t sequence,
    HostHardwareCrackSnapshot& snapshot,
    HostHardwareCrackReadDiagnostics* diagnostics) {
  HostHardwareCrackReadDiagnostics local =
      BaseDiagnostics(state, owner, state.scene);
  const auto fail = [&](const char* reason) {
    if (state.lifecycle.phase == HostHardwareCrackPhase::kShadow ||
        state.lifecycle.phase == HostHardwareCrackPhase::kActive) {
      InvalidateHardwareCrackLease(
          state, HostHardwareCrackRevokeReason::kSnapshotInvalid);
    } else {
      ClearHardwareCrackTicketProof(state);
      if (state.lifecycle.phase != HostHardwareCrackPhase::kOff &&
          state.lifecycle.phase != HostHardwareCrackPhase::kRevoking &&
          state.lifecycle.phase != HostHardwareCrackPhase::kFallback) {
        state.lifecycle.phase = HostHardwareCrackPhase::kCandidate;
      }
    }
    return Fail(reason, local, diagnostics);
  };
  const bool direct = state.direct_board_owner != 0;
  if ((!direct && !state.level_ready) || state.path_generation == 0 ||
      state.generation != state.path_generation ||
      state.scene_generation != state.generation ||
      state.scene == 0 || state.owner == 0) {
    return fail("identity-not-ready");
  }
  if (owner != state.owner) {
    return fail("owner-mismatch");
  }
  if (!IsCampaignHardwareCrackPath(state.path.data())) {
    return fail("path-rejected");
  }

  uint32_t scene_owner = 0;
  uint32_t scene_level_container = 0;
  if (!ReadSceneRelation(
          reader, state.scene, scene_owner, scene_level_container,
          state.direct_board_owner)) {
    return fail("scene-relink-read");
  }
  if (scene_owner != owner) {
    return fail("scene-owner-relink");
  }
  if (scene_level_container != state.level_container) {
    local.scene_level_container = scene_level_container;
    return fail("level-scene-link");
  }

  uint32_t guest_update_epoch_address = 0;
  uint32_t guest_update_epoch_before = 0;
  if (!AddOffset(owner, 0xC60, guest_update_epoch_address) ||
      !ReadU32(reader, guest_update_epoch_address, guest_update_epoch_before)) {
    return fail("update-epoch-read");
  }

  uint32_t width_address = 0;
  uint32_t height_address = 0;
  uint32_t player_address = 0;
  uint32_t latch_address = 0;
  uint32_t latch_timer_address = 0;
  uint32_t scene_timer_address = 0;
  uint32_t grid_address = 0;
  uint32_t width = 0;
  uint32_t height = 0;
  uint32_t player = 0;
  uint32_t latch = 0;
  if (!AddOffset(owner, 0x40C, width_address) ||
      !AddOffset(owner, 0x410, height_address) ||
      !AddOffset(owner, 0xC48, player_address) ||
      !AddOffset(owner, 0xC50, latch_address) ||
      !AddOffset(owner, 0xC4C, latch_timer_address) ||
      !AddOffset(owner, 0xB6C, scene_timer_address) ||
      !AddOffset(owner, 0x518, grid_address) ||
      !ReadU32(reader, width_address, width) ||
      !ReadU32(reader, height_address, height) ||
      !ReadU32(reader, player_address, player) ||
      !ReadU8(reader, latch_address, latch) ||
      !ReadF32(reader, latch_timer_address, snapshot.latch_timer) ||
      !ReadF32(reader, scene_timer_address, snapshot.scene_timer)) {
    return fail("owner-fields");
  }

  local.width = width;
  local.height = height;
  local.player = player;
  if (!IsSupportedGrid(width, height)) {
    return fail("grid-dimensions");
  }
  if (player > 1 || latch > 1 ||
      !std::isfinite(snapshot.latch_timer) ||
      !std::isfinite(snapshot.scene_timer)) {
    return fail("scalar-validation");
  }

  HostHardwareCrackSnapshot candidate;
  candidate.generation = state.generation;
  candidate.sequence = sequence;
  candidate.scene = state.scene;
  candidate.owner = owner;
  candidate.width = width;
  candidate.height = height;
  candidate.player = player;
  candidate.latch = latch;
  candidate.level_container = state.level_container;
  candidate.path_hash = state.path_hash;
  candidate.latch_timer = snapshot.latch_timer;
  candidate.scene_timer = snapshot.scene_timer;
  candidate.path = state.path;

  // The guest indexes the table as 20 * column + row. Copy the occupied
  // range once when readable, with individual reads for sparse mappings.
  std::array<uint8_t, kHardwareCrackMaxCells * sizeof(uint32_t)> grid;
  const std::size_t grid_bytes =
      ((width - 1) * kHardwareCrackGridStride + height) * sizeof(uint32_t);
  uint32_t grid_last_byte = 0;
  const bool grid_copied =
      AddOffset(grid_address, static_cast<uint32_t>(grid_bytes - 1), grid_last_byte) &&
      reader.Read(grid_address, grid.data(), grid_bytes);

  for (uint32_t row = 0; row < height; ++row) {
    for (uint32_t column = 0; column < width; ++column) {
      const std::size_t grid_index =
          static_cast<std::size_t>(column) * kHardwareCrackGridStride + row;
      const std::size_t grid_offset = grid_index * sizeof(uint32_t);
      const std::size_t packed_index =
          static_cast<std::size_t>(row) * width + column;
      uint32_t cell_pointer = 0;
      if (grid_copied) {
        cell_pointer = DecodeU32(grid.data() + grid_offset);
      } else {
        uint32_t cell_address = 0;
        if (!AddOffset(grid_address, static_cast<uint32_t>(grid_offset), cell_address) ||
            !ReadU32(reader, cell_address, cell_pointer)) {
          return fail("grid-pointer");
        }
      }

      HostHardwareCrackCellSnapshot& cell = candidate.cells[packed_index];
      if (cell_pointer == 0) {
        cell.type = 0;
        cell.owner = -1;
        continue;
      }
      if (!IsReadablePointer(reader, cell_pointer)) {
        return fail("cell-pointer");
      }

      uint32_t type = 0;
      uint32_t cell_owner = 0;
      uint32_t flags_80 = 0;
      uint32_t flags_81 = 0;
      uint32_t flags_90 = 0;
      uint32_t flags_91 = 0;
      uint32_t active_89 = 0;
      uint32_t animating_30 = 0;
      float angle_38 = 0.0f;
      float angle_40 = 0.0f;
      uint32_t type_address = 0;
      uint32_t owner_field_address = 0;
      uint32_t flags_80_address = 0;
      uint32_t flags_81_address = 0;
      uint32_t flags_90_address = 0;
      uint32_t flags_91_address = 0;
      uint32_t active_89_address = 0;
      uint32_t animating_30_address = 0;
      uint32_t angle_38_address = 0;
      uint32_t angle_40_address = 0;
      if (!AddOffset(cell_pointer, 0x64, type_address) ||
          !AddOffset(cell_pointer, 0x70, owner_field_address) ||
          !AddOffset(cell_pointer, 0x80, flags_80_address) ||
          !AddOffset(cell_pointer, 0x81, flags_81_address) ||
          !AddOffset(cell_pointer, 0x90, flags_90_address) ||
          !AddOffset(cell_pointer, 0x91, flags_91_address) ||
          !AddOffset(cell_pointer, 0x89, active_89_address) ||
          !AddOffset(cell_pointer, 0x30, animating_30_address) ||
          !AddOffset(cell_pointer, 0x38, angle_38_address) ||
          !AddOffset(cell_pointer, 0x40, angle_40_address) ||
          !ReadU32(reader, type_address, type) ||
          !ReadU32(reader, owner_field_address, cell_owner) ||
          !ReadU8(reader, flags_80_address, flags_80) ||
          !ReadU8(reader, flags_81_address, flags_81) ||
          !ReadU8(reader, flags_90_address, flags_90) ||
          !ReadU8(reader, flags_91_address, flags_91) ||
          !ReadU8(reader, active_89_address, active_89)) {
        return fail("cell-fields");
      }
      const bool mirror_type = type == 2;
      if (mirror_type &&
          (!ReadU8(reader, animating_30_address, animating_30) ||
           !ReadF32(reader, angle_38_address, angle_38) ||
           !ReadF32(reader, angle_40_address, angle_40))) {
        return fail("mirror-fields");
      }
      if (type > 15 ||
          (cell_owner > 1 &&
           cell_owner != std::numeric_limits<uint32_t>::max())) {
        return fail("cell-bounds");
      }

      cell.type = static_cast<int32_t>(type);
      cell.owner =
          cell_owner == std::numeric_limits<uint32_t>::max()
              ? -1
              : static_cast<int32_t>(cell_owner);
      cell.flags_80 = static_cast<uint8_t>(flags_80);
      cell.flags_81 = static_cast<uint8_t>(flags_81);
      cell.flags_90 = static_cast<uint8_t>(flags_90);
      cell.flags_91 = static_cast<uint8_t>(flags_91);
      cell.active_89 = static_cast<uint8_t>(active_89);
      cell.animating_30 = static_cast<uint8_t>(animating_30);
      cell.angle_38 = angle_38;
      cell.angle_40 = angle_40;
    }
  }

  // Copy the scene link and both cursor pairs together. Each pair is column, row.
  uint32_t input_address = 0;
  std::array<uint8_t, 8> input{};
  if (state.input_context && AddOffset(state.input_context, 0x0C, input_address) &&
      reader.Read(input_address, input.data(), input.size())) {
    const uint32_t input_scene = DecodeU32(input.data());
    const uint32_t column = input[4 + player * 2];
    const uint32_t row = input[5 + player * 2];
    if (input_scene == state.scene && column < width && row < height) {
      candidate.cursor_column = static_cast<int32_t>(column);
      candidate.cursor_row = static_cast<int32_t>(row);
    }
  }

  uint32_t final_scene_owner = 0;
  uint32_t final_scene_level_container = 0;
  uint32_t guest_update_epoch_after = 0;
  if (!ReadSceneRelation(
          reader,
          state.scene,
          final_scene_owner,
          final_scene_level_container,
          state.direct_board_owner) ||
      !ReadU32(
          reader,
          guest_update_epoch_address,
          guest_update_epoch_after)) {
    return fail("completion-epoch-read");
  }
  if (final_scene_owner != owner ||
      final_scene_level_container != state.level_container) {
    local.scene_level_container = final_scene_level_container;
    return fail("scene-changed-during-copy");
  }
  if (guest_update_epoch_after != guest_update_epoch_before) {
    local.guest_update_epoch = guest_update_epoch_after;
    return fail("update-epoch-changed");
  }

  candidate.guest_update_epoch = guest_update_epoch_after;
  candidate.identity_flags =
      (direct ? kHardwareCrackIdentityDirectBoardLoaded
              : kHardwareCrackIdentityLevelSceneLinked) |
      kHardwareCrackIdentityOwnerUpdateMatched |
      kHardwareCrackIdentityUpdateEpochStable;
  state.owner_update_matched = true;
  state.guest_update_epoch = guest_update_epoch_after;
  state.level_scene_linked = true;

  candidate.update_count = ++state.update_count;
  if (candidate.update_count == 0) {
    candidate.update_count = ++state.update_count;
  }
  snapshot = candidate;
  local.failure = "ok";
  local.width = width;
  local.height = height;
  local.player = player;
  local.level_container = state.level_container;
  local.scene_level_container = final_scene_level_container;
  local.guest_update_epoch = guest_update_epoch_after;
  local.identity_flags = candidate.identity_flags;
  if (diagnostics) {
    *diagnostics = local;
  }
  return true;
}

bool ReadHardwareCrackTools(
    const HostSceneMemoryReader& reader, const HostHardwareCrackSnapshot& snapshot,
    HostHardwareCrackToolInventory& inventory) {
  constexpr uint32_t kFirstTool = 2932;
  constexpr std::array<uint32_t, kHardwareCrackToolSlotCount> kToolOffsets{
      2996, 2964, 2932, 3092, 3060, 3028};
  constexpr uint32_t kFinalByte = 3092 + 30;
  uint32_t start = 0, end = 0, epoch_address = 0, epoch = 0;
  if (snapshot.player > 1 || !std::isfinite(snapshot.scene_timer) ||
      !(snapshot.scene_timer > 0.0f) || !snapshot.guest_update_epoch ||
      !AddOffset(snapshot.owner, kFirstTool, start) ||
      !AddOffset(snapshot.owner, kFinalByte, end) ||
      !AddOffset(snapshot.owner, 0xC60, epoch_address)) {
    return false;
  }
  std::array<uint8_t, kFinalByte - kFirstTool + 1> raw{};
  if (!reader.Read(start, raw.data(), raw.size()) ||
      !ReadU32(reader, epoch_address, epoch) || epoch != snapshot.guest_update_epoch) {
    return false;
  }
  HostHardwareCrackToolInventory copy{};
  for (std::size_t index = 0; index < copy.size(); ++index) {
    const auto* slot = raw.data() + (kToolOffsets[index] - kFirstTool);
    const auto available = std::bit_cast<int32_t>(DecodeU32(slot + 20));
    const auto limit = std::bit_cast<int32_t>(DecodeU32(slot + 16));
    if (available < 0 || limit < available) return false;
    copy[index] = {available, limit, slot[30] != 0};
  }
  inventory = copy;
  return true;
}

bool CalibrateHardwareCrackBeamProjection(
    const HostHardwareCrackEmitterAnchor& first, const HostHardwareCrackEmitterAnchor& second,
    HostHardwareCrackBeamProjection& projection) {
  std::array<float, 2> cell_size{};
  for (size_t axis = 0; axis < cell_size.size(); ++axis) {
    if (!std::isfinite(first.world_xy[axis]) || !std::isfinite(second.world_xy[axis]) ||
        first.grid_cell[axis] >= kHardwareCrackGridStride ||
        second.grid_cell[axis] >= kHardwareCrackGridStride ||
        first.grid_cell[axis] == second.grid_cell[axis]) {
      return false;
    }
    const float cell_delta = static_cast<float>(second.grid_cell[axis]) -
                             static_cast<float>(first.grid_cell[axis]);
    cell_size[axis] = (second.world_xy[axis] - first.world_xy[axis]) / cell_delta;
    if (!std::isfinite(cell_size[axis])) return false;
  }
  if (cell_size[0] <= 0.001f || cell_size[1] >= -0.001f ||
      std::abs(cell_size[0] + cell_size[1]) > cell_size[0] * 0.01f) {
    return false;
  }
  HostHardwareCrackBeamProjection result{};
  for (size_t axis = 0; axis < cell_size.size(); ++axis) {
    result.cells_per_world_unit[axis] = 1.0f / cell_size[axis];
    result.world_at_grid_zero[axis] =
        first.world_xy[axis] - static_cast<float>(first.grid_cell[axis]) * cell_size[axis];
    if (!std::isfinite(result.world_at_grid_zero[axis])) return false;
  }
  projection = result;
  return true;
}

namespace {
constexpr uint64_t kAct13PathHash = UINT64_C(0x75923D56665FA004);
constexpr std::array<std::array<uint32_t, 2>, kHardwareCrackBeams> kAct13Sources{{{6, 4}, {9, 7}}};
}  // namespace

void HostHardwareCrackAct13Capture::BeginUpdate(uint32_t owner) {
  update_owner_ = owner == owner_ ? owner : 0;
  emitter_ = 0;
  for (auto& beam : beams_) beam.count = 0;
  invalid_.fill(false);
}

bool HostHardwareCrackAct13Capture::BeginEmitter(
    const HostSceneMemoryReader& reader, uint32_t emitter) {
  if (!update_owner_ || emitter_ || !emitter || emitter > UINT32_MAX - 100) return false;
  uint32_t kind = 0;
  std::array<uint8_t, 2> cell{};
  if (!ReadU32(reader, emitter + 100, kind) || kind >= beams_.size() ||
      !reader.Read(emitter + 16, cell.data(), cell.size()) ||
      cell[0] != kAct13Sources[kind][0] || cell[1] != kAct13Sources[kind][1]) {
    return false;
  }
  // A second invocation would mix original executions, so withhold that frame.
  if (beams_[kind].count) invalid_[kind] = true;
  emitter_ = emitter;
  emitter_slot_ = kind;
  return true;
}

void HostHardwareCrackAct13Capture::EndEmitter() { emitter_ = 0; }

bool HostHardwareCrackAct13Capture::CapturingEmitter(uint32_t emitter) const {
  return emitter_ && emitter_ == emitter && !invalid_[emitter_slot_];
}

bool HostHardwareCrackAct13Capture::ReadPoint(
    const HostSceneMemoryReader& reader, uint32_t address, HostHardwareCrackRayPoint& point) const {
  std::array<uint8_t, sizeof(HostHardwareCrackRayPoint)> raw{};
  if (!address || address > UINT32_MAX - (raw.size() - 1) || !reader.Read(address, raw.data(), raw.size())) {
    return false;
  }
  for (size_t axis = 0; axis < point.size(); ++axis) {
    point[axis] = std::bit_cast<float>(DecodeU32(raw.data() + axis * 4));
    if (!std::isfinite(point[axis]) || std::abs(point[axis]) > 100000.0f) return false;
  }
  return true;
}

void HostHardwareCrackAct13Capture::RecordRay(uint32_t emitter, const HostHardwareCrackRayPoint& start,
                                               const HostHardwareCrackRayPoint& end, bool valid) {
  if (!CapturingEmitter(emitter)) return;
  auto& beam = beams_[emitter_slot_];
  if (!valid || beam.count >= beam.legs.size()) {
    invalid_[emitter_slot_] = true;
    return;
  }
  beam.legs[beam.count++] = {start, end};
}

bool HostHardwareCrackAct13Capture::Finish(const HostSceneMemoryReader& reader,
                                             const HostHardwareCrackSnapshot& snapshot,
                                             HostHardwareCrackAct13Frame& frame) {
  if (snapshot.path_hash != kAct13PathHash || snapshot.width != 10 || snapshot.height != 8 ||
      !snapshot.owner || !snapshot.scene || !snapshot.generation || !snapshot.guest_update_epoch) {
    owner_ = scene_ = generation_ = previous_epoch_ = update_owner_ = emitter_ = 0;
    return false;
  }
  const bool same_update = update_owner_ == snapshot.owner && owner_ == snapshot.owner &&
      scene_ == snapshot.scene && generation_ == snapshot.generation &&
      snapshot.guest_update_epoch > previous_epoch_ && !emitter_;
  owner_ = snapshot.owner;
  scene_ = snapshot.scene;
  generation_ = snapshot.generation;
  previous_epoch_ = snapshot.guest_update_epoch;
  update_owner_ = emitter_ = 0;
  if (!same_update || std::ranges::any_of(invalid_, [](bool invalid) { return invalid; }) ||
      std::ranges::any_of(beams_, [](const auto& beam) { return !beam.count; })) {
    return false;
  }
  const auto anchor = [&](size_t index) {
    const auto& point = beams_[index].legs[0].start;
    return HostHardwareCrackEmitterAnchor{{point[0], point[1]}, kAct13Sources[index]};
  };
  HostHardwareCrackBeamProjection projection{};
  if (!CalibrateHardwareCrackBeamProjection(anchor(0), anchor(1), projection) ||
      !ReadHardwareCrackTools(reader, snapshot, frame.inventory)) {
    return false;
  }
  frame.generation = snapshot.generation;
  frame.guest_update_epoch = snapshot.guest_update_epoch;
  for (size_t beam = 0; beam < beams_.size(); ++beam) {
    auto& board = frame.board_beams[beam];
    const auto& world = beams_[beam];
    frame.world_beams[beam] = world;
    board.count = world.count;
    for (size_t index = 0; index < world.count; ++index) {
      const auto& leg = world.legs[index];
      const auto start = projection.ToBoard({leg.start[0], leg.start[1]});
      const auto end = projection.ToBoard({leg.end[0], leg.end[1]});
      board.legs[index] = {start[0], start[1], end[0], end[1]};
    }
  }
  return true;
}

const char* HardwareCrackPhaseName(HostHardwareCrackPhase phase) {
  switch (phase) {
    case HostHardwareCrackPhase::kOff:
      return "off";
    case HostHardwareCrackPhase::kCandidate:
      return "candidate";
    case HostHardwareCrackPhase::kShadow:
      return "shadow";
    case HostHardwareCrackPhase::kActive:
      return "active";
    case HostHardwareCrackPhase::kRevoking:
      return "revoking";
    case HostHardwareCrackPhase::kFallback:
      return "fallback";
  }
  return "unknown";
}

const char* HardwareCrackRevokeReasonName(
    HostHardwareCrackRevokeReason reason) {
  switch (reason) {
    case HostHardwareCrackRevokeReason::kNone:
      return "none";
    case HostHardwareCrackRevokeReason::kPathChanged:
      return "path-changed";
    case HostHardwareCrackRevokeReason::kPathInvalid:
      return "path-invalid";
    case HostHardwareCrackRevokeReason::kLevelChanged:
      return "level-changed";
    case HostHardwareCrackRevokeReason::kSceneChanged:
      return "scene-changed";
    case HostHardwareCrackRevokeReason::kSnapshotInvalid:
      return "snapshot-invalid";
    case HostHardwareCrackRevokeReason::kSceneEventCompleted:
      return "scene-event-completed";
    case HostHardwareCrackRevokeReason::kSaveWriteObserved:
      return "save-write-observed";
    case HostHardwareCrackRevokeReason::kFocusLost:
      return "focus-lost";
    case HostHardwareCrackRevokeReason::kExplicitReset:
      return "explicit-reset";
  }
  return "unknown";
}

bool BuildHardwareCrackShadowTicket(
    HostHardwareCrackProbeState& state,
    const HostHardwareCrackSnapshot& snapshot,
    uint64_t published_monotonic_ns,
    HostHardwareCrackFrameTicket& ticket) {
  if (!MatchesHardwareCrackTicketSource(state, snapshot.identity_flags) ||
      snapshot.sequence == 0 ||
      snapshot.generation != state.generation || snapshot.scene != state.scene ||
      snapshot.owner != state.owner ||
      snapshot.level_container != state.level_container ||
      snapshot.path_hash != state.path_hash ||
      snapshot.guest_update_epoch != state.guest_update_epoch ||
      (state.lifecycle.phase != HostHardwareCrackPhase::kCandidate &&
       state.lifecycle.phase != HostHardwareCrackPhase::kShadow &&
       state.lifecycle.phase != HostHardwareCrackPhase::kActive)) {
    return false;
  }

  const bool active = state.lifecycle.phase == HostHardwareCrackPhase::kActive;
  if (active && state.lifecycle.draw_family_epoch == 0) {
    return false;
  }
  HostHardwareCrackFrameTicket candidate;
  candidate.ticket_sequence = state.lifecycle.next_ticket_sequence++;
  if (state.lifecycle.next_ticket_sequence == 0) {
    state.lifecycle.next_ticket_sequence = 1;
  }
  if (candidate.ticket_sequence == 0) {
    candidate.ticket_sequence = state.lifecycle.next_ticket_sequence++;
  }
  candidate.lease_instance = state.lifecycle.next_lease_instance++;
  if (state.lifecycle.next_lease_instance == 0) {
    state.lifecycle.next_lease_instance = 1;
  }
  if (candidate.lease_instance == 0) {
    candidate.lease_instance = state.lifecycle.next_lease_instance++;
  }
  candidate.published_monotonic_ns = published_monotonic_ns;
  candidate.source_update_monotonic_ns = 0;
  candidate.phase =
      active ? HostHardwareCrackPhase::kActive : HostHardwareCrackPhase::kShadow;
  candidate.validity_ms = 1500;
  candidate.lease_generation = state.generation;
  candidate.draw_family_epoch = state.lifecycle.draw_family_epoch;
  candidate.path_epoch = state.lifecycle.path_epoch;
  candidate.level_build_epoch = state.lifecycle.level_build_epoch;
  candidate.scene_epoch = state.lifecycle.scene_epoch;
  candidate.completion_epoch = state.lifecycle.completion_epoch;
  candidate.guest_update_epoch = snapshot.guest_update_epoch;
  candidate.scene = snapshot.scene;
  candidate.owner = snapshot.owner;
  candidate.level_container = snapshot.level_container;
  candidate.manager = state.manager;
  candidate.level_object = state.level_object;
  candidate.path_hash = snapshot.path_hash;
  candidate.identity_flags = snapshot.identity_flags;
  candidate.width = static_cast<uint8_t>(snapshot.width);
  candidate.height = static_cast<uint8_t>(snapshot.height);
  candidate.player = static_cast<uint8_t>(snapshot.player);
  candidate.latch = static_cast<uint8_t>(snapshot.latch);
  candidate.latch_timer = snapshot.latch_timer;
  candidate.scene_timer = snapshot.scene_timer;
  candidate.valid = true;

  ticket = candidate;
  return true;
}

bool CommitHardwareCrackTicketPublication(
    HostHardwareCrackProbeState& state,
    const HostHardwareCrackFrameTicket& ticket) {
  if (!ticket.publication_receipt || !ticket.valid ||
      (ticket.phase != HostHardwareCrackPhase::kShadow &&
       ticket.phase != HostHardwareCrackPhase::kActive) ||
      ticket.ticket_sequence == 0 || ticket.lease_instance == 0 ||
      ticket.published_monotonic_ns == 0 || ticket.validity_ms == 0 ||
      ticket.ticket_sequence <= state.lifecycle.last_ticket_sequence ||
      ticket.lease_instance <= state.lifecycle.last_lease_instance ||
      ticket.lease_generation != state.generation ||
      ticket.path_epoch != state.lifecycle.path_epoch ||
      ticket.level_build_epoch != state.lifecycle.level_build_epoch ||
      ticket.scene_epoch != state.lifecycle.scene_epoch ||
      ticket.completion_epoch != state.lifecycle.completion_epoch ||
      ticket.draw_family_epoch != state.lifecycle.draw_family_epoch ||
      ticket.guest_update_epoch != state.guest_update_epoch ||
      ticket.path_hash != state.path_hash ||
      !MatchesHardwareCrackTicketSource(state, ticket.identity_flags) ||
      ticket.scene != state.scene || ticket.owner != state.owner ||
      ticket.level_container != state.level_container ||
      ticket.manager != state.manager ||
      ticket.level_object != state.level_object) {
    return false;
  }
  if (ticket.phase == HostHardwareCrackPhase::kActive) {
    if (!state.lifecycle.suppression_token_active ||
        ticket.draw_family_epoch == 0 ||
        state.lifecycle.phase != HostHardwareCrackPhase::kActive) {
      return false;
    }
  } else if (state.lifecycle.phase != HostHardwareCrackPhase::kCandidate &&
             state.lifecycle.phase != HostHardwareCrackPhase::kShadow) {
    return false;
  }

  state.lifecycle.phase = ticket.phase;
  state.lifecycle.revoke_reason = HostHardwareCrackRevokeReason::kNone;
  state.lifecycle.ticket_valid = true;
  state.lifecycle.last_ticket_sequence = ticket.ticket_sequence;
  state.lifecycle.last_lease_instance = ticket.lease_instance;
  state.lifecycle.last_ticket_published_monotonic_ns =
      ticket.published_monotonic_ns;
  state.lifecycle.last_ticket_validity_ms = ticket.validity_ms;
  state.lifecycle.last_ticket_draw_family_epoch = ticket.draw_family_epoch;
  BumpNonzero(state.lifecycle.valid_ticket_streak);
  return true;
}

bool TryActivateHardwareCrackLease(
    HostHardwareCrackProbeState& state,
    uint64_t observed_ticket_sequence,
    uint64_t observed_lease_instance,
    uint32_t observed_draw_family_epoch,
    bool host_presenter_ready,
    bool draw_family_ready,
    bool content_verified) {
  if (state.lifecycle.phase != HostHardwareCrackPhase::kShadow ||
      !state.lifecycle.ticket_valid || !host_presenter_ready ||
      !draw_family_ready || !content_verified ||
      observed_draw_family_epoch == 0 ||
      observed_draw_family_epoch != state.lifecycle.draw_family_epoch ||
      observed_draw_family_epoch !=
          state.lifecycle.last_ticket_draw_family_epoch ||
      state.lifecycle.valid_ticket_streak <
          kHardwareCrackMinimumActiveTicketStreak ||
      observed_ticket_sequence == 0 || observed_lease_instance == 0 ||
      observed_ticket_sequence != state.lifecycle.last_ticket_sequence ||
      observed_lease_instance != state.lifecycle.last_lease_instance) {
    return false;
  }
  const uint64_t now_ns = MonotonicNowNs();
  const uint64_t validity_ns =
      static_cast<uint64_t>(state.lifecycle.last_ticket_validity_ms) *
      UINT64_C(1000000);
  if (state.lifecycle.last_ticket_published_monotonic_ns == 0 ||
      validity_ns == 0 ||
      now_ns < state.lifecycle.last_ticket_published_monotonic_ns ||
      now_ns - state.lifecycle.last_ticket_published_monotonic_ns >
          validity_ns) {
    return false;
  }
  state.lifecycle.phase = HostHardwareCrackPhase::kActive;
  state.lifecycle.suppression_token_active = true;
  state.lifecycle.revoke_reason = HostHardwareCrackRevokeReason::kNone;
  return true;
}

void InvalidateHardwareCrackLease(
    HostHardwareCrackProbeState& state,
    HostHardwareCrackRevokeReason reason) {
  const bool advances_completion_epoch =
      reason == HostHardwareCrackRevokeReason::kSceneEventCompleted ||
      reason == HostHardwareCrackRevokeReason::kSaveWriteObserved;
  const bool repeats_authoritative_revoke =
      (state.lifecycle.phase == HostHardwareCrackPhase::kOff ||
       state.lifecycle.phase == HostHardwareCrackPhase::kRevoking ||
       state.lifecycle.phase == HostHardwareCrackPhase::kFallback) &&
      state.lifecycle.revoke_reason == reason;
  if (advances_completion_epoch && !repeats_authoritative_revoke) {
    BumpNonzero(state.lifecycle.completion_epoch);
  }
  if (state.lifecycle.phase == HostHardwareCrackPhase::kOff) {
    state.lifecycle.revoke_reason = reason;
    return;
  }
  state.lifecycle.ticket_valid = false;
  state.lifecycle.valid_ticket_streak = 0;
  state.lifecycle.suppression_token_active = false;
  state.lifecycle.revoke_reason = reason;
  state.lifecycle.phase = HostHardwareCrackPhase::kRevoking;
  state.owner_update_matched = false;
}

void CompleteHardwareCrackGuestFallback(HostHardwareCrackProbeState& state) {
  if (state.lifecycle.phase == HostHardwareCrackPhase::kRevoking) {
    state.lifecycle.phase = HostHardwareCrackPhase::kFallback;
  }
}

bool TryRearmHardwareCrackFromFallback(HostHardwareCrackProbeState& state) {
  const bool board_loaded = state.direct_board_owner
      ? state.direct_board_owner == state.owner && state.level_container == 0
      : state.level_ready;
  if (state.lifecycle.phase != HostHardwareCrackPhase::kFallback ||
      !board_loaded || !state.level_scene_linked ||
      state.path_generation == 0 || state.scene_generation == 0 ||
      state.scene == 0 || state.owner == 0 ||
      state.scene_level_container != state.level_container ||
      !IsCampaignHardwareCrackPath(state.path.data())) {
    return false;
  }
  BumpGeneration(state);
  state.scene_generation = state.generation;
  state.guest_update_epoch = 0;
  state.update_count = 0;
  ClearHardwareCrackTicketProof(state);
  state.lifecycle.phase = HostHardwareCrackPhase::kCandidate;
  state.lifecycle.revoke_reason = HostHardwareCrackRevokeReason::kNone;
  return true;
}

HostHardwareCrackTicketPublisher::HostHardwareCrackTicketPublisher() {
  for (auto& word : words_) {
    word.store(0, std::memory_order_relaxed);
  }
}

void HostHardwareCrackTicketPublisher::StoreLocked(
    const HostHardwareCrackFrameTicket& ticket) {
  words_[0].store(0, std::memory_order_release);
  words_[1].store(
      PackU32Pair(ticket.abi_version, ticket.schema_version),
      std::memory_order_relaxed);
  words_[2].store(ticket.published_monotonic_ns, std::memory_order_relaxed);
  words_[3].store(ticket.source_update_monotonic_ns, std::memory_order_relaxed);
  words_[4].store(
      PackU32Pair(ticket.lease_generation, ticket.draw_family_epoch),
      std::memory_order_relaxed);
  words_[5].store(
      PackU32Pair(ticket.path_epoch, ticket.level_build_epoch),
      std::memory_order_relaxed);
  words_[6].store(
      PackU32Pair(ticket.scene_epoch, ticket.completion_epoch),
      std::memory_order_relaxed);
  words_[7].store(
      PackU32Pair(ticket.guest_update_epoch, ticket.identity_flags),
      std::memory_order_relaxed);
  words_[8].store(PackU32Pair(ticket.scene, ticket.owner),
                  std::memory_order_relaxed);
  words_[9].store(PackU32Pair(ticket.level_container, ticket.manager),
                  std::memory_order_relaxed);
  words_[10].store(PackU32Pair(ticket.level_object, ticket.validity_ms),
                   std::memory_order_relaxed);
  words_[11].store(ticket.path_hash, std::memory_order_relaxed);
  words_[12].store(PackPhaseBits(ticket), std::memory_order_relaxed);
  words_[13].store(
      PackU32Pair(
          std::bit_cast<uint32_t>(ticket.latch_timer),
          std::bit_cast<uint32_t>(ticket.scene_timer)),
      std::memory_order_relaxed);
  words_[14].store(ticket.lease_instance, std::memory_order_relaxed);
  words_[15].store(0, std::memory_order_relaxed);
  words_[0].store(ticket.ticket_sequence, std::memory_order_release);
}

bool HostHardwareCrackTicketPublisher::Publish(
    HostHardwareCrackFrameTicket& ticket) {
  if (!ticket.valid ||
      (ticket.phase != HostHardwareCrackPhase::kShadow &&
       ticket.phase != HostHardwareCrackPhase::kActive) ||
      (ticket.phase == HostHardwareCrackPhase::kActive &&
       ticket.draw_family_epoch == 0) ||
      ticket.published_monotonic_ns == 0 || ticket.validity_ms == 0 ||
      ticket.lease_instance == 0 || ticket.lease_generation == 0 ||
      ticket.path_epoch == 0 || ticket.level_build_epoch == 0 ||
      ticket.scene_epoch == 0 || ticket.scene == 0 || ticket.owner == 0 ||
      ticket.path_hash == 0 ||
      !HasHardwareCrackTicketIdentity(
          ticket.identity_flags, ticket.level_container, ticket.manager, ticket.level_object)) {
    return false;
  }

  std::lock_guard lock(writer_mutex_);
  HostHardwareCrackFrameTicket published = ticket;
  if (published.lease_instance <= last_published_lease_instance_ ||
      (has_revoked_lease_instance_ &&
       published.lease_instance <= revoked_lease_instance_)) {
    return false;
  }
  if (published.published_monotonic_ns <= last_published_monotonic_ns_ ||
      published.completion_epoch < completion_epoch_high_water_) {
    return false;
  }
  const uint64_t now_ns = MonotonicNowNs();
  const uint64_t validity_ns =
      static_cast<uint64_t>(published.validity_ms) * UINT64_C(1000000);
  if (now_ns < published.published_monotonic_ns ||
      now_ns - published.published_monotonic_ns > validity_ns) {
    return false;
  }
  published.ticket_sequence = next_sequence_.fetch_add(1, std::memory_order_relaxed);
  if (published.ticket_sequence == 0) {
    published.ticket_sequence = next_sequence_.fetch_add(1, std::memory_order_relaxed);
  }
  published.publication_receipt = true;
  StoreLocked(published);
  last_ticket_ = published;
  has_last_ticket_ = true;
  last_published_monotonic_ns_ = published.published_monotonic_ns;
  last_published_lease_instance_ = published.lease_instance;
  completion_epoch_high_water_ =
      std::max(completion_epoch_high_water_, published.completion_epoch);
  ticket = published;
  return true;
}

bool HostHardwareCrackTicketPublisher::Revoke(
    HostHardwareCrackRevokeReason reason,
    uint32_t completion_epoch) {
  if (reason == HostHardwareCrackRevokeReason::kNone) {
    return false;
  }
  std::lock_guard lock(writer_mutex_);
  completion_epoch_high_water_ =
      std::max(completion_epoch_high_water_, completion_epoch);
  HostHardwareCrackFrameTicket revoked = last_ticket_;
  if (has_last_ticket_ && revoked.valid &&
      (!has_revoked_lease_instance_ ||
       revoked.lease_instance > revoked_lease_instance_)) {
    revoked_lease_instance_ = revoked.lease_instance;
    has_revoked_lease_instance_ = true;
  }
  revoked.ticket_sequence = next_sequence_.fetch_add(1, std::memory_order_relaxed);
  if (revoked.ticket_sequence == 0) {
    revoked.ticket_sequence = next_sequence_.fetch_add(1, std::memory_order_relaxed);
  }
  revoked.phase = HostHardwareCrackPhase::kFallback;
  revoked.valid = false;
  revoked.validity_ms = 0;
  revoked.completion_epoch = completion_epoch_high_water_;
  revoked.identity_flags = 0;
  revoked.owner = 0;
  revoked.scene = 0;
  revoked.level_container = 0;
  revoked.manager = 0;
  revoked.level_object = 0;
  StoreLocked(revoked);
  last_ticket_ = revoked;
  return true;
}

bool HostHardwareCrackTicketPublisher::TryRead(
    HostHardwareCrackFrameTicket& ticket) const {
  std::lock_guard lock(writer_mutex_);
  const uint64_t sequence = words_[0].load(std::memory_order_acquire);
  if (sequence == 0) {
    return false;
  }

  std::array<uint64_t, kWordCount> words{};
  for (std::size_t index = 1; index < kWordCount; ++index) {
    words[index] = words_[index].load(std::memory_order_relaxed);
  }
  if (words_[0].load(std::memory_order_acquire) != sequence) {
    return false;
  }

  HostHardwareCrackFrameTicket candidate;
  candidate.ticket_sequence = sequence;
  candidate.abi_version = UnpackLow32(words[1]);
  candidate.schema_version = UnpackHigh32(words[1]);
  candidate.published_monotonic_ns = words[2];
  candidate.source_update_monotonic_ns = words[3];
  candidate.lease_generation = UnpackLow32(words[4]);
  candidate.draw_family_epoch = UnpackHigh32(words[4]);
  candidate.path_epoch = UnpackLow32(words[5]);
  candidate.level_build_epoch = UnpackHigh32(words[5]);
  candidate.scene_epoch = UnpackLow32(words[6]);
  candidate.completion_epoch = UnpackHigh32(words[6]);
  candidate.guest_update_epoch = UnpackLow32(words[7]);
  candidate.identity_flags = UnpackHigh32(words[7]);
  candidate.scene = UnpackLow32(words[8]);
  candidate.owner = UnpackHigh32(words[8]);
  candidate.level_container = UnpackLow32(words[9]);
  candidate.manager = UnpackHigh32(words[9]);
  candidate.level_object = UnpackLow32(words[10]);
  candidate.validity_ms = UnpackHigh32(words[10]);
  candidate.path_hash = words[11];
  UnpackPhaseBits(words[12], candidate);
  candidate.latch_timer = std::bit_cast<float>(UnpackLow32(words[13]));
  candidate.scene_timer = std::bit_cast<float>(UnpackHigh32(words[13]));
  candidate.lease_instance = words[14];
  candidate.publication_receipt = true;
  if (!candidate.valid ||
      candidate.abi_version != kHardwareCrackTicketAbiVersion ||
      candidate.schema_version != kHardwareCrackTicketSchemaVersion ||
      candidate.published_monotonic_ns == 0 || candidate.validity_ms == 0 ||
      candidate.lease_instance == 0 ||
      candidate.completion_epoch < completion_epoch_high_water_ ||
      candidate.lease_instance != last_published_lease_instance_ ||
      !HasHardwareCrackTicketIdentity(candidate.identity_flags, candidate.level_container,
                                      candidate.manager, candidate.level_object) ||
      (candidate.phase == HostHardwareCrackPhase::kActive &&
       candidate.draw_family_epoch == 0) ||
      (candidate.phase != HostHardwareCrackPhase::kShadow &&
       candidate.phase != HostHardwareCrackPhase::kActive)) {
    return false;
  }
  const uint64_t now_ns = MonotonicNowNs();
  const uint64_t validity_ns =
      static_cast<uint64_t>(candidate.validity_ms) * UINT64_C(1000000);
  if (now_ns < candidate.published_monotonic_ns ||
      now_ns - candidate.published_monotonic_ns > validity_ns) {
    return false;
  }
  ticket = candidate;
  return true;
}

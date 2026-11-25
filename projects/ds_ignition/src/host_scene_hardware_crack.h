#pragma once

#include <array>
#include <atomic>
#include <cstddef>
#include <cstdint>
#include <mutex>
#include <string_view>

#include "host_scene_shadow.h"

inline constexpr uint32_t kHardwareCrackShadowSchemaVersion = 3;
inline constexpr std::size_t kHardwareCrackGridStride = 20;
inline constexpr std::size_t kHardwareCrackMaxCells =
    kHardwareCrackGridStride * kHardwareCrackGridStride;
inline constexpr std::size_t kHardwareCrackPathCapacity = 192;
inline constexpr std::size_t kHardwareCrackFlagsPerCell = 4;
inline constexpr std::size_t kHardwareCrackSnapshotFieldCount = 15;
inline constexpr std::size_t kHardwareCrackSnapshotFloatCount = 2;
inline constexpr std::size_t kHardwareCrackToolSlotsPerPlayer = 3;
inline constexpr std::size_t kHardwareCrackToolSlotCount = 2 * kHardwareCrackToolSlotsPerPlayer;
inline constexpr uint32_t kHardwareCrackIdentityLevelSceneLinked = 1u << 0;
inline constexpr uint32_t kHardwareCrackIdentityOwnerUpdateMatched = 1u << 1;
inline constexpr uint32_t kHardwareCrackIdentityUpdateEpochStable = 1u << 2;
inline constexpr uint32_t kHardwareCrackIdentityDirectBoardLoaded = 1u << 3;
inline constexpr uint32_t kHardwareCrackTicketAbiVersion = 2;
inline constexpr uint32_t kHardwareCrackTicketSchemaVersion = 2;
inline constexpr uint32_t kHardwareCrackMinimumActiveTicketStreak = 3;
inline constexpr uint64_t kAct13PathHash = UINT64_C(0x75923D56665FA004);

enum class HostHardwareCrackPhase : uint8_t {
  kOff,
  kCandidate,
  kShadow,
  kActive,
  kRevoking,
  kFallback,
};

enum class HostHardwareCrackRevokeReason : uint8_t {
  kNone,
  kPathChanged,
  kPathInvalid,
  kLevelChanged,
  kSceneChanged,
  kSnapshotInvalid,
  kSceneEventCompleted,
  kSaveWriteObserved,
  kFocusLost,
  kExplicitReset,
};

struct HostHardwareCrackCellSnapshot {
  int32_t type = 0;
  int32_t owner = -1;
  uint8_t flags_80 = 0;
  uint8_t flags_81 = 0;
  uint8_t flags_90 = 0;
  uint8_t flags_91 = 0;
  // guest cell+0x89. sub_82461AE0 uses this byte as the active flag for
  // receiver types 4/5/6 and 13/14, but the byte alone is not level success.
  // Observed zero cells can also contain uninitialized-looking bytes.
  uint8_t active_89 = 0;
  // Mirror-only state. Placement starts at 45 degrees; each rotation adds 90.
  uint8_t animating_30 = 0;
  float angle_38 = 0.0f;
  float angle_40 = 0.0f;
};

struct HostHardwareCrackToolSlot {
  int32_t available = 0;
  int32_t limit = 0;
  bool locked = false;
};

// Seat 0 A/Y/X followed by seat 1 A/Y/X. Kept separate from the board
// snapshot and GPU lease to preserve their layout.
using HostHardwareCrackToolInventory =
    std::array<HostHardwareCrackToolSlot, kHardwareCrackToolSlotCount>;

struct HostHardwareCrackSnapshot {
  uint32_t schema_version = kHardwareCrackShadowSchemaVersion;
  uint32_t generation = 0;
  uint32_t sequence = 0;
  uint32_t scene = 0;
  uint32_t owner = 0;
  uint32_t width = 0;
  uint32_t height = 0;
  uint32_t player = 0;
  uint32_t latch = 0;
  uint32_t update_count = 0;
  uint32_t level_container = 0;
  uint32_t guest_update_epoch = 0;
  uint32_t identity_flags = 0;
  int32_t cursor_column = -1;
  int32_t cursor_row = -1;
  uint64_t path_hash = 0;
  float latch_timer = 0.0f;
  float scene_timer = 0.0f;
  std::array<char, kHardwareCrackPathCapacity> path{};
  std::array<HostHardwareCrackCellSnapshot, kHardwareCrackMaxCells> cells{};
};

#if defined(__ANDROID__)
[[gnu::visibility("hidden")]]
#endif
bool ReadHardwareCrackTools(
    const HostSceneMemoryReader& reader, const HostHardwareCrackSnapshot& snapshot,
    HostHardwareCrackToolInventory& inventory);

struct HostHardwareCrackEmitterAnchor {
  std::array<float, 2> world_xy{};
  std::array<uint32_t, 2> grid_cell{};
};

struct HostHardwareCrackBeamProjection {
  std::array<float, 2> cells_per_world_unit{};
  std::array<float, 2> world_at_grid_zero{};

  // Output uses column and row with integer coordinates at cell centers.
  [[nodiscard]] std::array<float, 2> ToBoard(const std::array<float, 2>& world_xy) const {
    return {(world_xy[0] - world_at_grid_zero[0]) * cells_per_world_unit[0],
            (world_xy[1] - world_at_grid_zero[1]) * cells_per_world_unit[1]};
  }
};

#if defined(__ANDROID__)
[[gnu::visibility("hidden")]]
#endif
bool CalibrateHardwareCrackBeamProjection(
    const HostHardwareCrackEmitterAnchor& first, const HostHardwareCrackEmitterAnchor& second,
    HostHardwareCrackBeamProjection& projection);

inline constexpr size_t kHardwareCrackBeams = 2;
inline constexpr size_t kHardwareCrackBeamLegs = 24;

struct HostHardwareCrackBeamPath {
  // Endpoints in board columns/rows, with (0, 0) at the center of the first cell.
  std::array<std::array<float, 4>, kHardwareCrackBeamLegs> legs{};
  size_t count = 0;
};

using HostHardwareCrackBeamPresentation = std::array<HostHardwareCrackBeamPath, kHardwareCrackBeams>;

// The renderer receives world-space rays and a board-space view of the same
// original update. The latter is used by the existing Android diagnostic.
using HostHardwareCrackRayPoint = std::array<float, 3>;

struct HostHardwareCrackRayLeg {
  HostHardwareCrackRayPoint start{};
  HostHardwareCrackRayPoint end{};
};

struct HostHardwareCrackWorldBeam {
  std::array<HostHardwareCrackRayLeg, kHardwareCrackBeamLegs> legs{};
  size_t count = 0;
};

struct HostHardwareCrackAct13Frame {
  uint32_t generation = 0;
  uint32_t guest_update_epoch = 0;
  HostHardwareCrackToolInventory inventory{};
  std::array<HostHardwareCrackWorldBeam, kHardwareCrackBeams> world_beams{};
  HostHardwareCrackBeamPresentation board_beams{};
};

// One instance per original logic thread. Each frame is sourced exclusively
// from the rays executed within its matching original owner update.
class
#if defined(__ANDROID__)
    [[gnu::visibility("hidden")]]
#endif
    HostHardwareCrackAct13Capture {
 public:
  void BeginUpdate(uint32_t owner);
  bool BeginEmitter(const HostSceneMemoryReader& reader, uint32_t emitter);
  void EndEmitter();
  bool CapturingEmitter(uint32_t emitter) const;
  bool ReadPoint(const HostSceneMemoryReader& reader, uint32_t address, HostHardwareCrackRayPoint& point) const;
  void RecordRay(uint32_t emitter, const HostHardwareCrackRayPoint& start,
                 const HostHardwareCrackRayPoint& end, bool valid);
  bool Finish(const HostSceneMemoryReader& reader, const HostHardwareCrackSnapshot& snapshot,
              HostHardwareCrackAct13Frame& frame);

 private:
  uint32_t owner_ = 0;
  uint32_t scene_ = 0;
  uint32_t generation_ = 0;
  uint32_t previous_epoch_ = 0;
  uint32_t update_owner_ = 0;
  uint32_t emitter_ = 0;
  size_t emitter_slot_ = 0;
  std::array<HostHardwareCrackWorldBeam, kHardwareCrackBeams> beams_{};
  std::array<bool, kHardwareCrackBeams> invalid_{};
};

// Read-only classification of the cells already present in a snapshot.
// types_4_5_6 and types_13_14 mirror the two receiver groups inspected by
// sub_82461AE0. Their active counts are evidence only; they are not a
// completion result until the guest raises State_HWCLevelComplete (26).
struct HostHardwareCrackActiveCellSummary {
  std::array<uint32_t, 16> cells_by_type{};
  std::array<uint32_t, 16> active_by_type{};
  uint32_t occupied = 0;
  uint32_t types_4_5_6_total = 0;
  uint32_t types_4_5_6_active = 0;
  uint32_t types_13_14_total = 0;
  uint32_t types_13_14_active = 0;
};

// This object is copied by the GPU-side lease consumer. It contains identity
// and validity data only; it must never hold guest pointers or mutable cells.
struct HostHardwareCrackFrameTicket {
  uint32_t abi_version = kHardwareCrackTicketAbiVersion;
  uint32_t schema_version = kHardwareCrackTicketSchemaVersion;
  uint64_t ticket_sequence = 0;
  uint64_t lease_instance = 0;
  bool publication_receipt = false;
  uint64_t published_monotonic_ns = 0;
  uint64_t source_update_monotonic_ns = 0;
  HostHardwareCrackPhase phase = HostHardwareCrackPhase::kOff;
  uint32_t validity_ms = 0;
  uint32_t lease_generation = 0;
  uint32_t draw_family_epoch = 0;
  uint32_t path_epoch = 0;
  uint32_t level_build_epoch = 0;
  uint32_t scene_epoch = 0;
  uint32_t completion_epoch = 0;
  uint32_t guest_update_epoch = 0;
  uint32_t scene = 0;
  uint32_t owner = 0;
  uint32_t level_container = 0;
  uint32_t manager = 0;
  uint32_t level_object = 0;
  uint64_t path_hash = 0;
  uint32_t identity_flags = 0;
  uint8_t width = 0;
  uint8_t height = 0;
  uint8_t player = 0;
  uint8_t latch = 0;
  float latch_timer = 0.0f;
  float scene_timer = 0.0f;
  bool valid = false;
};

struct HostHardwareCrackLifecycleState {
  HostHardwareCrackPhase phase = HostHardwareCrackPhase::kOff;
  HostHardwareCrackRevokeReason revoke_reason =
      HostHardwareCrackRevokeReason::kNone;
  uint32_t path_epoch = 0;
  uint32_t level_build_epoch = 0;
  uint32_t scene_epoch = 0;
  uint32_t draw_family_epoch = 0;
  uint32_t completion_epoch = 0;
  uint32_t next_ticket_sequence = 1;
  uint64_t last_ticket_sequence = 0;
  uint64_t next_lease_instance = 1;
  uint64_t last_lease_instance = 0;
  uint64_t last_ticket_published_monotonic_ns = 0;
  uint32_t last_ticket_validity_ms = 0;
  uint32_t last_ticket_draw_family_epoch = 0;
  uint32_t valid_ticket_streak = 0;
  bool ticket_valid = false;
  bool suppression_token_active = false;
};

class HostHardwareCrackTicketPublisher {
 public:
  static constexpr std::size_t kWordCount = 16;

  HostHardwareCrackTicketPublisher();
  HostHardwareCrackTicketPublisher(
      const HostHardwareCrackTicketPublisher&) = delete;
  HostHardwareCrackTicketPublisher& operator=(
      const HostHardwareCrackTicketPublisher&) = delete;

  bool Publish(HostHardwareCrackFrameTicket& ticket);
  bool Revoke(HostHardwareCrackRevokeReason reason, uint32_t completion_epoch);
  bool TryRead(HostHardwareCrackFrameTicket& ticket) const;

 private:
  void StoreLocked(const HostHardwareCrackFrameTicket& ticket);

  mutable std::atomic<uint64_t> words_[kWordCount];
  mutable std::atomic<uint64_t> next_sequence_{1};
  mutable HostHardwareCrackFrameTicket last_ticket_;
  mutable bool has_last_ticket_ = false;
  mutable uint64_t last_published_monotonic_ns_ = 0;
  mutable uint64_t last_published_lease_instance_ = 0;
  mutable uint32_t completion_epoch_high_water_ = 0;
  mutable uint64_t revoked_lease_instance_ = 0;
  mutable bool has_revoked_lease_instance_ = false;
  mutable std::mutex writer_mutex_;
};

struct HostHardwareCrackLevelIdentity {
  uint32_t manager = 0;
  uint32_t container = 0;
  uint32_t level_object = 0;
  bool relation_valid = false;
  std::array<char, kHardwareCrackPathCapacity> path{};
};

struct HostHardwareCrackProbeState {
  uint32_t next_generation = 1;
  uint32_t path_generation = 0;
  uint32_t generation = 0;
  uint32_t scene_generation = 0;
  uint32_t level_container = 0;
  uint32_t manager = 0;
  uint32_t level_object = 0;
  uint32_t scene = 0;
  uint32_t owner = 0;
  uint32_t input_context = 0;
  uint32_t direct_board_owner = 0;
  uint32_t scene_level_container = 0;
  uint32_t guest_update_epoch = 0;
  uint32_t update_count = 0;
  uint64_t path_hash = 0;
  bool level_ready = false;
  bool level_scene_linked = false;
  bool owner_update_matched = false;
  HostHardwareCrackLifecycleState lifecycle;
  std::array<char, kHardwareCrackPathCapacity> path{};
};

struct HostHardwareCrackReadDiagnostics {
  const char* failure = "not-run";
  uint32_t generation = 0;
  uint32_t scene = 0;
  uint32_t owner = 0;
  uint32_t expected_owner = 0;
  uint32_t width = 0;
  uint32_t height = 0;
  uint32_t player = 0;
  uint32_t level_object = 0;
  uint32_t level_container = 0;
  uint32_t scene_level_container = 0;
  uint32_t guest_update_epoch = 0;
  uint32_t path_generation = 0;
  uint32_t scene_generation = 0;
  uint32_t identity_flags = 0;
};

bool IsHardwareCrackPath(std::string_view path);
bool IsCampaignHardwareCrackPath(std::string_view path);
uint64_t HardwareCrackPathHash(std::string_view path);
const char* HardwareCrackStateName(uint32_t state_id);
HostHardwareCrackActiveCellSummary SummarizeHardwareCrackActiveCells(
    const HostHardwareCrackSnapshot& snapshot);
const char* HardwareCrackPhaseName(HostHardwareCrackPhase phase);
const char* HardwareCrackRevokeReasonName(
    HostHardwareCrackRevokeReason reason);

void ResetHardwareCrackProbeState(HostHardwareCrackProbeState& state);
bool StageHardwareCrackPath(
    HostHardwareCrackProbeState& state,
    std::string_view path);

bool ReadHardwareCrackLevelIdentity(
    const HostSceneMemoryReader& reader,
    uint32_t container,
    HostHardwareCrackLevelIdentity& identity,
    HostHardwareCrackReadDiagnostics* diagnostics = nullptr);
bool CommitHardwareCrackLevel(
    HostHardwareCrackProbeState& state,
    const HostHardwareCrackLevelIdentity& identity);
bool CommitHardwareCrackBoardLoad(
    const HostSceneMemoryReader& reader,
    HostHardwareCrackProbeState& state,
    std::string_view path,
    uint32_t owner,
    uint32_t resource_header);
void InvalidateHardwareCrackLevel(HostHardwareCrackProbeState& state);

bool CaptureHardwareCrackScene(
    const HostSceneMemoryReader& reader,
    uint32_t input_context,
    uint32_t& scene,
    uint32_t& owner,
    uint32_t& scene_level_container,
    uint32_t direct_board_owner = 0);
bool AcceptHardwareCrackScene(
    HostHardwareCrackProbeState& state,
    uint32_t scene,
    uint32_t owner,
    uint32_t scene_level_container,
    uint32_t input_context = 0);

bool ReadHardwareCrackShadow(
    const HostSceneMemoryReader& reader,
    HostHardwareCrackProbeState& state,
    uint32_t owner,
    uint32_t sequence,
    HostHardwareCrackSnapshot& snapshot,
    HostHardwareCrackReadDiagnostics* diagnostics = nullptr);

bool BuildHardwareCrackShadowTicket(
    HostHardwareCrackProbeState& state,
    const HostHardwareCrackSnapshot& snapshot,
    uint64_t published_monotonic_ns,
    HostHardwareCrackFrameTicket& ticket);
bool CommitHardwareCrackTicketPublication(
    HostHardwareCrackProbeState& state,
    const HostHardwareCrackFrameTicket& ticket);
bool TryActivateHardwareCrackLease(
    HostHardwareCrackProbeState& state,
    uint64_t observed_ticket_sequence,
    uint64_t observed_lease_instance,
    uint32_t observed_draw_family_epoch,
    bool host_presenter_ready,
    bool draw_family_ready,
    bool content_verified);
void InvalidateHardwareCrackLease(
    HostHardwareCrackProbeState& state,
    HostHardwareCrackRevokeReason reason);
void CompleteHardwareCrackGuestFallback(HostHardwareCrackProbeState& state);
bool TryRearmHardwareCrackFromFallback(HostHardwareCrackProbeState& state);

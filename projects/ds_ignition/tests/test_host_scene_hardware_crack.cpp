#include "host_scene_hardware_crack.h"

#include <atomic>
#include <bit>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <thread>

namespace {

constexpr uint32_t kInputContext = 0x1000;
constexpr uint32_t kScene = 0x1100;
constexpr uint32_t kOwner = 0x1200;
constexpr uint32_t kContainer = 0x2000;
constexpr uint32_t kManager = 0x3000;
constexpr uint32_t kLevelObject = 0x4000;
constexpr uint32_t kPath = 0x5000;
constexpr uint32_t kCell = 0x6000;
constexpr char kLevelPath[] = "HardwareCrack\\Hack_1_3.crack";

class FakeReader final : public HostSceneMemoryReader {
 public:
  bool Read(uint32_t address, void* data, std::size_t size) const override {
    auto* output = static_cast<uint8_t*>(data);
    if (change_update_epoch_on_second_read_ && address == kOwner + 0xC60 &&
        size == sizeof(uint32_t)) {
      ++update_epoch_reads_;
      const uint32_t value =
          update_epoch_reads_ >= 2 ? changed_update_epoch_ : initial_update_epoch_;
      output[0] = static_cast<uint8_t>(value >> 24);
      output[1] = static_cast<uint8_t>(value >> 16);
      output[2] = static_cast<uint8_t>(value >> 8);
      output[3] = static_cast<uint8_t>(value);
      return true;
    }
    for (std::size_t index = 0; index < size; ++index) {
      const auto found = bytes.find(address + index);
      if (found == bytes.end()) {
        return false;
      }
      output[index] = found->second;
    }
    return true;
  }

  void PutU8(uint32_t address, uint32_t value) {
    bytes[address] = static_cast<uint8_t>(value);
  }

  void PutU32(uint32_t address, uint32_t value) {
    bytes[address] = static_cast<uint8_t>(value >> 24);
    bytes[address + 1] = static_cast<uint8_t>(value >> 16);
    bytes[address + 2] = static_cast<uint8_t>(value >> 8);
    bytes[address + 3] = static_cast<uint8_t>(value);
  }

  void PutF32(uint32_t address, float value) {
    PutU32(address, std::bit_cast<uint32_t>(value));
  }

  void PutString(uint32_t address, const char* value) {
    for (std::size_t index = 0;; ++index) {
      PutU8(address + static_cast<uint32_t>(index),
            static_cast<uint8_t>(value[index]));
      if (value[index] == '\0') {
        break;
      }
    }
  }

  void ChangeUpdateEpochOnSecondRead(uint32_t initial, uint32_t changed) {
    change_update_epoch_on_second_read_ = true;
    initial_update_epoch_ = initial;
    changed_update_epoch_ = changed;
    update_epoch_reads_ = 0;
  }

 private:
  std::map<uint32_t, uint8_t> bytes;
  bool change_update_epoch_on_second_read_ = false;
  uint32_t initial_update_epoch_ = 0;
  uint32_t changed_update_epoch_ = 0;
  mutable int update_epoch_reads_ = 0;
};

void Expect(bool condition, const char* message) {
  if (!condition) {
    std::fprintf(stderr, "FAIL: %s\n", message);
    std::exit(1);
  }
}

uint64_t MonotonicNowNs() {
  return static_cast<uint64_t>(
      std::chrono::duration_cast<std::chrono::nanoseconds>(
          std::chrono::steady_clock::now().time_since_epoch())
          .count());
}

uint64_t MonotonicNowAfter(uint64_t previous) {
  for (;;) {
    const uint64_t now = MonotonicNowNs();
    if (now > previous) {
      return now;
    }
  }
}

void PopulateLevel(FakeReader& reader, uint32_t level_object = kLevelObject) {
  reader.PutU32(kInputContext + 0x0C, kScene);
  reader.PutU8(kInputContext + 0x10, 4);
  reader.PutU8(kInputContext + 0x11, 3);
  reader.PutU8(kInputContext + 0x12, 9);
  reader.PutU8(kInputContext + 0x13, 2);
  reader.PutU8(kScene, 1);
  reader.PutU32(kScene + 0x24, kOwner);
  reader.PutU32(kScene + 0x434, kContainer);
  reader.PutU8(kOwner, 1);

  reader.PutU8(kContainer, 1);
  reader.PutU32(kContainer + 0x440, kManager);
  reader.PutU32(kContainer + 0x474, level_object);
  reader.PutU8(level_object, 1);
  reader.PutU32(kContainer + 0x574, kPath);
  reader.PutString(kPath, kLevelPath);

  reader.PutU8(kManager, 1);
  reader.PutU32(kManager + 0x71C0, kContainer);
}

void PopulateOwner(FakeReader& reader) {
  reader.PutU32(kOwner + 0x40C, 10);
  reader.PutU32(kOwner + 0x410, 8);
  reader.PutU32(kOwner + 0xC48, 1);
  reader.PutU8(kOwner + 0xC50, 1);
  reader.PutU32(kOwner + 0xC60, 9);
  reader.PutF32(kOwner + 0xC4C, 0.75f);
  reader.PutF32(kOwner + 0xB6C, 12.5f);

  for (uint32_t row = 0; row < 8; ++row) {
    for (uint32_t column = 0; column < 10; ++column) {
      const uint32_t index =
          column * static_cast<uint32_t>(kHardwareCrackGridStride) + row;
      reader.PutU32(kOwner + 0x518 + index * sizeof(uint32_t), 0);
    }
  }
  reader.PutU32(kOwner + 0x518, kCell);
  reader.PutU8(kCell, 1);
  reader.PutU32(kCell + 0x64, 3);
  reader.PutU32(kCell + 0x70, 1);
  reader.PutU8(kCell + 0x80, 1);
  reader.PutU8(kCell + 0x81, 0);
  reader.PutU8(kCell + 0x89, 0);
  reader.PutU8(kCell + 0x90, 1);
  reader.PutU8(kCell + 0x91, 0);

  const uint32_t second_cell = 0x6100;
  reader.PutU32(kOwner + 0x518 + (9 * 20 + 2) * sizeof(uint32_t), second_cell);
  reader.PutU8(second_cell, 1);
  reader.PutU32(second_cell + 0x64, 11);
  reader.PutU32(second_cell + 0x70, 0);
  reader.PutU8(second_cell + 0x80, 0);
  reader.PutU8(second_cell + 0x81, 1);
  reader.PutU8(second_cell + 0x89, 0);
  reader.PutU8(second_cell + 0x90, 0);
  reader.PutU8(second_cell + 0x91, 1);
}

HostHardwareCrackProbeState BuildLevelState(FakeReader& reader) {
  HostHardwareCrackProbeState state;
  Expect(StageHardwareCrackPath(state, kLevelPath), "campaign path staged");
  HostHardwareCrackLevelIdentity identity;
  Expect(ReadHardwareCrackLevelIdentity(reader, kContainer, identity),
         "level identity read");
  Expect(CommitHardwareCrackLevel(state, identity), "level identity committed");
  return state;
}

HostHardwareCrackProbeState BuildReadyState(FakeReader& reader) {
  HostHardwareCrackProbeState state = BuildLevelState(reader);
  uint32_t scene = 0;
  uint32_t owner = 0;
  uint32_t scene_level = 0;
  Expect(CaptureHardwareCrackScene(
             reader, kInputContext, scene, owner, scene_level),
         "scene owner captured");
  Expect(scene == kScene && owner == kOwner && scene_level == kContainer,
         "scene owner and level relation values");
  Expect(AcceptHardwareCrackScene(state, scene, owner, scene_level, kInputContext),
         "scene relation accepted");
  return state;
}

void TestDirectBoardLoadPublishesShadowTicket() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  reader.PutU32(kScene + 0x434, 0);
  HostHardwareCrackProbeState state;
  Expect(StageHardwareCrackPath(state, kLevelPath), "direct path staged");
  Expect(!CommitHardwareCrackBoardLoad(reader, state, kLevelPath, kOwner, 0),
         "missing resource cannot authorize a board snapshot");
  Expect(!CommitHardwareCrackBoardLoad(reader, state, kLevelPath, kOwner, 0x00070C0A),
         "resource/owner dimensions must agree");
  Expect(CommitHardwareCrackBoardLoad(reader, state, kLevelPath, kOwner, 0x00070A08),
         "matching resource and owner authorize direct observation");
  uint32_t scene = 0;
  uint32_t owner = 0;
  uint32_t scene_level = 0;
  Expect(!CaptureHardwareCrackScene(reader, kInputContext, scene, owner,
                                    scene_level, kManager),
         "input owner must match the completed loader");
  Expect(CaptureHardwareCrackScene(reader, kInputContext, scene, owner,
                                   scene_level, state.direct_board_owner) &&
             AcceptHardwareCrackScene(state, scene, owner, scene_level),
         "direct owner binds without a shared scene container");
  CompleteHardwareCrackGuestFallback(state);
  Expect(TryRearmHardwareCrackFromFallback(state),
         "the verified direct board rejoins the shadow lifecycle after fallback");
  const uint32_t first_generation = state.generation;

  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackFrameTicket ticket;
  Expect(ReadHardwareCrackShadow(reader, state, owner, 1, snapshot),
         "direct board snapshot matches the live owner");
  Expect(snapshot.width == 10 && snapshot.height == 8 &&
             snapshot.level_container == 0 &&
             (snapshot.identity_flags & kHardwareCrackIdentityDirectBoardLoaded),
         "direct snapshot identifies its verified board source");
  HostHardwareCrackTicketPublisher publisher;
  auto mixed_source = snapshot;
  mixed_source.identity_flags |= kHardwareCrackIdentityLevelSceneLinked;
  Expect(!BuildHardwareCrackShadowTicket(state, mixed_source, MonotonicNowNs(), ticket),
         "mixed direct and linked identities are rejected");
  Expect(BuildHardwareCrackShadowTicket(state, snapshot, MonotonicNowNs(), ticket),
         "the verified direct board can publish a shadow ticket");
  auto invalid_ticket = ticket;
  invalid_ticket.manager = kManager;
  Expect(!publisher.Publish(invalid_ticket),
         "a direct board ticket cannot borrow a linked manager");
  Expect(publisher.Publish(ticket) &&
             CommitHardwareCrackTicketPublication(state, ticket),
         "publication receipt advances direct observation to shadow");
  HostHardwareCrackFrameTicket current;
  Expect(publisher.TryRead(current) &&
             current.phase == HostHardwareCrackPhase::kShadow &&
             current.lease_generation == first_generation &&
             current.owner == kOwner && !current.level_container,
         "renderer can read the direct-board shadow identity");
  Expect(!TryActivateHardwareCrackLease(state, current.ticket_sequence, current.lease_instance,
                                        current.draw_family_epoch, true, false, true),
         "direct observation still requires draw proof for activation");

  Expect(CommitHardwareCrackBoardLoad(reader, state, kLevelPath, kOwner, 0x00070A08) &&
             state.generation != first_generation &&
             !ReadHardwareCrackShadow(reader, state, owner, 2, snapshot),
         "same-owner restart requires a fresh scene observation");
  Expect(!CommitHardwareCrackTicketPublication(state, current) &&
             publisher.Revoke(HostHardwareCrackRevokeReason::kLevelChanged,
                              state.lifecycle.completion_epoch) &&
             !publisher.TryRead(current),
         "same-owner restart invalidates the previous publication");
}

void TestPathGate() {
  Expect(IsCampaignHardwareCrackPath(kLevelPath),
         "campaign HardwareCrack path accepted");
  Expect(IsCampaignHardwareCrackPath(
             "game:/Resource/HardwareCrack/Hack_2A_1.CRACK"),
         "case and slash normalization accepted");
  Expect(!IsCampaignHardwareCrackPath(
             "HardwareCrack/Hack_1_3_hint.crack"),
         "hint path rejected");
  Expect(!IsCampaignHardwareCrackPath(
             "HardwareCrack/mp_test1.crack"),
         "multiplayer test rejected");
  Expect(!IsCampaignHardwareCrackPath(
             "HardwareCrack/ScratchPad1.crack"),
         "scratchpad rejected");
  Expect(!IsCampaignHardwareCrackPath(
             "Resource/HardwareCrack/HardwareCrackSet.zif"),
         "support bundle rejected");
  Expect(!IsCampaignHardwareCrackPath(
             "HardwareCrack/Hack_1_3.zif"),
         "non-crack extension rejected");
  Expect(!IsCampaignHardwareCrackPath(
             "HardwareCrack/Hack_1_3.crack.bak"),
         "suffix extension rejected");
  Expect(!IsCampaignHardwareCrackPath(
             "PacketAttack/Hack_1_2.tur"),
         "tur path rejected");
  Expect(!IsCampaignHardwareCrackPath(
             "SoftwareHack/Hack_1_1.hack"),
         "hack path rejected");
  Expect(!IsCampaignHardwareCrackPath("NotHardwareCrack/Hack_1.crack"),
         "HardwareCrack substring without boundary rejected");
  Expect(!IsCampaignHardwareCrackPath("HardwareCrack/Hack_.crack"),
         "empty campaign leaf rejected");
}

void TestPathHash() {
  const uint64_t first = HardwareCrackPathHash(kLevelPath);
  const uint64_t second = HardwareCrackPathHash(
      "HardwareCrack\\Hack_1_5.crack");
  Expect(first != 0 && second != 0 && first != second,
         "path hashes are stable and distinct");
}

void TestValidSnapshot(bool contiguous_grid) {
  FakeReader reader;
  PopulateLevel(reader);
  if (contiguous_grid) {
    for (uint32_t i = 0; i < (9 * kHardwareCrackGridStride + 8) * sizeof(uint32_t); ++i) {
      reader.PutU8(kOwner + 0x518 + i, 0);
    }
  }
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackReadDiagnostics diagnostics;
  Expect(ReadHardwareCrackShadow(
             reader, state, kOwner, 7, snapshot, &diagnostics),
         "valid Hardware Crack snapshot accepted");
  Expect(snapshot.schema_version == kHardwareCrackShadowSchemaVersion &&
             snapshot.generation == state.generation &&
             snapshot.sequence == 7 &&
             snapshot.scene == kScene && snapshot.owner == kOwner &&
             snapshot.level_container == kContainer,
         "snapshot identity retained");
  Expect(snapshot.width == 10 && snapshot.height == 8 &&
             snapshot.player == 1 && snapshot.latch == 1,
         "grid player and latch retained");
  Expect(snapshot.latch_timer == 0.75f && snapshot.scene_timer == 12.5f,
         "timers retained");
  Expect(snapshot.guest_update_epoch == 9 &&
             snapshot.identity_flags ==
                 (kHardwareCrackIdentityLevelSceneLinked |
                  kHardwareCrackIdentityOwnerUpdateMatched |
                  kHardwareCrackIdentityUpdateEpochStable),
         "guest update epoch and identity proof retained");
  Expect(snapshot.path_hash == HardwareCrackPathHash(kLevelPath) &&
             std::strcmp(snapshot.path.data(), kLevelPath) == 0,
         "owned path and hash retained");
  Expect(snapshot.update_count == 1 &&
             snapshot.cells[0].type == 3 &&
             snapshot.cells[0].owner == 1 &&
             snapshot.cells[0].flags_80 == 1,
         "first cell copied");
  Expect(snapshot.cells[29].type == 11 &&
             snapshot.cells[29].owner == 0 &&
             snapshot.cells[29].flags_81 == 1 &&
             snapshot.cells[29].flags_91 == 1,
         "far-right guest column is packed into the matching host row");
  Expect(snapshot.cursor_column == 9 && snapshot.cursor_row == 2,
         "cursor uses the active player's column and row");
  Expect(snapshot.cells[1].type == 0 && snapshot.cells[1].owner == -1,
         "null grid entry becomes immutable empty cell");
  Expect(std::strcmp(diagnostics.failure, "ok") == 0,
         "success diagnostics");

  reader.PutU32(kInputContext + 0x0C, kScene + 0x100);
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 8, snapshot),
         "second valid snapshot accepted");
  Expect(snapshot.cursor_column == -1 && snapshot.cursor_row == -1,
         "input context pointing to another scene has no cursor");
  Expect(snapshot.update_count == 2, "update count advances");
}

void TestMirrorAngleSnapshot() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  reader.PutU32(kCell + 0x64, 2);
  reader.PutU8(kCell + 0x30, 1);
  reader.PutF32(kCell + 0x38, 2.3561945f);
  reader.PutF32(kCell + 0x40, 1.5707964f);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackReadDiagnostics diagnostics;
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 2, snapshot,
                                &diagnostics),
         "mirror angle snapshot accepted");
  Expect(snapshot.cells[0].type == 2 &&
             snapshot.cells[0].animating_30 == 1 &&
             std::abs(snapshot.cells[0].angle_38 - 2.3561945f) < 0.0001f &&
             std::abs(snapshot.cells[0].angle_40 - 1.5707964f) < 0.0001f,
         "mirror target and current angles copied");
}

void TestOwnerMismatchDropped() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackReadDiagnostics diagnostics;
  Expect(!ReadHardwareCrackShadow(
             reader, state, 0x9999, 1, snapshot, &diagnostics),
         "different update owner rejected");
  Expect(std::strcmp(diagnostics.failure, "owner-mismatch") == 0,
         "owner mismatch reason retained");
  Expect(state.update_count == 0, "owner mismatch does not advance count");
}

void TestLevelRelationRejected() {
  FakeReader reader;
  PopulateLevel(reader);
  reader.PutU32(kManager + 0x71C0, 0xDEAD);
  HostHardwareCrackLevelIdentity identity;
  Expect(!ReadHardwareCrackLevelIdentity(reader, kContainer, identity),
         "broken manager back-reference rejected");
}

void TestHintPathRejectedByLevelIdentity() {
  FakeReader reader;
  PopulateLevel(reader);
  reader.PutString(kPath, "HardwareCrack\\Hack_1_3_hint.crack");
  HostHardwareCrackLevelIdentity identity;
  Expect(!ReadHardwareCrackLevelIdentity(reader, kContainer, identity),
         "hint path rejected by level identity gate");
}

void TestGridDimensionsRejected() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  reader.PutU32(kOwner + 0x40C, 16);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackReadDiagnostics diagnostics;
  Expect(!ReadHardwareCrackShadow(
             reader, state, kOwner, 1, snapshot, &diagnostics),
         "unsupported grid dimensions rejected");
  Expect(std::strcmp(diagnostics.failure, "grid-dimensions") == 0,
         "grid dimension reason retained");
}

void TestPlayerBoundsRejected() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  reader.PutU32(kOwner + 0xC48, 2);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  Expect(!ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot),
         "invalid current player rejected");
}

void TestCellPointerBoundsRejected() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  reader.PutU32(kOwner + 0x518, 0x9000);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackReadDiagnostics diagnostics;
  Expect(!ReadHardwareCrackShadow(
             reader, state, kOwner, 1, snapshot, &diagnostics),
         "unreadable cell pointer rejected");
  Expect(std::strcmp(diagnostics.failure, "cell-pointer") == 0,
         "cell pointer reason retained");
}

void TestCellTypeBoundsRejected() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  reader.PutU32(kCell + 0x64, 16);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackReadDiagnostics diagnostics;
  Expect(!ReadHardwareCrackShadow(
             reader, state, kOwner, 1, snapshot, &diagnostics),
         "out-of-range cell type rejected");
  Expect(std::strcmp(diagnostics.failure, "cell-bounds") == 0,
         "cell type reason retained");
}

void TestNonFiniteTimerRejected() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  reader.PutU32(kOwner + 0xB6C, 0x7FC00000);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  Expect(!ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot),
         "non-finite timer rejected");
}

void TestStaleGenerationRejected() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  const uint32_t old_generation = state.generation;

  const uint32_t replacement_object = 0x4100;
  reader.PutU8(replacement_object, 1);
  reader.PutU32(kContainer + 0x474, replacement_object);
  HostHardwareCrackLevelIdentity replacement;
  Expect(ReadHardwareCrackLevelIdentity(reader, kContainer, replacement),
         "replacement level identity read");
  Expect(CommitHardwareCrackLevel(state, replacement),
         "replacement level committed");
  Expect(state.generation != old_generation,
         "level replacement advances generation");

  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackReadDiagnostics diagnostics;
  Expect(!ReadHardwareCrackShadow(
             reader, state, kOwner, 2, snapshot, &diagnostics),
         "snapshot from stale scene generation rejected");
  Expect(std::strcmp(diagnostics.failure, "identity-not-ready") == 0,
         "stale generation reason retained");
}

void TestSceneInputBoundsRejected() {
  FakeReader reader;
  PopulateLevel(reader);
  reader.PutU32(kInputContext + 0x0C, 0x9000);
  uint32_t scene = 0;
  uint32_t owner = 0;
  uint32_t scene_level = 0;
  Expect(!CaptureHardwareCrackScene(
             reader, kInputContext, scene, owner, scene_level),
         "unreadable scene rejected");
}

void TestLevelSceneLinkMismatchRejected() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackFrameTicket ticket;
  HostHardwareCrackTicketPublisher publisher;
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot) &&
             BuildHardwareCrackShadowTicket(
                 state, snapshot, MonotonicNowNs(), ticket) &&
             publisher.Publish(ticket),
         "mismatch setup requires fail-closed lease");
  Expect(publisher.TryRead(ticket), "mismatch setup ticket is consumable");
  reader.PutU32(kScene + 0x434, kManager);
  uint32_t scene = 0;
  uint32_t owner = 0;
  uint32_t scene_level = 0;
  Expect(CaptureHardwareCrackScene(
             reader, kInputContext, scene, owner, scene_level),
         "mismatched scene relation still captured");
  Expect(scene_level == kManager, "mismatched level container observed");
  Expect(!AcceptHardwareCrackScene(state, scene, owner, scene_level),
         "level container mismatch remains candidate");
  Expect(!state.level_scene_linked && state.scene_generation == 0 &&
             state.lifecycle.phase == HostHardwareCrackPhase::kRevoking &&
             !state.lifecycle.ticket_valid,
         "level scene mismatch revokes any previous snapshot generation");
  Expect(publisher.Revoke(HostHardwareCrackRevokeReason::kSceneChanged,
                          state.lifecycle.completion_epoch),
         "scene mismatch publishes a revocation tombstone");
  Expect(!publisher.TryRead(ticket),
         "scene mismatch invalidates the previously published ticket");
  HostHardwareCrackFrameTicket stale;
  Expect(!BuildHardwareCrackShadowTicket(
             state, snapshot, MonotonicNowAfter(ticket.published_monotonic_ns),
             stale),
         "scene mismatch prevents rebuilding from the old snapshot");
}

void TestUpdateEpochChangeRejected() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  reader.ChangeUpdateEpochOnSecondRead(17, 18);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackReadDiagnostics diagnostics;
  Expect(!ReadHardwareCrackShadow(
             reader, state, kOwner, 1, snapshot, &diagnostics),
         "changing guest update epoch rejected");
  Expect(std::strcmp(diagnostics.failure, "update-epoch-changed") == 0,
         "changing update epoch reason retained");
  Expect(diagnostics.guest_update_epoch == 18,
         "changed update epoch retained for diagnostics");
  Expect(!state.owner_update_matched,
         "failed copy does not promote owner update proof");
}

void TestInvalidPathResetsIdentity() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  state.lifecycle.completion_epoch = 7;
  Expect(!StageHardwareCrackPath(
             state, "PacketAttack\\Hack_1_2.tur"),
         "non-HardwareCrack path rejected");
  Expect(!state.level_ready && state.path_generation == 0 &&
             state.scene == 0 && state.owner == 0 &&
             state.lifecycle.completion_epoch == 7,
         "invalid path clears identity without resetting completion epoch");
}

void TestEmptyPathInvalidatesLiveTicket() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackFrameTicket ticket;
  HostHardwareCrackTicketPublisher publisher;
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot) &&
             BuildHardwareCrackShadowTicket(
                 state, snapshot, MonotonicNowNs(), ticket) &&
             publisher.Publish(ticket) && publisher.TryRead(ticket),
         "empty-path setup has a live ticket");

  const uint32_t completion_epoch = state.lifecycle.completion_epoch;
  Expect(!StageHardwareCrackPath(state, ""), "empty path is rejected");
  Expect(state.lifecycle.phase == HostHardwareCrackPhase::kOff &&
             !state.level_ready && state.path_generation == 0 &&
             !state.lifecycle.ticket_valid &&
             !state.lifecycle.suppression_token_active &&
             state.lifecycle.completion_epoch == completion_epoch,
         "empty path clears identity and proof without resetting epochs");
  Expect(publisher.Revoke(HostHardwareCrackRevokeReason::kPathInvalid,
                          state.lifecycle.completion_epoch),
         "empty path publishes a revocation tombstone");
  Expect(!publisher.TryRead(ticket),
         "empty path invalidates the previously published ticket");

  HostHardwareCrackFrameTicket stale;
  Expect(!BuildHardwareCrackShadowTicket(
             state, snapshot, MonotonicNowAfter(ticket.published_monotonic_ns),
             stale),
         "empty path prevents rebuilding from the old snapshot");
  Expect(!StageHardwareCrackPath(
             state, "PacketAttack\\Hack_1_2.tur"),
         "non-HardwareCrack path is rejected after reset");
}

void TestSceneCaptureFailureInvalidatesLiveTicket() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackFrameTicket ticket;
  HostHardwareCrackTicketPublisher publisher;
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot) &&
             BuildHardwareCrackShadowTicket(
                 state, snapshot, MonotonicNowNs(), ticket) &&
             publisher.Publish(ticket),
         "capture-failure setup has a live ticket");

  uint32_t scene = 0;
  uint32_t owner = 0;
  uint32_t scene_level = 0;
  Expect(!CaptureHardwareCrackScene(reader, 0, scene, owner, scene_level),
         "null scene input context is rejected");
  reader.PutU32(kInputContext + 0x0C, 0x9000);
  Expect(!CaptureHardwareCrackScene(
             reader, kInputContext, scene, owner, scene_level),
         "unreadable scene capture is rejected");

  InvalidateHardwareCrackLease(
      state, HostHardwareCrackRevokeReason::kSceneChanged);
  Expect(state.lifecycle.phase == HostHardwareCrackPhase::kRevoking &&
             !state.lifecycle.ticket_valid &&
             !state.lifecycle.suppression_token_active,
         "scene capture failure revokes lifecycle proof");
  Expect(publisher.Revoke(HostHardwareCrackRevokeReason::kSceneChanged,
                          state.lifecycle.completion_epoch) &&
             !publisher.TryRead(ticket),
         "scene capture failure revokes the old ticket");
  HostHardwareCrackFrameTicket stale;
  Expect(!BuildHardwareCrackShadowTicket(
             state, snapshot, MonotonicNowAfter(ticket.published_monotonic_ns),
             stale),
         "scene capture failure prevents old snapshot reauthorization");
}

void TestLifecycleCannotSkipShadowEvidence() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  Expect(state.lifecycle.phase == HostHardwareCrackPhase::kCandidate,
         "ready identity starts as candidate");
  Expect(state.lifecycle.path_epoch == 1 &&
             state.lifecycle.level_build_epoch == 1 &&
             state.lifecycle.scene_epoch == 1,
         "candidate epochs are explicit");

  HostHardwareCrackSnapshot snapshot;
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot),
         "first lifecycle snapshot valid");

  HostHardwareCrackFrameTicket ticket;
  HostHardwareCrackTicketPublisher publisher;
  const uint64_t ticket_time_ns = MonotonicNowNs();
  Expect(BuildHardwareCrackShadowTicket(
             state, snapshot, ticket_time_ns, ticket),
         "first shadow ticket built");
  Expect(ticket.phase == HostHardwareCrackPhase::kShadow && ticket.valid &&
             state.lifecycle.phase == HostHardwareCrackPhase::kCandidate &&
             state.lifecycle.valid_ticket_streak == 0,
         "building a ticket does not authorize the lifecycle");
  Expect(!TryActivateHardwareCrackLease(
             state, ticket.ticket_sequence, ticket.lease_instance, 0, false,
             true, true),
         "active requires a ready host presenter");
  Expect(publisher.Publish(ticket) &&
             CommitHardwareCrackTicketPublication(state, ticket),
         "published first ticket commits shadow evidence");
  Expect(state.lifecycle.phase == HostHardwareCrackPhase::kShadow &&
             state.lifecycle.valid_ticket_streak == 1,
         "first committed ticket enters shadow only");
  Expect(!state.lifecycle.suppression_token_active,
         "shadow ticket is not an active authorization");

  state.lifecycle.draw_family_epoch = 42;
  HostHardwareCrackFrameTicket second;
  HostHardwareCrackFrameTicket third;
  Expect(BuildHardwareCrackShadowTicket(
             state, snapshot, MonotonicNowAfter(ticket_time_ns), second) &&
             publisher.Publish(second) &&
             CommitHardwareCrackTicketPublication(state, second) &&
             BuildHardwareCrackShadowTicket(
                 state, snapshot,
                 MonotonicNowAfter(second.published_monotonic_ns), third) &&
             publisher.Publish(third) &&
             CommitHardwareCrackTicketPublication(state, third),
         "three consecutive shadow tickets accepted");
  Expect(state.lifecycle.valid_ticket_streak >=
             kHardwareCrackMinimumActiveTicketStreak,
         "active threshold reached only after repeated tickets");
  Expect(!TryActivateHardwareCrackLease(
             state, second.ticket_sequence, second.lease_instance, 42, true,
             true, true),
         "stale activation ticket rejected");
  Expect(!TryActivateHardwareCrackLease(
             state, third.ticket_sequence, third.lease_instance, 7, true, true,
             true),
         "activation rejects a different draw family");
  Expect(!TryActivateHardwareCrackLease(
             state, third.ticket_sequence, second.lease_instance, 42, true,
             true, true),
         "activation rejects a stale lease instance");
  Expect(TryActivateHardwareCrackLease(
             state, third.ticket_sequence, third.lease_instance, 42, true, true,
             true),
         "explicit complete evidence can activate in tests");
  Expect(state.lifecycle.suppression_token_active,
         "activation token is explicit");
  state.lifecycle.draw_family_epoch = 0;
  HostHardwareCrackFrameTicket unauthorized_active;
  Expect(!BuildHardwareCrackShadowTicket(
             state, snapshot, MonotonicNowNs(), unauthorized_active),
         "active ticket requires an audited draw-family epoch");
  state.lifecycle.draw_family_epoch = 42;
  HostHardwareCrackFrameTicket authorized_active;
  Expect(BuildHardwareCrackShadowTicket(
             state, snapshot,
             MonotonicNowAfter(third.published_monotonic_ns),
             authorized_active) &&
             authorized_active.phase == HostHardwareCrackPhase::kActive &&
             authorized_active.draw_family_epoch == 42 &&
             publisher.Publish(authorized_active) &&
             CommitHardwareCrackTicketPublication(state, authorized_active),
         "active ticket carries the audited draw-family epoch");

  const uint32_t completion_epoch_before =
      state.lifecycle.completion_epoch;
  InvalidateHardwareCrackLease(
      state, HostHardwareCrackRevokeReason::kSceneEventCompleted);
  Expect(state.lifecycle.phase == HostHardwareCrackPhase::kRevoking &&
             !state.lifecycle.ticket_valid &&
             !state.lifecycle.suppression_token_active,
         "revoke clears ticket and suppression first");
  Expect(state.lifecycle.completion_epoch == completion_epoch_before + 1,
         "completion advances the completion epoch exactly once");
  InvalidateHardwareCrackLease(
      state, HostHardwareCrackRevokeReason::kSceneEventCompleted);
  Expect(state.lifecycle.completion_epoch == completion_epoch_before + 1,
         "repeated revoke does not advance the completion epoch");
  CompleteHardwareCrackGuestFallback(state);
  Expect(state.lifecycle.phase == HostHardwareCrackPhase::kFallback,
         "guest fallback completes after revoke");
  InvalidateHardwareCrackLease(
      state, HostHardwareCrackRevokeReason::kSceneEventCompleted);
  Expect(state.lifecycle.completion_epoch == completion_epoch_before + 1,
         "replayed completion after fallback does not advance the epoch");
  CompleteHardwareCrackGuestFallback(state);
  ResetHardwareCrackProbeState(state);
  Expect(state.lifecycle.completion_epoch == completion_epoch_before + 1,
         "state reset preserves the monotonic completion epoch");
}

void TestRevokingAndFallbackCannotReauthorize() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackFrameTicket ticket;
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot) &&
             BuildHardwareCrackShadowTicket(
                 state, snapshot, MonotonicNowNs(), ticket),
         "transition setup has a shadow ticket");

  InvalidateHardwareCrackLease(
      state, HostHardwareCrackRevokeReason::kSnapshotInvalid);
  Expect(state.lifecycle.phase == HostHardwareCrackPhase::kRevoking &&
             !state.lifecycle.ticket_valid,
         "snapshot failure enters revoking");
  Expect(!ReadHardwareCrackShadow(reader, state, 0x9999, 2, snapshot) &&
             state.lifecycle.phase == HostHardwareCrackPhase::kRevoking &&
             state.lifecycle.revoke_reason ==
                 HostHardwareCrackRevokeReason::kSnapshotInvalid,
         "repeated read failure stays revoking with the original reason");
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 3, snapshot) &&
             state.lifecycle.phase == HostHardwareCrackPhase::kRevoking,
         "a good snapshot cannot bypass revoking");
  HostHardwareCrackFrameTicket reauthorized;
  Expect(!BuildHardwareCrackShadowTicket(
             state, snapshot, MonotonicNowAfter(ticket.published_monotonic_ns),
             reauthorized),
         "revoking cannot build a replacement ticket");

  CompleteHardwareCrackGuestFallback(state);
  Expect(state.lifecycle.phase == HostHardwareCrackPhase::kFallback,
         "revoking completes into fallback");
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 4, snapshot) &&
             state.lifecycle.phase == HostHardwareCrackPhase::kFallback,
         "fallback can observe data without reauthorizing");
  Expect(!BuildHardwareCrackShadowTicket(
             state, snapshot, MonotonicNowAfter(ticket.published_monotonic_ns),
             reauthorized),
         "fallback cannot build shadow or active tickets");
  CompleteHardwareCrackGuestFallback(state);
  Expect(state.lifecycle.phase == HostHardwareCrackPhase::kFallback,
         "fallback completion is idempotent");
}

void TestFallbackRearmRestoresCandidateAndFreshTicket() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot old_snapshot;
  HostHardwareCrackFrameTicket old_ticket;
  HostHardwareCrackTicketPublisher publisher;
  Expect(ReadHardwareCrackShadow(
             reader, state, kOwner, 1, old_snapshot) &&
             BuildHardwareCrackShadowTicket(
                 state, old_snapshot, MonotonicNowNs(), old_ticket) &&
             publisher.Publish(old_ticket),
         "rearm setup has a published ticket");

  InvalidateHardwareCrackLease(
      state, HostHardwareCrackRevokeReason::kSnapshotInvalid);
  Expect(!TryRearmHardwareCrackFromFallback(state),
         "revoking cannot re-arm directly to candidate");
  Expect(publisher.Revoke(HostHardwareCrackRevokeReason::kSnapshotInvalid,
                          state.lifecycle.completion_epoch),
         "rearm setup revokes the old ticket");
  CompleteHardwareCrackGuestFallback(state);
  Expect(state.lifecycle.phase == HostHardwareCrackPhase::kFallback,
         "rearm requires completed guest fallback");

  HostHardwareCrackFrameTicket stale;
  Expect(!BuildHardwareCrackShadowTicket(
             state, old_snapshot,
             MonotonicNowAfter(old_ticket.published_monotonic_ns), stale),
         "fallback cannot reuse the pre-revoke snapshot");
  const uint32_t old_generation = state.generation;
  Expect(TryRearmHardwareCrackFromFallback(state),
         "safe fallback boundary can re-arm");
  Expect(state.lifecycle.phase == HostHardwareCrackPhase::kCandidate &&
             state.generation != old_generation &&
             state.path_generation == state.generation &&
             state.scene_generation == state.generation &&
             !state.lifecycle.ticket_valid &&
             !state.lifecycle.suppression_token_active &&
             !state.owner_update_matched,
         "re-arm advances generation and starts a clean candidate");
  Expect(!BuildHardwareCrackShadowTicket(
             state, old_snapshot,
             MonotonicNowAfter(old_ticket.published_monotonic_ns), stale),
         "re-armed candidate rejects the old snapshot generation");

  HostHardwareCrackSnapshot fresh_snapshot;
  HostHardwareCrackFrameTicket fresh;
  Expect(ReadHardwareCrackShadow(
             reader, state, kOwner, 2, fresh_snapshot) &&
             BuildHardwareCrackShadowTicket(
                 state, fresh_snapshot,
                 MonotonicNowAfter(old_ticket.published_monotonic_ns), fresh) &&
             fresh.lease_instance > old_ticket.lease_instance &&
             publisher.Publish(fresh),
         "re-armed candidate publishes only a fresh lease instance");
}

void TestSamePathRestartAdvancesLevelBuildEpoch() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot),
         "restart setup snapshot valid");
  HostHardwareCrackFrameTicket ticket;
  HostHardwareCrackTicketPublisher publisher;
  Expect(BuildHardwareCrackShadowTicket(
             state, snapshot, MonotonicNowNs(), ticket) &&
             publisher.Publish(ticket) &&
             CommitHardwareCrackTicketPublication(state, ticket),
         "restart setup ticket valid");
  const uint32_t old_generation = state.generation;
  const uint32_t old_path_epoch = state.lifecycle.path_epoch;
  const uint32_t old_level_build_epoch =
      state.lifecycle.level_build_epoch;

  Expect(StageHardwareCrackPath(state, kLevelPath),
         "same path script restart stages new candidate");
  Expect(state.lifecycle.path_epoch == old_path_epoch + 1 &&
             state.generation != old_generation && !state.level_ready &&
             !state.lifecycle.ticket_valid &&
             state.lifecycle.level_build_epoch == old_level_build_epoch &&
             state.lifecycle.phase == HostHardwareCrackPhase::kRevoking,
         "same path restart revokes the live lease before fallback");
  CompleteHardwareCrackGuestFallback(state);

  HostHardwareCrackLevelIdentity identity;
  Expect(ReadHardwareCrackLevelIdentity(reader, kContainer, identity) &&
             CommitHardwareCrackLevel(state, identity),
         "same address level rebuild commits");
  Expect(state.lifecycle.level_build_epoch == old_level_build_epoch + 1 &&
             state.lifecycle.phase == HostHardwareCrackPhase::kCandidate,
         "same address rebuild advances the level epoch monotonically");
}

void TestSnapshotFailureRevokesWithoutLastGoodProof() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackFrameTicket ticket;
  HostHardwareCrackTicketPublisher publisher;
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot) &&
             BuildHardwareCrackShadowTicket(
                 state, snapshot, MonotonicNowNs(), ticket) &&
             publisher.Publish(ticket) &&
             CommitHardwareCrackTicketPublication(state, ticket),
         "failure setup ticket valid");

  reader.ChangeUpdateEpochOnSecondRead(9, 10);
  HostHardwareCrackReadDiagnostics diagnostics;
  Expect(!ReadHardwareCrackShadow(reader, state, kOwner, 2, snapshot,
                                 &diagnostics),
         "changing epoch rejects snapshot");
  Expect(std::strcmp(diagnostics.failure, "update-epoch-changed") == 0,
         "failure reason retained");
  Expect(state.lifecycle.phase == HostHardwareCrackPhase::kRevoking &&
             !state.lifecycle.ticket_valid &&
             state.lifecycle.valid_ticket_streak == 0 &&
             !state.owner_update_matched,
         "failed snapshot clears last-good lease proof");
  Expect(publisher.Revoke(HostHardwareCrackRevokeReason::kSnapshotInvalid,
                          state.lifecycle.completion_epoch),
         "failed snapshot publishes a revocation tombstone");
  Expect(!publisher.TryRead(ticket),
         "failed snapshot invalidates the previously published ticket");
  HostHardwareCrackFrameTicket stale;
  Expect(!BuildHardwareCrackShadowTicket(
             state, snapshot, MonotonicNowAfter(ticket.published_monotonic_ns),
             stale),
         "failed snapshot prevents rebuilding from the last-good snapshot");
}

void TestTicketPublisherSeriallyPublishesAndRevokes() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackFrameTicket first;
  const uint64_t published_ns = MonotonicNowNs();
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot) &&
             BuildHardwareCrackShadowTicket(
                 state, snapshot, published_ns, first),
         "publisher ticket built");

  HostHardwareCrackTicketPublisher publisher;
  Expect(publisher.Publish(first) &&
             CommitHardwareCrackTicketPublication(state, first),
         "valid shadow ticket publishes");
  Expect(first.ticket_sequence != 0,
         "publisher writes authoritative sequence back to ticket");
  HostHardwareCrackFrameTicket readback;
  Expect(publisher.TryRead(readback), "published ticket reads back");
  Expect(readback.scene == first.scene && readback.owner == first.owner &&
             readback.level_container == first.level_container &&
             readback.path_hash == first.path_hash &&
             readback.phase == HostHardwareCrackPhase::kShadow,
         "published identity round-trips");

  HostHardwareCrackFrameTicket second;
  Expect(BuildHardwareCrackShadowTicket(
             state, snapshot,
             MonotonicNowAfter(first.published_monotonic_ns), second) &&
             publisher.Publish(second) &&
             CommitHardwareCrackTicketPublication(state, second),
         "second ticket publishes");
  Expect(second.ticket_sequence > first.ticket_sequence,
         "caller observes publisher-assigned monotonic sequence");
  HostHardwareCrackFrameTicket second_readback;
  Expect(publisher.TryRead(second_readback) &&
             second_readback.ticket_sequence > readback.ticket_sequence,
         "publisher sequence is monotonic");

  Expect(publisher.Revoke(HostHardwareCrackRevokeReason::kSceneEventCompleted,
                          state.lifecycle.completion_epoch),
         "publisher revoke records reason");
  HostHardwareCrackFrameTicket revoked_readback;
  Expect(!publisher.TryRead(revoked_readback),
         "revoked ticket fails closed");
  HostHardwareCrackFrameTicket after_revoke = second;
  after_revoke.published_monotonic_ns = MonotonicNowNs();
  Expect(!publisher.Publish(after_revoke),
         "revoked lease identity cannot be republished by a stale ticket");
  for (int iteration = 0; iteration < 100; ++iteration) {
    Expect(publisher.Revoke(HostHardwareCrackRevokeReason::kSnapshotInvalid,
                            state.lifecycle.completion_epoch),
           "repeated revoke remains idempotent");
  }
  Expect(!publisher.Publish(after_revoke),
         "repeated revokes cannot age out the revoked lease watermark");

  HostHardwareCrackSnapshot fresh_snapshot;
  HostHardwareCrackFrameTicket fresh;
  Expect(ReadHardwareCrackShadow(
             reader, state, kOwner, 2, fresh_snapshot) &&
             BuildHardwareCrackShadowTicket(
                 state, fresh_snapshot,
                 MonotonicNowAfter(second.published_monotonic_ns), fresh),
         "fresh lease instance built after revocation");
  Expect(publisher.Publish(fresh) &&
             fresh.lease_instance > second.lease_instance,
         "publisher accepts only a newer lease instance after revocation");
}

void TestPublisherRejectsIncompleteIdentity() {
  HostHardwareCrackTicketPublisher publisher;
  HostHardwareCrackFrameTicket ticket;
  ticket.valid = true;
  ticket.phase = HostHardwareCrackPhase::kShadow;
  ticket.lease_generation = 1;
  ticket.path_epoch = 1;
  ticket.level_build_epoch = 1;
  ticket.scene_epoch = 1;
  ticket.scene = 1;
  ticket.owner = 2;
  ticket.level_container = 3;
  ticket.manager = 4;
  ticket.level_object = 5;
  ticket.path_hash = 6;
  ticket.identity_flags = kHardwareCrackIdentityLevelSceneLinked;
  Expect(!publisher.Publish(ticket),
         "incomplete identity never publishes to GPU");
}

void TestPublisherRejectsExpiredTicket() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackFrameTicket ticket;
  const uint64_t expired_ns =
      MonotonicNowNs() - UINT64_C(10000000000);
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot) &&
             BuildHardwareCrackShadowTicket(
                 state, snapshot, expired_ns, ticket),
         "expired fixture ticket built");
  HostHardwareCrackTicketPublisher publisher;
  Expect(!publisher.Publish(ticket),
         "expired ticket is rejected before publication");
  HostHardwareCrackFrameTicket readback;
  Expect(!publisher.TryRead(readback),
         "rejected expired ticket is not consumable");
}

void TestPublisherRejectsZeroValidity() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackFrameTicket ticket;
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot) &&
             BuildHardwareCrackShadowTicket(
                 state, snapshot, MonotonicNowNs(), ticket),
         "zero-validity fixture ticket built");
  ticket.validity_ms = 0;
  HostHardwareCrackTicketPublisher publisher;
  Expect(!publisher.Publish(ticket), "zero-validity ticket is rejected");
  HostHardwareCrackFrameTicket readback;
  Expect(!publisher.TryRead(readback),
         "zero-validity ticket is not consumable");
}

void TestPublisherRejectsTicketThatExpiresBeforeRead() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackFrameTicket ticket;
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot) &&
             BuildHardwareCrackShadowTicket(
                 state, snapshot, MonotonicNowNs(), ticket),
         "short-lived ticket built");
  ticket.validity_ms = 1;
  HostHardwareCrackTicketPublisher publisher;
  Expect(publisher.Publish(ticket), "short-lived ticket publishes");
  std::this_thread::sleep_for(std::chrono::milliseconds(5));
  HostHardwareCrackFrameTicket readback;
  Expect(!publisher.TryRead(readback),
         "published ticket fails closed after validity expires");
}

void TestPublisherRejectsTimeRegression() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackFrameTicket first;
  const uint64_t published_ns = MonotonicNowNs();
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot) &&
             BuildHardwareCrackShadowTicket(
                 state, snapshot, published_ns, first),
         "time-regression setup ticket built");
  HostHardwareCrackTicketPublisher publisher;
  Expect(publisher.Publish(first), "time-regression baseline publishes");

  HostHardwareCrackFrameTicket regressed = first;
  regressed.lease_instance += 1;
  regressed.published_monotonic_ns = published_ns;
  Expect(!publisher.Publish(regressed),
         "publisher rejects a non-increasing publish timestamp");
}

void TestPublisherRejectsLeaseRegressionWithoutRevoke() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackFrameTicket first;
  const uint64_t published_ns = MonotonicNowNs();
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot) &&
             BuildHardwareCrackShadowTicket(
                 state, snapshot, published_ns, first),
         "lease-regression setup ticket built");
  HostHardwareCrackTicketPublisher publisher;
  Expect(publisher.Publish(first) &&
             CommitHardwareCrackTicketPublication(state, first),
         "lease-regression baseline publishes");

  HostHardwareCrackFrameTicket repeated = first;
  repeated.published_monotonic_ns =
      MonotonicNowAfter(first.published_monotonic_ns);
  Expect(!publisher.Publish(repeated),
         "publisher rejects a reused lease instance without a revoke");
}

void TestPublisherKeepsTimestampHighWaterAcrossRevoke() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackFrameTicket first;
  const uint64_t published_ns = MonotonicNowNs();
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot) &&
             BuildHardwareCrackShadowTicket(
                 state, snapshot, published_ns, first),
         "post-revoke time setup ticket built");
  HostHardwareCrackTicketPublisher publisher;
  Expect(publisher.Publish(first) &&
             CommitHardwareCrackTicketPublication(state, first),
         "post-revoke time baseline publishes");
  Expect(publisher.Revoke(HostHardwareCrackRevokeReason::kSnapshotInvalid,
                          state.lifecycle.completion_epoch),
         "post-revoke time baseline revokes");

  HostHardwareCrackFrameTicket regressed = first;
  regressed.lease_instance += 1;
  regressed.published_monotonic_ns = first.published_monotonic_ns;
  Expect(!publisher.Publish(regressed),
         "revoke does not reset the publication timestamp high-water");
}

void TestPublisherKeepsCompletionEpochHighWater() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackFrameTicket first;
  const uint64_t published_ns = MonotonicNowNs();
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot) &&
             BuildHardwareCrackShadowTicket(
                 state, snapshot, published_ns, first),
         "completion high-water setup ticket built");
  HostHardwareCrackTicketPublisher publisher;
  Expect(publisher.Publish(first) &&
             CommitHardwareCrackTicketPublication(state, first),
         "completion high-water baseline publishes");
  Expect(publisher.Revoke(HostHardwareCrackRevokeReason::kSceneEventCompleted,
                          9),
         "completion high-water revoke records newer epoch");

  HostHardwareCrackFrameTicket regressed = first;
  regressed.lease_instance += 1;
  regressed.completion_epoch = 8;
  regressed.published_monotonic_ns =
      MonotonicNowAfter(first.published_monotonic_ns);
  Expect(!publisher.Publish(regressed),
         "publisher rejects a completion epoch below the revoke high-water");

  regressed.completion_epoch = 9;
  Expect(publisher.Publish(regressed),
         "publisher accepts the current completion epoch high-water");
}

void TestOffStateStillAdvancesCompletionEpoch() {
  HostHardwareCrackProbeState state;
  Expect(state.lifecycle.phase == HostHardwareCrackPhase::kOff,
         "completion epoch test starts off");
  InvalidateHardwareCrackLease(
      state, HostHardwareCrackRevokeReason::kSaveWriteObserved);
  Expect(state.lifecycle.completion_epoch == 1,
         "save event advances completion epoch while off");
  InvalidateHardwareCrackLease(
      state, HostHardwareCrackRevokeReason::kSaveWriteObserved);
  Expect(state.lifecycle.completion_epoch == 1,
         "repeated save event does not advance completion epoch");
  InvalidateHardwareCrackLease(
      state, HostHardwareCrackRevokeReason::kSceneEventCompleted);
  Expect(state.lifecycle.completion_epoch == 2,
         "distinct completion event advances completion epoch while off");
  ResetHardwareCrackProbeState(state);
  Expect(state.lifecycle.completion_epoch == 2,
         "reset preserves off-state completion high-water");
}

void TestCommitRequiresPublisherReceipt() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackFrameTicket ticket;
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot) &&
             BuildHardwareCrackShadowTicket(
                 state, snapshot, MonotonicNowNs(), ticket),
         "receipt test ticket built");
  Expect(!CommitHardwareCrackTicketPublication(state, ticket),
         "unpublished ticket cannot commit lifecycle evidence");
  HostHardwareCrackTicketPublisher publisher;
  Expect(publisher.Publish(ticket) &&
             CommitHardwareCrackTicketPublication(state, ticket),
         "publisher receipt authorizes lifecycle commit");
}

void TestCommitRejectsInvalidPublicationIdentity() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackFrameTicket ticket;
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot) &&
             BuildHardwareCrackShadowTicket(
                 state, snapshot, MonotonicNowNs(), ticket),
         "commit identity fixture ticket built");
  HostHardwareCrackTicketPublisher publisher;
  Expect(publisher.Publish(ticket),
         "commit identity fixture ticket published");

  HostHardwareCrackFrameTicket invalid = ticket;
  invalid.path_hash ^= UINT64_C(1);
  Expect(!CommitHardwareCrackTicketPublication(state, invalid),
         "commit rejects a mismatched path hash");
  invalid = ticket;
  invalid.identity_flags &=
      ~kHardwareCrackIdentityOwnerUpdateMatched;
  Expect(!CommitHardwareCrackTicketPublication(state, invalid),
         "commit rejects missing required identity flags");
  invalid = ticket;
  invalid.published_monotonic_ns = 0;
  Expect(!CommitHardwareCrackTicketPublication(state, invalid),
         "commit rejects a zero publication timestamp");
  invalid = ticket;
  invalid.validity_ms = 0;
  Expect(!CommitHardwareCrackTicketPublication(state, invalid),
         "commit rejects zero ticket validity");

  state.lifecycle.revoke_reason =
      HostHardwareCrackRevokeReason::kSnapshotInvalid;
  Expect(CommitHardwareCrackTicketPublication(state, ticket),
         "valid publisher receipt commits");
  Expect(state.lifecycle.revoke_reason ==
             HostHardwareCrackRevokeReason::kNone,
         "successful commit clears the stale revoke reason");
}

void TestExpiredTicketCannotActivate() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  state.lifecycle.draw_family_epoch = 42;
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackFrameTicket ticket;
  HostHardwareCrackTicketPublisher publisher;
  uint64_t published_ns = MonotonicNowNs();
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot),
         "expired activation snapshot valid");
  for (uint32_t streak = 0;
       streak < kHardwareCrackMinimumActiveTicketStreak; ++streak) {
    published_ns = MonotonicNowAfter(published_ns);
    Expect(BuildHardwareCrackShadowTicket(
               state, snapshot, published_ns, ticket) &&
               publisher.Publish(ticket) &&
               CommitHardwareCrackTicketPublication(state, ticket),
           "activation ticket published before expiry");
  }
  state.lifecycle.last_ticket_published_monotonic_ns =
      MonotonicNowNs() - UINT64_C(10000000000);
  Expect(!TryActivateHardwareCrackLease(
             state, ticket.ticket_sequence, ticket.lease_instance, 42, true,
             true, true),
         "an expired last ticket cannot authorize active suppression");
}

void TestPublisherNeverExposesMixedTicketIdentities() {
  FakeReader reader;
  PopulateLevel(reader);
  PopulateOwner(reader);
  HostHardwareCrackProbeState state = BuildReadyState(reader);
  HostHardwareCrackSnapshot snapshot;
  HostHardwareCrackFrameTicket first;
  Expect(ReadHardwareCrackShadow(reader, state, kOwner, 1, snapshot) &&
             BuildHardwareCrackShadowTicket(
                 state, snapshot, MonotonicNowNs(), first),
         "concurrency fixture ticket built");

  HostHardwareCrackFrameTicket second = first;
  second.lease_instance += 1;
  second.scene += 0x100;
  second.owner += 0x100;
  second.level_container += 0x100;
  second.manager += 0x100;
  second.level_object += 0x100;
  second.path_hash ^= UINT64_C(0x8000000000000000);
  const uint32_t first_scene = first.scene;
  const uint32_t first_owner = first.owner;
  const uint32_t first_level_container = first.level_container;
  const uint32_t first_manager = first.manager;
  const uint32_t first_level_object = first.level_object;
  const uint64_t first_path_hash = first.path_hash;
  const uint32_t second_scene = second.scene;
  const uint32_t second_owner = second.owner;
  const uint32_t second_level_container = second.level_container;
  const uint32_t second_manager = second.manager;
  const uint32_t second_level_object = second.level_object;
  const uint64_t second_path_hash = second.path_hash;

  HostHardwareCrackTicketPublisher publisher;
  std::atomic<bool> writer_ok{true};
  std::atomic<bool> reader_ok{true};
  std::thread writer([&] {
    uint64_t published_ns = MonotonicNowNs();
    uint64_t lease_instance = second.lease_instance;
    for (int iteration = 0; iteration < 2000; ++iteration) {
      first.lease_instance = ++lease_instance;
      published_ns = MonotonicNowAfter(published_ns);
      first.published_monotonic_ns = published_ns;
      if (!publisher.Publish(first)) {
        writer_ok = false;
        break;
      }
      second.lease_instance = ++lease_instance;
      published_ns = MonotonicNowAfter(published_ns);
      second.published_monotonic_ns = published_ns;
      if (!publisher.Publish(second)) {
        writer_ok = false;
        break;
      }
    }
  });

  std::thread consumer([&] {
    for (int iteration = 0; iteration < 5000; ++iteration) {
      HostHardwareCrackFrameTicket observed;
      if (!publisher.TryRead(observed)) {
        continue;
      }
      const bool first_identity =
          observed.scene == first_scene &&
          observed.owner == first_owner &&
          observed.level_container == first_level_container &&
          observed.manager == first_manager &&
          observed.level_object == first_level_object &&
          observed.path_hash == first_path_hash;
      const bool second_identity =
          observed.scene == second_scene &&
          observed.owner == second_owner &&
          observed.level_container == second_level_container &&
          observed.manager == second_manager &&
          observed.level_object == second_level_object &&
          observed.path_hash == second_path_hash;
      if (!first_identity && !second_identity) {
        reader_ok = false;
        break;
      }
    }
  });
  writer.join();
  consumer.join();
  Expect(writer_ok, "concurrent publisher writes remain valid");
  Expect(reader_ok, "TryRead never returns a torn ticket identity");
}

void TestHardwareCrackStateNames() {
  Expect(std::strcmp(HardwareCrackStateName(1), "State_Startup") == 0,
         "startup state name");
  Expect(std::strcmp(HardwareCrackStateName(12), "State_Restart") == 0,
         "restart state name");
  Expect(std::strcmp(HardwareCrackStateName(17), "State_HWCIntro") == 0,
         "Hardware Crack intro state name");
  Expect(std::strcmp(HardwareCrackStateName(26),
                     "State_HWCLevelComplete") == 0,
         "Hardware Crack completion state name");
  Expect(std::strcmp(HardwareCrackStateName(31), "State_HWCLoadFile") == 0,
         "Hardware Crack load state name");
  Expect(std::strcmp(HardwareCrackStateName(0), "State_Unknown") == 0 &&
             std::strcmp(HardwareCrackStateName(32), "State_Unknown") == 0,
         "unknown state names");
}

void TestActiveCellSummary() {
  HostHardwareCrackSnapshot snapshot;
  snapshot.width = 4;
  snapshot.height = 2;
  snapshot.cells[0].type = 4;
  snapshot.cells[0].owner = 0;
  snapshot.cells[0].active_89 = 1;
  snapshot.cells[1].type = 5;
  snapshot.cells[1].owner = 0;
  snapshot.cells[1].active_89 = 0;
  snapshot.cells[2].type = 6;
  snapshot.cells[2].owner = 1;
  snapshot.cells[2].active_89 = 1;
  snapshot.cells[3].type = 13;
  snapshot.cells[3].owner = 0;
  snapshot.cells[3].active_89 = 1;
  snapshot.cells[4].type = 14;
  snapshot.cells[4].owner = 0;
  snapshot.cells[4].active_89 = 0;
  for (std::size_t index = 5; index < 8; ++index) {
    snapshot.cells[index].type = 0;
    snapshot.cells[index].owner = -1;
  }
  // Cells outside the declared grid must not leak into the summary.
  snapshot.cells[8].type = 4;
  snapshot.cells[8].owner = 0;
  snapshot.cells[8].active_89 = 1;

  const HostHardwareCrackActiveCellSummary summary =
      SummarizeHardwareCrackActiveCells(snapshot);
  Expect(summary.occupied == 5, "summary counts occupied cells");
  Expect(summary.cells_by_type[4] == 1 &&
             summary.active_by_type[4] == 1 &&
             summary.cells_by_type[5] == 1 &&
             summary.active_by_type[5] == 0,
         "summary preserves per-type activity");
  Expect(summary.types_4_5_6_total == 3 &&
             summary.types_4_5_6_active == 2,
         "summary counts 4/5/6 receiver group");
  Expect(summary.types_13_14_total == 2 &&
             summary.types_13_14_active == 1,
         "summary counts 13/14 receiver group");
}

}  // namespace

void TestToolInventoryChecksItsUpdateEpoch() {
  FakeReader reader;
  HostHardwareCrackSnapshot snapshot;
  snapshot.owner = kOwner;
  snapshot.scene_timer = 600.0f;
  snapshot.guest_update_epoch = 41;
  HostHardwareCrackToolInventory tools{};
  Expect(!ReadHardwareCrackTools(reader, snapshot, tools), "unreadable tools are not shown");
  for (uint32_t offset = 2932; offset <= 3122; ++offset) {
    reader.PutU8(kOwner + offset, 0);
  }
  reader.PutU32(kOwner + 0xC60, 41);
  reader.PutU32(kOwner + 2996 + 16, 8);
  reader.PutU32(kOwner + 2996 + 20, 7);
  reader.PutU32(kOwner + 3092 + 16, 2);
  reader.PutU32(kOwner + 3092 + 20, 2);
  reader.PutU8(kOwner + 3092 + 30, 1);
  Expect(ReadHardwareCrackTools(reader, snapshot, tools), "tools parsed from same update");
  Expect(tools[0].available == 7 && tools[0].limit == 8 && !tools[0].locked,
         "seat 0 uses the original placed-mirror count");
  Expect(tools[3].available == 2 && tools[3].locked, "seat 1 keeps its own count and lock");
  reader.PutU32(kOwner + 0xC60, 42);
  Expect(!ReadHardwareCrackTools(reader, snapshot, tools), "do not combine a stale board with new tool counts");
  snapshot.guest_update_epoch = 42;
  reader.PutU32(kOwner + 2996 + 20, 9);
  Expect(!ReadHardwareCrackTools(reader, snapshot, tools), "reject a count above its limit");
}

void TestBeamProjectionFromOriginalEmitters() {
  const HostHardwareCrackEmitterAnchor green{{17.063f, -8.220f}, {6, 4}};
  const HostHardwareCrackEmitterAnchor red{{31.262f, -22.417f}, {9, 7}};
  HostHardwareCrackBeamProjection projection{};
  Expect(CalibrateHardwareCrackBeamProjection(green, red, projection),
         "original Act 13 emitters define two board axes");
  const auto reflection = projection.ToBoard({20.168f, -8.220f});
  const auto aimed_up = projection.ToBoard({20.168f, 12.172f});
  const auto aimed_down = projection.ToBoard({20.171f, -13.764f});
  Expect(std::abs(reflection[0] - 6.656f) < 0.002f &&
             std::abs(reflection[1] - 4.0f) < 0.002f &&
             aimed_up[1] < reflection[1] && aimed_down[1] > reflection[1],
         "original beam changes row direction when the mirror rotates");
  auto invalid_red = red;
  invalid_red.grid_cell[1] = green.grid_cell[1];
  Expect(!CalibrateHardwareCrackBeamProjection(green, invalid_red, projection),
         "a shared emitter row cannot define its scale");
}

void TestAct13FrameRequiresBothBeamsFromOneOriginalUpdate() {
  FakeReader reader;
  HostHardwareCrackSnapshot snapshot{};
  snapshot.owner = kOwner;
  snapshot.scene = kScene;
  snapshot.generation = 3;
  snapshot.path_hash = UINT64_C(0x75923D56665FA004);
  snapshot.width = 10;
  snapshot.height = 8;
  snapshot.scene_timer = 593.0f;
  snapshot.guest_update_epoch = 765;
  for (uint32_t offset = 2932; offset <= 3122; ++offset) reader.PutU8(kOwner + offset, 0);
  reader.PutU32(kOwner + 2996 + 16, 8);
  reader.PutU32(kOwner + 2996 + 20, 5);

  constexpr uint32_t green = 0xC000, red = 0xD000, ray_pointer = 0xE000;
  reader.PutU32(green + 100, 0);
  reader.PutU8(green + 16, 6);
  reader.PutU8(green + 17, 4);
  reader.PutU32(red + 100, 1);
  reader.PutU8(red + 16, 9);
  reader.PutU8(red + 17, 7);
  reader.PutF32(ray_pointer, 17.063f);
  reader.PutF32(ray_pointer + 4, -8.220f);
  reader.PutF32(ray_pointer + 8, 2.390f);

  HostHardwareCrackAct13Capture capture;
  HostHardwareCrackAct13Frame frame;
  Expect(!capture.Finish(reader, snapshot, frame), "first verified scene arms the next update");
  auto capture_green = [&] {
    Expect(capture.BeginEmitter(reader, green), "bind the original green emitter");
    HostHardwareCrackRayPoint origin{};
    Expect(capture.ReadPoint(reader, ray_pointer, origin), "read the original world vector");
    capture.RecordRay(green, origin, {20.168f, -8.220f, 2.390f}, true);
    capture.RecordRay(green, {20.168f, -8.220f, 2.390f}, {20.168f, 12.172f, 2.390f}, true);
    capture.EndEmitter();
  };
  auto capture_red = [&] {
    Expect(capture.BeginEmitter(reader, red), "bind the original red emitter");
    capture.RecordRay(red, {31.262f, -22.417f, 2.390f}, {31.262f, 12.172f, 2.390f}, true);
    capture.EndEmitter();
  };
  capture.BeginUpdate(kOwner);
  capture_green();
  capture_red();
  ++snapshot.guest_update_epoch;
  reader.PutU32(kOwner + 0xC60, snapshot.guest_update_epoch);
  Expect(capture.Finish(reader, snapshot, frame), "complete original update publishes");
  Expect(frame.generation == 3 && frame.guest_update_epoch == 766 && frame.inventory[0].available == 5,
         "geometry and tools belong to the same guest update");
  Expect(frame.world_beams[0].count == 2 && frame.world_beams[0].legs[1].end[2] == 2.390f &&
             frame.board_beams[0].legs[1][3] < frame.board_beams[0].legs[1][1],
         "preserve world elevation and original upward reflection");
  capture.BeginUpdate(kOwner);
  capture_green();
  ++snapshot.guest_update_epoch;
  Expect(!capture.Finish(reader, snapshot, frame), "missing red path cannot reuse the prior frame");
  capture.BeginUpdate(kOwner);
  capture_green();
  capture_red();
  ++snapshot.generation;
  ++snapshot.guest_update_epoch;
  Expect(!capture.Finish(reader, snapshot, frame), "generation change invalidates captured rays");
}

int main() {
  TestPathGate();
  TestPathHash();
  TestValidSnapshot(false);
  TestValidSnapshot(true);
  TestMirrorAngleSnapshot();
  TestDirectBoardLoadPublishesShadowTicket();
  TestOwnerMismatchDropped();
  TestLevelRelationRejected();
  TestHintPathRejectedByLevelIdentity();
  TestGridDimensionsRejected();
  TestPlayerBoundsRejected();
  TestCellPointerBoundsRejected();
  TestCellTypeBoundsRejected();
  TestNonFiniteTimerRejected();
  TestStaleGenerationRejected();
  TestSceneInputBoundsRejected();
  TestLevelSceneLinkMismatchRejected();
  TestUpdateEpochChangeRejected();
  TestInvalidPathResetsIdentity();
  TestEmptyPathInvalidatesLiveTicket();
  TestSceneCaptureFailureInvalidatesLiveTicket();
  TestLifecycleCannotSkipShadowEvidence();
  TestRevokingAndFallbackCannotReauthorize();
  TestFallbackRearmRestoresCandidateAndFreshTicket();
  TestSamePathRestartAdvancesLevelBuildEpoch();
  TestSnapshotFailureRevokesWithoutLastGoodProof();
  TestTicketPublisherSeriallyPublishesAndRevokes();
  TestPublisherRejectsExpiredTicket();
  TestPublisherRejectsZeroValidity();
  TestPublisherRejectsTicketThatExpiresBeforeRead();
  TestPublisherRejectsTimeRegression();
  TestPublisherRejectsLeaseRegressionWithoutRevoke();
  TestPublisherKeepsTimestampHighWaterAcrossRevoke();
  TestPublisherKeepsCompletionEpochHighWater();
  TestOffStateStillAdvancesCompletionEpoch();
  TestCommitRequiresPublisherReceipt();
  TestCommitRejectsInvalidPublicationIdentity();
  TestExpiredTicketCannotActivate();
  TestPublisherRejectsIncompleteIdentity();
  TestPublisherNeverExposesMixedTicketIdentities();
  TestHardwareCrackStateNames();
  TestActiveCellSummary();
  TestToolInventoryChecksItsUpdateEpoch();
  TestBeamProjectionFromOriginalEmitters();
  TestAct13FrameRequiresBothBeamsFromOneOriginalUpdate();
  std::puts("all Hardware Crack shadow tests passed");
  return 0;
}

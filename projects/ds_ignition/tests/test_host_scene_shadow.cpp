#include "host_scene_shadow.h"

#include <bit>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>

namespace {

constexpr char kLevelPath[] = "PacketAttack\\Hack_1_2.tur";

class FakeReader final : public HostSceneMemoryReader {
 public:
  bool Read(uint32_t address, void* data, std::size_t size) const override {
    auto* output = static_cast<uint8_t*>(data);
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

  void PutString(uint32_t address, std::string_view value) {
    for (std::size_t index = 0; index < value.size(); ++index) {
      PutU8(address + static_cast<uint32_t>(index),
            static_cast<uint8_t>(value[index]));
    }
    PutU8(address + static_cast<uint32_t>(value.size()), 0);
  }

 private:
  std::map<uint32_t, uint8_t> bytes;
};

void Expect(bool condition, const char* message) {
  if (!condition) {
    std::fprintf(stderr, "FAIL: %s\n", message);
    std::exit(1);
  }
}

void PopulateValid(FakeReader& reader) {
  reader.PutU32(0x1000, kPacketAttackClassTable);
  reader.PutU32(0x1024, 0x2000);
  reader.PutU8(0x2000, 1);
  reader.PutU32(0x14D8, 3);
  reader.PutU32(0x14DC, 4);
  reader.PutU32(0x14E4, 5);
  reader.PutU32(0x14E8, 6);
  reader.PutU32(0x14D0, 2);
  reader.PutU32(0x14AC, std::bit_cast<uint32_t>(-0.75f));
  reader.PutU32(0x1478, 0);
  reader.PutU32(0x14CC, 0xFF25AFC4);
  reader.PutU8(0x14EC, 1);
  reader.PutU32(0x14F0, 2);
  reader.PutU32(0x14F4, 250);
  reader.PutU32(0x14F8, 250);
  reader.PutU32(0x1504, 250);
  reader.PutF32(0x1424, 12.5f);
  reader.PutF32(0x1428, -4.25f);
  reader.PutF32(0x142C, 0.5f);
  reader.PutU32(0x1D38, 1);
  reader.PutU32(0x1D3C, 7);
  reader.PutU32(0x1D40, 8);
  reader.PutU32(0x1D44, 9);
  for (uint32_t index = 0; index < 250; ++index) {
    reader.PutF32(0x1508 + index * 8, 100.0f - static_cast<float>(index));
    reader.PutF32(0x150C + index * 8, 200.0f + static_cast<float>(index));
  }
  reader.PutU32(0x1CE0, 10);
  reader.PutU32(0x1CE4, 11);
  reader.PutU32(0x1CE8, 12);
  reader.PutU32(0x1434, 0x3000);
  reader.PutU8(0x3000, 1);
  reader.PutU32(0xA1C0, 0x4000);
  reader.PutU8(0x4000, 1);
  reader.PutU32(0x4440, 0x3000);
  reader.PutU32(0x4474, 0x5000);
  reader.PutU8(0x5000, 1);
  reader.PutU8(0x4492, 1);
  reader.PutU32(0x44D4, 17);
  reader.PutU32(0x44D8, 18);
  reader.PutU32(0x447C, 0x7000);
  reader.PutU32(0x4574, 0x6000);
  reader.PutString(0x6000, kLevelPath);
  reader.PutU32(0x8267CD48, 0x8000);
  reader.PutU8(0x8000, 1);
  reader.PutU32(0x8014, 0x8100);
  reader.PutU8(0x8100, 1);
  reader.PutU32(0x84BC, 0x6000);
  reader.PutU8(0xA1DC, 7);
  reader.PutU8(0xAA0C, 1);
}

void TestValidSnapshot() {
  FakeReader reader;
  PopulateValid(reader);
  HostPacketShadowSnapshot snapshot;
  Expect(ReadPacketAttackShadow(reader, 0x1000, 9, snapshot),
         "valid Packet Attack shadow accepted");
  Expect(snapshot.sequence == 9 && snapshot.scene == 0x1000,
         "scene identity retained");
  Expect(snapshot.class_table == kPacketAttackClassTable,
         "class table retained");
  Expect(snapshot.handle_24 == 0x2000 && snapshot.engine_434 == 0x3000,
         "handle and engine retained");
  Expect(snapshot.reaction_state_4d8 == 3 && snapshot.course_phase_4dc == 4,
         "reaction and course state read");
  Expect(snapshot.event_mode_4e4 == 5 && snapshot.cached_handle_4e8 == 6,
         "event mode and cached handle read");
  Expect(snapshot.player_slot_4d0 == 2 && snapshot.steering_4ac == -0.75f,
         "player slot and steering read");
  Expect(snapshot.resource_ce0 == 10 && snapshot.resource_ce4 == 11 &&
             snapshot.resource_ce8 == 12,
         "resource counters read");
  Expect(snapshot.engine_offset_71dc == 7 &&
             snapshot.engine_offset_7a0c == 1,
         "engine offsets read");
  Expect(snapshot.position_x_424 == 12.5f &&
             snapshot.position_y_428 == -4.25f &&
             snapshot.position_z_42c == 0.5f,
         "board pose read");
  Expect(snapshot.trail_flag_4ec == 1 && snapshot.trail_index_4f0 == 2 &&
             snapshot.trail_gap_a_4f4 == 250 &&
             snapshot.trail_gap_b_4f8 == 250 &&
             snapshot.trail_capacity_504 == 250,
         "trail metadata read");
  Expect(snapshot.style_478 == 0 && snapshot.packed_color_4cc == 0xFF25AFC4,
         "trail style and packed color read");
  Expect(snapshot.path_active_d38 == 1 && snapshot.path_lookup_d3c == 7 &&
             snapshot.path_lookup_d40 == 8 && snapshot.animation_tick_d44 == 9,
         "path diagnostics read");
  Expect(snapshot.trail_x[0] == 100.0f && snapshot.trail_y[0] == 200.0f &&
             snapshot.trail_x[249] == -149.0f &&
             snapshot.trail_y[249] == 449.0f,
         "bounded trail ring decoded as big-endian floats");
  Expect(snapshot.level_identity_ready &&
             snapshot.container_71c0 == 0x4000 &&
             snapshot.container_reverse_440 == 0x3000 &&
             snapshot.global_path_pointer_3bc == 0x6000 &&
             snapshot.level_path_pointer_574 == 0x6000 &&
             snapshot.level_object_474 == 0x5000 &&
             snapshot.level_flag_492 == 1 &&
             snapshot.level_parameter_a_4d4 == 17 &&
             snapshot.level_parameter_b_4d8 == 18 &&
             snapshot.paassets_catalog_47c == 0x7000,
         "level identity relation and parameters read");
  Expect(std::strcmp(snapshot.level_path.data(), kLevelPath) == 0,
         "owned campaign level path copied");
}

void TestUnknownSceneDropped() {
  FakeReader reader;
  PopulateValid(reader);
  reader.PutU32(0x1000, 0x820E7858);
  HostPacketShadowSnapshot snapshot;
  Expect(!ReadPacketAttackShadow(reader, 0x1000, 1, snapshot),
         "unknown scene class table dropped");
}

void TestPacketAttackTurPathGate() {
  Expect(IsPacketAttackTurPath(R"(game:\Resource\PacketAttack\Hack_1_2.tur)"),
         "Packet Attack per-level tur accepted");
  Expect(IsPacketAttackTurPath("packetattack/hack_2a_3.TUR"),
         "case and slash normalization accepted");
  Expect(!IsPacketAttackTurPath(R"(game:\Resource\PAAssets.gpu)"),
         "Packet Attack startup bundle rejected");
  Expect(!IsPacketAttackTurPath(R"(game:\Resource\PacketAttack\Hack_1_2.zif)"),
         "non-tur resource rejected");
  Expect(!IsPacketAttackTurPath(R"(game:\Resource\Other\Hack_1_2.tur)"),
         "non-PacketAttack tur rejected");
  Expect(!IsPacketAttackTurPath(R"(game:\Resource\NotPacketAttack\Hack_1_2.tur)"),
         "PacketAttack substring rejected");
  Expect(!IsPacketAttackTurPath("packetattack/.tur"),
         "empty Packet Attack leaf rejected");
  Expect(IsCampaignPacketAttackTurPath(
             R"(game:\Resource\PacketAttack\Hack_1_2.tur)"),
         "campaign Packet Attack leaf accepted");
  Expect(!IsCampaignPacketAttackTurPath(
             R"(game:\Resource\PacketAttack\mp_map1.tur)"),
         "multiplayer Packet Attack leaf rejected");
  Expect(PacketAttackPathsEquivalent(
             R"(PacketAttack\Hack_1_2.tur)",
             "packetattack/hack_1_2.TUR"),
         "equivalent campaign paths normalize case and separators");
  Expect(!PacketAttackPathsEquivalent(
             R"(PacketAttack\Hack_1_2.tur)",
             R"(PacketAttack\Hack_2A_3.tur)"),
         "different campaign paths are not equivalent");
  Expect(!PacketAttackPathsEquivalent(
             R"(SoftwareHack\Hack_1_1.hack)",
             R"(SoftwareHack\Hack_1_1.hack)"),
         "non-PacketAttack paths are rejected");
}

void TestMissingGlobalPathIsNotVerified() {
  FakeReader reader;
  PopulateValid(reader);
  reader.PutU32(0x8267CD48, 0);
  HostPacketShadowSnapshot snapshot;
  Expect(ReadPacketAttackShadow(reader, 0x1000, 1, snapshot),
         "Packet Attack shadow still renders without level identity");
  Expect(!snapshot.level_identity_ready,
         "missing script path prevents level identity");
}

void TestMismatchedCachedPathIsNotVerified() {
  FakeReader reader;
  PopulateValid(reader);
  reader.PutString(0x6800, R"(PacketAttack\Hack_2A_3.tur)");
  reader.PutU32(0x4574, 0x6800);
  HostPacketShadowSnapshot snapshot;
  Expect(ReadPacketAttackShadow(reader, 0x1000, 1, snapshot),
         "Packet Attack shadow remains readable with mismatched cache");
  Expect(!snapshot.level_identity_ready,
         "script and cached paths must agree");
  Expect(std::strcmp(
             snapshot.level_path.data(),
             R"(PacketAttack\Hack_2A_3.tur)") == 0,
         "cached path is retained as diagnostic evidence");
}

void TestUnreadableLevelObjectIsNotVerified() {
  FakeReader reader;
  PopulateValid(reader);
  reader.PutU32(0x4474, 0x9000);
  HostPacketShadowSnapshot snapshot;
  Expect(ReadPacketAttackShadow(reader, 0x1000, 1, snapshot),
         "Packet Attack shadow remains readable without level object");
  Expect(!snapshot.level_identity_ready,
         "unreadable level object prevents level identity");
}

void TestBrokenManagerCycleIsNotVerified() {
  FakeReader reader;
  PopulateValid(reader);
  reader.PutU32(0x4440, 0x3004);
  HostPacketShadowSnapshot snapshot;
  Expect(ReadPacketAttackShadow(reader, 0x1000, 1, snapshot),
         "Packet Attack shadow remains readable with broken cycle");
  Expect(!snapshot.level_identity_ready,
         "manager/container reverse link is required");
}

void TestVariantClassTablesAccepted() {
  for (const uint32_t class_table : kPacketAttackClassTables) {
    FakeReader reader;
    PopulateValid(reader);
    reader.PutU32(0x1000, class_table);
    HostPacketShadowSnapshot snapshot;
    Expect(ReadPacketAttackShadow(reader, 0x1000, 1, snapshot),
           "supported Packet Attack variant accepted");
  }
}

void TestUnreadableOwnerDropped() {
  FakeReader reader;
  PopulateValid(reader);
  reader.PutU32(0x1024, 0x9000);
  HostPacketShadowSnapshot snapshot;
  Expect(!ReadPacketAttackShadow(reader, 0x1000, 1, snapshot),
         "unreadable handle dropped");
}

void TestUnreadableChildFieldDropped() {
  FakeReader reader;
  PopulateValid(reader);
  reader.PutU32(0x1434, 0x9000);
  HostPacketShadowSnapshot snapshot;
  Expect(!ReadPacketAttackShadow(reader, 0x1000, 1, snapshot),
         "unreadable engine dropped");
}

void TestInvalidTrailCapacityDropped() {
  FakeReader reader;
  PopulateValid(reader);
  reader.PutU32(0x1504, 251);
  HostPacketShadowSnapshot snapshot;
  HostPacketShadowReadDiagnostics diagnostics;
  Expect(!ReadPacketAttackShadow(
             reader, 0x1000, 1, snapshot, &diagnostics),
         "oversized trail capacity dropped");
  Expect(std::strcmp(diagnostics.failure, "trail-validation") == 0,
         "capacity rejection reports validation stage");
  Expect(diagnostics.class_table == kPacketAttackClassTable &&
             diagnostics.trail_capacity_504 == 251,
         "diagnostics retain copied validation values");
}

void TestNonFinitePoseDropped() {
  FakeReader reader;
  PopulateValid(reader);
  reader.PutU32(0x1424, 0x7FC00000);
  HostPacketShadowSnapshot snapshot;
  Expect(!ReadPacketAttackShadow(reader, 0x1000, 1, snapshot),
         "non-finite pose dropped");
}

void TestOverflowingSceneOffsetDropped() {
  FakeReader reader;
  reader.PutU32(0xFFFFFFF0, kPacketAttackClassTable);
  HostPacketShadowSnapshot snapshot;
  Expect(!ReadPacketAttackShadow(reader, 0xFFFFFFF0, 1, snapshot),
         "overflowing scene offset dropped");
}

}  // namespace

int main() {
  TestValidSnapshot();
  TestVariantClassTablesAccepted();
  TestUnknownSceneDropped();
  TestPacketAttackTurPathGate();
  TestMissingGlobalPathIsNotVerified();
  TestMismatchedCachedPathIsNotVerified();
  TestUnreadableLevelObjectIsNotVerified();
  TestBrokenManagerCycleIsNotVerified();
  TestUnreadableOwnerDropped();
  TestUnreadableChildFieldDropped();
  TestInvalidTrailCapacityDropped();
  TestNonFinitePoseDropped();
  TestOverflowingSceneOffsetDropped();
  std::puts("all Packet Attack shadow tests passed");
  return 0;
}

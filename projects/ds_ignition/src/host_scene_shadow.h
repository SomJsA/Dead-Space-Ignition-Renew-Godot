#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <string_view>

inline constexpr uint32_t kPacketAttackClassTable = 0x820E81E0u;
inline constexpr std::array<uint32_t, 4> kPacketAttackClassTables = {
    kPacketAttackClassTable,
    0x820E8220u,
    0x820E8260u,
    0x820E82A0u,
};
inline constexpr std::size_t kPacketShadowFieldCount = 25;
inline constexpr std::size_t kPacketTrailCapacity = 250;
inline constexpr std::size_t kPacketLevelPathCapacity = 192;
inline constexpr std::size_t kPacketShadowFloatCount =
    4 + kPacketTrailCapacity * 2;

struct HostPacketShadowSnapshot {
  uint32_t sequence = 0;
  uint32_t scene = 0;
  uint32_t class_table = 0;
  uint32_t handle_24 = 0;
  uint32_t reaction_state_4d8 = 0;
  uint32_t course_phase_4dc = 0;
  uint32_t event_mode_4e4 = 0;
  uint32_t cached_handle_4e8 = 0;
  uint32_t player_slot_4d0 = 0;
  float steering_4ac = 0.0f;
  uint32_t resource_ce0 = 0;
  uint32_t resource_ce4 = 0;
  uint32_t resource_ce8 = 0;
  uint32_t engine_434 = 0;
  uint32_t engine_offset_71dc = 0;
  uint32_t engine_offset_7a0c = 0;
  uint32_t trail_flag_4ec = 0;
  uint32_t trail_index_4f0 = 0;
  uint32_t trail_gap_a_4f4 = 0;
  uint32_t trail_gap_b_4f8 = 0;
  uint32_t trail_capacity_504 = 0;
  uint32_t style_478 = 0;
  uint32_t packed_color_4cc = 0;
  uint32_t path_active_d38 = 0;
  uint32_t path_lookup_d3c = 0;
  uint32_t path_lookup_d40 = 0;
  uint32_t animation_tick_d44 = 0;
  uint32_t container_71c0 = 0;
  uint32_t container_reverse_440 = 0;
  uint32_t global_path_pointer_3bc = 0;
  uint32_t level_path_pointer_574 = 0;
  uint32_t level_object_474 = 0;
  uint32_t level_flag_492 = 0;
  uint32_t level_parameter_a_4d4 = 0;
  uint32_t level_parameter_b_4d8 = 0;
  uint32_t paassets_catalog_47c = 0;
  bool level_identity_ready = false;
  std::array<char, kPacketLevelPathCapacity> level_path{};
  float position_x_424 = 0.0f;
  float position_y_428 = 0.0f;
  float position_z_42c = 0.0f;
  std::array<float, kPacketTrailCapacity> trail_x{};
  std::array<float, kPacketTrailCapacity> trail_y{};
};

struct HostPacketShadowReadDiagnostics {
  const char* failure = "not-run";
  uint32_t class_table = 0;
  uint32_t handle_24 = 0;
  uint32_t engine_434 = 0;
  uint32_t trail_capacity_504 = 0;
  uint32_t trail_index_4f0 = 0;
  uint32_t style_478 = 0;
  float position_x_424 = 0.0f;
  float position_y_428 = 0.0f;
  float position_z_42c = 0.0f;
};

class HostSceneMemoryReader {
 public:
  virtual ~HostSceneMemoryReader() = default;

  virtual bool Read(uint32_t address, void* data, std::size_t size) const = 0;
};

bool ReadPacketAttackShadow(
    const HostSceneMemoryReader& reader,
    uint32_t scene,
    uint32_t sequence,
    HostPacketShadowSnapshot& snapshot,
    HostPacketShadowReadDiagnostics* diagnostics = nullptr);

bool IsPacketAttackTurPath(std::string_view path);
bool IsCampaignPacketAttackTurPath(std::string_view path);
bool PacketAttackPathsEquivalent(std::string_view left, std::string_view right);

#include "host_scene_shadow.h"

#include <bit>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <limits>
#include <string>

namespace {

bool ReadU8(const HostSceneMemoryReader& reader, uint32_t address, uint32_t& value) {
  uint8_t byte = 0;
  if (!reader.Read(address, &byte, sizeof(byte))) {
    return false;
  }
  value = byte;
  return true;
}

bool ReadU32(const HostSceneMemoryReader& reader, uint32_t address, uint32_t& value) {
  uint8_t bytes[sizeof(uint32_t)]{};
  if (!reader.Read(address, bytes, sizeof(bytes))) {
    return false;
  }
  value = (static_cast<uint32_t>(bytes[0]) << 24) |
          (static_cast<uint32_t>(bytes[1]) << 16) |
          (static_cast<uint32_t>(bytes[2]) << 8) |
          static_cast<uint32_t>(bytes[3]);
  return true;
}

bool ReadF32(const HostSceneMemoryReader& reader, uint32_t address, float& value) {
  uint32_t bits = 0;
  if (!ReadU32(reader, address, bits)) {
    return false;
  }
  value = std::bit_cast<float>(bits);
  return true;
}

float DecodeF32(const uint8_t* bytes) {
  const uint32_t bits = (static_cast<uint32_t>(bytes[0]) << 24) |
                        (static_cast<uint32_t>(bytes[1]) << 16) |
                        (static_cast<uint32_t>(bytes[2]) << 8) |
                        static_cast<uint32_t>(bytes[3]);
  return std::bit_cast<float>(bits);
}

bool IsReadablePointer(const HostSceneMemoryReader& reader, uint32_t address) {
  uint8_t ignored = 0;
  return address != 0 && reader.Read(address, &ignored, sizeof(ignored));
}

bool AddOffset(uint32_t base, uint32_t offset, uint32_t& address) {
  if (base > std::numeric_limits<uint32_t>::max() - offset) {
    return false;
  }
  address = base + offset;
  return true;
}

bool ReadAsciiString(
    const HostSceneMemoryReader& reader,
    uint32_t address,
    std::array<char, kPacketLevelPathCapacity>& output) {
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

}  // namespace

bool IsPacketAttackTurPath(std::string_view path) {
  const std::string normalized = NormalizePath(path);
  constexpr std::string_view kDirectory = "packetattack/";
  constexpr std::string_view kExtension = ".tur";
  const std::size_t directory = normalized.find(kDirectory);
  if (directory == std::string::npos ||
      (directory != 0 && normalized[directory - 1] != '/') ||
      !normalized.ends_with(kExtension)) {
    return false;
  }
  const std::size_t leaf_begin = directory + kDirectory.size();
  return leaf_begin < normalized.size() - kExtension.size();
}

bool IsCampaignPacketAttackTurPath(std::string_view path) {
  if (!IsPacketAttackTurPath(path)) {
    return false;
  }
  const std::string normalized = NormalizePath(path);
  constexpr std::string_view kCampaignPrefix = "packetattack/hack_";
  const std::size_t directory = normalized.find(kCampaignPrefix);
  if (directory == std::string::npos ||
      (directory != 0 && normalized[directory - 1] != '/')) {
    return false;
  }
  const std::size_t leaf_begin = directory + kCampaignPrefix.size();
  return leaf_begin < normalized.size() - 4;
}

bool PacketAttackPathsEquivalent(std::string_view left, std::string_view right) {
  return IsCampaignPacketAttackTurPath(left) &&
         IsCampaignPacketAttackTurPath(right) &&
         NormalizePath(left) == NormalizePath(right);
}

bool ReadPacketAttackShadow(
    const HostSceneMemoryReader& reader,
    uint32_t scene,
    uint32_t sequence,
    HostPacketShadowSnapshot& snapshot,
    HostPacketShadowReadDiagnostics* diagnostics) {
  HostPacketShadowReadDiagnostics local_diagnostics;
  const auto fail = [&](const char* reason) {
    local_diagnostics.failure = reason;
    if (diagnostics) {
      *diagnostics = local_diagnostics;
    }
    return false;
  };
  if (scene == 0) {
    return fail("null-scene");
  }

  uint32_t class_table = 0;
  if (!ReadU32(reader, scene, class_table)) {
    return fail("class-read");
  }
  local_diagnostics.class_table = class_table;
  bool class_table_supported = false;
  for (const uint32_t candidate : kPacketAttackClassTables) {
    class_table_supported |= class_table == candidate;
  }
  if (!class_table_supported) {
    return fail("class-unsupported");
  }

  HostPacketShadowSnapshot candidate;
  candidate.sequence = sequence;
  candidate.scene = scene;
  candidate.class_table = class_table;
  uint32_t handle_address = 0;
  uint32_t reaction_address = 0;
  uint32_t course_address = 0;
  uint32_t event_mode_address = 0;
  uint32_t cached_handle_address = 0;
  uint32_t player_slot_address = 0;
  uint32_t steering_address = 0;
  uint32_t resource_ce0_address = 0;
  uint32_t resource_ce4_address = 0;
  uint32_t resource_ce8_address = 0;
  uint32_t engine_address = 0;
  uint32_t engine_gate_address = 0;
  uint32_t engine_mode_address = 0;
  uint32_t trail_flag_address = 0;
  uint32_t trail_index_address = 0;
  uint32_t trail_gap_a_address = 0;
  uint32_t trail_gap_b_address = 0;
  uint32_t trail_capacity_address = 0;
  uint32_t style_address = 0;
  uint32_t packed_color_address = 0;
  uint32_t path_active_address = 0;
  uint32_t path_lookup_d3c_address = 0;
  uint32_t path_lookup_d40_address = 0;
  uint32_t animation_tick_address = 0;
  uint32_t position_x_address = 0;
  uint32_t position_y_address = 0;
  uint32_t position_z_address = 0;
  uint32_t trail_start_address = 0;
  if (!AddOffset(scene, 0x24, handle_address) ||
      !AddOffset(scene, 0x4D8, reaction_address) ||
      !AddOffset(scene, 0x4DC, course_address) ||
      !AddOffset(scene, 0x4E4, event_mode_address) ||
      !AddOffset(scene, 0x4E8, cached_handle_address) ||
      !AddOffset(scene, 0x4D0, player_slot_address) ||
      !AddOffset(scene, 0x4AC, steering_address) ||
      !AddOffset(scene, 0xCE0, resource_ce0_address) ||
      !AddOffset(scene, 0xCE4, resource_ce4_address) ||
      !AddOffset(scene, 0xCE8, resource_ce8_address) ||
      !AddOffset(scene, 0x434, engine_address) ||
      !AddOffset(scene, 0x4EC, trail_flag_address) ||
      !AddOffset(scene, 0x4F0, trail_index_address) ||
      !AddOffset(scene, 0x4F4, trail_gap_a_address) ||
      !AddOffset(scene, 0x4F8, trail_gap_b_address) ||
      !AddOffset(scene, 0x504, trail_capacity_address) ||
      !AddOffset(scene, 0x478, style_address) ||
      !AddOffset(scene, 0x4CC, packed_color_address) ||
      !AddOffset(scene, 0xD38, path_active_address) ||
      !AddOffset(scene, 0xD3C, path_lookup_d3c_address) ||
      !AddOffset(scene, 0xD40, path_lookup_d40_address) ||
      !AddOffset(scene, 0xD44, animation_tick_address) ||
      !AddOffset(scene, 0x424, position_x_address) ||
      !AddOffset(scene, 0x428, position_y_address) ||
      !AddOffset(scene, 0x42C, position_z_address) ||
      !AddOffset(scene, 0x508, trail_start_address) ||
      !ReadU32(reader, handle_address, candidate.handle_24) ||
      !IsReadablePointer(reader, candidate.handle_24) ||
      !ReadU32(reader, reaction_address, candidate.reaction_state_4d8) ||
      !ReadU32(reader, course_address, candidate.course_phase_4dc) ||
      !ReadU32(reader, event_mode_address, candidate.event_mode_4e4) ||
      !ReadU32(reader, cached_handle_address, candidate.cached_handle_4e8) ||
      !ReadU32(reader, player_slot_address, candidate.player_slot_4d0)) {
    local_diagnostics.handle_24 = candidate.handle_24;
    return fail("identity-fields");
  }

  if (!ReadF32(reader, steering_address, candidate.steering_4ac)) {
    return fail("steering-read");
  }

  if (!ReadU32(reader, resource_ce0_address, candidate.resource_ce0) ||
      !ReadU32(reader, resource_ce4_address, candidate.resource_ce4) ||
      !ReadU32(reader, resource_ce8_address, candidate.resource_ce8) ||
      !ReadU32(reader, engine_address, candidate.engine_434) ||
      !IsReadablePointer(reader, candidate.engine_434) ||
      !AddOffset(candidate.engine_434, 0x71DC, engine_gate_address) ||
      !AddOffset(candidate.engine_434, 0x7A0C, engine_mode_address) ||
      !ReadU8(reader, engine_gate_address, candidate.engine_offset_71dc) ||
      !ReadU8(reader, engine_mode_address, candidate.engine_offset_7a0c)) {
    local_diagnostics.handle_24 = candidate.handle_24;
    local_diagnostics.engine_434 = candidate.engine_434;
    return fail("engine-fields");
  }

  if (!ReadU8(reader, trail_flag_address, candidate.trail_flag_4ec) ||
      !ReadU32(reader, trail_index_address, candidate.trail_index_4f0) ||
      !ReadU32(reader, trail_gap_a_address, candidate.trail_gap_a_4f4) ||
      !ReadU32(reader, trail_gap_b_address, candidate.trail_gap_b_4f8) ||
      !ReadU32(reader, trail_capacity_address, candidate.trail_capacity_504) ||
      !ReadU32(reader, style_address, candidate.style_478) ||
      !ReadU32(reader, packed_color_address, candidate.packed_color_4cc) ||
      !ReadU32(reader, path_active_address, candidate.path_active_d38) ||
      !ReadU32(reader, path_lookup_d3c_address, candidate.path_lookup_d3c) ||
      !ReadU32(reader, path_lookup_d40_address, candidate.path_lookup_d40) ||
      !ReadU32(reader, animation_tick_address, candidate.animation_tick_d44) ||
      !ReadF32(reader, position_x_address, candidate.position_x_424) ||
      !ReadF32(reader, position_y_address, candidate.position_y_428) ||
      !ReadF32(reader, position_z_address, candidate.position_z_42c)) {
    local_diagnostics.handle_24 = candidate.handle_24;
    local_diagnostics.engine_434 = candidate.engine_434;
    local_diagnostics.trail_capacity_504 = candidate.trail_capacity_504;
    local_diagnostics.trail_index_4f0 = candidate.trail_index_4f0;
    local_diagnostics.style_478 = candidate.style_478;
    return fail("trail-scalars");
  }

  local_diagnostics.handle_24 = candidate.handle_24;
  local_diagnostics.engine_434 = candidate.engine_434;
  local_diagnostics.trail_capacity_504 = candidate.trail_capacity_504;
  local_diagnostics.trail_index_4f0 = candidate.trail_index_4f0;
  local_diagnostics.style_478 = candidate.style_478;
  local_diagnostics.position_x_424 = candidate.position_x_424;
  local_diagnostics.position_y_428 = candidate.position_y_428;
  local_diagnostics.position_z_42c = candidate.position_z_42c;
  if (candidate.trail_capacity_504 == 0 ||
      candidate.trail_capacity_504 > kPacketTrailCapacity ||
      candidate.style_478 > 5 ||
      !std::isfinite(candidate.steering_4ac) ||
      !std::isfinite(candidate.position_x_424) ||
      !std::isfinite(candidate.position_y_428) ||
      !std::isfinite(candidate.position_z_42c)) {
    return fail("trail-validation");
  }

  for (std::size_t index = 0; index < kPacketTrailCapacity; ++index) {
    uint8_t point_bytes[sizeof(float) * 2]{};
    uint32_t point_address = 0;
    if (!AddOffset(
            trail_start_address,
            static_cast<uint32_t>(index * sizeof(float) * 2),
            point_address) ||
        !reader.Read(point_address, point_bytes, sizeof(point_bytes))) {
      return fail("trail-point-read");
    }
    candidate.trail_x[index] = DecodeF32(point_bytes);
    candidate.trail_y[index] = DecodeF32(point_bytes + sizeof(float));
    if (!std::isfinite(candidate.trail_x[index]) ||
        !std::isfinite(candidate.trail_y[index])) {
      return fail("trail-point-nonfinite");
    }
  }

  uint32_t global_gameplay_pointer = 0;
  uint32_t gameplay_state = 0;
  uint32_t global_path_pointer = 0;
  std::array<char, kPacketLevelPathCapacity> global_path{};
  bool global_path_ready = false;
  if (ReadU32(reader, 0x8267CD48, global_gameplay_pointer) &&
      IsReadablePointer(reader, global_gameplay_pointer) &&
      AddOffset(global_gameplay_pointer, 0x14, gameplay_state) &&
      ReadU32(reader, gameplay_state, global_gameplay_pointer) &&
      IsReadablePointer(reader, global_gameplay_pointer) &&
      AddOffset(global_gameplay_pointer, 0x3BC, gameplay_state) &&
      ReadU32(reader, gameplay_state, global_path_pointer) &&
      IsReadablePointer(reader, global_path_pointer) &&
      ReadAsciiString(reader, global_path_pointer, global_path)) {
    global_path_ready = true;
    candidate.global_path_pointer_3bc = global_path_pointer;
    candidate.level_path = global_path;
  }

  uint32_t container_address = 0;
  uint32_t container_reverse_address = 0;
  uint32_t level_object_address = 0;
  uint32_t level_flag_address = 0;
  uint32_t level_parameter_a_address = 0;
  uint32_t level_parameter_b_address = 0;
  uint32_t paassets_catalog_address = 0;
  uint32_t level_path_pointer_address = 0;
  uint32_t relation_value = 0;
  std::array<char, kPacketLevelPathCapacity> cached_path{};
  bool container_relation_ready = false;
  if (AddOffset(candidate.engine_434, 0x71C0, container_address) &&
      ReadU32(reader, container_address, candidate.container_71c0) &&
      IsReadablePointer(reader, candidate.container_71c0) &&
      AddOffset(candidate.container_71c0, 0x440, container_reverse_address) &&
      ReadU32(reader, container_reverse_address, relation_value) &&
      (candidate.container_reverse_440 = relation_value) ==
          candidate.engine_434 &&
      AddOffset(candidate.container_71c0, 0x474, level_object_address) &&
      AddOffset(candidate.container_71c0, 0x492, level_flag_address) &&
      AddOffset(candidate.container_71c0, 0x4D4, level_parameter_a_address) &&
      AddOffset(candidate.container_71c0, 0x4D8, level_parameter_b_address) &&
      AddOffset(candidate.container_71c0, 0x47C, paassets_catalog_address) &&
      AddOffset(candidate.container_71c0, 0x574, level_path_pointer_address) &&
      ReadU32(reader, level_object_address, candidate.level_object_474) &&
      ReadU8(reader, level_flag_address, candidate.level_flag_492) &&
      ReadU32(
          reader,
          level_parameter_a_address,
          candidate.level_parameter_a_4d4) &&
      ReadU32(
          reader,
          level_parameter_b_address,
          candidate.level_parameter_b_4d8) &&
      ReadU32(
          reader,
          paassets_catalog_address,
          candidate.paassets_catalog_47c) &&
      ReadU32(
          reader,
          level_path_pointer_address,
          relation_value)) {
    candidate.level_path_pointer_574 = relation_value;
    container_relation_ready =
        candidate.level_object_474 != 0 &&
        IsReadablePointer(reader, candidate.level_object_474) &&
        IsReadablePointer(reader, candidate.level_path_pointer_574);
    if (container_relation_ready) {
      const bool cached_path_ready =
          ReadAsciiString(reader, candidate.level_path_pointer_574, cached_path);
      if (cached_path_ready) {
        candidate.level_path = cached_path;
      }
      candidate.level_identity_ready =
          global_path_ready && cached_path_ready &&
          PacketAttackPathsEquivalent(
              std::string_view(global_path.data()),
              std::string_view(cached_path.data()));
    }
  }

  snapshot = candidate;
  local_diagnostics.failure = "ok";
  if (diagnostics) {
    *diagnostics = local_diagnostics;
  }
  return true;
}

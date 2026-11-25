#include "host_scene_bridge.h"

#if defined(HLEIG_GODOT_STATE_BRIDGE)
#include "hleig_host_state.h"
#endif
#include "host_movie_bridge.h"

#include <rex/platform.h>

#if REX_PLATFORM_ANDROID

#include <android/log.h>
#include <jni.h>
#include <sys/system_properties.h>

#include <algorithm>
#include <chrono>
#include <cstring>
#include <limits>
#include <mutex>

namespace {

constexpr const char* kLogTag = "HLEIG-HOSTSCENE";
constexpr jint kHardwareCrackPresentationSchema = 4;
constexpr jint kHardwareCrackToolPresentationSchema = 5;
constexpr jint kHardwareCrackBeamPresentationSchema = 6;

jclass g_bridge_class = nullptr;
jmethodID g_publish_hardware_crack = nullptr;
jmethodID g_revoke_hardware_crack = nullptr;
jmethodID g_publish_packet_shadow = nullptr;
std::mutex g_jni_mutex;

JNIEnv* GetJniEnv() {
  return static_cast<JNIEnv*>(HostMovieJniEnv());
}

jclass FindBridgeClass() {
  return static_cast<jclass>(
      HostMovieLoadClass("com.hleig.xbox360.HostSceneBridge"));
}

bool EnsureBridge(JNIEnv* env) {
  std::lock_guard lock(g_jni_mutex);
  if (g_bridge_class && g_publish_hardware_crack &&
      g_revoke_hardware_crack && g_publish_packet_shadow) {
    return true;
  }
  jclass local_class = FindBridgeClass();
  if (!local_class) {
    static auto next_warning = std::chrono::steady_clock::time_point{};
    const auto now = std::chrono::steady_clock::now();
    if (now >= next_warning) {
      next_warning = now + std::chrono::seconds(5);
      __android_log_print(ANDROID_LOG_WARN, kLogTag,
                          "HostSceneBridge class unavailable");
    }
    return false;
  }
  g_publish_hardware_crack = env->GetStaticMethodID(
      local_class,
      "publishHardwareCrack",
      "([I[F[I[I[IJLjava/lang/String;JJI)V");
  g_revoke_hardware_crack = env->GetStaticMethodID(local_class, "revokeHardwareCrack", "(J)V");
  g_publish_packet_shadow = env->GetStaticMethodID(
      local_class, "publishPacketAttack", "([I[FJ)V");
  if (!g_publish_hardware_crack || !g_revoke_hardware_crack || !g_publish_packet_shadow) {
    env->ExceptionClear();
    env->DeleteLocalRef(local_class);
    return false;
  }
  g_bridge_class =
      static_cast<jclass>(env->NewGlobalRef(local_class));
  env->DeleteLocalRef(local_class);
  return g_bridge_class != nullptr;
}

}  // namespace

bool HostSceneOverridePreviewEnabled() {
  static const bool enabled = [] {
    char value[PROP_VALUE_MAX]{};
    return __system_property_get("debug.hleig.so_board_shadow", value) > 0 &&
           std::strcmp(value, "1") == 0;
  }();
  return enabled;
}

void HostScenePublishOverridePreview(std::span<const std::byte> snapshot,
                                     std::span<const std::uint8_t, 24> pads, int frame) {
  constexpr jsize map_one_packet_size = 40 + 3 * 798 + 7 * 4;
  constexpr jsize max_packet_size = map_one_packet_size + 8 + 1024 * 20;
  if (snapshot.size() < map_one_packet_size || snapshot.size() > max_packet_size ||
      snapshot[4] != std::byte{1}) return;
  JNIEnv* env = GetJniEnv();
  if (!env || !EnsureBridge(env)) return;
  static const jmethodID publish = [&] {
    auto method = env->GetStaticMethodID(g_bridge_class, "publishSystemOverride", "([B[BI)V");
    if (!method) env->ExceptionClear();
    return method;
  }();
  if (!publish) return;
  const auto snapshot_size = static_cast<jsize>(snapshot.size());
  jbyteArray board = env->NewByteArray(snapshot_size);
  jbyteArray inputs = board ? env->NewByteArray(static_cast<jsize>(pads.size())) : nullptr;
  if (inputs) {
    env->SetByteArrayRegion(board, 0, snapshot_size,
                            reinterpret_cast<const jbyte*>(snapshot.data()));
    env->SetByteArrayRegion(inputs, 0, static_cast<jsize>(pads.size()),
                            reinterpret_cast<const jbyte*>(pads.data()));
    env->CallStaticVoidMethod(g_bridge_class, publish, board, inputs, static_cast<jint>(frame));
  }
  if (env->ExceptionCheck()) env->ExceptionClear();
  if (inputs) env->DeleteLocalRef(inputs);
  if (board) env->DeleteLocalRef(board);
}

bool HostSceneHardwareCrackProbeEnabled() {
#if defined(HLEIG_GODOT_STATE_BRIDGE)
  if (hleig_act13_active_session()) {
    return true;
  }
#endif
  static const bool enabled = [] {
    char value[PROP_VALUE_MAX] = {};
    const bool sampled =
        __system_property_get(
            "debug.hleig.hardware_crack_probe", value) > 0 &&
        std::strcmp(value, "1") == 0;
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "Hardware Crack probe property sampled enabled=%d value=%s",
        sampled ? 1 : 0,
        value);
    return sampled;
  }();
  return enabled;
}

bool HostScenePacketShadowEnabled() {
  static thread_local auto next_check = std::chrono::steady_clock::time_point{};
  static thread_local bool enabled = false;
  static thread_local bool logged = false;
  const auto now = std::chrono::steady_clock::now();
  if (now >= next_check) {
    next_check = now + std::chrono::seconds(1);
    char value[PROP_VALUE_MAX] = {};
    enabled =
        __system_property_get("debug.hleig.packet_shadow", value) > 0 &&
        std::strcmp(value, "1") == 0;
    if (!logged) {
      logged = true;
      __android_log_print(
          ANDROID_LOG_INFO,
          kLogTag,
          "Packet shadow property sampled enabled=%d value=%s",
          enabled ? 1 : 0,
          value);
    }
  }
  return enabled;
}

bool HostScenePacketDrawLeaseEnabled() {
  static const bool enabled = [] {
    char value[PROP_VALUE_MAX] = {};
    const bool sampled =
        __system_property_get("debug.hleig.packet_draw_lease", value) > 0 &&
        std::strcmp(value, "1") == 0;
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "Packet draw lease property sampled enabled=%d value=%s",
        sampled ? 1 : 0,
        value);
    return sampled;
  }();
  return enabled;
}

bool HostScenePacketDrawLeaseUnknownPathEnabled() {
  static const bool enabled = [] {
    char value[PROP_VALUE_MAX] = {};
    return __system_property_get(
               "debug.hleig.packet_draw_lease_unknown_path", value) > 0 &&
           std::strcmp(value, "1") == 0;
  }();
  return enabled;
}

bool HostScenePacketLevelIdentityEnabled() {
  static const bool enabled = [] {
    char value[PROP_VALUE_MAX] = {};
    const bool sampled =
        __system_property_get("debug.hleig.packet_level_identity", value) > 0 &&
        std::strcmp(value, "1") == 0;
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "Packet level identity property sampled enabled=%d value=%s",
        sampled ? 1 : 0,
        value);
    return sampled;
  }();
  return enabled;
}

static void LogHardwareCrackSnapshot(const HostHardwareCrackSnapshot& snapshot,
                                     const char* action) {
  static thread_local auto next_log = std::chrono::steady_clock::time_point{};
  const auto now = std::chrono::steady_clock::now();
  if (now >= next_log) {
    next_log = now + std::chrono::seconds(1);
    const bool cursor_valid =
        snapshot.cursor_column >= 0 &&
        snapshot.cursor_column < static_cast<int32_t>(snapshot.width) &&
        snapshot.cursor_row >= 0 &&
        snapshot.cursor_row < static_cast<int32_t>(snapshot.height);
    const HostHardwareCrackCellSnapshot cursor_cell =
        cursor_valid
            ? snapshot.cells[
                  static_cast<std::size_t>(snapshot.cursor_row) *
                      snapshot.width +
                  static_cast<std::size_t>(snapshot.cursor_column)]
            : HostHardwareCrackCellSnapshot{};
    const HostHardwareCrackActiveCellSummary active_cells =
        SummarizeHardwareCrackActiveCells(snapshot);
    std::string receivers;
    std::string occupied;
    for (uint32_t row = 0; row < snapshot.height; ++row) {
      for (uint32_t column = 0; column < snapshot.width; ++column) {
        const auto& cell =
            snapshot.cells[static_cast<std::size_t>(row) * snapshot.width +
                           column];
        if (cell.type != 0 || cell.owner >= 0) {
          if (!occupied.empty()) {
            occupied.push_back(';');
          }
          occupied += std::format(
              "{},{}:{:d}:{:d}:{:d}:{:02X}{:02X}{:02X}{:02X}",
              column,
              row,
              cell.type,
              cell.owner,
              cell.active_89,
              cell.flags_80,
              cell.flags_81,
              cell.flags_90,
              cell.flags_91);
          if (cell.type == 2 || cell.type == 16 || cell.type == 18) {
            occupied += std::format(
                ":{:.1f}>{:.1f}",
                cell.angle_40 * 57.2957795f,
                cell.angle_38 * 57.2957795f);
          }
        }
        if (cell.type != 4 && cell.type != 5 && cell.type != 6 &&
            cell.type != 13 && cell.type != 14) {
          continue;
        }
        if (!receivers.empty()) {
          receivers.push_back(';');
        }
        receivers += std::format("{},{}:{:d}:{:d}", column, row, cell.type,
                                 cell.active_89 ? 1 : 0);
      }
    }
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "Hardware Crack shadow %s generation=%u sequence=%u "
        "scene=%08X owner=%08X grid=%ux%u player=%u updates=%u "
        "level_container=%08X guest_update_epoch=%u identity_flags=%08X "
        "path_hash=%016llX cursor=%d,%d latch=%u latch_timer=%.3f "
        "cell_type=%d cell_owner=%d cell_active89=%u "
        "cell_flags=%02X,%02X,%02X,%02X cell_angle=%.1f>%.1f "
        "cell_anim=%u receivers=%s "
        "active_4_5_6=%u/%u active_13_14=%u/%u occupied=%s",
        action,
        snapshot.generation,
        snapshot.sequence,
        snapshot.scene,
        snapshot.owner,
        snapshot.width,
        snapshot.height,
        snapshot.player,
        snapshot.update_count,
        snapshot.level_container,
        snapshot.guest_update_epoch,
        snapshot.identity_flags,
        static_cast<unsigned long long>(snapshot.path_hash),
        snapshot.cursor_column,
        snapshot.cursor_row,
        snapshot.latch,
        snapshot.latch_timer,
        cursor_cell.type,
        cursor_cell.owner,
        cursor_cell.active_89,
        cursor_cell.flags_80,
        cursor_cell.flags_81,
        cursor_cell.flags_90,
        cursor_cell.flags_91,
        cursor_cell.angle_40 * 57.2957795f,
        cursor_cell.angle_38 * 57.2957795f,
        cursor_cell.animating_30,
        receivers.empty() ? "none" : receivers.c_str(),
        active_cells.types_4_5_6_active,
        active_cells.types_4_5_6_total,
        active_cells.types_13_14_active,
        active_cells.types_13_14_total,
        occupied.empty() ? "none" : occupied.c_str());
  }
}

bool HostSceneHardwareCrackOverlayEnabled() {
  static const bool enabled = [] {
    char value[PROP_VALUE_MAX] = {};
    __system_property_get("debug.hleig.hardware_crack_overlay", value);
    return std::strcmp(value, "0") != 0;
  }();
  return enabled;
}

void HostScenePublishHardwareCrack(
    const HostHardwareCrackSnapshot& snapshot, const HostHardwareCrackFrameTicket& ticket) {
  HostScenePublishHardwareCrack(snapshot, ticket, nullptr);
}

void HostScenePublishHardwareCrack(
    const HostHardwareCrackSnapshot& snapshot, const HostHardwareCrackFrameTicket& ticket,
    const HostHardwareCrackToolInventory* inventory,
    const HostHardwareCrackBeamPresentation* beams) {
  if (!snapshot.width || !snapshot.height ||
      snapshot.width > kHardwareCrackGridStride ||
      snapshot.height > kHardwareCrackGridStride ||
      snapshot.width * snapshot.height > kHardwareCrackMaxCells) {
    return;
  }
  if (!HostSceneHardwareCrackOverlayEnabled()) {
    LogHardwareCrackSnapshot(snapshot, "sampled");
    return;
  }
  JNIEnv* env = GetJniEnv();
  if (!env || !EnsureBridge(env)) {
    return;
  }
  const jsize cell_count = static_cast<jsize>(
      snapshot.width * snapshot.height);
  if (!inventory || (beams && std::any_of(beams->begin(), beams->end(), [](const auto& path) {
        return path.count == 0 || path.count > path.legs.size();
      }))) {
    beams = nullptr;
  }
  jsize float_count = static_cast<jsize>(kHardwareCrackSnapshotFloatCount) + cell_count;
  if (beams) {
    for (const auto& path : *beams) {
      float_count += static_cast<jsize>(path.count * 4);
    }
  }
  const jsize legacy_flag_count =
      cell_count * static_cast<jsize>(kHardwareCrackFlagsPerCell);
  const jsize flag_count = legacy_flag_count + cell_count;
  jint fields[kHardwareCrackSnapshotFieldCount + kHardwareCrackToolSlotCount * 3 + kHardwareCrackBeams] = {
      beams ? kHardwareCrackBeamPresentationSchema
            : inventory ? kHardwareCrackToolPresentationSchema : kHardwareCrackPresentationSchema,
      static_cast<jint>(snapshot.generation),
      static_cast<jint>(snapshot.sequence),
      static_cast<jint>(snapshot.scene),
      static_cast<jint>(snapshot.owner),
      static_cast<jint>(snapshot.width),
      static_cast<jint>(snapshot.height),
      static_cast<jint>(snapshot.player),
      static_cast<jint>(snapshot.latch),
      static_cast<jint>(snapshot.update_count),
      static_cast<jint>(snapshot.level_container),
      static_cast<jint>(snapshot.guest_update_epoch),
      static_cast<jint>(snapshot.identity_flags),
      static_cast<jint>(snapshot.cursor_column),
      static_cast<jint>(snapshot.cursor_row),
  };
  jsize field_count = static_cast<jsize>(kHardwareCrackSnapshotFieldCount);
  if (inventory) {
    for (const auto& slot : *inventory) {
      fields[field_count++] = slot.available;
      fields[field_count++] = slot.limit;
      fields[field_count++] = slot.locked ? 1 : 0;
    }
  }
  if (beams) {
    for (const auto& path : *beams) {
      fields[field_count++] = static_cast<jint>(path.count);
    }
  }
  // Keep the timing, mirror angles and legacy flag prefix at their original offsets.
  jfloat floats[kHardwareCrackSnapshotFloatCount + kHardwareCrackMaxCells +
                kHardwareCrackBeams * kHardwareCrackBeamLegs * 4] = {
      static_cast<jfloat>(snapshot.latch_timer),
      static_cast<jfloat>(snapshot.scene_timer),
  };
  jintArray field_values = env->NewIntArray(field_count);
  jfloatArray float_values = env->NewFloatArray(float_count);
  jintArray types = env->NewIntArray(cell_count);
  jintArray owners = env->NewIntArray(cell_count);
  jintArray flags = env->NewIntArray(flag_count);
  if (!field_values || !float_values || !types || !owners || !flags) {
    if (field_values) {
      env->DeleteLocalRef(field_values);
    }
    if (float_values) {
      env->DeleteLocalRef(float_values);
    }
    if (types) {
      env->DeleteLocalRef(types);
    }
    if (owners) {
      env->DeleteLocalRef(owners);
    }
    if (flags) {
      env->DeleteLocalRef(flags);
    }
    return;
  }
  env->SetIntArrayRegion(field_values, 0, field_count, fields);

  jint cell_types[kHardwareCrackMaxCells]{};
  jint cell_owners[kHardwareCrackMaxCells]{};
  jint cell_flags[
      kHardwareCrackMaxCells * (kHardwareCrackFlagsPerCell + 1)]{};
  for (jsize index = 0; index < cell_count; ++index) {
    const HostHardwareCrackCellSnapshot& cell = snapshot.cells[index];
    cell_types[index] = static_cast<jint>(cell.type);
    cell_owners[index] = static_cast<jint>(cell.owner);
    const jsize flag_index =
        index * static_cast<jsize>(kHardwareCrackFlagsPerCell);
    cell_flags[flag_index] = static_cast<jint>(cell.flags_80);
    cell_flags[flag_index + 1] = static_cast<jint>(cell.flags_81);
    cell_flags[flag_index + 2] = static_cast<jint>(cell.flags_90);
    cell_flags[flag_index + 3] = static_cast<jint>(cell.flags_91);
    cell_flags[legacy_flag_count + index] = cell.active_89 != 0 ? 1 : 0;
    // angle_40 is the guest's current rendered angle, including during rotation.
    floats[kHardwareCrackSnapshotFloatCount + index] = cell.type == 2
        ? static_cast<jfloat>(cell.angle_40)
        : std::numeric_limits<jfloat>::quiet_NaN();
  }
  if (beams) {
    auto* output = floats + kHardwareCrackSnapshotFloatCount + cell_count;
    for (const auto& path : *beams) {
      for (size_t index = 0; index < path.count; ++index) {
        output = std::copy(path.legs[index].begin(), path.legs[index].end(), output);
      }
    }
  }
  env->SetFloatArrayRegion(float_values, 0, float_count, floats);
  env->SetIntArrayRegion(types, 0, cell_count, cell_types);
  env->SetIntArrayRegion(owners, 0, cell_count, cell_owners);
  env->SetIntArrayRegion(flags, 0, flag_count, cell_flags);
  jstring path = env->NewStringUTF(snapshot.path.data());
  if (!path) {
    env->ExceptionClear();
    env->DeleteLocalRef(field_values);
    env->DeleteLocalRef(float_values);
    env->DeleteLocalRef(types);
    env->DeleteLocalRef(owners);
    env->DeleteLocalRef(flags);
    return;
  }
  env->CallStaticVoidMethod(
      g_bridge_class, g_publish_hardware_crack,
      field_values,
      float_values,
      types,
      owners,
      flags,
      static_cast<jlong>(snapshot.path_hash),
      path,
      static_cast<jlong>(ticket.ticket_sequence),
      static_cast<jlong>(ticket.lease_instance),
      static_cast<jint>(ticket.validity_ms));
  if (env->ExceptionCheck()) {
    env->ExceptionDescribe();
    env->ExceptionClear();
  }
  env->DeleteLocalRef(field_values);
  env->DeleteLocalRef(float_values);
  env->DeleteLocalRef(types);
  env->DeleteLocalRef(owners);
  env->DeleteLocalRef(flags);
  env->DeleteLocalRef(path);

  LogHardwareCrackSnapshot(snapshot, "published");
}

void HostSceneRevokeHardwareCrack(uint64_t ticket_sequence, HostHardwareCrackRevokeReason reason) {
  if (!HostSceneHardwareCrackOverlayEnabled()) {
    return;
  }
  JNIEnv* env = GetJniEnv();
  if (!env || !EnsureBridge(env)) {
    return;
  }
  env->CallStaticVoidMethod(g_bridge_class, g_revoke_hardware_crack,
                            static_cast<jlong>(ticket_sequence));
  if (env->ExceptionCheck()) {
    env->ExceptionDescribe();
    env->ExceptionClear();
    return;
  }
  __android_log_print(ANDROID_LOG_INFO, "HLEIG-HWC-VIEW", "revoked ticket=%llu reason=%s",
                      static_cast<unsigned long long>(ticket_sequence),
                      HardwareCrackRevokeReasonName(reason));
}

extern "C" JNIEXPORT void JNICALL
Java_com_hleig_xbox360_HostSceneBridge_nativeHardwareCrackFrameCommitted(
    JNIEnv*, jclass, jlong ticket, jlong lease) {
  HostSceneHardwareCrackFrameCommitted(static_cast<uint64_t>(ticket), static_cast<uint64_t>(lease));
}

extern "C" JNIEXPORT void JNICALL
Java_com_hleig_xbox360_HostSceneBridge_nativeHardwareCrackWindowPaused(JNIEnv*, jclass) {
  HostSceneHardwareCrackWindowPaused();
}

void HostScenePublishPacketShadow(
    const HostPacketShadowSnapshot& snapshot) {
  if (!snapshot.sequence || !snapshot.scene || !snapshot.handle_24 ||
      !snapshot.engine_434) {
    return;
  }
  JNIEnv* env = GetJniEnv();
  if (!env || !EnsureBridge(env)) {
    return;
  }
  const jint fields[kPacketShadowFieldCount] = {
      static_cast<jint>(snapshot.scene),
      static_cast<jint>(snapshot.handle_24),
      static_cast<jint>(snapshot.reaction_state_4d8),
      static_cast<jint>(snapshot.course_phase_4dc),
      static_cast<jint>(snapshot.event_mode_4e4),
      static_cast<jint>(snapshot.cached_handle_4e8),
      static_cast<jint>(snapshot.player_slot_4d0),
      static_cast<jint>(snapshot.resource_ce0),
      static_cast<jint>(snapshot.resource_ce4),
      static_cast<jint>(snapshot.resource_ce8),
      static_cast<jint>(snapshot.engine_434),
      static_cast<jint>(snapshot.engine_offset_71dc),
      static_cast<jint>(snapshot.engine_offset_7a0c),
      static_cast<jint>(snapshot.class_table),
      static_cast<jint>(snapshot.trail_flag_4ec),
      static_cast<jint>(snapshot.trail_index_4f0),
      static_cast<jint>(snapshot.trail_gap_a_4f4),
      static_cast<jint>(snapshot.trail_gap_b_4f8),
      static_cast<jint>(snapshot.trail_capacity_504),
      static_cast<jint>(snapshot.style_478),
      static_cast<jint>(snapshot.packed_color_4cc),
      static_cast<jint>(snapshot.path_active_d38),
      static_cast<jint>(snapshot.path_lookup_d3c),
      static_cast<jint>(snapshot.path_lookup_d40),
      static_cast<jint>(snapshot.animation_tick_d44),
  };
  jfloat floats[kPacketShadowFloatCount] = {
      static_cast<jfloat>(snapshot.steering_4ac),
      static_cast<jfloat>(snapshot.position_x_424),
      static_cast<jfloat>(snapshot.position_y_428),
      static_cast<jfloat>(snapshot.position_z_42c),
  };
  for (std::size_t index = 0; index < kPacketTrailCapacity; ++index) {
    floats[4 + index * 2] = static_cast<jfloat>(snapshot.trail_x[index]);
    floats[5 + index * 2] = static_cast<jfloat>(snapshot.trail_y[index]);
  }
  jintArray field_array =
      env->NewIntArray(static_cast<jsize>(kPacketShadowFieldCount));
  jfloatArray float_array =
      env->NewFloatArray(static_cast<jsize>(kPacketShadowFloatCount));
  if (!field_array || !float_array) {
    if (field_array) {
      env->DeleteLocalRef(field_array);
    }
    if (float_array) {
      env->DeleteLocalRef(float_array);
    }
    return;
  }
  env->SetIntArrayRegion(
      field_array, 0, static_cast<jsize>(kPacketShadowFieldCount), fields);
  env->SetFloatArrayRegion(
      float_array, 0, static_cast<jsize>(kPacketShadowFloatCount), floats);
  env->CallStaticVoidMethod(
      g_bridge_class, g_publish_packet_shadow, field_array, float_array,
      static_cast<jlong>(snapshot.sequence));
  if (env->ExceptionCheck()) {
    env->ExceptionDescribe();
    env->ExceptionClear();
  }
  env->DeleteLocalRef(field_array);
  env->DeleteLocalRef(float_array);

  static thread_local auto next_publish_log =
      std::chrono::steady_clock::time_point{};
  const auto now = std::chrono::steady_clock::now();
  if (now >= next_publish_log) {
    next_publish_log = now + std::chrono::seconds(1);
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "Packet shadow published sequence=%u scene=%08X position=%.3f,%.3f,%.3f "
        "trail=%u/%u identity=%d container=%08X reverse=%08X path_ptr=%08X "
        "level=%08X flag=%u a=%d b=%d path=%s",
        snapshot.sequence,
        snapshot.scene,
        snapshot.position_x_424,
        snapshot.position_y_428,
        snapshot.position_z_42c,
        snapshot.trail_index_4f0,
        snapshot.trail_capacity_504,
        snapshot.level_identity_ready ? 1 : 0,
        snapshot.container_71c0,
        snapshot.container_reverse_440,
        snapshot.level_path_pointer_574,
        snapshot.level_object_474,
        snapshot.level_flag_492,
        static_cast<int32_t>(snapshot.level_parameter_a_4d4),
        static_cast<int32_t>(snapshot.level_parameter_b_4d8),
        snapshot.level_path.data());
  }
}

#else

bool HostSceneHardwareCrackProbeEnabled() {
#if defined(HLEIG_GODOT_STATE_BRIDGE)
  return hleig_act13_active_session() != 0;
#else
  return false;
#endif
}
bool HostScenePacketShadowEnabled() { return false; }
bool HostScenePacketDrawLeaseEnabled() { return false; }
bool HostScenePacketDrawLeaseUnknownPathEnabled() { return false; }
bool HostScenePacketLevelIdentityEnabled() { return false; }

void HostScenePublishHardwareCrack(
    const HostHardwareCrackSnapshot&, const HostHardwareCrackFrameTicket&) {}

void HostScenePublishHardwareCrack(
    const HostHardwareCrackSnapshot&, const HostHardwareCrackFrameTicket&,
    const HostHardwareCrackToolInventory*, const HostHardwareCrackBeamPresentation*) {}

void HostScenePublishPacketShadow(
    const HostPacketShadowSnapshot&) {}

#endif

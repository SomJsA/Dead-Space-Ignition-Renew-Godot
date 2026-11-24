#include "host_scene_draw_lease.h"

#include <chrono>
#include <cstdint>
#include <cstring>
#include <cstdio>
#include <mutex>
#include <string>

#include "host_scene_bridge.h"

bool IsVerifiedPacketAttackLeaseIdentity(
    std::string_view observed_path,
    const HostPacketShadowSnapshot& snapshot) {
  if (!snapshot.level_identity_ready ||
      !IsCampaignPacketAttackTurPath(observed_path) ||
      !PacketAttackPathsEquivalent(
          observed_path, std::string_view(snapshot.level_path.data())) ||
      !snapshot.scene ||
      !snapshot.engine_434 ||
      !snapshot.container_71c0 ||
      !snapshot.global_path_pointer_3bc ||
      !snapshot.level_path_pointer_574 ||
      !snapshot.level_object_474 ||
      snapshot.container_reverse_440 != snapshot.engine_434) {
    return false;
  }
  for (const uint32_t class_table : kPacketAttackClassTables) {
    if (snapshot.class_table == class_table) {
      return true;
    }
  }
  return false;
}

#if defined(__ANDROID__)
#include <android/log.h>
#include <dlfcn.h>
#include <rex/gpu/xenos_guest_draw_lease.h>
#endif

#if defined(__ANDROID__)

namespace {

constexpr const char* kRuntimeLibrary = "librexgpu-xenos-vulkan.so";
constexpr const char* kLogTag = "HLEIG-DRAWLEASE";

struct LeaseAbi {
  uint32_t (*abi_version)() = nullptr;
  int32_t (*publish)(const rex::gpu::XenosGuestDrawLeaseSnapshot*,
                     uint32_t) = nullptr;
  int32_t (*clear)(uint32_t) = nullptr;
};

LeaseAbi* GetLeaseAbi() {
  static std::mutex mutex;
  static LeaseAbi abi;
  static bool logged_missing = false;
  static bool logged_incompatible = false;
  std::lock_guard lock(mutex);
  if (abi.publish) {
    return &abi;
  }

  void* handle = dlopen(kRuntimeLibrary, RTLD_NOW | RTLD_NOLOAD);
  if (!handle) {
    std::FILE* maps = std::fopen("/proc/self/maps", "r");
    char line[4096];
    while (maps && std::fgets(line, sizeof(line), maps)) {
      const char* found = std::strstr(line, "/librexgpu-xenos-vulkan.so");
      if (!found) {
        continue;
      }
      std::string path(found);
      const size_t newline = path.find('\n');
      if (newline != std::string::npos) {
        path.resize(newline);
      }
      handle = dlopen(path.c_str(), RTLD_NOW | RTLD_NOLOAD);
      break;
    }
    if (maps) {
      std::fclose(maps);
    }
  }
  if (!handle) {
    if (!logged_missing) {
      logged_missing = true;
      __android_log_print(ANDROID_LOG_WARN, kLogTag,
                          "Packet draw lease runtime is not loaded");
    }
    return nullptr;
  }

  abi.abi_version = reinterpret_cast<uint32_t (*)()>(
      dlsym(handle, "rexgpu_guest_draw_lease_abi_version"));
  abi.publish = reinterpret_cast<decltype(abi.publish)>(
      dlsym(handle, "rexgpu_guest_draw_lease_publish"));
  abi.clear = reinterpret_cast<decltype(abi.clear)>(
      dlsym(handle, "rexgpu_guest_draw_lease_clear"));
  if (!abi.abi_version || !abi.publish || !abi.clear ||
      abi.abi_version() != rex::gpu::kXenosGuestDrawLeaseAbiVersion) {
    if (!logged_incompatible) {
      logged_incompatible = true;
      __android_log_print(
          ANDROID_LOG_WARN, kLogTag,
          "Packet draw lease ABI is unavailable or incompatible");
    }
    abi = {};
  }
  return abi.publish ? &abi : nullptr;
}

std::mutex g_packet_lease_mutex;
std::string g_packet_lease_candidate_path;
std::string g_packet_lease_path;
uint32_t g_packet_lease_generation = 0;
uint32_t g_packet_lease_scene = 0;
uint32_t g_packet_lease_level_object = 0;
uint32_t g_packet_lease_mode = 0;
uint32_t g_packet_lease_flag = 0;

rex::gpu::XenosGuestDrawLeaseDrawKey PacketNodeGlyphKey() {
  rex::gpu::XenosGuestDrawLeaseDrawKey key;
  key.field_mask =
      rex::gpu::kXenosGuestDrawLeaseKeyVertexShader |
      rex::gpu::kXenosGuestDrawLeaseKeyPixelShader |
      rex::gpu::kXenosGuestDrawLeaseKeyPrimitive |
      rex::gpu::kXenosGuestDrawLeaseKeyIndexCount |
      rex::gpu::kXenosGuestDrawLeaseKeyColorMask;
  key.vertex_shader_hash = UINT64_C(0x15F91B1AD2D45F81);
  key.pixel_shader_hash = UINT64_C(0xE8992BE7C75C54AA);
  key.primitive_type = 4;
  key.index_count = 6;
  key.color_mask = 0x00000007;
  return key;
}

}  // namespace

void HostPacketDrawLeaseResourceOpened(
    std::string_view path, uint32_t mode, uint32_t flag) {
  if (!HostScenePacketDrawLeaseEnabled() ||
      !IsCampaignPacketAttackTurPath(path)) {
    return;
  }
  __android_log_print(
      ANDROID_LOG_INFO,
      kLogTag,
      "Packet Attack resource opened path=%.*s mode=%u flag=%u",
      static_cast<int>(path.size()),
      path.data(),
      mode,
      flag);
  LeaseAbi* abi = GetLeaseAbi();
  std::lock_guard lock(g_packet_lease_mutex);
  g_packet_lease_candidate_path.assign(path);
  g_packet_lease_path.clear();
  g_packet_lease_level_object = 0;
  g_packet_lease_mode = mode;
  g_packet_lease_flag = flag;
  ++g_packet_lease_generation;
  if (!g_packet_lease_generation) {
    g_packet_lease_generation = 1;
  }
  g_packet_lease_scene = 0;
  if (abi) {
    abi->clear(0);
  }
}

void HostPacketDrawLeaseUpdate(const HostPacketShadowSnapshot& snapshot) {
  if (!HostScenePacketDrawLeaseEnabled()) {
    return;
  }
  LeaseAbi* abi = GetLeaseAbi();
  if (!abi) {
    return;
  }
  std::lock_guard lock(g_packet_lease_mutex);
  static thread_local auto next_publish_log =
      std::chrono::steady_clock::time_point{};
  const auto now = std::chrono::steady_clock::now();
  const std::string_view snapshot_path(snapshot.level_path.data());
  bool identity_verified = IsVerifiedPacketAttackLeaseIdentity(
      snapshot_path, snapshot);
  const char* rejection = "identity-incomplete";
  if (identity_verified && !g_packet_lease_candidate_path.empty() &&
      !PacketAttackPathsEquivalent(
          g_packet_lease_candidate_path, snapshot_path)) {
    identity_verified = false;
    rejection = "candidate-path-mismatch";
  }

  if (identity_verified) {
    const bool changed =
        g_packet_lease_path != snapshot_path ||
        g_packet_lease_level_object != snapshot.level_object_474 ||
        g_packet_lease_scene != snapshot.engine_434;
    if (changed) {
      g_packet_lease_path.assign(snapshot_path);
      g_packet_lease_level_object = snapshot.level_object_474;
      g_packet_lease_scene = snapshot.engine_434;
      g_packet_lease_mode = 0;
      g_packet_lease_flag = snapshot.level_flag_492;
      ++g_packet_lease_generation;
      if (!g_packet_lease_generation) {
        g_packet_lease_generation = 1;
      }
    }
  } else {
    g_packet_lease_path.clear();
    g_packet_lease_scene = 0;
    g_packet_lease_level_object = 0;
    abi->clear(g_packet_lease_generation);
  }
  if (now >= next_publish_log) {
    next_publish_log = now + std::chrono::seconds(1);
    __android_log_print(
        ANDROID_LOG_INFO,
        kLogTag,
        "Packet lease update scene=%08X sequence=%u path=%s generation=%u "
        "mode=%u flag=%u level_object=%08X a=%d b=%d unknown_path=%d",
        snapshot.scene,
        snapshot.sequence,
        g_packet_lease_path.c_str(),
        g_packet_lease_generation,
        g_packet_lease_mode,
        g_packet_lease_flag,
        g_packet_lease_level_object,
        static_cast<int32_t>(snapshot.level_parameter_a_4d4),
        static_cast<int32_t>(snapshot.level_parameter_b_4d8),
        identity_verified ? 0 : 1);
    if (!identity_verified) {
      __android_log_print(
          ANDROID_LOG_INFO,
          kLogTag,
          "Packet lease rejected reason=%s candidate=%s snapshot=%s "
          "scene=%08X manager=%08X container=%08X level=%08X",
          rejection,
          g_packet_lease_candidate_path.c_str(),
          snapshot_path.data(),
          snapshot.scene,
          snapshot.engine_434,
          snapshot.container_71c0,
          snapshot.level_object_474);
    }
  }
  if (!identity_verified) {
    return;
  }
  if (!snapshot.scene || !snapshot.engine_434) {
    return;
  }
  if (g_packet_lease_scene != snapshot.engine_434) {
    g_packet_lease_scene = snapshot.engine_434;
    ++g_packet_lease_generation;
    if (!g_packet_lease_generation) {
      g_packet_lease_generation = 1;
    }
  }

  rex::gpu::XenosGuestDrawLeaseSnapshot lease;
  lease.enabled = 1;
  lease.scene = rex::gpu::XenosGuestDrawLeaseScene::kPacketAttack;
  lease.generation = g_packet_lease_generation;
  lease.scene_instance = g_packet_lease_scene;
  lease.scene_sequence = snapshot.sequence;
  lease.validity_ms = 500;
  const size_t path_length =
      g_packet_lease_path.size() <
              rex::gpu::kXenosGuestDrawLeasePathCapacity - 1
          ? g_packet_lease_path.size()
          : rex::gpu::kXenosGuestDrawLeasePathCapacity - 1;
  std::memcpy(lease.level_path, g_packet_lease_path.data(), path_length);
  lease.level_path[path_length] = '\0';
  lease.allowlist_count = 1;
  lease.allowlist[0] = PacketNodeGlyphKey();
  abi->publish(&lease, sizeof(lease));
}

void HostPacketDrawLeaseInvalidate() {
  LeaseAbi* abi = GetLeaseAbi();
  std::lock_guard lock(g_packet_lease_mutex);
  g_packet_lease_candidate_path.clear();
  g_packet_lease_path.clear();
  g_packet_lease_scene = 0;
  g_packet_lease_level_object = 0;
  ++g_packet_lease_generation;
  if (!g_packet_lease_generation) {
    g_packet_lease_generation = 1;
  }
  if (!abi) {
    return;
  }
  abi->clear(g_packet_lease_generation);
}

#else

void HostPacketDrawLeaseResourceOpened(
    std::string_view, uint32_t, uint32_t) {}
void HostPacketDrawLeaseUpdate(const HostPacketShadowSnapshot&) {}
void HostPacketDrawLeaseInvalidate() {}

#endif

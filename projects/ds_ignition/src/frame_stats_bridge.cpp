#include <jni.h>

#include <dlfcn.h>

#include <array>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>

#include <rex/gpu/frame_diagnostics.h>
#include <rex/platform.h>

#if REX_PLATFORM_ANDROID
#include <android/log.h>
#endif

namespace {

constexpr const char* kRuntimeLibrary = "librexgpu-xenos-vulkan.so";
constexpr const char* kLogTag = "HLEIG-FRAMESTATS";
constexpr jsize kSnapshotLongCount = 22;
constexpr jsize kFrameLongStride = 12;

struct RuntimeAbi {
  void* handle = nullptr;
  uint32_t (*abi_version)() = nullptr;
  int32_t (*get_snapshot)(RexGpuFrameDiagnostics*) = nullptr;
  uint32_t (*copy_frames)(RexGpuDiagnosticFrame*, uint32_t) = nullptr;
};

RuntimeAbi& Abi() {
  static RuntimeAbi abi;
  return abi;
}

void* FindLoadedRuntime() {
  void* handle = dlopen(kRuntimeLibrary, RTLD_NOW | RTLD_NOLOAD);
  if (handle) {
    return handle;
  }

  std::FILE* maps = std::fopen("/proc/self/maps", "r");
  if (!maps) {
    return nullptr;
  }
  char line[4096];
  std::string path;
  while (std::fgets(line, sizeof(line), maps)) {
    const char* found = std::strstr(line, "/librexgpu-xenos-vulkan.so");
    if (!found) {
      continue;
    }
    path = found;
    const size_t newline = path.find('\n');
    if (newline != std::string::npos) {
      path.resize(newline);
    }
    break;
  }
  std::fclose(maps);
  return path.empty() ? nullptr : dlopen(path.c_str(), RTLD_NOW | RTLD_NOLOAD);
}

const RuntimeAbi* GetAbi() {
  static std::mutex init_mutex;
  static bool logged_missing_runtime = false;
  static bool logged_incompatible_abi = false;
  std::lock_guard lock(init_mutex);
  RuntimeAbi& abi = Abi();
  if (abi.get_snapshot) {
    return &abi;
  }

  abi.handle = FindLoadedRuntime();
  if (!abi.handle) {
#if REX_PLATFORM_ANDROID
    if (!logged_missing_runtime) {
      logged_missing_runtime = true;
      __android_log_print(ANDROID_LOG_WARN, kLogTag,
                          "Vulkan diagnostics runtime is not loaded");
    }
#endif
    return nullptr;
  }
  abi.abi_version = reinterpret_cast<uint32_t (*)()>(
      dlsym(abi.handle, "rexgpu_frame_diagnostics_abi_version"));
  abi.get_snapshot = reinterpret_cast<int32_t (*)(RexGpuFrameDiagnostics*)>(
      dlsym(abi.handle, "rexgpu_frame_diagnostics_get"));
  abi.copy_frames = reinterpret_cast<uint32_t (*)(
      RexGpuDiagnosticFrame*, uint32_t)>(
      dlsym(abi.handle, "rexgpu_frame_diagnostics_copy_frames"));
  if (!abi.abi_version || !abi.get_snapshot || !abi.copy_frames ||
      abi.abi_version() != REX_GPU_FRAME_DIAGNOSTICS_ABI_VERSION) {
#if REX_PLATFORM_ANDROID
    if (!logged_incompatible_abi) {
      logged_incompatible_abi = true;
      __android_log_print(ANDROID_LOG_WARN, kLogTag,
                          "Vulkan diagnostics ABI is unavailable or incompatible");
    }
#endif
    abi = RuntimeAbi{};
    return nullptr;
  }
  return &abi;
}

}  // namespace

extern "C" {

JNIEXPORT jboolean JNICALL
Java_com_hleig_xbox360_FrameStatsBridge_nativeIsAvailable(JNIEnv*, jclass) {
  return GetAbi() ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jlongArray JNICALL
Java_com_hleig_xbox360_FrameStatsBridge_nativeGetSnapshot(JNIEnv* env, jclass) {
  const RuntimeAbi* abi = GetAbi();
  if (!abi) {
    return nullptr;
  }

  RexGpuFrameDiagnostics snapshot{};
  snapshot.abi_version = REX_GPU_FRAME_DIAGNOSTICS_ABI_VERSION;
  snapshot.struct_size = sizeof(snapshot);
  if (!abi->get_snapshot(&snapshot)) {
    return nullptr;
  }

  jlongArray result = env->NewLongArray(kSnapshotLongCount);
  if (!result) {
    return nullptr;
  }
  const std::array<jlong, kSnapshotLongCount> values = {
      static_cast<jlong>(snapshot.abi_version),
      static_cast<jlong>(snapshot.sequence),
      static_cast<jlong>(snapshot.present_start_ns),
      static_cast<jlong>(snapshot.present_interval_us),
      static_cast<jlong>(snapshot.present_api_us),
      static_cast<jlong>(snapshot.surface_width),
      static_cast<jlong>(snapshot.surface_height),
      static_cast<jlong>(snapshot.present_result),
      static_cast<jlong>(snapshot.guest_output_valid),
      static_cast<jlong>(snapshot.guest_output_mailbox),
      static_cast<jlong>(snapshot.sample_count),
      static_cast<jlong>(snapshot.interval_sample_count),
      static_cast<jlong>(snapshot.interval_min_us),
      static_cast<jlong>(snapshot.interval_avg_us),
      static_cast<jlong>(snapshot.interval_p95_us),
      static_cast<jlong>(snapshot.interval_max_us),
      static_cast<jlong>(snapshot.present_api_min_us),
      static_cast<jlong>(snapshot.present_api_avg_us),
      static_cast<jlong>(snapshot.present_api_p95_us),
      static_cast<jlong>(snapshot.present_api_max_us),
      static_cast<jlong>(snapshot.struct_size),
      static_cast<jlong>(snapshot.reserved),
  };
  env->SetLongArrayRegion(result, 0, kSnapshotLongCount, values.data());
  return result;
}

JNIEXPORT jlongArray JNICALL
Java_com_hleig_xbox360_FrameStatsBridge_nativeCopyRecentFrames(JNIEnv* env, jclass) {
  const RuntimeAbi* abi = GetAbi();
  if (!abi) {
    return nullptr;
  }

  std::array<RexGpuDiagnosticFrame,
             REX_GPU_FRAME_DIAGNOSTICS_RING_CAPACITY>
      frames{};
  const uint32_t count =
      abi->copy_frames(frames.data(), static_cast<uint32_t>(frames.size()));
  const jsize value_count =
      static_cast<jsize>(count) * kFrameLongStride;
  jlongArray result = env->NewLongArray(value_count);
  if (!result || !count) {
    return result;
  }

  jlong* values = env->GetLongArrayElements(result, nullptr);
  if (!values) {
    env->DeleteLocalRef(result);
    return nullptr;
  }
  for (uint32_t i = 0; i < count; ++i) {
    const RexGpuDiagnosticFrame& frame = frames[i];
    const jsize offset = static_cast<jsize>(i) * kFrameLongStride;
    values[offset + 0] = static_cast<jlong>(frame.abi_version);
    values[offset + 1] = static_cast<jlong>(frame.struct_size);
    values[offset + 2] = static_cast<jlong>(frame.sequence);
    values[offset + 3] = static_cast<jlong>(frame.present_start_ns);
    values[offset + 4] = static_cast<jlong>(frame.present_interval_us);
    values[offset + 5] = static_cast<jlong>(frame.present_api_us);
    values[offset + 6] = static_cast<jlong>(frame.surface_width);
    values[offset + 7] = static_cast<jlong>(frame.surface_height);
    values[offset + 8] = static_cast<jlong>(frame.present_result);
    values[offset + 9] = static_cast<jlong>(frame.guest_output_valid);
    values[offset + 10] = static_cast<jlong>(frame.guest_output_mailbox);
    values[offset + 11] = static_cast<jlong>(frame.reserved);
  }
  env->ReleaseLongArrayElements(result, values, 0);
  return result;
}

}  // extern "C"

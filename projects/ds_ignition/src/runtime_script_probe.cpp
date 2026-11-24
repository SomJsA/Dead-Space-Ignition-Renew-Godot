#include "runtime_script_probe.h"

#include <chrono>
#include <cstdint>
#include <cstring>

#include <rex/platform.h>

#if REX_PLATFORM_ANDROID
#include <android/log.h>
#include <sys/system_properties.h>
#endif

namespace {

#if REX_PLATFORM_ANDROID
bool ScriptProbeEnabled() {
  static const bool enabled = [] {
    char value[PROP_VALUE_MAX] = {};
    return __system_property_get("debug.hleig.loop_probe", value) > 0 &&
           std::strcmp(value, "0") != 0;
  }();
  return enabled;
}
#endif

}  // namespace

void RuntimeScriptProbeTick() {
#if REX_PLATFORM_ANDROID
  if (!ScriptProbeEnabled()) {
    return;
  }
  static thread_local std::chrono::steady_clock::time_point window_start =
      std::chrono::steady_clock::now();
  static thread_local uint32_t window_dispatches = 0;
  ++window_dispatches;
  const auto now = std::chrono::steady_clock::now();
  const auto elapsed = now - window_start;
  if (elapsed < std::chrono::seconds(1)) {
    return;
  }
  const auto elapsed_ms =
      std::chrono::duration_cast<std::chrono::milliseconds>(elapsed).count();
  __android_log_print(
      ANDROID_LOG_INFO, "HLEIG-SCRIPT",
      "dispatches=%u elapsed_ms=%lld rate_hz=%.2f", window_dispatches,
      static_cast<long long>(elapsed_ms),
      elapsed_ms > 0 ? window_dispatches * 1000.0 / elapsed_ms : 0.0);
  window_dispatches = 0;
  window_start = now;
#endif
}

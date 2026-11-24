#include "host_movie_bridge.h"

#include <rex/platform.h>

#if REX_PLATFORM_ANDROID

#include <android/log.h>
#include <jni.h>
#include <sys/system_properties.h>

#include <cstring>
#include <string>

namespace {

constexpr const char *kLogTag = "HLEIG-HOSTMOVIE";
constexpr const char *kBridgeClass = "com/hleig/xbox360/HostMovieBridge";

JavaVM *g_java_vm = nullptr;
jclass g_bridge_class = nullptr;
jobject g_bridge_class_loader = nullptr;
jmethodID g_start_method = nullptr;
jmethodID g_start_async_method = nullptr;
jmethodID g_enabled_method = nullptr;
jmethodID g_state_method = nullptr;
#if defined(HLEIG_GODOT_STATE_BRIDGE)
jmethodID g_finish_skip_method = nullptr;
#endif

bool ReadBooleanProperty(const char *name) {
  char value[PROP_VALUE_MAX]{};
  return __system_property_get(name, value) > 0 && std::strcmp(value, "1") == 0;
}

JNIEnv *GetJniEnv() {
  if (!g_java_vm) {
    return nullptr;
  }
  thread_local JNIEnv *env = nullptr;
  if (env) {
    return env;
  }
  if (g_java_vm->GetEnv(reinterpret_cast<void **>(&env), JNI_VERSION_1_6) ==
      JNI_OK) {
    return env;
  }
  if (g_java_vm->AttachCurrentThread(&env, nullptr) != JNI_OK) {
    return nullptr;
  }
  return env;
}

jclass GetBridgeClass(JNIEnv *env) {
  if (!g_bridge_class) {
    jclass local = env->FindClass(kBridgeClass);
    if (!local) {
      // The independent Godot client does not install the legacy SDL movie class.
      env->ExceptionClear();
      return nullptr;
    }
    g_bridge_class = static_cast<jclass>(env->NewGlobalRef(local));
    env->DeleteLocalRef(local);
  }
  return g_bridge_class;
}

bool CacheBridgeClassLoader(JNIEnv *env, jclass bridge) {
  if (g_bridge_class_loader) {
    return true;
  }
  jclass class_class = env->FindClass("java/lang/Class");
  if (!class_class) {
    env->ExceptionClear();
    return false;
  }
  jmethodID get_class_loader = env->GetMethodID(
      class_class, "getClassLoader", "()Ljava/lang/ClassLoader;");
  jobject loader =
      get_class_loader
          ? env->CallObjectMethod(bridge, get_class_loader)
          : nullptr;
  env->DeleteLocalRef(class_class);
  if (env->ExceptionCheck() || !loader) {
    env->ExceptionClear();
    return false;
  }
  g_bridge_class_loader = env->NewGlobalRef(loader);
  env->DeleteLocalRef(loader);
  return g_bridge_class_loader != nullptr;
}

} // namespace

extern "C" JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM *vm, void *) {
  g_java_vm = vm;
  JNIEnv *env = nullptr;
  if (vm->GetEnv(reinterpret_cast<void **>(&env), JNI_VERSION_1_6) == JNI_OK) {
    if (jclass bridge = GetBridgeClass(env)) {
      CacheBridgeClassLoader(env, bridge);
      g_start_method = env->GetStaticMethodID(bridge, "startAndWait",
                                              "(Ljava/lang/String;)Z");
      g_start_async_method =
          env->GetStaticMethodID(bridge, "start", "(Ljava/lang/String;)Z");
      g_enabled_method =
          env->GetStaticMethodID(bridge, "isHostMovieEnabled", "()Z");
      g_state_method = env->GetStaticMethodID(bridge, "getStateForNative", "()I");
      if (!g_start_method || !g_start_async_method || !g_enabled_method ||
          !g_state_method) {
        env->ExceptionClear();
        g_start_method = nullptr;
        g_start_async_method = nullptr;
        g_enabled_method = nullptr;
        g_state_method = nullptr;
      }
#if defined(HLEIG_GODOT_STATE_BRIDGE)
      g_finish_skip_method = env->GetStaticMethodID(bridge, "finishSkipForNative", "()V");
      if (!g_finish_skip_method) env->ExceptionClear();
#endif
    }
  }
  return JNI_VERSION_1_6;
}

bool HostMovieBackendEnabled() {
  static const bool enabled = [] {
    if (ReadBooleanProperty("debug.hleig.host_movie")) {
      return true;
    }
    JNIEnv *env = GetJniEnv();
    jclass bridge = env ? GetBridgeClass(env) : nullptr;
    return env && bridge && g_enabled_method &&
           env->CallStaticBooleanMethod(bridge, g_enabled_method) == JNI_TRUE;
  }();
  return enabled;
}

bool HostMovieStart(std::string_view movie_name) {
  if (!HostMovieBackendEnabled()) {
    return false;
  }
  JNIEnv *env = GetJniEnv();
  jclass bridge = env ? GetBridgeClass(env) : nullptr;
  if (!env || !bridge || !g_start_method) {
    __android_log_print(ANDROID_LOG_WARN, kLogTag,
                        "Android host movie bridge unavailable");
    return false;
  }

  jstring name =
      env->NewStringUTF(std::string(movie_name).substr(0, 255).c_str());
  if (!name) {
    return false;
  }
  const jboolean started =
      env->CallStaticBooleanMethod(bridge, g_start_method, name);
  env->DeleteLocalRef(name);
  if (env->ExceptionCheck()) {
    env->ExceptionDescribe();
    env->ExceptionClear();
    return false;
  }
  __android_log_print(
      ANDROID_LOG_INFO, kLogTag, "blocking start completed name=%.*s result=%d",
      static_cast<int>(movie_name.size()), movie_name.data(), started ? 1 : 0);
  return started == JNI_TRUE;
}

namespace {

bool StartAsync(std::string_view movie_name) {
  if (!HostMovieBackendEnabled()) {
    return false;
  }
  JNIEnv *env = GetJniEnv();
  jclass bridge = env ? GetBridgeClass(env) : nullptr;
  if (!env || !bridge || !g_start_async_method) {
    __android_log_print(ANDROID_LOG_WARN, kLogTag,
                        "Android async host movie bridge unavailable");
    return false;
  }

  jstring name =
      env->NewStringUTF(std::string(movie_name).substr(0, 255).c_str());
  if (!name) {
    return false;
  }
  const jboolean started =
      env->CallStaticBooleanMethod(bridge, g_start_async_method, name);
  env->DeleteLocalRef(name);
  if (env->ExceptionCheck()) {
    env->ExceptionDescribe();
    env->ExceptionClear();
    return false;
  }
  __android_log_print(
      ANDROID_LOG_INFO, kLogTag, "async start name=%.*s result=%d",
      static_cast<int>(movie_name.size()), movie_name.data(), started ? 1 : 0);
  return started == JNI_TRUE;
}

} // namespace

bool HostMovieStartAsync(std::string_view movie_name) {
  return StartAsync(movie_name);
}

int HostMoviePollState() {
  JNIEnv *env = GetJniEnv();
  jclass bridge = env ? GetBridgeClass(env) : nullptr;
  if (!env || !bridge || !g_state_method) {
    return -1;
  }
  const jint state = env->CallStaticIntMethod(bridge, g_state_method);
  if (env->ExceptionCheck()) {
    env->ExceptionDescribe();
    env->ExceptionClear();
    return -1;
  }
  return static_cast<int>(state);
}

#if defined(HLEIG_GODOT_STATE_BRIDGE)
void HostMovieFinishSkip() {
  JNIEnv *env = GetJniEnv();
  jclass bridge = env ? GetBridgeClass(env) : nullptr;
  if (bridge && g_finish_skip_method) {
    env->CallStaticVoidMethod(bridge, g_finish_skip_method);
    if (env->ExceptionCheck()) {
      env->ExceptionDescribe();
      env->ExceptionClear();
    }
  }
}
#endif

void* HostMovieJniEnv() {
  return GetJniEnv();
}

void* HostMovieLoadClass(const char* name) {
  if (!name) {
    return nullptr;
  }
  JNIEnv *env = GetJniEnv();
  if (!env || !g_bridge_class_loader) {
    return nullptr;
  }
  jclass loader_class = env->FindClass("java/lang/ClassLoader");
  if (!loader_class) {
    env->ExceptionClear();
    return nullptr;
  }
  jmethodID load_class = env->GetMethodID(
      loader_class, "loadClass", "(Ljava/lang/String;)Ljava/lang/Class;");
  jstring class_name = env->NewStringUTF(name);
  jclass loaded =
      load_class && class_name
          ? static_cast<jclass>(
                env->CallObjectMethod(g_bridge_class_loader, load_class,
                                      class_name))
          : nullptr;
  if (class_name) {
    env->DeleteLocalRef(class_name);
  }
  env->DeleteLocalRef(loader_class);
  if (env->ExceptionCheck()) {
    env->ExceptionClear();
    return nullptr;
  }
  return loaded;
}

#else

bool HostMovieBackendEnabled() { return false; }

bool HostMovieStart(std::string_view) { return false; }

bool HostMovieStartAsync(std::string_view) { return false; }

int HostMoviePollState() { return -1; }

void* HostMovieJniEnv() { return nullptr; }

void* HostMovieLoadClass(const char*) { return nullptr; }

#endif

#include <jni.h>

#include <dlfcn.h>

#include <cstdint>

extern "C" JNIEXPORT jlong JNICALL
Java_com_hleig_xbox360_VirtualXInputView_nativeDpadReadCount(
    JNIEnv*, jclass, jint direction) {
  // VirtualXInputView calls this only on Android's main looper.
  using ReadCounter = uint32_t (*)(uint32_t);
  static ReadCounter read_counter = nullptr;
  if (!read_counter) {
    void* module = dlopen("librexxam.so", RTLD_NOW | RTLD_NOLOAD);
    if (!module) {
      return -1;
    }
    read_counter = reinterpret_cast<ReadCounter>(
        dlsym(module, "rex_xam_android_dpad_read_count"));
    if (!read_counter) {
      dlclose(module);
      return -1;
    }
  }
  return read_counter(static_cast<uint32_t>(direction));
}

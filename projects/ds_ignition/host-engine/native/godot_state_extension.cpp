#include "hleig_host_state.h"

#include <cstring>

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>

namespace {
class HleigAct13Feed final : public godot::RefCounted {
  GDCLASS(HleigAct13Feed, godot::RefCounted)

 public:
  ~HleigAct13Feed() override { detach(); }

  int64_t attach() {
    if (!session_) {
      session_ = hleig_act13_attach();
      revision_ = 0;
    }
    return static_cast<int64_t>(session_);
  }

  void detach() {
    hleig_act13_detach(session_);
    session_ = 0;
  }

  godot::PackedByteArray poll() {
    HleigAct13SceneState event;
    if (!session_ || !hleig_act13_read_scene(revision_, &event) || event.state.session != session_) {
      return {};
    }
    godot::PackedByteArray payload;
    if (payload.resize(event.state.size) != godot::OK) {
      return {};
    }
    std::memcpy(payload.ptrw(), &event, event.state.size);
    revision_ = event.state.revision;
    return payload;
  }

#if defined(HLEIG_HOST_STATE_TEST_SUPPORT)
  bool publish_calibration_frame(const godot::PackedByteArray& packet) const {
    if (session_ && packet.size() == sizeof(HleigAct13SceneState)) {
      HleigAct13SceneState update;
      std::memcpy(&update, packet.ptr(), sizeof(update));
      return update.state.session == session_ && hleig_act13_publish_scene(&update);
    }
    if (session_ && packet.size() == sizeof(HleigAct13BoardState)) {
      HleigAct13BoardState update;
      std::memcpy(&update, packet.ptr(), sizeof(update));
      return update.state.session == session_ && hleig_act13_publish_board(&update);
    }
    HleigAct13State update;
    if (!session_ || packet.size() != sizeof(update)) {
      return false;
    }
    std::memcpy(&update, packet.ptr(), sizeof(update));
    if (update.session != session_) {
      return false;
    }
    return hleig_act13_publish(&update);
  }

  void invalidate_calibration_frame(int32_t reason, bool retire) const {
    hleig_act13_invalidate(session_, static_cast<uint32_t>(reason), retire);
  }
#endif

 protected:
  static void _bind_methods() {
    using namespace godot;
    ClassDB::bind_method(D_METHOD("attach"), &HleigAct13Feed::attach);
    ClassDB::bind_method(D_METHOD("detach"), &HleigAct13Feed::detach);
    ClassDB::bind_method(D_METHOD("poll"), &HleigAct13Feed::poll);
#if defined(HLEIG_HOST_STATE_TEST_SUPPORT)
    ClassDB::bind_method(D_METHOD("publish_calibration_frame", "packet"),
                         &HleigAct13Feed::publish_calibration_frame);
    ClassDB::bind_method(D_METHOD("invalidate_calibration_frame", "reason", "retire"),
                         &HleigAct13Feed::invalidate_calibration_frame);
#endif
  }

 private:
  uint64_t session_ = 0;
  uint64_t revision_ = 0;
};

void InitAct13Extension(godot::ModuleInitializationLevel level) {
  if (level == godot::MODULE_INITIALIZATION_LEVEL_SCENE) {
    godot::ClassDB::register_class<HleigAct13Feed>();
  }
}

void TerminateAct13Extension(godot::ModuleInitializationLevel) {}
}  // namespace

extern "C" GDExtensionBool GDE_EXPORT hleig_act13_extension_init(
    GDExtensionInterfaceGetProcAddress lookup, GDExtensionClassLibraryPtr library,
    GDExtensionInitialization* initialization) {
  godot::GDExtensionBinding::InitObject extension(lookup, library, initialization);
  extension.register_initializer(InitAct13Extension);
  extension.register_terminator(TerminateAct13Extension);
  extension.set_minimum_library_initialization_level(godot::MODULE_INITIALIZATION_LEVEL_SCENE);
  return extension.init();
}

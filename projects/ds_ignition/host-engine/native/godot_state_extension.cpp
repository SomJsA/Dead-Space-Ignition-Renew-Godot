#include "hleig_host_state.h"

#include <bit>
#include <cstring>
#include <limits>

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <cstdio>
#include <filesystem>
#include <string>
#include <thread>
#endif

#if defined(__ANDROID__)
#include <dlfcn.h>
#include "hleig_act13_particle_packet.h"
#endif

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/vector2.hpp>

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
#if defined(_WIN32)
    stop_hosted_title();
    if (hosted_title_) {
      FreeLibrary(hosted_title_);
      hosted_title_ = nullptr;
      hosted_phase_ = nullptr;
      hosted_stop_ = nullptr;
      hosted_buttons_ = nullptr;
    }
#endif
    hleig_act13_detach(session_);
    session_ = 0;
#if defined(__ANDROID__)
    if (null_gpu_) {
      dlclose(null_gpu_);
      null_gpu_ = nullptr;
      read_scan_phases_ = nullptr;
      read_mirror_phases_ = nullptr;
      read_beam_flares_ = nullptr;
      read_components_ = nullptr;
      read_particles_ = nullptr;
      read_components_at_ = nullptr;
      read_particle_exchange_ = nullptr;
    }
#endif
  }

  godot::PackedByteArray poll() {
    HleigAct13SceneState event;
    if (!session_ || !hleig_act13_read_scene(revision_, &event) || event.state.session != session_) {
      return {};
    }
    auto payload = pack_scene(event);
    if (payload.is_empty()) return {};
    revision_ = event.state.revision;
    return payload;
  }

  godot::PackedByteArray match_camera(uint32_t generation, uint32_t first_update,
                                     uint32_t last_update,
                                     const godot::PackedByteArray& source) const {
    HleigAct13Camera camera;
    if (!session_ || source.size() != sizeof(camera)) return {};
    std::memcpy(&camera, source.ptr(), sizeof(camera));
    HleigAct13SceneState event;
    if (!hleig_act13_match_camera(session_, generation, first_update, last_update, &camera, &event)) {
      return {};
    }
    return pack_scene(event);
  }

  godot::PackedByteArray read_update(uint32_t generation, uint32_t update) const {
    HleigAct13SceneState event;
    if (!hleig_act13_read_update(session_, generation, update, &event)) return {};
    return pack_scene(event);
  }

  bool board_preparation_requested() const {
    return hleig_act13_board_preparation_requested(session_) != 0;
  }

#if defined(_WIN32)
  bool start_hosted_title(const godot::String& library, const godot::String& game,
                          const godot::String& user, const godot::String& cache,
                          bool installed_title) {
    if (!session_ || hosted_title_ || game.is_empty() || user.is_empty() || cache.is_empty()) {
      return false;
    }
    const auto wide = library.utf16();
    std::filesystem::path path(std::u16string(wide.get_data(), wide.length()));
    if (!path.is_absolute()) return false;
    path.make_preferred();
    HMODULE module = LoadLibraryExW(path.c_str(), nullptr,
                                   LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
    if (!module) {
      std::fprintf(stderr, "HLEIG-HOSTED cannot load Windows runtime: error=%lu\n", GetLastError());
      return false;
    }
    const auto run = reinterpret_cast<int (*)(const char*, const char*, const char*, int)>(
        GetProcAddress(module, "hleig_hosted_title_run"));
    const auto phase = reinterpret_cast<decltype(hosted_phase_)>(
        GetProcAddress(module, "hleig_hosted_title_phase"));
    const auto stop = reinterpret_cast<decltype(hosted_stop_)>(
        GetProcAddress(module, "hleig_hosted_title_stop"));
    const auto buttons = reinterpret_cast<decltype(hosted_buttons_)>(
        GetProcAddress(module, "hleig_hosted_title_set_buttons"));
    if (!run || !phase || !stop || !buttons || phase() != 0) {
      FreeLibrary(module);
      return false;
    }
    try {
      hosted_worker_ = std::thread([this, run, game = std::string(game.utf8().get_data()),
                                    user = std::string(user.utf8().get_data()),
                                    cache = std::string(cache.utf8().get_data()), installed_title] {
        hosted_result_ = run(game.c_str(), user.c_str(), cache.c_str(), installed_title);
      });
    } catch (const std::system_error&) {
      FreeLibrary(module);
      return false;
    }
    hosted_title_ = module;
    hosted_phase_ = phase;
    hosted_stop_ = stop;
    hosted_buttons_ = buttons;
    return true;
  }

  int hosted_title_phase() const { return hosted_phase_ ? hosted_phase_() : 0; }

  void set_hosted_title_buttons(uint32_t buttons) const {
    if (hosted_buttons_) hosted_buttons_(buttons);
  }

  int stop_hosted_title() {
    if (hosted_worker_.joinable()) {
      hosted_stop_();
      hosted_worker_.join();
    }
    return hosted_result_;
  }
#endif

  godot::Vector2 cabinet_scan_phases() {
#if defined(__ANDROID__)
    resolve_null_hooks();
    if (session_ && read_scan_phases_) {
      const uint64_t packed = read_scan_phases_();
      return {std::bit_cast<float>(static_cast<uint32_t>(packed)),
              std::bit_cast<float>(static_cast<uint32_t>(packed >> 32))};
    }
#endif
    const float absent = std::numeric_limits<float>::infinity();
    return {absent, absent};
  }

  godot::PackedFloat32Array mirror_scan_phases() {
#if defined(__ANDROID__)
    resolve_null_hooks();
    godot::PackedFloat32Array phases;
    if (session_ && read_mirror_phases_ && phases.resize(80) == godot::OK &&
        read_mirror_phases_(phases.ptrw(), 80)) {
      return phases;
    }
#endif
    return {};
  }

  godot::PackedFloat32Array beam_flares() {
#if defined(__ANDROID__)
    resolve_null_hooks();
    godot::PackedFloat32Array matrices;
    constexpr uint32_t kSamples = 2 * 16;
    if (session_ && read_beam_flares_ && matrices.resize(kSamples) == godot::OK &&
        read_beam_flares_(matrices.ptrw(), kSamples)) {
      return matrices;
    }
#endif
    return {};
  }

  godot::PackedByteArray component_draws(int64_t after) {
#if defined(__ANDROID__)
    resolve_null_hooks();
    constexpr uint32_t kMaxComponentBytes = 16 + 256 * 412;
    return read_gpu_packet(read_components_, after, 16, kMaxComponentBytes);
#else
    (void)after;
    return {};
#endif
  }

  godot::PackedByteArray particle_draws(int64_t after) {
#if defined(__ANDROID__)
    resolve_null_hooks();
    return read_gpu_packet(read_particles_, after, sizeof(hleig::particles::PacketHeader),
                           hleig::particles::kMaxPacketBytes);
#else
    (void)after;
    return {};
#endif
  }

  godot::PackedByteArray component_draws_at(int64_t revision) {
#if defined(__ANDROID__)
    resolve_null_hooks();
    constexpr uint32_t kMaxComponentBytes = 16 + 256 * 412;
    return read_gpu_packet(read_components_at_, revision, 16, kMaxComponentBytes);
#else
    (void)revision;
    return {};
#endif
  }

  godot::PackedByteArray particle_exchange(int64_t after) {
#if defined(__ANDROID__)
    resolve_null_hooks();
    if (read_components_at_ && read_particle_exchange_) {
      return read_gpu_packet(read_particle_exchange_, after, sizeof(hleig::particles::PacketHeader),
                             hleig::particles::kMaxCoherentPacketBytes);
    }
#endif
    return particle_draws(after);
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
    ClassDB::bind_method(D_METHOD("match_camera", "generation", "first_update", "last_update", "camera"),
                         &HleigAct13Feed::match_camera);
    ClassDB::bind_method(D_METHOD("read_update", "generation", "update"), &HleigAct13Feed::read_update);
    ClassDB::bind_method(D_METHOD("board_preparation_requested"), &HleigAct13Feed::board_preparation_requested);
#if defined(_WIN32)
    ClassDB::bind_method(D_METHOD("start_hosted_title", "library", "game", "user", "cache", "installed_title"),
                         &HleigAct13Feed::start_hosted_title);
    ClassDB::bind_method(D_METHOD("hosted_title_phase"), &HleigAct13Feed::hosted_title_phase);
    ClassDB::bind_method(D_METHOD("set_hosted_title_buttons", "buttons"), &HleigAct13Feed::set_hosted_title_buttons);
    ClassDB::bind_method(D_METHOD("stop_hosted_title"), &HleigAct13Feed::stop_hosted_title);
#endif
    ClassDB::bind_method(D_METHOD("cabinet_scan_phases"), &HleigAct13Feed::cabinet_scan_phases);
    ClassDB::bind_method(D_METHOD("mirror_scan_phases"), &HleigAct13Feed::mirror_scan_phases);
    ClassDB::bind_method(D_METHOD("beam_flares"), &HleigAct13Feed::beam_flares);
    ClassDB::bind_method(D_METHOD("component_draws", "after"), &HleigAct13Feed::component_draws);
    ClassDB::bind_method(D_METHOD("particle_draws", "after"), &HleigAct13Feed::particle_draws);
    ClassDB::bind_method(D_METHOD("component_draws_at", "revision"), &HleigAct13Feed::component_draws_at);
    ClassDB::bind_method(D_METHOD("particle_exchange", "after"), &HleigAct13Feed::particle_exchange);
#if defined(HLEIG_HOST_STATE_TEST_SUPPORT)
    ClassDB::bind_method(D_METHOD("publish_calibration_frame", "packet"),
                         &HleigAct13Feed::publish_calibration_frame);
    ClassDB::bind_method(D_METHOD("invalidate_calibration_frame", "reason", "retire"),
                         &HleigAct13Feed::invalidate_calibration_frame);
#endif
  }

 private:
  static godot::PackedByteArray pack_scene(const HleigAct13SceneState& event) {
    godot::PackedByteArray payload;
    if (payload.resize(event.state.size) == godot::OK) {
      std::memcpy(payload.ptrw(), &event, event.state.size);
    }
    return payload;
  }

  uint64_t session_ = 0;
  uint64_t revision_ = 0;
#if defined(_WIN32)
  HMODULE hosted_title_ = nullptr;
  int (*hosted_phase_)() = nullptr;
  void (*hosted_stop_)() = nullptr;
  void (*hosted_buttons_)(uint32_t) = nullptr;
  std::thread hosted_worker_;
  int hosted_result_ = -1;
#endif
#if defined(__ANDROID__)
  using DrawReader = uint32_t (*)(uint64_t, void*, uint32_t);

  godot::PackedByteArray read_gpu_packet(DrawReader reader, int64_t after, uint32_t minimum,
                                        uint32_t maximum) const {
    if (!session_ || !reader || after < 0) return {};
    const auto revision = static_cast<uint64_t>(after);
    const uint32_t size = reader(revision, nullptr, 0);
    godot::PackedByteArray packet;
    if (size < minimum || size > maximum || packet.resize(size) != godot::OK) return {};
    // A swap may publish between these calls. Return only data copied by the producer.
    const uint32_t copied = reader(revision, packet.ptrw(), size);
    if (copied >= minimum && copied <= size && packet.resize(copied) == godot::OK) return packet;
    return {};
  }

  void resolve_null_hooks() {
    if (!session_ || null_gpu_) return;
    null_gpu_ = dlopen("librexgpu-xenos-null.so", RTLD_NOW | RTLD_NOLOAD);
    if (!null_gpu_) return;
    read_scan_phases_ = reinterpret_cast<uint64_t (*)()>(dlsym(null_gpu_, "hleig_act13_read_cabinet_phases"));
    read_mirror_phases_ = reinterpret_cast<bool (*)(float*, uint32_t)>(
        dlsym(null_gpu_, "hleig_act13_read_mirror_scan_phases"));
    read_beam_flares_ = reinterpret_cast<bool (*)(float*, uint32_t)>(
        dlsym(null_gpu_, "hleig_act13_read_beam_flares"));
    read_components_ = reinterpret_cast<DrawReader>(
        dlsym(null_gpu_, "hleig_read_hardware_crack_components"));
    read_particles_ = reinterpret_cast<DrawReader>(
        dlsym(null_gpu_, "hleig_read_hardware_crack_particles"));
    read_components_at_ = reinterpret_cast<DrawReader>(
        dlsym(null_gpu_, "hleig_read_hardware_crack_components_at"));
    read_particle_exchange_ = reinterpret_cast<DrawReader>(
        dlsym(null_gpu_, "hleig_read_hardware_crack_particles_v3"));
  }

  void* null_gpu_ = nullptr;
  uint64_t (*read_scan_phases_)() = nullptr;
  bool (*read_mirror_phases_)(float*, uint32_t) = nullptr;
  bool (*read_beam_flares_)(float*, uint32_t) = nullptr;
  DrawReader read_components_ = nullptr;
  DrawReader read_particles_ = nullptr;
  DrawReader read_components_at_ = nullptr;
  DrawReader read_particle_exchange_ = nullptr;
#endif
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

#include "hleig_host_state.h"
#include "system_override_godot_feed.h"
#include "trace_route_godot_extension.h"
#if defined(HLEIG_PORTABLE_HOSTED_TITLE)
#include "portable_hosted_title.h"
#if !defined(HLEIG_IOS_AOT) || defined(HLEIG_IOS_STATIC_CAMPAIGN_OBSERVERS)
#include "portable_gpu_module.h"
#define HLEIG_PORTABLE_CAMPAIGN_DRAWS 1
#endif
#endif

#include <bit>
#include <cstring>
#include <limits>
#include <optional>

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
#include "hleig_hosted_room.h"
#include "windows_campaign_capture.h"
#endif

#if defined(__ANDROID__)
#include <dlfcn.h>
#endif

#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
#include "hleig_campaign_frontend.h"
#include "hleig_frontend_draws.h"
#include "hleig_act13_cover_pose.h"
#include "hleig_act13_intro_draws.h"
#endif

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_float32_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <godot_cpp/variant/vector2i.hpp>

namespace {
#if defined(_WIN32) || defined(HLEIG_PORTABLE_HOSTED_TITLE)
godot::Dictionary describe_room_hud(const HleigWindowsRoomHud& hud) {
  godot::Dictionary result;
  result["connection"] = hud.connection;
  result["pause_phase"] = hud.pause_phase;
  result["pause_frame"] = hud.pause_frame;
  result["remaining_ms"] = hud.remaining_ms;
  result["rtt_us"] = hud.rtt_us;
  return result;
}
#endif

class HleigAct13Feed final : public godot::RefCounted {
  GDCLASS(HleigAct13Feed, godot::RefCounted)

 public:
  ~HleigAct13Feed() override { detach(); }

  int64_t attach() {
    if (!session_) {
      session_ = hleig_act13_attach();
      revision_ = 0;
      hardware_revision_ = 0;
    }
    return static_cast<int64_t>(session_);
  }

  bool renew_campaign_feed() {
    hleig_act13_detach(session_);
    session_ = 0;
    return attach() != 0;
  }

#if defined(_WIN32)
  bool queue_story_reload(bool ending) {
    if (!hosted_title_) return false;
    const auto queue = reinterpret_cast<int (*)(int)>(
        GetProcAddress(hosted_title_, "hleig_hosted_title_queue_story_reload"));
    return queue && queue(ending ? 1 : 0) != 0;
  }
#endif

  void detach() {
#if defined(HLEIG_PORTABLE_HOSTED_TITLE)
    portable_title_.Stop();
#endif
#if defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
    release_portable_gpu();
#endif
#if defined(_WIN32)
    stop_hosted_title();
    if (hosted_title_) {
      FreeLibrary(hosted_title_);
      hosted_title_ = nullptr;
      hosted_phase_ = nullptr;
      hosted_stop_ = nullptr;
      hosted_buttons_ = nullptr;
      hosted_hud_ = nullptr;
      hosted_mp1_state_ = nullptr;
      hosted_mp1_visual_state_ = nullptr;
      hosted_left_stick_ = nullptr;
    }
    if (hosted_sdl_) {
      FreeLibrary(hosted_sdl_);
      hosted_sdl_ = nullptr;
    }
#endif
    hleig_act13_detach(session_);
    session_ = 0;
#if defined(__ANDROID__)
    if (android_title_) {
      dlclose(android_title_);
      android_title_ = nullptr;
    }
    if (null_gpu_) {
      dlclose(null_gpu_);
      null_gpu_ = nullptr;
      read_scan_phases_ = nullptr;
      read_mirror_phases_ = nullptr;
      read_beam_flares_ = nullptr;
      read_components_ = nullptr;
      read_particles_ = nullptr;
      read_components_at_ = nullptr;
      read_component_bundle_at_ = nullptr;
      read_particle_exchange_ = nullptr;
      read_board_camera_ = nullptr;
      read_cover_ = nullptr;
      read_board_mixed_at_ = nullptr;
      read_board_opaque_at_ = nullptr;
      read_mp1_hmd_ = nullptr;
      read_mp1_fixed_pose_ = nullptr;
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

  godot::PackedByteArray poll_hardware_crack() {
    HleigHardwareCrackScene event;
    if (!session_ || !hleig_hwcr_read_scene_full(session_, hardware_revision_, &event)) return {};
    auto payload = pack_hardware_crack(event);
    if (payload.is_empty()) return {};
    hardware_revision_ = event.revision;
    return payload;
  }

  godot::PackedByteArray read_hardware_crack_update(uint32_t generation, uint32_t update) const {
    HleigHardwareCrackScene event;
    return session_ && hleig_hwcr_read_update_full(session_, generation, update, &event)
        ? pack_hardware_crack(event) : godot::PackedByteArray{};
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

#if defined(HLEIG_PORTABLE_HOSTED_TITLE)
  godot::String portable_start_hosted_title(const godot::String& library, const godot::String& game,
                                        const godot::String& user, const godot::String& cache) {
    if (!session_) return "Attach the game state feed before starting the backend";
    const auto error = portable_title_.Start(library.utf8().get_data(), game.utf8().get_data(),
                                          user.utf8().get_data(), cache.utf8().get_data());
    return godot::String::utf8(error.c_str());
  }

  int portable_hosted_title_phase() const { return portable_title_.Phase(); }
  int portable_stop_hosted_title() {
    const int result = portable_title_.Stop();
#if defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
    release_portable_gpu();
#endif
    return result;
  }

  bool portable_set_campaign_pad(uint16_t buttons, int16_t x, int16_t y, uint8_t rt, uint8_t lt) {
    return portable_title_.SetPad(buttons, x, y, rt, lt);
  }

  bool portable_campaign_skip(const godot::String& course) {
    return portable_title_.SkipPuzzle(course.utf8().get_data());
  }

  godot::Dictionary portable_room_hud() const {
    HleigWindowsRoomHud hud{};
    return portable_title_.ReadRoomHud(&hud) ? describe_room_hud(hud) : godot::Dictionary{};
  }

  bool portable_campaign_draws_available() {
#if defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
    if (portable_title_.Phase() == 2 && portable_gpu_.Attach()) {
      const auto check = portable_gpu_.Find<bool (*)()>("hleig_portable_campaign_draws_available");
      return check && check();
    }
#endif
    return false;
  }
#endif

#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_HOSTED_TITLE)
  godot::Array hosted_campaign_frontend() {
    godot::Array result;
#if defined(__ANDROID__)
    const auto reader = android_title_symbol<HleigReadCampaignFrontend>("hleig_hosted_campaign_read_frontend");
#elif defined(HLEIG_PORTABLE_HOSTED_TITLE)
    const auto reader = portable_title_.Reader();
#else
    const auto reader = hosted_title_phase() == 2 ? hosted_frontend_ : nullptr;
#endif
    if (!reader) return result;
    HleigCampaignFrontendScript entries[kHleigCampaignFrontendCapacity]{};
    const auto count = reader(entries, kHleigCampaignFrontendCapacity);
    if (count > kHleigCampaignFrontendCapacity) return result;
    for (size_t i = 0; i < count; ++i) {
      godot::Dictionary entry;
      entry["script"] = godot::String(entries[i].name);
      entry["instruction"] = entries[i].instruction;
      entry["local_selection"] = entries[i].local_selection;
      result.push_back(entry);
    }
    return result;
  }
#endif

#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
  godot::PackedByteArray hosted_frontend_draws(uint32_t after) {
#if defined(__ANDROID__)
    resolve_null_hooks();
    const auto read = null_gpu_ ? reinterpret_cast<HleigReadFrontendDraws>(
        dlsym(null_gpu_, "hleig_null_frontend_draws")) : nullptr;
#elif defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
    if (!portable_campaign_draws_available()) return {};
    const auto read = portable_gpu_.Find<HleigReadFrontendDraws>("hleig_null_frontend_draws");
#else
    const auto module = GetModuleHandleW(L"rexgpu-xenos-null.dll");
    const auto read = module ? reinterpret_cast<HleigReadFrontendDraws>(
        GetProcAddress(module, "hleig_null_frontend_draws")) : nullptr;
#endif
    if (!read) return {};
    const uint32_t bytes = read(after, nullptr, 0);
    godot::PackedByteArray result;
    if (bytes < sizeof(HleigFrontendDrawHeader) || bytes > kHleigFrontendDrawMaximum ||
        result.resize(bytes) != godot::OK || read(after, result.ptrw(), bytes) != bytes) return {};
    return result;
  }

  godot::Dictionary hosted_frontend_atlas(uint32_t id) {
#if defined(__ANDROID__)
    resolve_null_hooks();
    const auto read = null_gpu_ ? reinterpret_cast<HleigReadFrontendAtlas>(
        dlsym(null_gpu_, "hleig_null_frontend_atlas")) : nullptr;
#elif defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
    if (!portable_campaign_draws_available()) return {};
    const auto read = portable_gpu_.Find<HleigReadFrontendAtlas>("hleig_null_frontend_atlas");
#else
    const auto module = GetModuleHandleW(L"rexgpu-xenos-null.dll");
    const auto read = module ? reinterpret_cast<HleigReadFrontendAtlas>(
        GetProcAddress(module, "hleig_null_frontend_atlas")) : nullptr;
#endif
    if (!read) return {};
    HleigFrontendAtlasInfo info{};
    const uint32_t bytes = read(id, &info, nullptr, 0);
    godot::PackedByteArray blocks;
    if (bytes == 0 || bytes > kHleigFrontendAtlasMaximum || blocks.resize(bytes) != godot::OK ||
        read(id, nullptr, blocks.ptrw(), bytes) != bytes) return {};
    godot::Dictionary result;
    result["format"] = info.format;
    result["width"] = info.width;
    result["height"] = info.height;
    result["blocks"] = blocks;
    return result;
  }
#endif

#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_HOSTED_TITLE)
  godot::Dictionary hosted_campaign_movie() {
    HleigCampaignMovie movie{};
#if defined(__ANDROID__)
    const auto reader = android_title_symbol<HleigReadCampaignMovie>("hleig_hosted_campaign_read_movie");
#elif defined(HLEIG_PORTABLE_HOSTED_TITLE)
    const auto reader = portable_title_.MovieReader();
#else
    const auto reader = hosted_movie_;
#endif
    if (!reader || !reader(&movie)) return {};
    godot::Dictionary result;
    result["name"] = godot::String(movie.name);
    result["sequence"] = movie.sequence;
    result["milliseconds"] = movie.milliseconds;
    return result;
  }

#endif

#if defined(_WIN32)
  struct WindowsRoom {
    std::string origin, token, room, key;
    uint32_t round, seat;
  };

  bool start_hosted_title(const godot::String& library, const godot::String& game,
                          const godot::String& user, const godot::String& cache,
                          bool installed_title) {
    return start_windows_runtime(library, game, user, cache, installed_title, std::nullopt);
  }

  bool start_hosted_campaign(const godot::String& library, const godot::String& game,
                             const godot::String& user, const godot::String& cache,
                             int64_t window) {
    DWORD owner = 0;
    GetWindowThreadProcessId(reinterpret_cast<HWND>(window), &owner);
    return owner == GetCurrentProcessId() &&
        start_windows_runtime(library, game, user, cache, true, std::nullopt, window);
  }

  godot::Dictionary hosted_campaign_frame() {
    if (!hosted_surface_) return {};
    if (const auto surface = hosted_surface_()) campaign_capture_.Start(surface);
    auto frame = campaign_capture_.TakeFrame();
    if (frame.rgba.empty()) return {};
    godot::PackedByteArray rgba;
    if (rgba.resize(frame.rgba.size()) != godot::OK) return {};
    std::memcpy(rgba.ptrw(), frame.rgba.data(), frame.rgba.size());
    godot::Dictionary result;
    result["width"] = frame.width;
    result["height"] = frame.height;
    result["rgba"] = rgba;
    return result;
  }

  godot::Dictionary hosted_pad_vibration() const {
    uint32_t seq = 0;
    uint16_t left = 0, right = 0;
    if (!hosted_vibration_ || !hosted_vibration_(&seq, &left, &right)) return {};
    godot::Dictionary state;
    state["seq"] = int64_t(seq);
    state["left"] = int64_t(left);
    state["right"] = int64_t(right);
    return state;
  }

  bool set_hosted_campaign_pad_v1(uint16_t buttons, int16_t x, int16_t y,
                                  uint8_t right, uint8_t left) const {
    if (hosted_full_pad_v1_) return hosted_full_pad_v1_(buttons, x, y, right, left);
    return set_hosted_campaign_pad(buttons, x, y, right);
  }

  bool set_hosted_campaign_pad(uint16_t buttons, int16_t x, int16_t y, uint8_t trigger) const {
    return hosted_full_pad_ && hosted_full_pad_(buttons, x, y, trigger);
  }

  bool start_hosted_room(const godot::String& library, const godot::String& game,
                         const godot::String& user, const godot::String& cache,
                         const godot::Dictionary& ticket) {
    const int64_t round = ticket.get("round", 0);
    const int64_t seat = ticket.get("seat", 0);
    if (round < 1 || round > 0x7fffffff || (seat != 1 && seat != 2)) return false;
    const auto text = [&ticket](const char* name) {
      const godot::String value = ticket.get(name, godot::String());
      return std::string(value.utf8().get_data());
    };
    return start_windows_runtime(library, game, user, cache, true,
        WindowsRoom{text("origin"), text("token"), text("room"), text("key"),
                    static_cast<uint32_t>(round), static_cast<uint32_t>(seat)});
  }

  godot::Dictionary hosted_room_hud() const {
    HleigWindowsRoomHud hud{};
    if (!hosted_hud_ || !hosted_hud_(&hud)) return {};
    return describe_room_hud(hud);
  }

  bool start_windows_runtime(const godot::String& library, const godot::String& game,
                             const godot::String& user, const godot::String& cache,
                             bool installed_title, std::optional<WindowsRoom> ticket,
                             uintptr_t campaign_window = 0) {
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
    const auto run_campaign = reinterpret_cast<int (*)(const char*, const char*, const char*, uintptr_t)>(
        GetProcAddress(module, "hleig_hosted_campaign_run"));
    const auto phase = reinterpret_cast<decltype(hosted_phase_)>(
        GetProcAddress(module, "hleig_hosted_title_phase"));
    const auto stop = reinterpret_cast<decltype(hosted_stop_)>(
        GetProcAddress(module, "hleig_hosted_title_stop"));
    const auto buttons = reinterpret_cast<decltype(hosted_buttons_)>(
        GetProcAddress(module, "hleig_hosted_title_set_buttons"));
    const auto left_stick = reinterpret_cast<decltype(hosted_left_stick_)>(
        GetProcAddress(module, "hleig_hosted_title_set_left_stick"));
    const auto run_room = reinterpret_cast<HleigRunWindowsRoom>(
        GetProcAddress(module, "hleig_hosted_title_run_room"));
    const auto hud = reinterpret_cast<HleigReadWindowsRoomHud>(
        GetProcAddress(module, "hleig_hosted_room_read_hud"));
    const auto mp1_state = reinterpret_cast<HleigReadMp1RoomStateV1>(
        GetProcAddress(module, "hleig_hosted_room_read_mp1_state_v1"));
    const auto mp1_visual_state = reinterpret_cast<HleigReadMp1RoomVisualStateV1>(
        GetProcAddress(module, "hleig_hosted_room_read_mp1_visual_state_v1"));
    const auto surface = reinterpret_cast<decltype(hosted_surface_)>(
        GetProcAddress(module, "hleig_hosted_campaign_surface"));
    const auto full_pad = reinterpret_cast<decltype(hosted_full_pad_)>(
        GetProcAddress(module, "hleig_hosted_title_set_system_override_pad"));
    if (!run || !phase || !stop || !buttons || phase() != 0 || (ticket && (!run_room || !hud)) ||
        (campaign_window && (!run_campaign || !surface || !full_pad))) {
      FreeLibrary(module);
      return false;
    }
    HMODULE sdl = nullptr;
    const bool campaign_audio = GetEnvironmentVariableW(L"HLEIG_WINDOWS_CPU_CAMPAIGN", nullptr, 0) != 0;
    if (campaign_window || campaign_audio) {
      const auto sdl_path = path.parent_path() / L"SDL3.dll";
      sdl = LoadLibraryExW(sdl_path.c_str(), nullptr,
                          LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
      if (!sdl) {
        std::fprintf(stderr, "HLEIG-HOSTED cannot load SDL3: error=%lu\n", GetLastError());
        FreeLibrary(module);
        return false;
      }
    }
    try {
      hosted_worker_ = std::thread([this, run, run_room, run_campaign, campaign_window, ticket = std::move(ticket),
                                    game = std::string(game.utf8().get_data()),
                                    user = std::string(user.utf8().get_data()),
                                    cache = std::string(cache.utf8().get_data()), installed_title] {
        if (ticket) {
          const HleigWindowsRoomTicket request{ticket->origin.c_str(), ticket->token.c_str(),
              ticket->room.c_str(), ticket->key.c_str(), ticket->round, ticket->seat};
          hosted_result_ = run_room(game.c_str(), user.c_str(), cache.c_str(), &request);
        } else if (campaign_window) {
          hosted_result_ = run_campaign(game.c_str(), user.c_str(), cache.c_str(), campaign_window);
        } else {
          hosted_result_ = run(game.c_str(), user.c_str(), cache.c_str(), installed_title);
        }
      });
    } catch (const std::system_error&) {
      if (sdl) FreeLibrary(sdl);
      FreeLibrary(module);
      return false;
    }
    hosted_title_ = module;
    hosted_sdl_ = sdl;
    hosted_phase_ = phase;
    hosted_stop_ = stop;
    hosted_buttons_ = buttons;
    hosted_hud_ = hud;
    hosted_mp1_state_ = mp1_state;
    hosted_mp1_visual_state_ = mp1_visual_state;
    hosted_left_stick_ = left_stick;
    hosted_surface_ = campaign_window ? surface : nullptr;
    hosted_full_pad_ = full_pad;
    hosted_full_pad_v1_ = reinterpret_cast<decltype(hosted_full_pad_v1_)>(
        GetProcAddress(module, "hleig_hosted_title_set_campaign_pad_v1"));
    hosted_vibration_ = reinterpret_cast<decltype(hosted_vibration_)>(
        GetProcAddress(module, "hleig_hosted_pad_vibration_v1"));
    hosted_frontend_ = reinterpret_cast<HleigReadCampaignFrontend>(
        GetProcAddress(module, "hleig_hosted_campaign_read_frontend"));
    hosted_skip_ = reinterpret_cast<decltype(hosted_skip_)>(
        GetProcAddress(module, "hleig_hosted_campaign_skip"));
    hosted_movie_ = reinterpret_cast<HleigReadCampaignMovie>(
        GetProcAddress(module, "hleig_hosted_campaign_read_movie"));
    return true;
  }

  int hosted_title_phase() const { return hosted_phase_ ? hosted_phase_() : 0; }

  bool hosted_campaign_skip(const godot::String& course, bool request) const {
    return hosted_skip_ && !course.is_empty() && hosted_skip_(course.utf8().get_data(), request);
  }

  void set_hosted_title_buttons(uint32_t buttons) const {
    if (hosted_buttons_) hosted_buttons_(buttons);
  }

  bool set_hosted_title_left_stick(int32_t x, int32_t y) const {
    if (!hosted_left_stick_ || hosted_title_phase() != 2) return false;
    hosted_left_stick_(x, y);
    return true;
  }

  int stop_hosted_title() {
    campaign_capture_.Stop();
    hosted_surface_ = nullptr;
    hosted_full_pad_ = nullptr;
    hosted_full_pad_v1_ = nullptr;
    hosted_vibration_ = nullptr;
    hosted_frontend_ = nullptr;
    hosted_movie_ = nullptr;
    hosted_skip_ = nullptr;
    if (hosted_worker_.joinable()) {
      hosted_stop_();
      hosted_worker_.join();
    }
    release_windows_null_hooks();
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
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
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
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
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

  godot::Dictionary mp1_room_state() const {
#if defined(_WIN32) || defined(HLEIG_PORTABLE_HOSTED_TITLE)
    HleigMp1RoomVisualStateV1 visual{};
#if defined(_WIN32)
    const bool has_visual = hosted_mp1_visual_state_ && hosted_mp1_visual_state_(&visual);
    if (!has_visual && (!hosted_mp1_state_ || !hosted_mp1_state_(&visual.room))) return {};
#else
    const bool has_visual = portable_title_.ReadMp1RoomVisualState(&visual);
    if (!has_visual && !portable_title_.ReadMp1RoomState(&visual.room)) return {};
#endif
    const auto& state = visual.room;
    godot::Array tools, cursors;
    for (unsigned seat = 0; seat < 2; ++seat) {
      godot::Array counts;
      for (auto count : state.tool_counts[seat]) counts.append(count);
      tools.append(counts);
      cursors.append(godot::Vector2i(state.cursor_columns[seat], state.cursor_rows[seat]));
    }
    godot::Dictionary result;
    result["frame"] = state.frame;
    result["local_seat"] = state.local_seat;
    result["active_seat"] = state.active_seat;
    result["tool_counts"] = tools;
    result["cursors"] = cursors;
    if (has_visual) {
      godot::PackedInt32Array angles;
      if (angles.resize(static_cast<int64_t>(visual.mirror_angles.size())) == godot::OK) {
        auto* out = angles.ptrw();
        for (const auto angle : visual.mirror_angles) *out++ = std::bit_cast<int32_t>(angle);
        result["mirror_angles"] = angles;
      }
    }
    return result;
#else
    return {};
#endif
  }

  godot::PackedByteArray mp1_hmd(int64_t after) {
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
    resolve_null_hooks();
    return read_gpu_packet(read_mp1_hmd_, after, 116, 256 * 1024);
#else
    (void)after;
    return {};
#endif
  }

  godot::PackedByteArray mp1_fixed_reflector_pose(int64_t after) {
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
    resolve_null_hooks();
    constexpr uint32_t kFixedPosePacketBytes = 16 + 4 * 12;
    return read_gpu_packet(read_mp1_fixed_pose_, after, kFixedPosePacketBytes, kFixedPosePacketBytes);
#else
    (void)after;
    return {};
#endif
  }

  godot::PackedByteArray component_draws(int64_t after) {
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
    resolve_null_hooks();
    constexpr uint32_t kMaxComponentBytes = 16 + 256 * 412;
    return read_gpu_packet(read_components_, after, 16, kMaxComponentBytes);
#else
    (void)after;
    return {};
#endif
  }

  godot::PackedByteArray particle_draws(int64_t after) {
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
    resolve_null_hooks();
    return read_gpu_packet(read_particles_, after, sizeof(hleig::particles::PacketHeader),
                           hleig::particles::kMaxPacketBytes);
#else
    (void)after;
    return {};
#endif
  }

  godot::PackedByteArray component_draws_at(int64_t revision) {
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
    resolve_null_hooks();
    constexpr uint32_t kMaxComponentBytes = 16 + 256 * 412;
    return read_gpu_packet(read_components_at_, revision, 16, kMaxComponentBytes);
#else
    (void)revision;
    return {};
#endif
  }

  godot::PackedByteArray component_bundle_at(int64_t revision) {
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
    constexpr uint32_t kHeaderBytes = 16;
    constexpr uint32_t kMinBundleBytes = 3 * kHeaderBytes;
    constexpr uint32_t kMaxBundleBytes = kMinBundleBytes + 256 * 412 + 128 * 408;
    if (revision <= 0) return {};
    resolve_null_hooks();
    return read_gpu_packet(read_component_bundle_at_, revision, kMinBundleBytes, kMaxBundleBytes);
#else
    (void)revision;
    return {};
#endif
  }

  godot::PackedByteArray board_component_camera(int64_t after) {
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
    resolve_null_hooks();
    constexpr auto bytes = sizeof(hleig::board_camera::Packet);
    return read_gpu_packet(read_board_camera_, after, hleig::board_camera::kLegacyPacketBytes, bytes);
#else
    (void)after;
    return {};
#endif
  }

  bool board_cover_supported() {
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
    resolve_null_hooks();
    return session_ && read_cover_;
#else
    return false;
#endif
  }

  godot::PackedByteArray board_cover_at(int64_t revision, bool fallback) {
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
    if (revision <= 0) return {};
    resolve_null_hooks();
    constexpr auto bytes = sizeof(hleig::cover_pose::Packet);
    return read_gpu_packet(read_cover_, revision, bytes, bytes, fallback ? hleig::cover_pose::kBoardCameraKey : 0);
#else
    (void)revision;
    (void)fallback;
    return {};
#endif
  }

  godot::PackedByteArray board_cover_graphics_after(int64_t after) {
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
    if (after < 0 || static_cast<uint64_t>(after) >= hleig::cover_pose::kGraphicsKey) return {};
    resolve_null_hooks();
    constexpr auto bytes = sizeof(hleig::cover_pose::GraphicsPacket);
    return read_gpu_packet(read_cover_, after, hleig::cover_pose::kGraphicsV2Bytes, bytes,
                           hleig::cover_pose::kGraphicsKey);
#else
    (void)after;
    return {};
#endif
  }

  godot::PackedByteArray board_intro_draws_at(int64_t revision) {
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
    if (revision <= 0 || static_cast<uint64_t>(revision) >= hleig::intro_draws::kReadKey) return {};
    resolve_null_hooks();
    return read_gpu_packet(read_cover_, revision, sizeof(hleig::intro_draws::Header),
                           hleig::intro_draws::kMaxBytes, hleig::intro_draws::kReadKey);
#else
    (void)revision;
    return {};
#endif
  }

  godot::PackedByteArray board_mixed_at(int64_t revision) {
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
    resolve_null_hooks();
    return read_board_effect(read_board_mixed_at_, revision);
#else
    (void)revision;
    return {};
#endif
  }

  godot::PackedByteArray board_opaque_at(int64_t revision) {
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
    resolve_null_hooks();
    return read_board_effect(read_board_opaque_at_, revision);
#else
    (void)revision;
    return {};
#endif
  }

  godot::PackedByteArray particle_exchange(int64_t after) {
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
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
    ClassDB::bind_method(D_METHOD("renew_campaign_feed"), &HleigAct13Feed::renew_campaign_feed);
    ClassDB::bind_method(D_METHOD("detach"), &HleigAct13Feed::detach);
    ClassDB::bind_method(D_METHOD("poll"), &HleigAct13Feed::poll);
    ClassDB::bind_method(D_METHOD("poll_hardware_crack"), &HleigAct13Feed::poll_hardware_crack);
    ClassDB::bind_method(D_METHOD("read_hardware_crack_update", "generation", "update"),
                         &HleigAct13Feed::read_hardware_crack_update);
    ClassDB::bind_method(D_METHOD("match_camera", "generation", "first_update", "last_update", "camera"),
                         &HleigAct13Feed::match_camera);
    ClassDB::bind_method(D_METHOD("read_update", "generation", "update"), &HleigAct13Feed::read_update);
    ClassDB::bind_method(D_METHOD("board_preparation_requested"), &HleigAct13Feed::board_preparation_requested);
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_HOSTED_TITLE)
    ClassDB::bind_method(D_METHOD("hosted_campaign_frontend"), &HleigAct13Feed::hosted_campaign_frontend);
#endif
#if defined(HLEIG_PORTABLE_HOSTED_TITLE)
    ClassDB::bind_method(D_METHOD("portable_start_hosted_title", "library", "game", "user", "cache"),
                         &HleigAct13Feed::portable_start_hosted_title);
    ClassDB::bind_method(D_METHOD("portable_hosted_title_phase"), &HleigAct13Feed::portable_hosted_title_phase);
    ClassDB::bind_method(D_METHOD("portable_stop_hosted_title"), &HleigAct13Feed::portable_stop_hosted_title);
    ClassDB::bind_method(D_METHOD("portable_set_campaign_pad", "buttons", "x", "y", "rt", "lt"),
                         &HleigAct13Feed::portable_set_campaign_pad);
    ClassDB::bind_method(D_METHOD("portable_campaign_skip", "course"), &HleigAct13Feed::portable_campaign_skip);
    ClassDB::bind_method(D_METHOD("portable_room_hud"), &HleigAct13Feed::portable_room_hud);
    ClassDB::bind_method(D_METHOD("portable_campaign_draws_available"),
                         &HleigAct13Feed::portable_campaign_draws_available);
#endif
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_HOSTED_TITLE)
    ClassDB::bind_method(D_METHOD("hosted_campaign_movie"), &HleigAct13Feed::hosted_campaign_movie);
#endif
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
    ClassDB::bind_method(D_METHOD("hosted_frontend_draws", "after"), &HleigAct13Feed::hosted_frontend_draws);
    ClassDB::bind_method(D_METHOD("hosted_frontend_atlas", "id"), &HleigAct13Feed::hosted_frontend_atlas);
#endif
#if defined(_WIN32)
    ClassDB::bind_method(D_METHOD("queue_story_reload", "ending"), &HleigAct13Feed::queue_story_reload);
    ClassDB::bind_method(D_METHOD("start_hosted_title", "library", "game", "user", "cache", "installed_title"),
                         &HleigAct13Feed::start_hosted_title);
    ClassDB::bind_method(D_METHOD("start_hosted_campaign", "library", "game", "user", "cache", "window"),
                         &HleigAct13Feed::start_hosted_campaign);
    ClassDB::bind_method(D_METHOD("hosted_campaign_skip", "course", "request"),
                         &HleigAct13Feed::hosted_campaign_skip);
    ClassDB::bind_method(D_METHOD("hosted_campaign_frame"), &HleigAct13Feed::hosted_campaign_frame);
    ClassDB::bind_method(D_METHOD("hosted_pad_vibration"), &HleigAct13Feed::hosted_pad_vibration);
    ClassDB::bind_method(D_METHOD("set_hosted_campaign_pad_v1", "buttons", "x", "y", "right", "left"),
                         &HleigAct13Feed::set_hosted_campaign_pad_v1);
    ClassDB::bind_method(D_METHOD("set_hosted_campaign_pad", "buttons", "x", "y", "trigger"),
                         &HleigAct13Feed::set_hosted_campaign_pad);
    ClassDB::bind_method(D_METHOD("start_hosted_room", "library", "game", "user", "cache", "ticket"),
                         &HleigAct13Feed::start_hosted_room);
    ClassDB::bind_method(D_METHOD("hosted_room_hud"), &HleigAct13Feed::hosted_room_hud);
    ClassDB::bind_method(D_METHOD("hosted_title_phase"), &HleigAct13Feed::hosted_title_phase);
    ClassDB::bind_method(D_METHOD("set_hosted_title_buttons", "buttons"), &HleigAct13Feed::set_hosted_title_buttons);
    ClassDB::bind_method(D_METHOD("set_hosted_title_left_stick", "x", "y"),
                         &HleigAct13Feed::set_hosted_title_left_stick);
    ClassDB::bind_method(D_METHOD("stop_hosted_title"), &HleigAct13Feed::stop_hosted_title);
#endif
    ClassDB::bind_method(D_METHOD("cabinet_scan_phases"), &HleigAct13Feed::cabinet_scan_phases);
    ClassDB::bind_method(D_METHOD("mirror_scan_phases"), &HleigAct13Feed::mirror_scan_phases);
    ClassDB::bind_method(D_METHOD("beam_flares"), &HleigAct13Feed::beam_flares);
    ClassDB::bind_method(D_METHOD("mp1_hmd", "after"), &HleigAct13Feed::mp1_hmd);
    ClassDB::bind_method(D_METHOD("mp1_fixed_reflector_pose", "after"), &HleigAct13Feed::mp1_fixed_reflector_pose);
    ClassDB::bind_method(D_METHOD("mp1_room_state"), &HleigAct13Feed::mp1_room_state);
    ClassDB::bind_method(D_METHOD("component_draws", "after"), &HleigAct13Feed::component_draws);
    ClassDB::bind_method(D_METHOD("particle_draws", "after"), &HleigAct13Feed::particle_draws);
    ClassDB::bind_method(D_METHOD("component_draws_at", "revision"), &HleigAct13Feed::component_draws_at);
    ClassDB::bind_method(D_METHOD("component_bundle_at", "revision"), &HleigAct13Feed::component_bundle_at);
    ClassDB::bind_method(D_METHOD("particle_exchange", "after"), &HleigAct13Feed::particle_exchange);
    ClassDB::bind_method(D_METHOD("board_component_camera", "after"), &HleigAct13Feed::board_component_camera);
    ClassDB::bind_method(D_METHOD("board_cover_supported"), &HleigAct13Feed::board_cover_supported);
    ClassDB::bind_method(D_METHOD("board_cover_at", "revision", "fallback"), &HleigAct13Feed::board_cover_at);
    ClassDB::bind_method(D_METHOD("board_cover_graphics_after", "after"), &HleigAct13Feed::board_cover_graphics_after);
    ClassDB::bind_method(D_METHOD("board_intro_draws_at", "revision"), &HleigAct13Feed::board_intro_draws_at);
    ClassDB::bind_method(D_METHOD("board_mixed_at", "revision"), &HleigAct13Feed::board_mixed_at);
    ClassDB::bind_method(D_METHOD("board_opaque_at", "revision"), &HleigAct13Feed::board_opaque_at);
#if defined(HLEIG_HOST_STATE_TEST_SUPPORT)
    ClassDB::bind_method(D_METHOD("publish_calibration_frame", "packet"),
                         &HleigAct13Feed::publish_calibration_frame);
    ClassDB::bind_method(D_METHOD("invalidate_calibration_frame", "reason", "retire"),
                         &HleigAct13Feed::invalidate_calibration_frame);
#endif
  }

 private:
  static godot::PackedByteArray pack_hardware_crack(const HleigHardwareCrackScene& event) {
    godot::PackedByteArray payload;
    if (payload.resize(event.size) == godot::OK) {
      std::memcpy(payload.ptrw(), &event, event.size);
    }
    return payload;
  }

  static godot::PackedByteArray pack_scene(const HleigAct13SceneState& event) {
    godot::PackedByteArray payload;
    if (payload.resize(event.state.size) == godot::OK) {
      std::memcpy(payload.ptrw(), &event, event.state.size);
    }
    return payload;
  }

  uint64_t session_ = 0;
#if defined(HLEIG_PORTABLE_HOSTED_TITLE)
  PortableHostedTitle portable_title_;
#endif
#if defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
  PortableGpuModule portable_gpu_;
#endif
  uint64_t revision_ = 0;
  uint64_t hardware_revision_ = 0;
#if defined(_WIN32)
  HMODULE hosted_title_ = nullptr;
  HMODULE hosted_sdl_ = nullptr;
  int (*hosted_phase_)() = nullptr;
  void (*hosted_stop_)() = nullptr;
  void (*hosted_buttons_)(uint32_t) = nullptr;
  HleigReadWindowsRoomHud hosted_hud_ = nullptr;
  HleigReadMp1RoomStateV1 hosted_mp1_state_ = nullptr;
  HleigReadMp1RoomVisualStateV1 hosted_mp1_visual_state_ = nullptr;
  void (*hosted_left_stick_)(int32_t, int32_t) = nullptr;
  HWND (*hosted_surface_)() = nullptr;
  bool (*hosted_full_pad_)(uint16_t, int16_t, int16_t, uint8_t) = nullptr;
  bool (*hosted_full_pad_v1_)(uint16_t, int16_t, int16_t, uint8_t, uint8_t) = nullptr;
  bool (*hosted_vibration_)(uint32_t*, uint16_t*, uint16_t*) = nullptr;
  HleigReadCampaignFrontend hosted_frontend_ = nullptr;
  HleigReadCampaignMovie hosted_movie_ = nullptr;
  bool (*hosted_skip_)(const char*, bool) = nullptr;
  WindowsCampaignCapture campaign_capture_;
  std::thread hosted_worker_;
  int hosted_result_ = -1;
#endif
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
  using DrawReader = uint32_t (*)(uint64_t, void*, uint32_t);

  godot::PackedByteArray read_board_effect(DrawReader reader, int64_t revision) const {
    constexpr uint32_t kMinBytes = sizeof(uint32_t) + 32 * sizeof(float) +
        sizeof(hleig::particles::BatchHeader) + hleig::particles::kInstanceFloats * sizeof(float);
    if (revision <= 0) return {};
    return read_gpu_packet(reader, revision, kMinBytes, hleig::particles::kMaxPacketBytes);
  }

  godot::PackedByteArray read_gpu_packet(DrawReader reader, int64_t after, uint32_t minimum,
                                        uint32_t maximum, uint64_t key_mask = 0) const {
    if (!session_ || !reader || after < 0) return {};
    const auto revision = static_cast<uint64_t>(after) | key_mask;
    const uint32_t size = reader(revision, nullptr, 0);
    godot::PackedByteArray packet;
    if (size < minimum || size > maximum || packet.resize(size) != godot::OK) return {};
    // A swap may publish between these calls. Return only data copied by the producer.
    const uint32_t copied = reader(revision, packet.ptrw(), size);
    if (copied >= minimum && copied <= size && packet.resize(copied) == godot::OK) return packet;
    return {};
  }

  DrawReader read_particles_ = nullptr;
  DrawReader read_components_ = nullptr;
  bool (*read_mirror_phases_)(float*, uint32_t) = nullptr;
  bool (*read_beam_flares_)(float*, uint32_t) = nullptr;
#endif

#if defined(__ANDROID__)
  template <typename Reader>
  Reader android_title_symbol(const char* name) {
    if (!android_title_) android_title_ = dlopen("libmain.so", RTLD_NOW | RTLD_NOLOAD);
    return android_title_ ? reinterpret_cast<Reader>(dlsym(android_title_, name)) : nullptr;
  }

  void* android_title_ = nullptr;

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
    read_component_bundle_at_ = reinterpret_cast<DrawReader>(
        dlsym(null_gpu_, "hleig_read_hardware_crack_component_bundle_at"));
    read_particle_exchange_ = reinterpret_cast<DrawReader>(
        dlsym(null_gpu_, "hleig_read_hardware_crack_particles_v3"));
    read_board_camera_ = reinterpret_cast<DrawReader>(
        dlsym(null_gpu_, "hleig_read_hardware_crack_board_camera"));
    read_cover_ = reinterpret_cast<DrawReader>(dlsym(null_gpu_, "hleig_read_hardware_crack_cover_at"));
    read_board_mixed_at_ = reinterpret_cast<DrawReader>(
        dlsym(null_gpu_, "hleig_read_hardware_crack_mixed_at"));
    read_board_opaque_at_ = reinterpret_cast<DrawReader>(
        dlsym(null_gpu_, "hleig_read_hardware_crack_opaque_at"));
    read_mp1_hmd_ = reinterpret_cast<DrawReader>(dlsym(null_gpu_, "hleig_read_mp1_hmd"));
    read_mp1_fixed_pose_ = reinterpret_cast<DrawReader>(dlsym(null_gpu_, "hleig_read_mp1_fixed_reflector_pose_v1"));
  }

  void* null_gpu_ = nullptr;
  uint64_t (*read_scan_phases_)() = nullptr;
#elif defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
  void resolve_null_hooks() {
    if (portable_title_.Phase() != 2) {
      release_portable_gpu();
      return;
    }
    if (portable_hooks_resolved_ || !session_ || !portable_campaign_draws_available()) return;
    read_mirror_phases_ = portable_gpu_.Find<decltype(read_mirror_phases_)>("hleig_act13_read_mirror_scan_phases");
    read_beam_flares_ = portable_gpu_.Find<decltype(read_beam_flares_)>("hleig_act13_read_beam_flares");
    read_components_ = portable_gpu_.Find<DrawReader>("hleig_read_hardware_crack_components");
    read_particles_ = portable_gpu_.Find<DrawReader>("hleig_read_hardware_crack_particles");
    read_components_at_ = portable_gpu_.Find<DrawReader>("hleig_read_hardware_crack_components_at");
    read_component_bundle_at_ = portable_gpu_.Find<DrawReader>("hleig_read_hardware_crack_component_bundle_at");
    read_particle_exchange_ = portable_gpu_.Find<DrawReader>("hleig_read_hardware_crack_particles_v3");
    read_board_camera_ = portable_gpu_.Find<DrawReader>("hleig_read_hardware_crack_board_camera");
    read_cover_ = portable_gpu_.Find<DrawReader>("hleig_read_hardware_crack_cover_at");
    read_board_mixed_at_ = portable_gpu_.Find<DrawReader>("hleig_read_hardware_crack_mixed_at");
    read_board_opaque_at_ = portable_gpu_.Find<DrawReader>("hleig_read_hardware_crack_opaque_at");
    read_mp1_hmd_ = portable_gpu_.Find<DrawReader>("hleig_read_mp1_hmd");
    read_mp1_fixed_pose_ = portable_gpu_.Find<DrawReader>("hleig_read_mp1_fixed_reflector_pose_v1");
    portable_hooks_resolved_ = true;
  }

  void release_portable_gpu() {
    read_mirror_phases_ = nullptr;
    read_beam_flares_ = nullptr;
    read_components_ = nullptr;
    read_particles_ = nullptr;
    read_components_at_ = nullptr;
    read_component_bundle_at_ = nullptr;
    read_particle_exchange_ = nullptr;
    read_board_camera_ = nullptr;
    read_cover_ = nullptr;
    read_board_mixed_at_ = nullptr;
    read_board_opaque_at_ = nullptr;
    read_mp1_hmd_ = nullptr;
    read_mp1_fixed_pose_ = nullptr;
    portable_hooks_resolved_ = false;
    portable_gpu_.Close();
  }

  bool portable_hooks_resolved_ = false;
#elif defined(_WIN32)
  void resolve_null_hooks() {
    if (hosted_title_phase() != 2) {
      release_windows_null_hooks();
      return;
    }
    if (!session_ || windows_null_module_) return;
    // The original runtime can unload its GPU modules while the Godot scene remains live.
    HMODULE gpu = nullptr;
    const auto driver = hosted_surface_ ? L"rexgpu-xenos-d3d12.dll" : L"rexgpu-xenos-null.dll";
    if (!GetModuleHandleExW(0, driver, &gpu)) return;
    read_mirror_phases_ = reinterpret_cast<bool (*)(float*, uint32_t)>(
        GetProcAddress(gpu, "hleig_act13_read_mirror_scan_phases"));
    read_beam_flares_ = reinterpret_cast<bool (*)(float*, uint32_t)>(
        GetProcAddress(gpu, "hleig_act13_read_beam_flares"));
    read_components_ = reinterpret_cast<DrawReader>(GetProcAddress(gpu, "hleig_read_hardware_crack_components"));
    read_particles_ = reinterpret_cast<DrawReader>(GetProcAddress(gpu, "hleig_read_hardware_crack_particles"));
    read_components_at_ = reinterpret_cast<DrawReader>(GetProcAddress(gpu, "hleig_read_hardware_crack_components_at"));
    read_component_bundle_at_ =
        reinterpret_cast<DrawReader>(GetProcAddress(gpu, "hleig_read_hardware_crack_component_bundle_at"));
    read_particle_exchange_ = reinterpret_cast<DrawReader>(GetProcAddress(gpu, "hleig_read_hardware_crack_particles_v3"));
    read_board_camera_ = reinterpret_cast<DrawReader>(GetProcAddress(gpu, "hleig_read_hardware_crack_board_camera"));
    read_cover_ = reinterpret_cast<DrawReader>(GetProcAddress(gpu, "hleig_read_hardware_crack_cover_at"));
    read_board_mixed_at_ =
        reinterpret_cast<DrawReader>(GetProcAddress(gpu, "hleig_read_hardware_crack_mixed_at"));
    read_board_opaque_at_ =
        reinterpret_cast<DrawReader>(GetProcAddress(gpu, "hleig_read_hardware_crack_opaque_at"));
    read_mp1_hmd_ = reinterpret_cast<DrawReader>(GetProcAddress(gpu, "hleig_read_mp1_hmd"));
    read_mp1_fixed_pose_ = reinterpret_cast<DrawReader>(GetProcAddress(gpu, "hleig_read_mp1_fixed_reflector_pose_v1"));
    windows_null_module_ = gpu;
  }

  void release_windows_null_hooks() {
    if (!windows_null_module_) return;
    read_particles_ = nullptr;
    read_components_ = nullptr;
    read_mirror_phases_ = nullptr;
    read_beam_flares_ = nullptr;
    read_components_at_ = nullptr;
    read_component_bundle_at_ = nullptr;
    read_particle_exchange_ = nullptr;
    read_board_camera_ = nullptr;
    read_cover_ = nullptr;
    read_board_mixed_at_ = nullptr;
    read_board_opaque_at_ = nullptr;
    read_mp1_hmd_ = nullptr;
    read_mp1_fixed_pose_ = nullptr;
    FreeLibrary(windows_null_module_);
    windows_null_module_ = nullptr;
  }
  HMODULE windows_null_module_ = nullptr;
#endif
#if defined(__ANDROID__) || defined(_WIN32) || defined(HLEIG_PORTABLE_CAMPAIGN_DRAWS)
  DrawReader read_mp1_hmd_ = nullptr;
  DrawReader read_mp1_fixed_pose_ = nullptr;
  DrawReader read_components_at_ = nullptr;
  DrawReader read_component_bundle_at_ = nullptr;
  DrawReader read_particle_exchange_ = nullptr;
  DrawReader read_board_camera_ = nullptr;
  DrawReader read_cover_ = nullptr;
  DrawReader read_board_mixed_at_ = nullptr;
  DrawReader read_board_opaque_at_ = nullptr;
#endif
};

void InitAct13Extension(godot::ModuleInitializationLevel level) {
  if (level == godot::MODULE_INITIALIZATION_LEVEL_SCENE) {
    godot::ClassDB::register_class<HleigAct13Feed>();
    godot::ClassDB::register_class<HleigSystemOverrideFeed>();
    hleig::trace_route::RegisterTraceRouteFeed();
#if defined(HLEIG_IOS_STATIC_CAMPAIGN_OBSERVERS)
    RegisterIOSSystemOverrideDrawFeed();
#endif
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
